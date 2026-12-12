-- 019: organisation stage 3, step 2 and 3 (docs/org-architecture-design.md sections 3 and 7).
-- Departments, supervisory orgs, positions and position assignments, plus the view that defines "current".
-- Seed data is NOT in this migration; management reviews it first (see 020 when approved).

-- ---------------------------------------------------------------------------
-- Departments (functional cost centres, independent of divisions)
-- ---------------------------------------------------------------------------
create table if not exists public.departments (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  status text not null default 'active' check (status in ('active','inactive')),
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Supervisory orgs (reporting tree)
-- ---------------------------------------------------------------------------
create table if not exists public.supervisory_orgs (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  parent_org_id uuid references public.supervisory_orgs(id),
  status text not null default 'active' check (status in ('active','inactive')),
  effective_start date not null default current_date,
  effective_end date,
  created_at timestamptz not null default now(),
  check (effective_end is null or effective_end >= effective_start),
  check (parent_org_id is null or parent_org_id <> id)
);

create or replace function public.supervisory_org_no_cycle()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.parent_org_id is not null and exists (
    with recursive up as (
      select new.parent_org_id as id
      union
      select o.parent_org_id from public.supervisory_orgs o join up on o.id = up.id
      where o.parent_org_id is not null
    )
    select 1 from up where up.id = new.id
  ) then
    raise exception 'supervisory org hierarchy cannot contain a cycle';
  end if;
  return new;
end;
$$;

drop trigger if exists supervisory_org_no_cycle on public.supervisory_orgs;
create trigger supervisory_org_no_cycle
  before insert or update of parent_org_id on public.supervisory_orgs
  for each row execute function public.supervisory_org_no_cycle();

-- ---------------------------------------------------------------------------
-- Positions: permanent seats. A seat can be vacant.
-- ---------------------------------------------------------------------------
create table if not exists public.positions (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  supervisory_org_id uuid not null references public.supervisory_orgs(id),
  department_id uuid references public.departments(id),
  reports_to_position_id uuid references public.positions(id),
  is_approver boolean not null default false,
  status text not null default 'active' check (status in ('active','inactive')),
  created_at timestamptz not null default now(),
  unique (title, supervisory_org_id),
  check (reports_to_position_id is null or reports_to_position_id <> id)
);

-- ---------------------------------------------------------------------------
-- Position assignments: who holds a seat, substantively or acting.
-- ---------------------------------------------------------------------------
create table if not exists public.position_assignments (
  id uuid primary key default gen_random_uuid(),
  position_id uuid not null references public.positions(id),
  staff_id uuid not null references public.staff(staff_id),
  kind text not null check (kind in ('substantive','acting')),
  effective_start date not null default current_date,
  effective_end date,
  authorised_by uuid references public.staff(staff_id),
  reason text,
  created_at timestamptz not null default now(),
  check (effective_end is null or effective_end >= effective_start),
  -- Acting appointments are fixed-term: a hard end date, at most 90 days, and never self-authorised.
  check (kind = 'substantive' or (effective_end is not null and effective_end - effective_start <= 90)),
  check (kind = 'substantive' or (authorised_by is not null and authorised_by <> staff_id))
);

-- At most one open-ended substantive holder per seat at a time.
create unique index if not exists position_one_current_substantive
  on public.position_assignments (position_id)
  where kind = 'substantive' and effective_end is null;

-- ---------------------------------------------------------------------------
-- The single definition of "current" for the chart and the approval engine.
-- ---------------------------------------------------------------------------
create or replace view public.v_current_staff_org
with (security_invoker = true) as
select
  pa.id as assignment_id,
  pa.kind,
  pa.staff_id,
  s.employee_no,
  s.full_name,
  p.id as position_id,
  p.title as position_title,
  p.is_approver,
  p.department_id,
  p.reports_to_position_id,
  o.id as supervisory_org_id,
  o.name as supervisory_org_name,
  pa.effective_start,
  pa.effective_end
from public.position_assignments pa
join public.positions p on p.id = pa.position_id
join public.supervisory_orgs o on o.id = p.supervisory_org_id
join public.staff s on s.staff_id = pa.staff_id
where pa.effective_start <= current_date
  and (pa.effective_end is null or pa.effective_end >= current_date)
  and p.status = 'active'
  and o.status = 'active'
  and s.is_active;

-- ---------------------------------------------------------------------------
-- Access: read for staff, write for admins only (CEO-only appointment rules come in a later step).
-- Anon gets nothing; Supabase default privileges would otherwise grant it.
-- ---------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['departments','supervisory_orgs','positions','position_assignments'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('drop policy if exists %I on public.%I', t || '_staff_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (private.is_staff())', t || '_staff_read', t);
    execute format('drop policy if exists %I on public.%I', t || '_admin_write', t);
    execute format('create policy %I on public.%I for all to authenticated using (private.is_admin()) with check (private.is_admin())', t || '_admin_write', t);
  end loop;
end $$;

revoke all on public.v_current_staff_org from anon;
grant select on public.v_current_staff_org to authenticated;
