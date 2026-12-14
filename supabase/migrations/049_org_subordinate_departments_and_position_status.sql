-- 049: supervisory orgs sit under departments; separate approval and lifecycle status for positions.
-- Existing rows are backfilled without changing reporting lines (positions.reports_to_position_id)
-- or assignments. The legacy positions.status stays in use by authority views and functions (019, 020, 031, 037, 041, 048),
-- so it is now derived: a seat is operational only when it is approved and active.

-- ---------------------------------------------------------------------------
-- 1. Supervisory orgs belong to a department.
-- Executive Office is the executive grouping above the departments, so it is flagged and may have no department.
-- ---------------------------------------------------------------------------
alter table public.supervisory_orgs
  add column if not exists department_id uuid references public.departments(id),
  add column if not exists is_executive boolean not null default false;

update public.supervisory_orgs o
   set is_executive = true
 where o.name = 'Executive Office' and o.is_executive = false;

-- Exact name matches. Financial Services holds the Finance Officer seat (migration 047) and is mapped to Finance & Administration.
update public.supervisory_orgs o
   set department_id = d.id
  from public.departments d
 where o.department_id is null and not o.is_executive and d.name = o.name;

update public.supervisory_orgs o
   set department_id = d.id
  from public.departments d
 where o.department_id is null and o.name = 'Financial Services' and d.name = 'Finance & Administration';

alter table public.supervisory_orgs
  drop constraint if exists supervisory_orgs_department_required;
alter table public.supervisory_orgs
  add constraint supervisory_orgs_department_required check (department_id is not null or is_executive);

-- ---------------------------------------------------------------------------
-- 2. Position approval and lifecycle statuses.
-- Existing seats are approved: they are already in use and show on the live chart.
-- ---------------------------------------------------------------------------
alter table public.positions add column if not exists approval_status text;
alter table public.positions add column if not exists lifecycle_status text;

update public.positions
   set approval_status = 'approved'
 where approval_status is null;

update public.positions
   set lifecycle_status = case when status = 'active' then 'active' else 'retired' end
 where lifecycle_status is null;

-- New seats default to approved so existing creation paths keep their behaviour; unapproved must be set explicitly.
alter table public.positions
  alter column approval_status set not null,
  alter column approval_status set default 'approved',
  alter column lifecycle_status set not null,
  alter column lifecycle_status set default 'active';

alter table public.positions
  drop constraint if exists positions_approval_status_check,
  drop constraint if exists positions_lifecycle_status_check;
alter table public.positions
  add constraint positions_approval_status_check check (approval_status in ('approved','unapproved')),
  add constraint positions_lifecycle_status_check check (lifecycle_status in ('active','retired'));

-- Backfill positions.department_id from the supervisory org where it is empty (Finance Officer).
update public.positions p
   set department_id = o.department_id
  from public.supervisory_orgs o
 where p.supervisory_org_id = o.id and p.department_id is null and o.department_id is not null;

-- ---------------------------------------------------------------------------
-- 3. Derived legacy status: operational = approved and active.
-- ---------------------------------------------------------------------------
create or replace function public.position_sync_status()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.status := case when new.lifecycle_status = 'active' and new.approval_status = 'approved'
                     then 'active' else 'inactive' end;
  return new;
end;
$$;

drop trigger if exists position_sync_status on public.positions;
create trigger position_sync_status
  before insert or update on public.positions
  for each row execute function public.position_sync_status();

update public.positions
   set status = case when lifecycle_status = 'active' and approval_status = 'approved' then 'active' else 'inactive' end;

-- ---------------------------------------------------------------------------
-- 4. A position's department must match its supervisory org's department.
-- ---------------------------------------------------------------------------
create or replace function public.position_department_matches_org()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_org_dept uuid;
begin
  select department_id into v_org_dept from public.supervisory_orgs where id = new.supervisory_org_id;
  if v_org_dept is null then
    return new;
  end if;
  if new.department_id is null then
    new.department_id := v_org_dept;
  elsif new.department_id <> v_org_dept then
    raise exception 'position department must match the department of its supervisory org';
  end if;
  return new;
end;
$$;

drop trigger if exists position_department_matches_org on public.positions;
create trigger position_department_matches_org
  before insert or update of department_id, supervisory_org_id on public.positions
  for each row execute function public.position_department_matches_org();

create or replace function public.supervisory_org_department_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.department_id is distinct from old.department_id and exists (
    select 1 from public.positions p
     where p.supervisory_org_id = new.id
       and p.department_id is not null
       and p.department_id is distinct from new.department_id
  ) then
    raise exception 'supervisory org has positions in another department; move those positions first';
  end if;
  return new;
end;
$$;

drop trigger if exists supervisory_org_department_guard on public.supervisory_orgs;
create trigger supervisory_org_department_guard
  before update of department_id on public.supervisory_orgs
  for each row execute function public.supervisory_org_department_guard();

-- Trigger functions run only as triggers, so no API role needs to call them.
revoke all on function public.position_sync_status() from public, anon, authenticated;
revoke all on function public.position_department_matches_org() from public, anon, authenticated;
revoke all on function public.supervisory_org_department_guard() from public, anon, authenticated;
