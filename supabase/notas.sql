-- DEL · Nota y comentario de cada grupo, en privado
-- Pegar entero en Supabase → SQL Editor → Run. Se puede volver a ejecutar sin perder datos.
-- Este archivo NO contiene notas: el profesor las escribe en /profesor/ y solo viven en la base de datos.
--
-- Quién ve qué:
--   · cada grupo: solo su nota, y solo cuando está publicada;
--   · el profesor: todas, y es el único que puede escribirlas, publicarlas u ocultarlas;
--   · los revisores y los demás grupos: nada.

create table if not exists public.notas_grupo (
  equipo_id  uuid primary key references public.equipos(id) on delete cascade,
  nota       numeric(3,1) not null check (nota between 0 and 10),
  criterios  numeric(3,1)[] not null check (cardinality(criterios) = 6 and 0 <= all(criterios) and 10 >= all(criterios)),
  comentario text not null default '' check (length(comentario) <= 4000),
  publicada  boolean not null default false,
  updated_at timestamptz not null default now()
);

alter table public.notas_grupo enable row level security;
revoke all on public.notas_grupo from anon, authenticated;
grant select on public.notas_grupo to authenticated;
drop policy if exists notas_grupo_ver on public.notas_grupo;
create policy notas_grupo_ver on public.notas_grupo for select to authenticated
  using (public.es_profesor() or (publicada and equipo_id = public.mi_equipo()));

create or replace function public.guardar_nota(p_equipo uuid, p_nota numeric, p_criterios numeric[], p_comentario text, p_publicada boolean)
returns timestamptz
language plpgsql security definer set search_path = public as $$
declare v timestamptz;
begin
  if not public.es_profesor() then raise exception 'DEL_NO_AUTORIZADO'; end if;
  insert into public.notas_grupo (equipo_id, nota, criterios, comentario, publicada)
    values (p_equipo, p_nota, p_criterios, coalesce(p_comentario, ''), coalesce(p_publicada, false))
    on conflict (equipo_id) do update set nota = excluded.nota, criterios = excluded.criterios,
      comentario = excluded.comentario, publicada = excluded.publicada, updated_at = now()
    returning updated_at into v;
  return v;
exception when check_violation or not_null_violation or numeric_value_out_of_range then
  raise exception 'DEL_NOTA_INVALIDA';
end $$;

revoke execute on function public.guardar_nota(uuid, numeric, numeric[], text, boolean) from public, anon;
grant execute on function public.guardar_nota(uuid, numeric, numeric[], text, boolean) to authenticated;

-- Comprobación: grupos con nota y cuántas están publicadas.
select count(*) as con_nota, count(*) filter (where publicada) as publicadas from public.notas_grupo;
