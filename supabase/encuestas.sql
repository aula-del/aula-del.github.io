-- DEL · Cuestionarios en sesión (pretest, postest y valoración) · también al final de supabase/schema.sql
-- Pegar en Supabase → SQL Editor → Run. Se puede volver a ejecutar sin perder datos.
--
-- Reglas (memoria CEID, apartados 5.4 y 6.3):
--   · el profesor abre cada cuestionario desde su panel y se cierra solo al acabar el tiempo (máx. 4 h);
--   · el alumnado de la lista puede ENVIAR, nunca consultar; una vez por cuestionario;
--   · la respuesta se guarda con el código personal (pretest/postest) o sin código (valoración), la forma y la
--     FECHA (sin hora). No se guarda el correo ni ningún identificador de la cuenta junto a la respuesta;
--   · para que nadie envíe dos veces, otra tabla anota que tal correo ya envió tal cuestionario, sin respuesta ni hora.
-- Los enunciados NO están en este archivo ni en la web pública: se cargan aparte con el archivo privado
-- encuestas_items_PRIVADO.sql (carpeta instrumentos_protegidos). Las claves de corrección no se guardan en el servidor.

create table if not exists public.encuestas (
  forma         text primary key check (forma in ('pretest', 'postest', 'valoracion')),
  titulo        text not null,
  instrucciones text not null default '',
  con_codigo    boolean not null default true,
  abierta_hasta timestamptz
);

create table if not exists public.encuesta_items (
  forma     text not null references public.encuestas(forma) on delete cascade,
  n         smallint not null check (n between 1 and 40),
  tipo      text not null check (tipo in ('opcion', 'escala', 'abierta')),
  enunciado text not null,
  opciones  text[],
  primary key (forma, n)
);

create table if not exists public.encuesta_respuestas (
  id         uuid primary key default gen_random_uuid(),
  forma      text not null references public.encuestas(forma) on delete cascade,
  codigo     text check (codigo is null or codigo ~ '^[A-ZÑ]{2}(0[1-9]|[12][0-9]|3[01])[0-9]{2}$'),
  participa  boolean,
  respuestas jsonb not null,
  fecha      date not null default current_date
);

create table if not exists public.encuesta_envios (
  forma text not null references public.encuestas(forma) on delete cascade,
  email text not null,
  primary key (forma, email)
);

-- Ninguna tabla se lee ni se escribe directamente: solo con las funciones de abajo.
alter table public.encuestas           enable row level security;
alter table public.encuesta_items      enable row level security;
alter table public.encuesta_respuestas enable row level security;
alter table public.encuesta_envios     enable row level security;
revoke all on public.encuestas, public.encuesta_items, public.encuesta_respuestas, public.encuesta_envios from anon, authenticated;

-- Alumnado (y profesor, para ver cómo queda): cuestionarios abiertos ahora mismo, con sus ítems.
create or replace function public.encuestas_abiertas() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.es_alumno() or public.es_profesor()) then raise exception 'DEL_NO_AUTORIZADO'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'forma', e.forma, 'titulo', e.titulo, 'instrucciones', e.instrucciones, 'con_codigo', e.con_codigo,
      'hasta', e.abierta_hasta,
      'enviada', exists (select 1 from public.encuesta_envios v where v.forma = e.forma and v.email = public.mi_email()),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('n', i.n, 'tipo', i.tipo, 'enunciado', i.enunciado, 'opciones', i.opciones) order by i.n), '[]')
                  from public.encuesta_items i where i.forma = e.forma))
      order by array_position(array['pretest', 'postest', 'valoracion'], e.forma))
    from public.encuestas e
    where e.abierta_hasta > now() and exists (select 1 from public.encuesta_items i where i.forma = e.forma)), '[]');
end $$;

-- p_respuestas: {"1": "B", "2": null, …} (opción A-D), {"1": 4, …} (escala 1-5) o {"9": "texto"} (abierta).
create or replace function public.enviar_encuesta(p_forma text, p_codigo text, p_participa boolean, p_respuestas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e public.encuestas; i record; v jsonb; limpio jsonb := '{}'::jsonb; c text;
begin
  if not public.es_alumno() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  select * into e from public.encuestas where forma = p_forma;
  if e.forma is null or e.abierta_hasta is null or e.abierta_hasta <= now() then raise exception 'DEL_ENC_CERRADA'; end if;
  if exists (select 1 from public.encuesta_envios where forma = p_forma and email = public.mi_email()) then
    raise exception 'DEL_ENC_YA_ENVIADA';
  end if;
  if e.con_codigo then
    c := upper(regexp_replace(coalesce(p_codigo, ''), '\s', '', 'g'));
    if c !~ '^[A-ZÑ]{2}(0[1-9]|[12][0-9]|3[01])[0-9]{2}$' then raise exception 'DEL_ENC_CODIGO'; end if;
    if p_participa is null then raise exception 'DEL_ENC_PARTICIPA'; end if;
  end if;
  if jsonb_typeof(p_respuestas) <> 'object' then raise exception 'DEL_ENC_INVALIDA'; end if;
  for i in select * from public.encuesta_items where forma = p_forma order by n loop
    v := p_respuestas -> i.n::text;
    if v is null or jsonb_typeof(v) = 'null' or v = '""'::jsonb then
      limpio := limpio || jsonb_build_object(i.n::text, null);
    elsif i.tipo = 'opcion' and jsonb_typeof(v) = 'string' and (v #>> '{}') in ('A', 'B', 'C', 'D') then
      limpio := limpio || jsonb_build_object(i.n::text, v);
    elsif i.tipo = 'escala' and jsonb_typeof(v) = 'number' and (v #>> '{}') in ('1', '2', '3', '4', '5') then
      limpio := limpio || jsonb_build_object(i.n::text, v);
    elsif i.tipo = 'abierta' and jsonb_typeof(v) = 'string' then
      limpio := limpio || jsonb_build_object(i.n::text, left(trim(v #>> '{}'), 1500));
    else
      raise exception 'DEL_ENC_INVALIDA';
    end if;
  end loop;
  insert into public.encuesta_envios (forma, email) values (p_forma, public.mi_email());
  insert into public.encuesta_respuestas (forma, codigo, participa, respuestas)
  values (p_forma, case when e.con_codigo then c end, case when e.con_codigo then p_participa end, limpio);
  return jsonb_build_object('ok', true);
end $$;

-- Profesor: abrir (p_minutos > 0) o cerrar (0) un cuestionario. Se cierra solo pasado ese tiempo; máximo 4 horas.
create or replace function public.abrir_encuesta(p_forma text, p_minutos integer) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  update public.encuestas
     set abierta_hasta = case when coalesce(p_minutos, 0) > 0 then now() + make_interval(mins => least(p_minutos, 240)) end
   where forma = p_forma;
  if not found then raise exception 'DEL_ENC_SIN_ITEMS'; end if;
end $$;

-- Profesor: estado de cada cuestionario (sin respuestas).
create or replace function public.encuestas_resumen() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'forma', e.forma, 'titulo', e.titulo, 'con_codigo', e.con_codigo, 'hasta', e.abierta_hasta,
      'abierta', coalesce(e.abierta_hasta > now(), false),
      'items', (select count(*) from public.encuesta_items i where i.forma = e.forma),
      'respuestas', (select count(*) from public.encuesta_respuestas r where r.forma = e.forma))
      order by array_position(array['pretest', 'postest', 'valoracion'], e.forma))
    from public.encuestas e), '[]');
end $$;

-- Profesor: respuestas de un cuestionario para el CSV. Sin correo; ordenadas por código, no por llegada.
create or replace function public.exportar_encuesta(p_forma text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  return jsonb_build_object(
    'items', (select coalesce(jsonb_agg(jsonb_build_object('n', i.n, 'tipo', i.tipo) order by i.n), '[]')
                from public.encuesta_items i where i.forma = p_forma),
    'filas', (select coalesce(jsonb_agg(jsonb_build_object('codigo', r.codigo, 'participa', r.participa, 'fecha', r.fecha,
                'respuestas', r.respuestas) order by r.codigo nulls last, r.fecha, md5(r.respuestas::text)), '[]')
                from public.encuesta_respuestas r where r.forma = p_forma));
end $$;

-- Profesor: borrar las respuestas de un cuestionario (p. ej., las de prueba antes de la sesión).
create or replace function public.borrar_encuesta(p_forma text) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  delete from public.encuesta_respuestas where forma = p_forma;
  get diagnostics n = row_count;
  delete from public.encuesta_envios where forma = p_forma;
  return n;
end $$;

revoke execute on function public.encuestas_abiertas(), public.enviar_encuesta(text, text, boolean, jsonb),
  public.abrir_encuesta(text, integer), public.encuestas_resumen(), public.exportar_encuesta(text), public.borrar_encuesta(text)
  from public, anon;
grant execute on function public.encuestas_abiertas(), public.enviar_encuesta(text, text, boolean, jsonb),
  public.abrir_encuesta(text, integer), public.encuestas_resumen(), public.exportar_encuesta(text), public.borrar_encuesta(text)
  to authenticated;
