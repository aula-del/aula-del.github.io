-- DEL · Revisores (profesorado de la EUDI que puede ver el aula sin cambiar nada).
-- Ampliación del esquema: AÑADE una tabla y funciones, y amplía las reglas de LECTURA de grupos, casos y entregas.
-- No borra datos. Se puede ejecutar más de una vez. Pegar entero en Supabase → SQL Editor → Run.
--
-- Qué puede hacer un revisor:
--   · entrar con su correo (si está en la lista de revisores) y abrir /profesor/ en modo «solo lectura»;
--   · ver los grupos, su avance, el trabajo actual y las entregas.
-- Qué NO puede: escribir nada, ver la lista de correos del alumnado, la coevaluación ni la base SABI.
-- Solo el profesor añade o quita revisores (desde su panel).

create table if not exists public.revisores (
  email    text primary key check (email = lower(email) and email like '%_@_%'),
  added_at timestamptz not null default now()
);

create or replace function public.es_revisor() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.revisores where email = public.mi_email()) $$;

-- Pueden crear cuenta: alumnado de la lista, profesor y revisores.
create or replace function public.solo_lista() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.alumnos where email = lower(new.email))
     and not exists (select 1 from public.profesores where email = lower(new.email))
     and not exists (select 1 from public.revisores where email = lower(new.email)) then
    raise exception 'DEL_NO_AUTORIZADO';
  end if;
  return new;
end $$;

-- Igual que antes, con el rol «revisor» (el profesor y el alumnado van primero).
create or replace function public.mi_estado() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare e uuid := public.mi_equipo();
begin
  return jsonb_build_object(
    'email', public.mi_email(),
    'rol', case when public.es_profesor() then 'profesor' when public.es_alumno() then 'alumno'
                when public.es_revisor() then 'revisor' else 'ninguno' end,
    'equipo', (select jsonb_build_object('id', q.id, 'nombre', q.nombre, 'codigo', q.codigo,
                 'miembros', (select coalesce(jsonb_agg(m.email order by m.joined_at), '[]') from public.miembros m where m.equipo_id = q.id))
               from public.equipos q where q.id = e));
end $$;

-- Profesor: añadir y quitar revisores.
create or replace function public.anadir_revisores(p_emails text[]) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  insert into public.revisores (email) select distinct lower(trim(e)) from unnest(p_emails) e
   where lower(trim(e)) like '%_@_%' on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.quitar_revisor(p_email text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  delete from public.revisores where email = lower(trim(p_email));
end $$;

-- Reglas: el revisor LEE grupos, miembros (para contar), casos y entregas. No hay ninguna vía de escritura para él.
alter table public.revisores enable row level security;
revoke all on public.revisores from anon, authenticated;
grant select on public.revisores to authenticated;
drop policy if exists revisores_ver on public.revisores;
create policy revisores_ver on public.revisores for select to authenticated
  using (public.es_profesor() or email = public.mi_email());

drop policy if exists equipos_ver on public.equipos;
create policy equipos_ver on public.equipos for select to authenticated
  using (public.es_profesor() or public.es_revisor() or id = public.mi_equipo());
drop policy if exists miembros_ver on public.miembros;
create policy miembros_ver on public.miembros for select to authenticated
  using (public.es_profesor() or public.es_revisor() or equipo_id = public.mi_equipo());
drop policy if exists casos_ver on public.casos;
create policy casos_ver on public.casos for select to authenticated
  using (public.es_profesor() or public.es_revisor() or equipo_id = public.mi_equipo());
drop policy if exists entregas_ver on public.entregas;
create policy entregas_ver on public.entregas for select to authenticated
  using (public.es_profesor() or public.es_revisor() or equipo_id = public.mi_equipo());

revoke execute on function public.es_revisor(), public.anadir_revisores(text[]), public.quitar_revisor(text) from public, anon;
grant execute on function public.es_revisor(), public.anadir_revisores(text[]), public.quitar_revisor(text) to authenticated;

-- Primer revisor (pedido por el profesor el 5-12-2026).
insert into public.revisores (email) values ('jrmendez@udc.es') on conflict do nothing;
