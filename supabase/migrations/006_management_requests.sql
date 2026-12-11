-- 006: Management requests, amount-based approval rules and request-to-project linking.
-- Run AFTER 001-005. Safe to run multiple times (idempotent).
-- NOT applied automatically: review and run in the Supabase SQL editor.

begin;

-- =========================================================
-- 1. Approval rules (configurable thresholds, not hardcoded)
-- =========================================================
create table if not exists public.request_approval_rules (
  id bigint generated always as identity primary key,
  request_type text,                       -- null = applies to all types
  division_id text references public.divisions(id) on delete cascade, -- null = all divisions
  min_amount numeric(14,2) not null default 0,
  max_amount numeric(14,2),                -- null = no upper limit
  approver_role text not null check (approver_role in ('manager','admin')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (max_amount is null or max_amount >= min_amount)
);

alter table public.request_approval_rules enable row level security;

drop policy if exists "approval_rules_read_staff" on public.request_approval_rules;
create policy "approval_rules_read_staff" on public.request_approval_rules
for select to authenticated using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

drop policy if exists "approval_rules_write_admin" on public.request_approval_rules;
create policy "approval_rules_write_admin" on public.request_approval_rules
for all to authenticated
using (public.current_staff_role() = 'admin')
with check (public.current_staff_role() = 'admin');

-- Default starting thresholds (ZMW). Adjust in the database as policy changes.
insert into public.request_approval_rules (request_type, division_id, min_amount, max_amount, approver_role)
select null, null, 0, 5000, 'manager'
where not exists (select 1 from public.request_approval_rules where request_type is null and division_id is null and min_amount = 0 and max_amount = 5000);

insert into public.request_approval_rules (request_type, division_id, min_amount, max_amount, approver_role)
select null, null, 5000, 25000, 'manager'
where not exists (select 1 from public.request_approval_rules where request_type is null and division_id is null and min_amount = 5000 and max_amount = 25000);

insert into public.request_approval_rules (request_type, division_id, min_amount, max_amount, approver_role)
select null, null, 25000, null, 'admin'
where not exists (select 1 from public.request_approval_rules where request_type is null and division_id is null and min_amount = 25000 and max_amount is null);

-- =========================================================
-- 2. Management requests
-- =========================================================
create table if not exists public.management_requests (
  id text primary key,
  title text not null,
  request_type text not null default 'project' check (request_type in ('project','purchase','expenditure','investment','other')),
  division_id text references public.divisions(id),
  amount numeric(14,2) not null default 0 check (amount >= 0),
  description text,
  requested_by text,
  requested_by_user_id uuid,
  required_role text not null default 'admin' check (required_role in ('manager','admin')),
  status text not null default 'submitted' check (status in ('submitted','approved','rejected','cancelled')),
  decided_by text,
  decided_by_user_id uuid,
  decided_at timestamptz,
  decision_comment text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create sequence if not exists public.management_request_id_seq start 1;

create or replace function public.assign_management_request()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_role text;
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'REQ-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.management_request_id_seq')::text, 3, '0');
  end if;
  if tg_op = 'INSERT' then
    new.requested_by_user_id := coalesce(new.requested_by_user_id, auth.uid());
    -- Pick the most specific active rule that covers this request.
    select r.approver_role into v_role
    from public.request_approval_rules r
    where r.is_active
      and (r.request_type is null or r.request_type = new.request_type)
      and (r.division_id is null or r.division_id = new.division_id)
      and new.amount >= r.min_amount
      and (r.max_amount is null or new.amount <= r.max_amount)
    order by (r.request_type is not null) desc, (r.division_id is not null) desc, r.min_amount desc
    limit 1;
    new.required_role := coalesce(v_role, 'admin');
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists trg_assign_management_request on public.management_requests;
create trigger trg_assign_management_request before insert or update on public.management_requests
for each row execute function public.assign_management_request();

alter table public.management_requests enable row level security;

drop policy if exists "mgmt_req_read_staff" on public.management_requests;
create policy "mgmt_req_read_staff" on public.management_requests
for select to authenticated using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

drop policy if exists "mgmt_req_insert_staff" on public.management_requests;
create policy "mgmt_req_insert_staff" on public.management_requests
for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier') and status = 'submitted');

-- No direct UPDATE/DELETE policies: status changes go through decide_management_request().
-- Deletes are admin-only.
drop policy if exists "mgmt_req_delete_admin" on public.management_requests;
create policy "mgmt_req_delete_admin" on public.management_requests
for delete to authenticated using (public.current_staff_role() = 'admin');

-- =========================================================
-- 3. Link projects to the request that created them
-- =========================================================
alter table public.projects
  add column if not exists request_id text references public.management_requests(id);

create unique index if not exists projects_request_id_key on public.projects(request_id) where request_id is not null;

-- =========================================================
-- 4. RPC: approve or reject a request (role + self-approval checks)
-- =========================================================
create or replace function public.decide_management_request(p_id text, p_decision text, p_comment text default null)
returns public.management_requests
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_name text;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;

  select * into v_req from public.management_requests where id = p_id for update;
  if not found then
    raise exception 'Request not found';
  end if;
  if v_req.status <> 'submitted' then
    raise exception 'Request % is already %', p_id, v_req.status;
  end if;
  if v_req.requested_by_user_id = auth.uid() then
    raise exception 'You cannot approve or reject your own request';
  end if;
  if v_role is null or not (v_role = 'admin' or (v_role = 'manager' and v_req.required_role = 'manager')) then
    raise exception 'Your role is not allowed to decide this request (requires %)', v_req.required_role;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;

  update public.management_requests
  set status = p_decision,
      decided_by = coalesce(v_name, 'Unknown'),
      decided_by_user_id = auth.uid(),
      decided_at = now(),
      decision_comment = nullif(trim(coalesce(p_comment, '')), ''),
      updated_at = now()
  where id = p_id
  returning * into v_req;

  return v_req;
end $$;

revoke all on function public.decide_management_request(text, text, text) from public;
grant execute on function public.decide_management_request(text, text, text) to authenticated;

-- =========================================================
-- 5. RPC: convert an approved request into a project (budget = approved amount)
-- =========================================================
create or replace function public.create_project_from_request(p_request_id text, p_manager text, p_due_date date)
returns public.projects
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_proj public.projects;
begin
  if v_role not in ('admin','manager') then
    raise exception 'Only managers or admins can create projects from requests';
  end if;

  select * into v_req from public.management_requests where id = p_request_id for update;
  if not found then
    raise exception 'Request not found';
  end if;
  if v_req.status <> 'approved' then
    raise exception 'Only approved requests can become projects (current status: %)', v_req.status;
  end if;
  if v_req.division_id is null then
    raise exception 'Request % has no division; assign one before creating a project', p_request_id;
  end if;
  if exists (select 1 from public.projects where request_id = p_request_id) then
    raise exception 'A project already exists for request %', p_request_id;
  end if;

  insert into public.projects (name, division_id, description, owner_name, budget, due_date, status, request_id)
  values (v_req.title, v_req.division_id, v_req.description, p_manager, v_req.amount, p_due_date, 'planned', p_request_id)
  returning * into v_proj;

  return v_proj;
end $$;

revoke all on function public.create_project_from_request(text, text, date) from public;
grant execute on function public.create_project_from_request(text, text, date) to authenticated;

-- =========================================================
-- 6. Audit trail
-- =========================================================
do $$
declare t text;
begin
  foreach t in array array['request_approval_rules','management_requests']
  loop
    execute format('drop trigger if exists trg_audit_%I on public.%I', t, t);
    execute format('create trigger trg_audit_%I after insert or update or delete on public.%I for each row execute function public.log_audit_event()', t, t);
  end loop;
end $$;

commit;
