-- DEL · Entrega del PDF del informe en la propia web
-- Pegar entero en Supabase → SQL Editor → Run, DESPUÉS de supabase/plazo.sql. Se puede volver a ejecutar sin perder datos.
--
-- Qué hace:
--   · el grupo sube el PDF de su informe (paso 10); se guarda con la hora y quién lo subió;
--   · puede volver a entregar mientras el plazo esté abierto: cuenta el último PDF;
--   · pasada la fecha límite (public.ajustes) el servidor rechaza nuevas entregas (DEL_PLAZO_CERRADO);
--   · solo el propio grupo y el profesor ven las entregas; el PDF solo lo descarga el profesor y el grupo.

create table if not exists public.entregas_pdf (
  id            bigint generated always as identity primary key,
  equipo_id     uuid not null references public.equipos(id) on delete cascade,
  nombre        text not null check (length(nombre) between 1 and 200),
  bytes         integer not null,
  pdf           text not null,          -- PDF en base64
  entregada_at  timestamptz not null default now(),
  entregada_por text not null
);
create index if not exists entregas_pdf_equipo on public.entregas_pdf(equipo_id, entregada_at desc);

alter table public.entregas_pdf enable row level security;
revoke all on public.entregas_pdf from anon, authenticated;
grant select on public.entregas_pdf to authenticated;
drop policy if exists entregas_pdf_ver on public.entregas_pdf;
create policy entregas_pdf_ver on public.entregas_pdf for select to authenticated
  using (public.es_profesor() or equipo_id = public.mi_equipo());

-- Alumno: entrega el PDF del grupo (base64, máximo unos 8 MB de PDF).
create or replace function public.entregar_pdf(p_nombre text, p_pdf text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := public.mi_equipo(); r public.entregas_pdf;
begin
  if v_id is null or not public.es_alumno() then raise exception 'DEL_SIN_EQUIPO'; end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  if p_pdf is null or left(p_pdf, 7) <> 'JVBERi0' then raise exception 'DEL_PDF_INVALIDO'; end if;
  if length(p_pdf) > 11000000 then raise exception 'DEL_PDF_GRANDE'; end if;
  insert into public.entregas_pdf (equipo_id, nombre, bytes, pdf, entregada_por)
    values (v_id, left(coalesce(nullif(trim(p_nombre), ''), 'informe.pdf'), 200), (length(p_pdf) * 3) / 4, p_pdf, public.mi_email())
    returning * into r;
  return jsonb_build_object('id', r.id, 'nombre', r.nombre, 'bytes', r.bytes, 'entregada_at', r.entregada_at, 'entregada_por', r.entregada_por);
end $$;

-- Un grupo que ya entregó su PDF no se borra aunque salgan todos sus miembros.
create or replace function public.salir_equipo() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := public.mi_equipo();
begin
  if v_id is null then return public.mi_estado(); end if;
  if public.plazo_cerrado() then raise exception 'DEL_PLAZO_CERRADO'; end if;
  delete from public.miembros where email = public.mi_email();
  if not exists (select 1 from public.miembros where equipo_id = v_id)
     and not exists (select 1 from public.entregas where equipo_id = v_id)
     and not exists (select 1 from public.entregas_pdf where equipo_id = v_id) then
    delete from public.equipos where id = v_id;
  end if;
  return public.mi_estado();
end $$;

revoke execute on function public.entregar_pdf(text, text) from public, anon;
grant execute on function public.entregar_pdf(text, text) to authenticated;

-- Comprobación: debe salir 0 la primera vez.
select count(*) as pdf_entregados from public.entregas_pdf;
