-- DEL · Fecha límite de entrega del caso
-- Pegar entero en Supabase → SQL Editor → Run. Se puede volver a ejecutar: no borra grupos, casos ni entregas.
--
-- Qué hace:
--   · guarda la fecha límite en public.ajustes (una sola fila); el profesor la cambia desde el panel /profesor/;
--   · a partir de esa hora el servidor rechaza los cambios del caso hechos por alumnos (DEL_PLAZO_CERRADO);
--     el profesor y los revisores siguen viendo todo, y el profesor puede ampliar o quitar el plazo cuando quiera;
--   · la primera vez deja la fecha en el viernes 18 de diciembre de 2026 a las 23:59 (hora de Madrid).

create table if not exists public.ajustes (
  id           boolean primary key default true check (id),
  fecha_limite timestamptz,
  updated_at   timestamptz not null default now()
);
insert into public.ajustes (id, fecha_limite)
  values (true, timestamptz '2026-12-18 23:59:59 Europe/Madrid')
  on conflict (id) do nothing;

alter table public.ajustes enable row level security;
revoke all on public.ajustes from anon, authenticated;

-- Fecha límite vigente (null = sin plazo). La lee cualquiera que haya entrado.
create or replace function public.fecha_limite() returns timestamptz
language sql stable security definer set search_path = public as $$
  select fecha_limite from public.ajustes where id $$;

create or replace function public.plazo_cerrado() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select now() > fecha_limite from public.ajustes where id), false) and not public.es_profesor() $$;

-- Profesor: fija, amplía o quita (null) la fecha límite.
create or replace function public.fijar_fecha_limite(p_fecha timestamptz) returns timestamptz
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  insert into public.ajustes (id, fecha_limite, updated_at) values (true, p_fecha, now())
    on conflict (id) do update set fecha_limite = excluded.fecha_limite, updated_at = now();
  return p_fecha;
end $$;

-- Igual que en schema.sql, pero sin cambios del alumnado pasada la fecha límite.
create or replace function public.guardar_caso(p_data jsonb, p_version integer) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := public.mi_equipo(); r public.casos;
begin
  if v_id is null or not public.es_alumno() then raise exception 'DEL_SIN_EQUIPO'; end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  if pg_column_size(p_data) > 1500000 then raise exception 'DEL_DEMASIADO_GRANDE'; end if;
  update public.casos set data = p_data, version = version + 1, updated_at = now(), updated_by = public.mi_email()
   where equipo_id = v_id and version = p_version returning * into r;
  if found then return jsonb_build_object('ok', true, 'version', r.version, 'updated_at', r.updated_at); end if;
  select * into r from public.casos where equipo_id = v_id;
  return jsonb_build_object('ok', false, 'version', r.version, 'data', r.data, 'updated_at', r.updated_at, 'updated_by', r.updated_by);
end $$;

create or replace function public.entregar() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := public.mi_equipo(); r public.entregas;
begin
  if v_id is null or not public.es_alumno() then raise exception 'DEL_SIN_EQUIPO'; end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  insert into public.entregas (equipo_id, data, entregada_por)
    select equipo_id, data, public.mi_email() from public.casos where equipo_id = v_id returning * into r;
  return jsonb_build_object('id', r.id, 'entregada_at', r.entregada_at, 'entregada_por', r.entregada_por);
end $$;

-- Pasado el plazo tampoco se crean grupos nuevos ni se cambia de grupo.
create or replace function public.crear_equipo(p_nombre text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_codigo text; v_me text := public.mi_email();
begin
  if not public.es_alumno() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  if public.mi_equipo() is not null then raise exception 'DEL_YA_EN_EQUIPO'; end if;
  if coalesce(trim(p_nombre), '') = '' then raise exception 'DEL_NOMBRE_VACIO'; end if;
  loop
    v_codigo := upper(translate(substr(md5(gen_random_uuid()::text), 1, 6), '01', 'XY'));
    exit when not exists (select 1 from public.equipos where codigo = v_codigo);
  end loop;
  insert into public.equipos (nombre, codigo, created_by) values (left(trim(p_nombre), 80), v_codigo, v_me) returning id into v_id;
  insert into public.miembros (email, equipo_id) values (v_me, v_id);
  insert into public.casos (equipo_id) values (v_id);
  return public.mi_estado();
end $$;

create or replace function public.unirse_equipo(p_codigo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.es_alumno() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  if public.mi_equipo() is not null then raise exception 'DEL_YA_EN_EQUIPO'; end if;
  select id into v_id from public.equipos where codigo = upper(trim(p_codigo)) for update;
  if v_id is null then raise exception 'DEL_CODIGO_NO_EXISTE'; end if;
  if (select count(*) from public.miembros where equipo_id = v_id) >= 3 then raise exception 'DEL_EQUIPO_COMPLETO'; end if;
  insert into public.miembros (email, equipo_id) values (public.mi_email(), v_id);
  return public.mi_estado();
end $$;

create or replace function public.salir_equipo() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := public.mi_equipo();
begin
  if v_id is null then return public.mi_estado(); end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  delete from public.miembros where email = public.mi_email();
  if not exists (select 1 from public.miembros where equipo_id = v_id)
     and not exists (select 1 from public.entregas where equipo_id = v_id) then
    delete from public.equipos where id = v_id;
  end if;
  return public.mi_estado();
end $$;

revoke execute on function public.fecha_limite(), public.plazo_cerrado(), public.fijar_fecha_limite(timestamptz) from public, anon;
grant execute on function public.fecha_limite(), public.plazo_cerrado(), public.fijar_fecha_limite(timestamptz) to authenticated;

-- Comprobación: debe salir la fecha límite en hora de Madrid.
select fecha_limite at time zone 'Europe/Madrid' as fecha_limite_madrid from public.ajustes;
