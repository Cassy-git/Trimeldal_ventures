-- 059: Position management with an explicit approval-authority model.
-- DRAFT for disposable-database testing only (supabase/tests/run-059-positions.js). Not applied to Dev or Production.
--
-- Workflow: submit -> pending_approval -> (approvals met) pending_hr -> (HR review) hr_approved -> applied.
-- Rejected, returned and resubmitted requests keep their full decision history.
-- Authority comes from explicit permission grants or from a current seat on a management-classified position
-- above the target seat. Job titles and is_approver never grant authority.

create schema if not exists private;

-- 1. Permissions. Approval permissions are granted to people only through grant_approval_permission() (section 7).
insert into public.permission_catalog (code, description) values
  ('org.manage_positions', 'Prepare position requests: create, edit and retire positions (does not approve)'),
  ('org.approve_positions', 'Approve position requests'),
  ('org.approve_appointments', 'Approve appointment and movement requests'),
  ('org.review_appointments', 'HR review: final gate before a position or appointment change is applied'),
  ('org.manage_approval_authority', 'Grant, change and revoke approval permissions'),
  ('org.manage_staff_status', 'Suspend, reinstate and terminate staff accounts through set_staff_status (written reason required)')
on conflict (code) do nothing;

-- 2. Audit actions used by the new RPCs.
alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE',
    'ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE','REVERSAL_REQUEST','CANCEL',
    'SUBMIT','AMEND','APPLY','GRANT','REVOKE','DENIED'));

-- 3. Shared request header. Position and appointment requests are created and changed only by the RPCs below.
alter table public.management_requests drop constraint if exists management_requests_request_type_check;
alter table public.management_requests add constraint management_requests_request_type_check
  check (request_type in ('project','purchase','expenditure','investment','other','position','appointment'));

alter table public.management_requests drop constraint if exists management_requests_status_check;
alter table public.management_requests add constraint management_requests_status_check
  check (status in ('submitted','approved','rejected','cancelled','returned'));

-- Amount and justification rules do not apply to position and appointment requests (their rules are in submit_position_request).
create or replace function public.assign_management_request()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_first text;
  v_second text;
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'REQ-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.management_request_id_seq')::text, 3, '0');
  end if;
  if tg_op = 'INSERT' then
    if new.request_type not in ('other','position','appointment') then
      if new.amount <= 0 then
        raise exception 'A % request needs an amount above zero', new.request_type;
      end if;
      if length(trim(coalesce(new.justification, ''))) < 20 then
        raise exception 'A % request needs a justification of at least 20 characters', new.request_type;
      end if;
    end if;
    new.requested_by_user_id := coalesce(new.requested_by_user_id, auth.uid());
    select r.first_role, r.second_role into v_first, v_second
    from public.approval_route(new.request_type, new.division_id, new.amount) r;
    new.required_role := coalesce(v_first, 'admin');
    new.second_required_role := v_second;
    new.current_step := 1;
  end if;
  new.updated_at := now();
  return new;
end $$;

-- Only the RPCs (which set tvl.position_rpc) may change position or appointment headers, including by the legacy decision RPC.
create or replace function private.guard_position_management_requests()
returns trigger language plpgsql set search_path = public as $$
begin
  if coalesce(current_setting('tvl.position_rpc', true), '') <> 'on'
     and ((tg_op = 'DELETE' and old.request_type in ('position','appointment'))
       or (tg_op = 'UPDATE' and (old.request_type in ('position','appointment') or new.request_type in ('position','appointment')))) then
    raise exception 'position and appointment requests change only through the approval RPCs (required)';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

drop trigger if exists trg_guard_position_management_requests on public.management_requests;
create trigger trg_guard_position_management_requests before update or delete on public.management_requests
for each row execute function private.guard_position_management_requests();

-- Direct inserts of position and appointment headers are blocked; the submit RPC inserts them.
drop policy if exists "mgmt_req_insert_staff" on public.management_requests;
create policy "mgmt_req_insert_staff" on public.management_requests
for insert to authenticated
with check (public.current_staff_role() in ('ceo','admin','manager','loan_officer','cashier')
            and status = 'submitted'
            and request_type not in ('position','appointment'));

-- 4. Positions: explicit lifecycle state and management classification.
alter table public.positions
  add column if not exists workflow_state text,
  add column if not exists grants_approval_authority boolean not null default false,
  add column if not exists requires_dual_approval boolean not null default false;

-- Existing rows: retired stays retired, unapproved becomes draft, everything else keeps its approved, open state.
update public.positions
   set workflow_state = case when lifecycle_status = 'retired' then 'retired'
                             when approval_status = 'unapproved' then 'draft'
                             else 'approved_open' end
 where workflow_state is null;

alter table public.positions alter column workflow_state set not null;
-- New positions start as drafts. Only an approved position request can make a position approved_open.
alter table public.positions alter column workflow_state set default 'draft';
alter table public.positions drop constraint if exists positions_workflow_state_check;
alter table public.positions add constraint positions_workflow_state_check
  check (workflow_state in ('draft','pending_approval','approved_open','returned','rejected','retired'));

-- Operational status: active only when the workflow is approved_open and the 049 lifecycle and approval columns agree.
create or replace function public.position_sync_status()
returns trigger language plpgsql set search_path = public as $$
begin
  new.status := case when new.workflow_state = 'approved_open' and new.lifecycle_status = 'active'
                          and new.approval_status = 'approved'
                     then 'active' else 'inactive' end;
  return new;
end $$;

update public.positions
   set status = case when workflow_state = 'approved_open' and lifecycle_status = 'active' and approval_status = 'approved'
                     then 'active' else 'inactive' end;

-- Reporting lines cannot form a cycle (direct or indirect).
create or replace function private.position_is_ancestor(p_ancestor uuid, p_node uuid)
returns boolean language sql stable security definer set search_path = public as $$
  with recursive up(id, depth) as (
    select p.reports_to_position_id, 1 from public.positions p where p.id = p_node
    union all
    select p.reports_to_position_id, up.depth + 1
    from up join public.positions p on p.id = up.id
    where up.id is not null and up.depth < 200
  )
  select exists (select 1 from up where up.id = p_ancestor)
$$;

create or replace function public.position_reporting_no_cycle()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.reports_to_position_id is not null
     and (new.reports_to_position_id = new.id or private.position_is_ancestor(new.id, new.reports_to_position_id)) then
    raise exception 'reporting line would create a cycle';
  end if;
  return new;
end $$;

drop trigger if exists position_reporting_no_cycle on public.positions;
create trigger position_reporting_no_cycle before insert or update of reports_to_position_id on public.positions
for each row execute function public.position_reporting_no_cycle();

-- Direct writes to positions and assignments are removed. The RPCs below are the only write path.
do $$
declare p record;
begin
  for p in select schemaname, tablename, policyname from pg_policies
           where schemaname = 'public' and tablename in ('positions','position_assignments')
             and cmd in ('INSERT','UPDATE','DELETE','ALL') loop
    execute format('drop policy if exists %I on %I.%I', p.policyname, p.schemaname, p.tablename);
  end loop;
end $$;

revoke insert, update, delete, truncate on public.positions, public.position_assignments from anon, authenticated;

-- 5. Approval permission guard: approval codes can be written only inside grant/revoke RPCs (flag tvl.approval_rpc).
create or replace function private.guard_approval_permissions()
returns trigger language plpgsql set search_path = public as $$
declare
  v_code text;
begin
  if tg_op = 'DELETE' then v_code := old.permission_code; else v_code := new.permission_code; end if;
  if v_code in ('org.approve_positions','org.approve_appointments','org.review_appointments')
     and coalesce(current_setting('tvl.approval_rpc', true), '') <> 'on' then
    raise exception 'approval permissions are granted only through grant_approval_permission (org.manage_approval_authority required)';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

drop trigger if exists staff_permissions_guard_approval on public.staff_permissions;
create trigger staff_permissions_guard_approval before insert or update or delete on public.staff_permissions
for each row execute function private.guard_approval_permissions();

drop trigger if exists position_permissions_guard_approval on public.position_permissions;
create trigger position_permissions_guard_approval before insert or update or delete on public.position_permissions
for each row execute function private.guard_approval_permissions();

-- Migration 035 rule is kept. The only addition is that revoke_approval_permission (flag tvl.approval_rpc) may end
-- a grant granted by someone else; granted_by itself can never change.
create or replace function public.bind_permission_grantor()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.granted_by is distinct from old.granted_by then
    raise exception 'granted_by cannot be changed' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' and coalesce(current_setting('tvl.approval_rpc', true), '') = 'on' then
    return new;
  end if;
  if new.granted_by is distinct from public.current_staff_id() then
    raise exception 'granted_by must be the signed-in staff member' using errcode = '42501';
  end if;
  return new;
end $$;

-- 6. Requests and decisions. Rows are never deleted; decisions are append-only.
create table if not exists public.position_requests (
  id uuid primary key default gen_random_uuid(),
  request_kind text not null check (request_kind in ('position_create','position_edit','position_retire','appointment','movement','assignment_end')),
  status text not null default 'pending_approval'
    check (status in ('pending_approval','pending_hr','hr_approved','returned','rejected','applied')),
  round integer not null default 1 check (round >= 1),
  management_request_id text not null unique references public.management_requests(id),
  position_id uuid references public.positions(id),
  target_staff_id uuid references public.staff(staff_id),
  division_id text references public.divisions(id),
  assignment_id uuid references public.position_assignments(id),
  payload jsonb not null default '{}'::jsonb,
  requires_dual boolean not null default false,
  prepared_by uuid not null references public.staff(staff_id),
  edited_by uuid[] not null default '{}',
  reason text not null check (length(trim(reason)) >= 10),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.position_request_decisions (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.position_requests(id),
  round integer not null,
  stage text not null check (stage in ('approval','hr_review')),
  staff_id uuid not null references public.staff(staff_id),
  decision text not null check (decision in ('approve','reject','return')),
  authority_basis text not null,
  comment text,
  decided_at timestamptz not null default now(),
  unique (request_id, round, stage, staff_id)
);

alter table public.position_requests enable row level security;
alter table public.position_request_decisions enable row level security;
revoke all on public.position_requests, public.position_request_decisions from anon, authenticated;
grant select on public.position_requests, public.position_request_decisions to authenticated;

-- Boolean-only check that lets the caller see requests they can act on, including management-chain approvers.
-- Exposes no approval basis details; approval_basis itself stays private.
create or replace function private.can_act_on_position_request(p_request uuid)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare
  v_staff uuid := public.current_staff_id();
begin
  if v_staff is null then return false; end if;
  return private.approval_basis(v_staff, p_request, 'approval') is not null
      or private.approval_basis(v_staff, p_request, 'hr_review') is not null;
end $$;
revoke all on function private.can_act_on_position_request(uuid) from public, anon;
grant execute on function private.can_act_on_position_request(uuid) to authenticated;

-- Request content is visible to the preparer, to people with a position, approval, review or grant-management permission,
-- and to anyone who can currently act on the request (approval or HR review).
drop policy if exists position_requests_read on public.position_requests;
create policy position_requests_read on public.position_requests for select to authenticated
using (private.is_staff() and (
  prepared_by = public.current_staff_id()
  or public.has_permission('org.manage_positions') or public.has_permission('org.manage_appointments')
  or public.has_permission('org.approve_positions') or public.has_permission('org.approve_appointments')
  or public.has_permission('org.manage_approval_authority')
  or private.can_act_on_position_request(id)));

drop policy if exists position_request_decisions_read on public.position_request_decisions;
create policy position_request_decisions_read on public.position_request_decisions for select to authenticated
using (exists (select 1 from public.position_requests r where r.id = request_id));

drop trigger if exists trg_audit_position_requests on public.position_requests;
create trigger trg_audit_position_requests after insert or update or delete on public.position_requests
for each row execute function public.log_audit_event();

drop trigger if exists trg_audit_position_request_decisions on public.position_request_decisions;
create trigger trg_audit_position_request_decisions after insert on public.position_request_decisions
for each row execute function public.log_audit_event();

-- 7. Authority helpers.
-- Revocation is recorded on the grant itself so that it takes effect immediately, including on the day it is revoked.
-- Original effective dates are kept unchanged. Grant dates alone cannot do this: a grant whose effective_end is today is still active today.
alter table public.staff_permissions
  add column if not exists revoked_at timestamptz,
  add column if not exists revoked_by uuid references public.staff(staff_id);

-- Approval grants are scoped: either to one division or explicitly organisation-wide. Never both, never neither.
alter table public.staff_permissions
  add column if not exists scope_division_id text references public.divisions(id),
  add column if not exists scope_org_wide boolean not null default false;
alter table public.staff_permissions drop constraint if exists staff_permissions_approval_scope_check;
alter table public.staff_permissions add constraint staff_permissions_approval_scope_check
  check (permission_code not in ('org.approve_positions','org.approve_appointments','org.review_appointments')
         or (scope_org_wide and scope_division_id is null) or (not scope_org_wide and scope_division_id is not null));

-- Timestamp-based immediate end of a seat. The row and its dates are kept; only authority stops.
-- Set by an approved assignment_end request marked immediate (termination, suspension, or a formal end).
alter table public.position_assignments add column if not exists authority_ended_at timestamptz;

-- Organisation-wide HR review authority is not active until a different authorised person confirms it
-- (confirm_org_wide_review_grant, section 12). Until then it carries no review authority.
alter table public.staff_permissions
  add column if not exists confirmed_by uuid references public.staff(staff_id),
  add column if not exists confirmed_at timestamptz;

-- Approval permission held in scope for a request's division. Organisation-wide grants match every request.
create or replace function private.approval_permission_in_scope(p_staff uuid, p_code text, p_division text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.staff s where s.staff_id = p_staff and s.is_active)
     and exists (
       select 1 from public.staff_permissions sp
       where sp.staff_id = p_staff
         and sp.permission_code = p_code
         and sp.revoked_at is null
         and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
         and (sp.scope_org_wide or (p_division is not null and sp.scope_division_id = p_division))
         and (sp.permission_code <> 'org.review_appointments' or not sp.scope_org_wide or sp.confirmed_by is not null))
$$;

-- Migration 037 body, with one added condition: a revoked grant confers nothing.
create or replace function public.staff_holds_permission(p_staff uuid, p_code text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.staff s where s.staff_id = p_staff and s.is_active)
  and (
    exists (
      select 1 from public.staff_permissions sp
      where sp.staff_id = p_staff
        and sp.permission_code = p_code
        and sp.revoked_at is null
        and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
    )
    or exists (
      select 1
      from public.position_assignments pa
      join public.positions p on p.id = pa.position_id and p.status = 'active'
      join public.position_permissions pp on pp.position_id = pa.position_id
      where pa.staff_id = p_staff
        and pp.permission_code = p_code
        and pa.authority_ended_at is null
        and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
    )
  )
$$;

-- Seats the staff member holds now, on approved and open positions only, for active staff only.
create or replace function private.current_seats(p_staff uuid)
returns setof uuid language sql stable security definer set search_path = public as $$
  select pa.position_id
  from public.position_assignments pa
  join public.positions p on p.id = pa.position_id and p.workflow_state = 'approved_open'
  join public.staff s on s.staff_id = pa.staff_id and s.is_active
  where pa.staff_id = p_staff
    and pa.authority_ended_at is null
    and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
$$;

-- Two approvers are independent only if neither's seat is above the other's (direct or indirect) or the same.
create or replace function private.independent_approvers(p_a uuid, p_b uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (
    select 1
    from private.current_seats(p_a) as a(seat), private.current_seats(p_b) as b(seat)
    where a.seat = b.seat
       or private.position_is_ancestor(a.seat, b.seat)
       or private.position_is_ancestor(b.seat, a.seat))
$$;

-- Returns the basis on which the staff member may act at this stage, or null. Preparers, editors, the person
-- being appointed, the current holder of the seat being filled and (for HR) anyone who approved this round are excluded.
create or replace function private.approval_basis(p_staff uuid, p_request uuid, p_stage text)
returns text language plpgsql stable security definer set search_path = public as $$
declare
  r public.position_requests;
begin
  select * into r from public.position_requests where id = p_request;
  if not found or p_staff is null then return null; end if;
  if not exists (select 1 from public.staff s where s.staff_id = p_staff and s.is_active) then return null; end if;
  if p_staff = r.prepared_by or p_staff = any(r.edited_by) or p_staff = r.target_staff_id then return null; end if;

  if r.request_kind in ('appointment','movement')
     and exists (select 1 from public.position_assignments pa
                 where pa.position_id = r.position_id and pa.staff_id = p_staff
                   and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)) then
    return null;
  end if;

  if p_stage = 'hr_review' then
    if exists (select 1 from public.position_request_decisions d
               where d.request_id = p_request and d.round = r.round and d.stage = 'approval'
                 and d.decision = 'approve' and d.staff_id = p_staff) then
      return null;
    end if;
    return case when private.approval_permission_in_scope(p_staff, 'org.review_appointments', r.division_id)
                then 'permission:org.review_appointments' end;
  end if;

  if r.request_kind like 'position\_%' then
    return case when private.approval_permission_in_scope(p_staff, 'org.approve_positions', r.division_id)
                then 'permission:org.approve_positions' end;
  end if;

  if private.approval_permission_in_scope(p_staff, 'org.approve_appointments', r.division_id) then
    return 'permission:org.approve_appointments';
  end if;
  if exists (select 1 from private.current_seats(p_staff) as s(seat)
             join public.positions sp on sp.id = s.seat
             where sp.grants_approval_authority
               and s.seat <> r.position_id
               and private.position_is_ancestor(s.seat, r.position_id)) then
    return 'management_chain';
  end if;
  return null;
end $$;

-- 8. Submit, amend and resubmit (preparers and editors). Preparing requires a manage permission, never approval authority.
create or replace function private.can_prepare(p_kind text)
returns boolean language sql stable security definer set search_path = public as $$
  select case when p_kind like 'position\_%' then public.has_permission('org.manage_positions')
              else public.has_permission('org.manage_appointments') end
$$;

-- Server-side dual-approval rule. Executive supervisory orgs and positions flagged requires_dual_approval
-- always need two independent approvals. The browser never supplies this value.
create or replace function private.position_request_requires_dual(p_kind text, p_position uuid, p_payload jsonb)
returns boolean language plpgsql stable set search_path = public, private as $$
declare
  v_dual boolean := false;
begin
  if p_position is not null then
    select coalesce(p.requires_dual_approval, false) or coalesce(o.is_executive, false) into v_dual
    from public.positions p join public.supervisory_orgs o on o.id = p.supervisory_org_id
    where p.id = p_position;
  elsif p_kind = 'position_create' then
    select coalesce(o.is_executive, false) into v_dual
    from public.supervisory_orgs o
    where o.id = nullif(p_payload->>'supervisory_org_id', '')::uuid;
  end if;
  return coalesce(v_dual, false);
end $$;
revoke all on function private.position_request_requires_dual(text, uuid, jsonb) from public, anon, authenticated;

create or replace function public.submit_position_request(
  p_kind text,
  p_position uuid default null,
  p_target_staff uuid default null,
  p_assignment uuid default null,
  p_payload jsonb default '{}'::jsonb,
  p_reason text default null,
  p_requires_dual boolean default null)
returns uuid
language plpgsql security definer set search_path = public, private as $$
declare
  v_me uuid := public.current_staff_id();
  v_position uuid := p_position;
  v_target uuid := p_target_staff;
  -- p_requires_dual is accepted for compatibility but ignored; the requirement is derived below.
  v_dual boolean;
  v_mr text;
  v_id uuid;
  v_division text;
begin
  perform set_config('tvl.position_rpc', 'on', true);
  if v_me is null then raise exception 'signed-in staff record required'; end if;
  if length(trim(coalesce(p_reason, ''))) < 20 then raise exception 'a reason of at least 20 characters is required'; end if;
  if p_kind not in ('position_create','position_edit','position_retire','appointment','movement','assignment_end') then
    raise exception 'unknown request kind %', p_kind;
  end if;
  if not private.can_prepare(p_kind) then
    raise exception '% required', case when p_kind like 'position\_%' then 'org.manage_positions' else 'org.manage_appointments' end;
  end if;

  if p_kind = 'position_create' then
    if coalesce(p_payload->>'title', '') = '' or p_payload->>'supervisory_org_id' is null then
      raise exception 'title and supervisory_org_id are required';
    end if;
    v_position := null;
  elsif p_kind = 'assignment_end' then
    select pa.position_id, pa.staff_id into v_position, v_target
    from public.position_assignments pa
    where pa.id = p_assignment and pa.authority_ended_at is null
      and (pa.effective_end is null or pa.effective_end >= current_date);
    if not found then raise exception 'assignment is not current'; end if;
    -- An immediate end (termination, suspension) stops authority at apply time, so it needs no date.
    if p_payload->>'effective_end' is null and not coalesce((p_payload->>'immediate')::boolean, false) then
      raise exception 'effective_end is required';
    end if;
  else
    if v_position is null then raise exception 'position is required'; end if;
    if not exists (select 1 from public.positions where id = v_position and workflow_state = 'approved_open') then
      raise exception 'position is not approved and open';
    end if;
  end if;

  if p_kind in ('appointment','movement') then
    if v_target is null then raise exception 'target staff is required'; end if;
    if v_target = v_me then raise exception 'you cannot submit a change for yourself'; end if;
  end if;
  if p_kind = 'movement' and p_payload->>'prior_assignment_id' is null then
    raise exception 'prior_assignment_id is required for a movement';
  end if;
  if p_kind = 'position_retire' and exists (
       select 1 from public.position_assignments pa
       where pa.position_id = v_position and (pa.effective_end is null or pa.effective_end >= current_date)) then
    raise exception 'end current assignments before retiring the position';
  end if;

  v_dual := private.position_request_requires_dual(p_kind, v_position, p_payload);
  if v_position is not null then
    select p.division_id into v_division from public.positions p where p.id = v_position;
  elsif p_kind = 'position_create' then
    select d.division_id into v_division from public.departments d
     where d.id = nullif(p_payload->>'department_id', '')::uuid;
  end if;

  insert into public.management_requests (title, request_type, description, justification, amount, requested_by, requested_by_user_id, status)
  values (p_kind || ' request', case when p_kind like 'position\_%' then 'position' else 'appointment' end, p_kind, p_reason, 0,
          (select full_name from public.staff where staff_id = v_me), auth.uid(), 'submitted')
  returning id into v_mr;

  insert into public.position_requests (request_kind, management_request_id, position_id, division_id, target_staff_id, assignment_id,
                                        payload, requires_dual, prepared_by, reason)
  values (p_kind, v_mr, v_position, v_division, v_target, p_assignment, coalesce(p_payload, '{}'::jsonb), v_dual, v_me, p_reason)
  returning id into v_id;

  perform public.write_audit_decision('position_requests', v_id::text, 'SUBMIT', 'position_request', p_reason, null,
    jsonb_build_object('kind', p_kind, 'position_id', v_position, 'target_staff_id', v_target, 'requires_dual', v_dual));
  return v_id;
end $$;

create or replace function public.amend_position_request(p_request uuid, p_payload jsonb, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.position_requests;
  v_me uuid := public.current_staff_id();
begin
  perform set_config('tvl.position_rpc', 'on', true);
  select * into r from public.position_requests where id = p_request for update;
  if not found then raise exception 'request not found'; end if;
  if r.status <> 'returned' then raise exception 'only a returned request can be amended (status %)', r.status; end if;
  if not private.can_prepare(r.request_kind) then raise exception 'manage permission required to amend'; end if;
  if v_me = r.target_staff_id then raise exception 'you cannot amend a change for yourself'; end if;
  update public.position_requests
     set payload = coalesce(p_payload, payload),
         reason = coalesce(nullif(trim(p_reason), ''), reason),
         edited_by = case when v_me = prepared_by or v_me = any(edited_by) then edited_by else array_append(edited_by, v_me) end,
         updated_at = now()
   where id = p_request;
  perform public.write_audit_decision('position_requests', p_request::text, 'AMEND', 'position_request', p_reason, null,
    jsonb_build_object('payload', p_payload));
end $$;

create or replace function public.resubmit_position_request(p_request uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.position_requests;
  v_me uuid := public.current_staff_id();
begin
  perform set_config('tvl.position_rpc', 'on', true);
  select * into r from public.position_requests where id = p_request for update;
  if not found then raise exception 'request not found'; end if;
  if r.status <> 'returned' then raise exception 'only a returned request can be resubmitted (status %)', r.status; end if;
  if not (v_me = r.prepared_by or v_me = any(r.edited_by)) then
    raise exception 'only the preparer or an editor can resubmit (required)';
  end if;
  update public.position_requests
     set status = 'pending_approval', round = r.round + 1, updated_at = now(),
         requires_dual = private.position_request_requires_dual(r.request_kind, r.position_id, r.payload)
   where id = p_request;
  update public.management_requests set status = 'submitted' where id = r.management_request_id;
  perform public.write_audit_decision('position_requests', p_request::text, 'RESUBMIT', 'position_request', null,
    jsonb_build_object('round', r.round), jsonb_build_object('round', r.round + 1));
end $$;

-- 9. Approval stage. One approval for ordinary requests; two independent approvals when requires_dual.
create or replace function public.decide_position_request(p_request uuid, p_decision text, p_comment text default null)
returns public.position_requests
language plpgsql security definer set search_path = public as $$
declare
  r public.position_requests;
  v_me uuid := public.current_staff_id();
  v_basis text;
  v_count integer;
  v_needed integer;
  v_prev uuid;
  v_action text;
begin
  perform set_config('tvl.position_rpc', 'on', true);
  if v_me is null then raise exception 'signed-in staff record required'; end if;
  if p_decision not in ('approve','reject','return') then raise exception 'unknown decision %', p_decision; end if;
  select * into r from public.position_requests where id = p_request for update;
  if not found then raise exception 'request not found'; end if;
  if r.status <> 'pending_approval' then raise exception 'request is not awaiting approval (status %)', r.status; end if;

  v_basis := private.approval_basis(v_me, p_request, 'approval');
  if v_basis is null then raise exception 'approval authority required for this request' using errcode = '42501'; end if;

  if p_decision = 'approve' then
    if exists (select 1 from public.position_request_decisions d
               where d.request_id = p_request and d.round = r.round and d.stage = 'approval' and d.staff_id = v_me) then
      raise exception 'you have already approved this request in this round';
    end if;
    select count(*) into v_count from public.position_request_decisions d
     where d.request_id = p_request and d.round = r.round and d.stage = 'approval' and d.decision = 'approve';
    v_needed := case when r.requires_dual then 2 else 1 end;
    for v_prev in select d.staff_id from public.position_request_decisions d
                  where d.request_id = p_request and d.round = r.round and d.stage = 'approval' and d.decision = 'approve' loop
      if not private.independent_approvers(v_me, v_prev) then
        raise exception 'second approver cannot manage the first approver, directly or indirectly';
      end if;
    end loop;
  end if;

  insert into public.position_request_decisions (request_id, round, stage, staff_id, decision, authority_basis, comment)
  values (p_request, r.round, 'approval', v_me, p_decision, v_basis, p_comment);

  if p_decision = 'approve' then
    update public.position_requests
       set status = case when v_count + 1 >= v_needed then 'pending_hr' else 'pending_approval' end, updated_at = now()
     where id = p_request returning * into r;
    v_action := 'APPROVE';
  elsif p_decision = 'reject' then
    update public.position_requests set status = 'rejected', updated_at = now() where id = p_request returning * into r;
    update public.management_requests set status = 'rejected' where id = r.management_request_id;
    v_action := 'REJECT';
  else
    update public.position_requests set status = 'returned', updated_at = now() where id = p_request returning * into r;
    update public.management_requests set status = 'returned' where id = r.management_request_id;
    v_action := 'RETURN';
  end if;

  perform public.write_audit_decision('position_requests', p_request::text, v_action, 'position_request', p_comment, null,
    jsonb_build_object('stage', 'approval', 'round', r.round, 'decision', p_decision, 'basis', v_basis, 'status', r.status));
  return r;
end $$;

-- 10. HR review: the final gate. Reviewers cannot have approved the same round.
create or replace function public.review_position_request(p_request uuid, p_decision text, p_comment text default null)
returns public.position_requests
language plpgsql security definer set search_path = public as $$
declare
  r public.position_requests;
  v_me uuid := public.current_staff_id();
  v_basis text;
  v_action text;
begin
  perform set_config('tvl.position_rpc', 'on', true);
  if v_me is null then raise exception 'signed-in staff record required'; end if;
  if p_decision not in ('approve','reject','return') then raise exception 'unknown decision %', p_decision; end if;
  select * into r from public.position_requests where id = p_request for update;
  if not found then raise exception 'request not found'; end if;
  if r.status <> 'pending_hr' then raise exception 'request is not awaiting HR review (status %)', r.status; end if;

  v_basis := private.approval_basis(v_me, p_request, 'hr_review');
  if v_basis is null then raise exception 'HR review authority required for this request' using errcode = '42501'; end if;

  insert into public.position_request_decisions (request_id, round, stage, staff_id, decision, authority_basis, comment)
  values (p_request, r.round, 'hr_review', v_me, p_decision, v_basis, p_comment);

  if p_decision = 'approve' then
    update public.position_requests set status = 'hr_approved', updated_at = now() where id = p_request returning * into r;
    v_action := 'APPROVE';
  elsif p_decision = 'reject' then
    update public.position_requests set status = 'rejected', updated_at = now() where id = p_request returning * into r;
    update public.management_requests set status = 'rejected' where id = r.management_request_id;
    v_action := 'REJECT';
  else
    update public.position_requests set status = 'returned', updated_at = now() where id = p_request returning * into r;
    update public.management_requests set status = 'returned' where id = r.management_request_id;
    v_action := 'RETURN';
  end if;

  perform public.write_audit_decision('position_requests', p_request::text, v_action, 'position_request', p_comment, null,
    jsonb_build_object('stage', 'hr_review', 'round', r.round, 'decision', p_decision, 'status', r.status));
  return r;
end $$;

-- 11. Application. Re-checks every approval and the HR review at the moment of application.
-- If any approver has lost authority, the request is returned (history kept) and the function returns normally.
create or replace function public.apply_position_request(p_request uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  r public.position_requests;
  v_me uuid := public.current_staff_id();
  v_dec record;
  v_lost text := null;
  v_approvals integer;
  v_needed integer;
  v_pos uuid;
  v_start date;
  v_kind text;
begin
  perform set_config('tvl.position_rpc', 'on', true);
  if v_me is null then raise exception 'signed-in staff record required'; end if;
  select * into r from public.position_requests where id = p_request for update;
  if not found then raise exception 'request not found'; end if;

  if r.request_kind like 'position\_%' then
    if not public.has_permission('org.manage_positions') then raise exception 'org.manage_positions required'; end if;
  elsif not public.has_permission('org.manage_appointments') then
    raise exception 'org.manage_appointments required';
  end if;
  if r.status <> 'hr_approved' then raise exception 'HR review is required before application (status %)', r.status; end if;

  select count(*) into v_approvals from public.position_request_decisions d
   where d.request_id = p_request and d.round = r.round and d.stage = 'approval' and d.decision = 'approve';
  v_needed := case when r.requires_dual then 2 else 1 end;
  if v_approvals < v_needed then raise exception 'approvals are incomplete'; end if;

  for v_dec in select * from public.position_request_decisions
           where request_id = p_request and round = r.round and decision = 'approve' and stage = 'approval' loop
    if private.approval_basis(v_dec.staff_id, p_request, 'approval') is null then
      v_lost := 'approval authority lost before application (staff ' || v_dec.staff_id || ')';
      exit;
    end if;
  end loop;

  if v_lost is null then
    for v_dec in select * from public.position_request_decisions
             where request_id = p_request and round = r.round and decision = 'approve' and stage = 'hr_review' loop
      if private.approval_basis(v_dec.staff_id, p_request, 'hr_review') is null then
        v_lost := 'HR review authority lost before application (staff ' || v_dec.staff_id || ')';
        exit;
      end if;
    end loop;
  end if;

  if v_lost is null and r.requires_dual and v_approvals >= 2 then
    if not private.independent_approvers(
         (select d.staff_id from public.position_request_decisions d where d.request_id = p_request and d.round = r.round and d.stage = 'approval' and d.decision = 'approve' order by d.decided_at limit 1),
         (select d.staff_id from public.position_request_decisions d where d.request_id = p_request and d.round = r.round and d.stage = 'approval' and d.decision = 'approve' order by d.decided_at desc limit 1)) then
      v_lost := 'approvers are no longer independent';
    end if;
  end if;

  if v_lost is not null then
    update public.position_requests set status = 'returned', updated_at = now() where id = p_request;
    update public.management_requests set status = 'returned' where id = r.management_request_id;
    perform public.write_audit_decision('position_requests', p_request::text, 'RETURN', 'position_request', v_lost, null,
      jsonb_build_object('round', r.round, 'reason', v_lost));
    return jsonb_build_object('status', 'returned', 'reason', v_lost, 'round', r.round);
  end if;

  if r.request_kind <> 'position_create' and not exists (
       select 1 from public.positions where id = r.position_id and workflow_state = 'approved_open') then
    raise exception 'position is no longer approved and open';
  end if;

  v_pos := r.position_id;
  v_kind := r.request_kind;
  case v_kind
    when 'position_create' then
      insert into public.positions (title, supervisory_org_id, department_id, division_id, reports_to_position_id,
                                    is_approver, grants_approval_authority, requires_dual_approval,
                                    workflow_state, approval_status, lifecycle_status)
      values (r.payload->>'title', (r.payload->>'supervisory_org_id')::uuid,
              nullif(r.payload->>'department_id', '')::uuid,
              (select d.division_id from public.departments d where d.id = nullif(r.payload->>'department_id', '')::uuid),
              nullif(r.payload->>'reports_to_position_id', '')::uuid,
              coalesce((r.payload->>'is_approver')::boolean, false),
              coalesce((r.payload->>'grants_approval_authority')::boolean, false),
              coalesce((r.payload->>'requires_dual_approval')::boolean, false),
              'approved_open', 'approved', 'active')
      returning id into v_pos;

    when 'position_edit' then
      update public.positions
         set title = coalesce(nullif(r.payload->>'title', ''), title),
             reports_to_position_id = case when r.payload ? 'reports_to_position_id'
                                           then nullif(r.payload->>'reports_to_position_id', '')::uuid
                                           else reports_to_position_id end,
             is_approver = coalesce((r.payload->>'is_approver')::boolean, is_approver),
             grants_approval_authority = coalesce((r.payload->>'grants_approval_authority')::boolean, grants_approval_authority),
             requires_dual_approval = coalesce((r.payload->>'requires_dual_approval')::boolean, requires_dual_approval)
       where id = r.position_id;

    when 'position_retire' then
      update public.positions
         set workflow_state = 'retired', lifecycle_status = 'retired', grants_approval_authority = false
       where id = r.position_id;

    when 'appointment' then
      insert into public.position_assignments (position_id, staff_id, kind, effective_start, effective_end, authorised_by, reason)
      values (r.position_id, r.target_staff_id, coalesce(r.payload->>'kind', 'substantive'),
              coalesce(nullif(r.payload->>'effective_start', '')::date, current_date),
              nullif(r.payload->>'effective_end', '')::date,
              case when coalesce(r.payload->>'kind', 'substantive') = 'acting' then r.prepared_by end,
              r.reason);

    when 'movement' then
      v_start := coalesce(nullif(r.payload->>'effective_start', '')::date, current_date);
      update public.position_assignments set effective_end = v_start - 1
       where id = (r.payload->>'prior_assignment_id')::uuid and staff_id = r.target_staff_id
         and (effective_end is null or effective_end >= v_start);
      if not found then raise exception 'prior assignment is not current'; end if;
      insert into public.position_assignments (position_id, staff_id, kind, effective_start, effective_end, authorised_by, reason)
      values (r.position_id, r.target_staff_id, coalesce(r.payload->>'kind', 'substantive'), v_start,
              nullif(r.payload->>'effective_end', '')::date,
              case when coalesce(r.payload->>'kind', 'substantive') = 'acting' then r.prepared_by end,
              r.reason);

    when 'assignment_end' then
      -- Inclusive end: the last day of service is effective_end. An immediate end (termination, suspension)
      -- also stops authority at this moment, through authority_ended_at. The history row is kept.
      if coalesce((r.payload->>'immediate')::boolean, false) then
        update public.position_assignments
           set authority_ended_at = now(),
               effective_end = least(coalesce(effective_end, current_date), current_date)
         where id = r.assignment_id and authority_ended_at is null;
      else
        update public.position_assignments set effective_end = (r.payload->>'effective_end')::date
         where id = r.assignment_id
           and (effective_end is null or effective_end > (r.payload->>'effective_end')::date);
      end if;
      if not found then raise exception 'assignment already ended'; end if;
  end case;

  update public.position_requests
     set status = 'applied', position_id = v_pos, updated_at = now()
   where id = p_request;
  update public.management_requests
     set status = 'approved', decided_by_user_id = auth.uid(), decided_at = now()
   where id = r.management_request_id;
  perform public.write_audit_decision('position_requests', p_request::text, 'APPLY', 'position_request', null, null,
    jsonb_build_object('kind', v_kind, 'position_id', v_pos, 'round', r.round));
  return jsonb_build_object('status', 'applied', 'position_id', v_pos, 'round', r.round);
end $$;

-- 12. Approval permissions. Only org.manage_approval_authority can grant, change or revoke them.
-- org.manage_positions alone cannot. Administrator status alone grants nothing here.
create or replace function public.grant_approval_permission(
  p_staff uuid, p_code text, p_end date, p_reason text,
  p_scope_division text default null, p_org_wide boolean default false)
returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  perform set_config('tvl.approval_rpc', 'on', true);
  if not public.has_permission('org.manage_approval_authority') then
    raise exception 'org.manage_approval_authority required';
  end if;
  if p_code not in ('org.approve_positions','org.approve_appointments','org.review_appointments') then
    raise exception 'not an approval permission: %', p_code;
  end if;
  if p_staff = public.current_staff_id() then raise exception 'approval authority cannot be granted to yourself'; end if;
  if p_end is null or p_end < current_date then raise exception 'an end date from today onwards is required'; end if;
  if (p_scope_division is null) = (not coalesce(p_org_wide, false)) then
    raise exception 'grant either one division or organisation-wide scope, not both or neither';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'a grant reason of at least 10 characters is required'; end if;

  insert into public.staff_permissions (staff_id, permission_code, granted_by, reason, effective_start, effective_end,
                                        scope_division_id, scope_org_wide)
  values (p_staff, p_code, public.current_staff_id(), p_reason, current_date, p_end,
          p_scope_division, coalesce(p_org_wide, false))
  returning id into v_id;

  perform public.write_audit_decision('staff_permissions', v_id::text, 'GRANT', 'approval_authority', p_reason, null,
    jsonb_build_object('staff_id', p_staff, 'permission_code', p_code, 'effective_end', p_end,
                       'scope_division_id', p_scope_division, 'scope_org_wide', coalesce(p_org_wide, false)));
  return v_id;
end $$;

create or replace function public.revoke_approval_permission(p_grant uuid, p_reason text)
returns void
language plpgsql security definer set search_path = public as $$
declare
  g public.staff_permissions;
begin
  perform set_config('tvl.approval_rpc', 'on', true);
  if not public.has_permission('org.manage_approval_authority') then
    raise exception 'org.manage_approval_authority required';
  end if;
  select * into g from public.staff_permissions where id = p_grant for update;
  if not found then raise exception 'grant not found'; end if;
  if g.permission_code not in ('org.approve_positions','org.approve_appointments','org.review_appointments') then
    raise exception 'not an approval permission: %', g.permission_code;
  end if;
  if g.revoked_at is not null then raise exception 'grant already revoked'; end if;
  if g.effective_end is not null and g.effective_end < current_date then raise exception 'grant already ended'; end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'a revocation reason of at least 10 characters is required'; end if;

  update public.staff_permissions
     set revoked_at = now(), revoked_by = public.current_staff_id()
   where id = p_grant;
  perform public.write_audit_decision('staff_permissions', p_grant::text, 'REVOKE', 'approval_authority', p_reason,
    to_jsonb(g), jsonb_build_object('revoked_at', now()));
end $$;

-- Organisation-wide HR review authority needs a second, independent confirmation. The confirmer must hold
-- org.manage_approval_authority and must be neither the granter nor the person being granted the authority.
create or replace function public.confirm_org_wide_review_grant(p_grant uuid, p_reason text)
returns void
language plpgsql security definer set search_path = public as $$
declare
  g public.staff_permissions;
begin
  perform set_config('tvl.approval_rpc', 'on', true);
  if not public.has_permission('org.manage_approval_authority') then
    raise exception 'org.manage_approval_authority required';
  end if;
  select * into g from public.staff_permissions where id = p_grant for update;
  if not found then raise exception 'grant not found'; end if;
  if g.permission_code <> 'org.review_appointments' or not g.scope_org_wide then
    raise exception 'only an organisation-wide HR review grant needs confirmation';
  end if;
  if g.confirmed_by is not null then raise exception 'grant already confirmed'; end if;
  if g.revoked_at is not null then raise exception 'grant already revoked'; end if;
  if g.effective_end is not null and g.effective_end < current_date then raise exception 'grant already ended'; end if;
  if public.current_staff_id() in (g.granted_by, g.staff_id) then
    raise exception 'an organisation-wide HR grant must be confirmed by a different authorised person';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'a confirmation reason of at least 10 characters is required'; end if;

  update public.staff_permissions
     set confirmed_by = public.current_staff_id(), confirmed_at = now()
   where id = p_grant;
  perform public.write_audit_decision('staff_permissions', p_grant::text, 'GRANT', 'approval_authority', p_reason,
    to_jsonb(g), jsonb_build_object('confirmed_by', public.current_staff_id(), 'confirmed_at', now()));
end $$;

-- 13. Pre-existing org-management guards are kept, and the three inherited direct-write paths are closed.
-- The legacy assignment functions from migration 051 can no longer write: changes must go through an approved request.
-- Migration 051 functions removed. They wrote assignments directly, with the approver recorded as a parameter.
-- Their guarantees now come from approved requests: appointments and movements go through approve/apply RPCs,
-- acting cover is capped at 90 days and cannot be self-authorised, and ended assignments are kept as history.
-- Direct writes to position_assignments are denied by 059 grants, and the 051 privacy tests still run.
drop function if exists public.assign_staff_to_position(uuid, uuid, text, date, date, uuid, text);
drop function if exists public.end_staff_assignment(uuid, date);

-- 14. Grants on the new RPCs.
do $$
declare f text;
begin
  foreach f in array array[
    'submit_position_request(text, uuid, uuid, uuid, jsonb, text, boolean)',
    'amend_position_request(uuid, jsonb, text)',
    'resubmit_position_request(uuid)',
    'decide_position_request(uuid, text, text)',
    'review_position_request(uuid, text, text)',
    'apply_position_request(uuid)',
    'grant_approval_permission(uuid, text, date, text, text, boolean)',
    'revoke_approval_permission(uuid, text)',
    'confirm_org_wide_review_grant(uuid, text)'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

revoke all on function private.approval_basis(uuid, uuid, text) from public, anon, authenticated;
revoke all on function private.current_seats(uuid) from public, anon, authenticated;
revoke all on function private.approval_permission_in_scope(uuid, text, text) from public, anon, authenticated;
revoke all on function private.independent_approvers(uuid, uuid) from public, anon, authenticated;
revoke all on function private.position_is_ancestor(uuid, uuid) from public, anon, authenticated;
revoke all on function private.can_prepare(text) from public, anon, authenticated;

-- 15. Confidentiality. General organisation data stays readable by staff (positions, departments, reporting lines),
-- but the free-text reason and the authoriser of each assignment are not. Column grants, not row policies, do this.
revoke select on public.position_assignments from anon, authenticated;
grant select (id, position_id, staff_id, kind, effective_start, effective_end, created_at) on public.position_assignments to authenticated;

-- The grant-reason view from 055 is owner-run and bypasses staff_permissions RLS, so it exposed reasons to all staff.
-- Recreated without reason. Nothing in index.html reads it; reasons stay on staff_permissions (admin and grant holder only).
drop view if exists public.v_division_manage_grants;
create view public.v_division_manage_grants
with (security_barrier = true, security_invoker = true) as
select
  sp.id as grant_id,
  sp.staff_id,
  s.full_name,
  sp.effective_start,
  sp.effective_end,
  (current_date between sp.effective_start and coalesce(sp.effective_end, current_date)) as is_current
from public.staff_permissions sp
join public.staff s on s.staff_id = sp.staff_id
where sp.permission_code = 'org.manage_divisions'
  and private.is_staff();
revoke all on public.v_division_manage_grants from anon;
grant select on public.v_division_manage_grants to authenticated;

-- 16. Legacy management-request reads. Position and appointment requests carry personal justifications, so a row of
-- those types is visible only where its position request is visible (position_requests_read). The broad role check
-- alone no longer exposes them.
drop policy if exists "mgmt_req_read_staff" on public.management_requests;
create policy "mgmt_req_read_staff" on public.management_requests
for select to authenticated
using (public.current_staff_role() in ('ceo','admin','manager','loan_officer','cashier')
       and (request_type not in ('position','appointment')
            or exists (select 1 from public.position_requests pr where pr.management_request_id = management_requests.id)));

-- 17. Staff status. Status changes require org.manage_staff_status, a written reason and an audit row.
-- Administrator role alone no longer grants this. Direct authenticated writes to status or is_active are refused.
-- The 038 rules are kept: terminated is final, self-suspension is refused, and every change is audited.
create or replace function private.staff_status_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_action text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'active' and new.is_active = false then
      new.status := 'suspended';
    end if;
    new.is_active := (new.status = 'active');
    return new;
  end if;

  if (new.status is distinct from old.status or new.is_active is distinct from old.is_active)
     and auth.uid() is not null
     and coalesce(current_setting('tvl.staff_status_rpc', true), '') <> 'on' then
    raise exception 'staff status changes must use set_staff_status (org.manage_staff_status required)';
  end if;

  if old.status = 'terminated' and (new.status is distinct from 'terminated' or new.is_active) then
    raise exception 'A terminated staff record cannot be reinstated';
  end if;

  if new.status is distinct from old.status then
    if new.status not in ('active','suspended','terminated') then
      raise exception 'Unknown staff status %', new.status;
    end if;
    if new.status_reason is null or length(trim(new.status_reason)) < 10 then
      raise exception 'A staff status change needs a written reason of at least 10 characters';
    end if;
  elsif new.is_active is distinct from old.is_active then
    new.status := case when new.is_active then 'active' else 'suspended' end;
    if new.status_reason is null or length(trim(new.status_reason)) < 10 then
      raise exception 'A staff status change needs a written reason of at least 10 characters';
    end if;
  else
    return new;
  end if;

  if new.user_id = auth.uid() and new.status <> 'active' then
    raise exception 'You cannot suspend or terminate your own account';
  end if;

  new.is_active := (new.status = 'active');
  new.status_changed_at := now();
  new.status_changed_by := auth.uid();

  v_action := case new.status when 'active' then 'REACTIVATE' when 'suspended' then 'SUSPEND' else 'TERMINATE' end;
  perform public.write_audit_decision('staff', old.user_id::text, v_action, 'staff_access', new.status_reason,
    jsonb_build_object('status', old.status, 'is_active', old.is_active),
    jsonb_build_object('status', new.status, 'is_active', new.is_active));

  return new;
end $$;

revoke all on function private.staff_status_guard() from public, anon, authenticated;

create or replace function public.set_staff_status(p_user_id uuid, p_status text, p_reason text)
returns public.staff
language plpgsql
security definer
set search_path = public
as $$
declare
  v_staff public.staff;
begin
  perform set_config('tvl.staff_status_rpc', 'on', true);
  if not public.has_permission('org.manage_staff_status') then
    raise exception 'org.manage_staff_status required to change staff account status';
  end if;
  if p_status not in ('active','suspended','terminated') then
    raise exception 'Status must be active, suspended or terminated';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then
    raise exception 'A written reason of at least 10 characters is required';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot change your own account status';
  end if;

  select * into v_staff from public.staff where user_id = p_user_id for update;
  if not found then
    raise exception 'Staff record not found';
  end if;
  if v_staff.status = 'terminated' then
    raise exception 'A terminated staff record cannot be changed';
  end if;
  if v_staff.status = p_status then
    raise exception 'Staff account is already %', p_status;
  end if;

  update public.staff
    set status = p_status, status_reason = trim(p_reason)
    where user_id = p_user_id
    returning * into v_staff;

  return v_staff;
end $$;

revoke all on function public.set_staff_status(uuid, text, text) from public, anon;
grant execute on function public.set_staff_status(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- T8: division read models run as the caller (security_invoker), so base-table RLS applies.
--  * Previously owner-run views skipped RLS on divisions, positions, departments and supervisory_orgs.
--    Those tables are already readable by active staff through their staff_read policies, so invoker
--    mode gives the same visibility to employees without relying on the owner bypass.
--  * v_division_head_history keeps every past holder (audit history). The name comes from
--    private.staff_display_name, a definer helper that returns only full_name to active employees.
--    Staff RLS is not widened, and no restricted staff column is exposed.
--  * Neither view exposes position_assignments.reason or authorised_by.
-- ---------------------------------------------------------------------------

create or replace function private.staff_display_name(p_staff uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select s.full_name from public.staff s where s.staff_id = p_staff and private.is_staff()
$$;

revoke all on function private.staff_display_name(uuid) from public, anon;
grant execute on function private.staff_display_name(uuid) to authenticated;

create or replace view public.v_division_structure
with (security_invoker = true, security_barrier = true) as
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

create or replace view public.v_division_head_history
with (security_invoker = true, security_barrier = true) as
select
  d.id as division_id,
  pa.id as assignment_id,
  p.id as position_id,
  p.title as position_title,
  pa.staff_id,
  private.staff_display_name(pa.staff_id) as full_name,
  pa.kind,
  pa.effective_start,
  pa.effective_end,
  (pa.kind = 'substantive' and pa.effective_end is null and pa.effective_start <= current_date) as is_current
from public.divisions d
join public.positions p on p.id = d.head_position_id
join public.position_assignments pa on pa.position_id = p.id;

revoke all on public.v_division_structure from public, anon, authenticated;
grant select on public.v_division_structure to authenticated;
revoke all on public.v_division_head_history from public, anon, authenticated;
grant select on public.v_division_head_history to authenticated;

-- Positions UI read path. Current holders only: honours inclusive end dates and immediate
-- authority_ended_at stops, which the client cannot read directly. No reason or authorised_by.
create or replace function public.position_current_holders()
returns table (position_id uuid, staff_id uuid, kind text, effective_start date, effective_end date, holder_name text)
language sql stable security definer set search_path = public, private as $$
  select pa.position_id, pa.staff_id, pa.kind, pa.effective_start, pa.effective_end,
         private.staff_display_name(pa.staff_id)
  from public.position_assignments pa
  where private.is_staff()
    and pa.authority_ended_at is null
    and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
$$;
revoke all on function public.position_current_holders() from public, anon;
grant execute on function public.position_current_holders() to authenticated;
