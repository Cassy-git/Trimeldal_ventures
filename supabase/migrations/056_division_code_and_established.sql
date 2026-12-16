-- ---------------------------------------------------------------------------
-- 056: add code and established_on to divisions (development first; not applied to production).
--  * Preserves all existing columns (positions 1-8) and security_barrier on v_division_structure.
--  * Appends code (9) and established_on (10) at the end of v_division_structure.
--  * Revokes inherited default privileges before granting SELECT-only to authenticated.
-- ---------------------------------------------------------------------------

alter table public.divisions
  add column if not exists code text,
  add column if not exists established_on date;

create unique index if not exists divisions_code_unique_idx
  on public.divisions (upper(btrim(code)))
  where code is not null and btrim(code) <> '';

alter table public.divisions
  drop constraint if exists divisions_code_format_chk;

alter table public.divisions
  add constraint divisions_code_format_chk
  check (code is null or code ~ '^[A-Z0-9_-]{2,16}$');

create or replace view public.v_division_structure
with (security_barrier = true) as
select
  d.id as division_id,
  d.name as division_name,
  d.manager_name,
  d.description,
  d.is_active,
  (select count(*) from public.positions p
     where p.division_id = d.id and p.status = 'active')::int as active_position_count,
  coalesce((select array_agg(distinct dep.name order by dep.name)
              from public.positions p join public.departments dep on dep.id = p.department_id
             where p.division_id = d.id and p.status = 'active'), '{}'::text[]) as department_names,
  coalesce((select array_agg(distinct o.name order by o.name)
              from public.positions p join public.supervisory_orgs o on o.id = p.supervisory_org_id
             where p.division_id = d.id and p.status = 'active'), '{}'::text[]) as supervisory_org_names,
  d.code,
  d.established_on
from public.divisions d
where private.is_staff();

revoke all on public.v_division_structure from public, anon, authenticated;
grant select on public.v_division_structure to authenticated;
