-- ---------------------------------------------------------------------------
-- Phase 2 permission model (DEC-008, D-01, D-03, D-05).
-- Authority comes from organisational seats, acting appointments and explicit
-- dated grants. The platform role (staff.role) is an account type only.
-- Supersedes migration 030 (see supabase/migrations/superseded/).
-- ---------------------------------------------------------------------------

-- D-03: generic platform role for officers. Authority comes from seats, not this value.
alter table public.staff drop constraint if exists staff_role_check;
alter table public.staff add constraint staff_role_check
  check (role in ('ceo','admin','manager','loan_officer','cashier','client','staff'));

-- ---------------------------------------------------------------------------
-- Permission catalogue (phase 2 section 4).
-- ---------------------------------------------------------------------------
create table if not exists public.permission_catalog (
  code text primary key,
  description text not null,
  created_at timestamptz not null default now()
);

insert into public.permission_catalog (code, description) values
  ('org.view_chart', 'View the organisation chart'),
  ('org.manage_appointments', 'Create and end seat appointments'),
  ('requests.submit', 'Submit management requests'),
  ('approvals.decide', 'Approve or reject manager-tier steps'),
  ('approvals.decide_executive', 'Approve or reject executive-tier steps'),
  ('approvals.delegate', 'Delegate approval authority within scope'),
  ('loans.disburse', 'Disburse loans'),
  ('loans.record_repayment', 'Record loan repayments'),
  ('loans.read', 'Read loan records'),
  ('finance.records.read', 'Read financial records'),
  ('finance.records.write', 'Write financial records'),
  ('projects.read', 'Read project records'),
  ('projects.edit_budget', 'Change project budgets (D-01)'),
  ('projects.manage', 'Manage projects'),
  ('tech.configure', 'Change technology configuration'),
  ('agro.operate', 'Operate agriculture records'),
  ('estate.operate', 'Operate estate records'),
  ('audit.read', 'Read the audit log'),
  ('admin.break_glass', 'Emergency access under a named seat, with reason and audit (D-06)')
on conflict (code) do nothing;

alter table public.permission_catalog enable row level security;
drop policy if exists permission_catalog_read on public.permission_catalog;
create policy permission_catalog_read on public.permission_catalog
  for select to authenticated using (true);

-- ---------------------------------------------------------------------------
-- Grants to seats and to individuals.
-- ---------------------------------------------------------------------------
create table if not exists public.position_permissions (
  id uuid primary key default gen_random_uuid(),
  position_id uuid not null references public.positions(id),
  permission_code text not null references public.permission_catalog(code),
  granted_by uuid not null references public.staff(staff_id),
  reason text not null check (length(trim(reason)) >= 10),
  created_at timestamptz not null default now(),
  unique (position_id, permission_code)
);

create table if not exists public.staff_permissions (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references public.staff(staff_id),
  permission_code text not null references public.permission_catalog(code),
  granted_by uuid not null references public.staff(staff_id),
  reason text not null check (length(trim(reason)) >= 10),
  effective_start date not null default current_date,
  effective_end date,
  created_at timestamptz not null default now(),
  check (effective_end is null or effective_end >= effective_start),
  check (granted_by <> staff_id)
);

alter table public.position_permissions enable row level security;
alter table public.staff_permissions enable row level security;

drop policy if exists position_permissions_read on public.position_permissions;
create policy position_permissions_read on public.position_permissions
  for select to authenticated using (true);
drop policy if exists position_permissions_admin_write on public.position_permissions;
create policy position_permissions_admin_write on public.position_permissions
  for all to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin'))
  with check (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin'));

drop policy if exists staff_permissions_read on public.staff_permissions;
create policy staff_permissions_read on public.staff_permissions
  for select to authenticated using (true);
drop policy if exists staff_permissions_admin_write on public.staff_permissions;
create policy staff_permissions_admin_write on public.staff_permissions
  for all to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin'))
  with check (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin'));

-- ---------------------------------------------------------------------------
-- Resolution helpers. All SECURITY DEFINER with a fixed search_path.
-- ---------------------------------------------------------------------------
create or replace function public.current_staff_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select s.staff_id from public.staff s
  where s.user_id = auth.uid() and s.is_active
  limit 1
$$;

-- The seat the caller is acting in today. Acting seats win over substantive seats.
create or replace function public.current_position_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select pa.position_id
  from public.position_assignments pa
  join public.positions p on p.id = pa.position_id and p.status = 'active'
  where pa.staff_id = public.current_staff_id()
    and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
  order by (pa.kind = 'acting') desc, pa.effective_start desc
  limit 1
$$;

-- True when the caller holds the permission through a current seat or an explicit dated grant.
create or replace function public.has_permission(p_code text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.staff_permissions sp
    where sp.staff_id = public.current_staff_id()
      and sp.permission_code = p_code
      and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
  )
  or exists (
    select 1
    from public.position_assignments pa
    join public.positions p on p.id = pa.position_id and p.status = 'active'
    join public.position_permissions pp on pp.position_id = pa.position_id
    where pa.staff_id = public.current_staff_id()
      and pp.permission_code = p_code
      and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
  )
$$;

revoke all on function public.current_staff_id() from public, anon;
revoke all on function public.current_position_id() from public, anon;
revoke all on function public.has_permission(text) from public, anon;
grant execute on function public.current_staff_id() to authenticated;
grant execute on function public.current_position_id() to authenticated;
grant execute on function public.has_permission(text) to authenticated;

-- ---------------------------------------------------------------------------
-- D-01: changing a project budget needs projects.edit_budget (or an active admin).
-- auth.uid() is null only for server or SQL-context writes, which never reach
-- this path through the API as an authenticated user.
-- ---------------------------------------------------------------------------
create or replace function public.enforce_project_budget_permission()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.budget is distinct from old.budget then
    if auth.uid() is null then
      return new;
    end if;
    if public.has_permission('projects.edit_budget') then
      return new;
    end if;
    if exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin') then
      return new;
    end if;
    raise exception 'Changing a project budget needs the projects.edit_budget permission'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists projects_budget_permission on public.projects;
create trigger projects_budget_permission
  before update on public.projects
  for each row execute function public.enforce_project_budget_permission();
