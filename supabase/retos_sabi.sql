-- DEL · Retos SABI con autocorrección. Ampliación del esquema: solo AÑADE dos tablas y cuatro funciones.
-- No cambia ni borra nada de lo que ya existe. Se puede ejecutar más de una vez.
-- Necesita antes schema.sql y sabi.sql. Pegar entero en Supabase → SQL Editor → Run.
--
-- Cada grupo recibe una empresa de la base SABI del curso, la busca en SABI y escribe los datos.
-- La comprobación se hace aquí, en el servidor: la respuesta solo dice si coincide y, si no, da una pista.

create table if not exists public.retos_asignacion (
  clave      text primary key check (length(clave) between 1 and 120),
  empresa_id text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.retos_respuestas (
  clave      text not null check (length(clave) between 1 and 120),
  reto       integer not null check (reto between 1 and 7),
  valor      numeric,
  texto      text not null default '' check (length(texto) <= 1200),
  ok         boolean not null default false,
  intentos   integer not null default 0,
  errores    jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by text,
  primary key (clave, reto)
);

-- Número guardado por el lector de SABI ("1234,5" en euros). Vacío o no numérico → null.
create or replace function public.retos_num(t text) returns numeric
language sql immutable as $$
  select case when t ~ '^\s*-?[0-9]+([.,][0-9]+)?\s*$' then replace(trim(t), ',', '.')::numeric end $$;

-- Clave del que contesta: su grupo; el profesor prueba con su propia clave.
create or replace function public.retos_clave() returns text
language plpgsql stable security definer set search_path = public as $$
declare e uuid := public.mi_equipo();
begin
  if e is not null then return e::text; end if;
  if public.es_profesor() then return 'prof:' || public.mi_email(); end if;
  if public.es_alumno() then raise exception 'DEL_SIN_EQUIPO'; end if;
  raise exception 'DEL_NO_AUTORIZADO';
end $$;

-- Empresas válidas para los retos: cuentas individuales y todos los datos necesarios.
create or replace view public.retos_base with (security_invoker = true) as
select s.id, s.nombre,
       public.retos_num(s.datos ->> 'empleados24')      as empleados,
       public.retos_num(s.datos ->> 'incn24')           as ventas,
       public.retos_num(s.datos ->> 'incn23')           as ventas23,
       public.retos_num(s.datos ->> 'ingExpl24')        as ingexpl,
       public.retos_num(s.datos ->> 'ebit24')           as ebit,
       public.retos_num(s.datos ->> 'ebitda24')         as ebitda,
       public.retos_num(s.datos ->> 'rn24')             as neto,
       abs(public.retos_num(s.datos ->> 'gastosPersonal24')) as personal,
       abs(public.retos_num(s.datos ->> 'aprov24'))     as aprov
  from public.sabi_empresas s
 where coalesce(s.consolidacion, '') in ('', 'U1', 'U2');
revoke all on public.retos_base from public, anon, authenticated;

create or replace function public.retos_valor(r integer, b public.retos_base) returns numeric
language sql immutable as $$
  select case r
    when 1 then b.empleados
    when 2 then b.ventas
    when 3 then b.ebit
    when 4 then case when b.empleados > 0 then b.personal / b.empleados end
    when 5 then case when b.ventas > 0 then (b.ventas - b.aprov) / b.ventas * 100 end
    when 6 then case when b.ebit > 0 and 30000 / b.ebit * 100 < 10 then 1
                     when b.ebit > 0 and 30000 / b.ebit * 100 <= 50 then 2 else 3 end
  end $$;

create or replace function public.retos_mediana(r integer) returns numeric
language sql stable security definer set search_path = public as $$
  select round(percentile_cont(0.5) within group (order by public.retos_valor(r, b))::numeric, 2)
    from public.retos_base b
   where r between 1 and 5 and public.retos_valor(r, b) is not null
     and b.empleados > 0 and b.ventas > 0 $$;

-- Empresa del grupo (se asigna la primera vez y no cambia aunque se recargue la base, si sigue en ella).
create or replace function public.retos_empresa(p_clave text) returns public.retos_base
language plpgsql security definer set search_path = public as $$
declare b public.retos_base; a text;
begin
  select empresa_id into a from public.retos_asignacion where clave = p_clave;
  if a is not null then
    select * into b from public.retos_base where id = a;
    if found then return b; end if;
  end if;
  select * into b from public.retos_base x
   where x.empleados >= 3 and x.ventas > 0 and x.ebit is not null and x.personal > 0 and x.aprov > 0
     and x.ventas > x.aprov and x.id not in (select empresa_id from public.retos_asignacion where clave <> p_clave)
   order by md5(x.id || p_clave) limit 1;
  if not found then
    select * into b from public.retos_base x
     where x.empleados >= 3 and x.ventas > 0 and x.ebit is not null and x.personal > 0 and x.aprov > 0
     order by md5(x.id || p_clave) limit 1;
  end if;
  if not found then raise exception 'DEL_SABI_VACIA'; end if;
  insert into public.retos_asignacion (clave, empresa_id) values (p_clave, b.id)
  on conflict (clave) do update set empresa_id = excluded.empresa_id, created_at = now();
  return b;
end $$;

-- Estado de los retos del grupo: empresa (solo nombre e identificador) y sus respuestas.
create or replace function public.mi_reto() returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := public.retos_clave(); b public.retos_base;
begin
  b := public.retos_empresa(c);
  return jsonb_build_object(
    'empresa', jsonb_build_object('id', b.id, 'nombre', b.nombre),
    'respuestas', (select coalesce(jsonb_agg(jsonb_build_object(
        'reto', r.reto, 'valor', r.valor, 'texto', r.texto, 'ok', r.ok, 'intentos', r.intentos,
        'mediana', case when r.ok then public.retos_mediana(r.reto) end) order by r.reto), '[]')
       from public.retos_respuestas r where r.clave = c));
end $$;

-- Comprueba una respuesta. Nunca devuelve el valor correcto: solo ok, una pista y, si acierta, la mediana del sector.
create or replace function public.comprobar_reto(p_reto integer, p_valor numeric, p_texto text default '') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  c text := public.retos_clave(); b public.retos_base; esperado numeric; tol numeric;
  ok boolean := false; pista text := ''; r public.retos_respuestas;
  cerca constant text := 'cerca';
begin
  if p_reto is null or p_reto not between 1 and 7 then raise exception 'DEL_RETO_INVALIDO'; end if;
  b := public.retos_empresa(c);
  p_texto := left(coalesce(p_texto, ''), 1200);

  if p_reto = 7 then
    ok := length(trim(p_texto)) >= 40;
    if not ok then pista := 'corto'; end if;
  elsif p_valor is null then
    pista := 'vacio';
  else
    esperado := public.retos_valor(p_reto, b);
    tol := case p_reto when 1 then 0.5 when 5 then 1 when 6 then 0
                       when 4 then greatest(abs(esperado) * 0.02, 1)
                       else greatest(abs(esperado) * 0.01, 1) end;
    ok := esperado is not null and abs(p_valor - esperado) <= tol;
    if not ok and esperado is not null then
      pista := case
        when p_reto in (2, 3, 4) and abs(p_valor * 1000 - esperado) <= tol then 'miles'
        when p_reto in (2, 3, 4) and abs(p_valor / 1000 - esperado) <= tol then 'unidades'
        when p_reto in (2, 3, 4, 5) and esperado <> 0 and abs(-p_valor - esperado) <= tol then 'signo'
        when p_reto = 2 and b.ventas23 is not null and abs(p_valor - b.ventas23) <= greatest(abs(b.ventas23) * 0.01, 1) then 'anio'
        when p_reto = 2 and b.ingexpl is not null and abs(p_valor - b.ingexpl) <= tol then 'ingexpl'
        when p_reto = 3 and b.ebitda is not null and abs(p_valor - b.ebitda) <= tol then 'ebitda'
        when p_reto = 3 and b.neto is not null and abs(p_valor - b.neto) <= tol then 'neto'
        when p_reto = 4 and abs(p_valor - b.personal) <= greatest(b.personal * 0.01, 1) then 'total'
        when p_reto = 5 and abs(p_valor * 100 - esperado) <= tol then 'fraccion'
        when p_reto = 5 and b.ventas > 0 and abs(p_valor - b.aprov / b.ventas * 100) <= tol then 'invertido'
        when p_reto <> 6 and abs(p_valor - esperado) <= abs(esperado) * 0.1 then cerca
        else 'no' end;
    end if;
  end if;

  insert into public.retos_respuestas as x (clave, reto, valor, texto, ok, intentos, errores, updated_at, updated_by)
  values (c, p_reto, p_valor, p_texto, ok, 1,
          case when ok or pista = '' then '{}'::jsonb else jsonb_build_object(pista, 1) end, now(), public.mi_email())
  on conflict (clave, reto) do update set
    valor = case when x.ok and not excluded.ok then x.valor else excluded.valor end, texto = excluded.texto,
    ok = x.ok or excluded.ok,
    intentos = x.intentos + case when x.ok then 0 else 1 end,
    errores = case when excluded.ok or pista = '' or x.ok then x.errores
                   else x.errores || jsonb_build_object(pista, coalesce((x.errores ->> pista)::int, 0) + 1) end,
    updated_at = now(), updated_by = excluded.updated_by
  returning * into r;

  return jsonb_build_object('ok', ok, 'pista', pista, 'intentos', r.intentos, 'superado', r.ok,
    'mediana', case when ok then public.retos_mediana(p_reto) end);
end $$;

-- Panel del profesor: avance de cada grupo y errores más frecuentes.
create or replace function public.retos_resumen() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  return jsonb_build_object(
    'grupos', (select coalesce(jsonb_agg(g order by g ->> 'grupo'), '[]') from (
      select jsonb_build_object(
        'grupo', coalesce(q.nombre, a.clave), 'empresa', s.nombre,
        'superados', (select count(*) from public.retos_respuestas r where r.clave = a.clave and r.ok and r.reto <= 6),
        'intentos', (select coalesce(sum(r.intentos), 0) from public.retos_respuestas r where r.clave = a.clave),
        'propuesta', (select r.texto from public.retos_respuestas r where r.clave = a.clave and r.reto = 7),
        'detalle', (select coalesce(jsonb_object_agg(r.reto::text, jsonb_build_object('ok', r.ok, 'intentos', r.intentos, 'texto', r.texto)), '{}')
                      from public.retos_respuestas r where r.clave = a.clave)) g
        from public.retos_asignacion a
        left join public.equipos q on q.id::text = a.clave
        left join public.sabi_empresas s on s.id = a.empresa_id
       where a.clave not like 'prof:%') t),
    'errores', (select coalesce(jsonb_object_agg(k, n), '{}') from (
      select e.key k, sum(e.value::int) n from public.retos_respuestas r, jsonb_each_text(r.errores) e
       where r.clave not like 'prof:%' group by e.key) t));
end $$;

alter table public.retos_asignacion enable row level security;
alter table public.retos_respuestas enable row level security;
revoke all on public.retos_asignacion, public.retos_respuestas from anon, authenticated;

revoke execute on function public.retos_clave(), public.retos_empresa(text), public.retos_mediana(integer),
  public.mi_reto(), public.comprobar_reto(integer, numeric, text), public.retos_resumen() from public, anon;
grant execute on function public.mi_reto(), public.comprobar_reto(integer, numeric, text), public.retos_resumen() to authenticated;
