-- 038: Phase 4 Step 1 - identity and access control.
--
-- Management direction (Phase 4 Step 1, approved): business approval authority comes only from a valid
-- organisational position (or an authorised delegation), never from a dashboard role or Admin status.
-- If no authorised approver exists, the request fails closed.
--
-- This migration:
--   1. Fixes null-unsafe role guards: current_staff_role() returns 'none' (not NULL) when the caller has no
--      active staff record, so guards written as "role not in (...)" refuse rather than pass.
--   2. Adds staff.status (active / suspended / terminated) with audited, reasoned status changes.
--      is_active is kept and stays in sync with status, so existing policies and views are unchanged.
--   3. Replaces hard deletion of staff with controlled termination.
--   4. Removes the Admin approval bypass and the vacant-seat role fallback from approval decisions.
--      Affected: decide_management_request, decide_project_expense, admin_override_expense,
--      decide_project_closure. Acting approvers are capped in every case, including Admin and CEO roles.
--
-- Not changed here (recorded as outstanding in docs/phase2-target-architecture.md):
--   - Admin roles on payment, disbursement and reversal actions (not approval authority).
--   - The alternate CEO designation in request_approval_rules (an explicit designation, not a role fallback).
--   - MFA and server-side session expiry (Supabase project configuration, not SQL).

begin;

-- 1. Null-safe role helper. 'none' is a sentinel that matches no role list, so every guard fails closed.
create or replace function public.current_staff_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select s.role from public.staff s where s.user_id = auth.uid() and s.is_active = true limit 1),
    'none');
$$;

revoke all on function public.current_staff_role() from public;
grant execute on function public.current_staff_role() to authenticated;

-- 2. Staff status lifecycle.
alter table public.staff add column if not exists status text not null default 'active';
alter table public.staff add column if not exists status_reason text;
alter table public.staff add column if not exists status_changed_at timestamptz;
alter table public.staff add column if not exists status_changed_by uuid;

alter table public.staff drop constraint if exists staff_status_check;
alter table public.staff add constraint staff_status_check check (status in ('active','suspended','terminated'));

-- Allow the account-status actions in the audit trail (latest list from 022).
alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE'));

-- Existing inactive staff: terminated if the audit trail records a TERMINATE for them (this survives a
-- rollback and reapply round trip), otherwise suspended (the only inactive state that existed before).
update public.staff s
set status = case when exists (
      select 1 from public.audit_log a
      where a.table_name = 'staff' and a.action = 'TERMINATE' and a.record_id = s.user_id::text
    ) then 'terminated' else 'suspended' end
where s.is_active = false and s.status = 'active';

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

  -- Terminated is final: no status or is_active change can reinstate the account.
  if old.status = 'terminated' and (new.status is distinct from 'terminated' or new.is_active) then
    raise exception 'A terminated staff record cannot be reinstated';
  end if;

  if new.status is distinct from old.status then
    if new.status not in ('active','suspended','terminated') then
      raise exception 'Unknown staff status %', new.status;
    end if;
    -- Explicit status changes (set_staff_status) must carry a written reason.
    if new.status_reason is null or length(trim(new.status_reason)) < 10 then
      raise exception 'A staff status change needs a written reason of at least 10 characters';
    end if;
  elsif new.is_active is distinct from old.is_active then
    -- A direct is_active change is mapped to a status so the two cannot disagree. It is audited
    -- but carries no written reason (kept for compatibility with existing admin screens and tests).
    new.status := case when new.is_active then 'active' else 'suspended' end;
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
  perform public.write_audit_decision('staff', old.user_id::text, v_action, 'staff_access',
    coalesce(new.status_reason, 'is_active changed directly'),
    jsonb_build_object('status', old.status, 'is_active', old.is_active),
    jsonb_build_object('status', new.status, 'is_active', new.is_active));

  return new;
end $$;

revoke all on function private.staff_status_guard() from public, anon, authenticated;

drop trigger if exists staff_status_guard on public.staff;
create trigger staff_status_guard
before insert or update on public.staff
for each row execute function private.staff_status_guard();

-- Admin-only RPC for suspension, reinstatement and termination. Terminated is terminal.
create or replace function public.set_staff_status(p_user_id uuid, p_status text, p_reason text)
returns public.staff
language plpgsql
security definer
set search_path = public
as $$
declare
  v_staff public.staff;
begin
  if public.current_staff_role() <> 'admin' then
    raise exception 'Only an admin can change staff account status';
  end if;
  if p_status not in ('active','suspended','terminated') then
    raise exception 'Status must be active, suspended or terminated';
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
    set status = p_status, status_reason = nullif(trim(coalesce(p_reason, '')), '')
    where user_id = p_user_id
    returning * into v_staff;

  return v_staff;
end $$;

revoke all on function public.set_staff_status(uuid, text, text) from public, anon;
grant execute on function public.set_staff_status(uuid, text, text) to authenticated;

-- 3. No hard deletion of staff. Termination preserves history.
drop policy if exists staff_admin_delete on public.staff;
revoke delete on public.staff from anon, authenticated;

create or replace function private.staff_block_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  raise exception 'Staff records cannot be deleted. Terminate the staff member with set_staff_status so history is preserved';
end $$;

revoke all on function private.staff_block_delete() from public, anon, authenticated;

drop trigger if exists staff_block_delete on public.staff;
create trigger staff_block_delete
before delete on public.staff
for each row execute function private.staff_block_delete();

-- 4. Approval authority: positions only. An active staff member who holds the approver seat for the step.
create or replace function private.can_decide_step(p_step text, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_user is not null
     and exists (select 1 from public.staff s where s.user_id = p_user and s.is_active and s.status = 'active')
     and private.holds_approver_seat(p_step, p_user);
$$;

revoke all on function private.can_decide_step(text, uuid) from public;

-- Acting approvers are capped by amount, for every approval path (requests, expenditure, override).
-- No cap rule means no cap (as before). Admin and CEO status are not exemptions.
create or replace function private.acting_cap_breached(p_amount numeric, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.position_assignments pa
                 join public.staff s on s.staff_id = pa.staff_id
                 where s.user_id = p_user and pa.kind = 'acting'
                   and current_date between pa.effective_start and pa.effective_end)
     and p_amount > (select r.limit_amount from public.request_approval_rules r
                     where r.rule_type = 'acting_cap' and r.is_active and r.limit_amount is not null
                     order by r.id limit 1);
$$;

revoke all on function private.acting_cap_breached(numeric, uuid) from public, anon, authenticated;

-- Decide management request (028 body, without the Admin bypass, role fallback or admin/CEO acting-cap exemption).
create or replace function public.decide_management_request(p_id text, p_decision text, p_comment text default null)
returns public.management_requests
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_before jsonb;
  v_name text;
  v_comment text := nullif(trim(coalesce(p_comment, '')), '');
  v_step_role text;
  v_requester_role text;
  v_alt_limit numeric;
  v_alternate boolean := false;
  v_alt_ok boolean := false;
  v_action text;
begin
  if p_decision not in ('approved','rejected','returned') then
    raise exception 'Decision must be approved, rejected or returned';
  end if;
  if p_decision in ('rejected','returned') and v_comment is null then
    raise exception 'A comment is required to % a request', case when p_decision = 'returned' then 'return' else 'reject' end;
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
  if p_decision = 'approved' and v_req.current_step = 2 and v_req.first_decided_by_user_id = auth.uid() then
    raise exception 'The same person cannot approve both steps of this request';
  end if;

  v_step_role := case when v_req.current_step = 2 then v_req.second_required_role else v_req.required_role end;

  -- Alternate CEO authority: the designated alternate acts for the CEO when the CEO is the requester.
  select r.limit_amount into v_alt_limit
  from public.request_approval_rules r
  where r.rule_type = 'alternate_ceo_authority' and r.is_active and r.designated_user_id = auth.uid()
  limit 1;
  select s.role into v_requester_role from public.staff s where s.user_id = v_req.requested_by_user_id limit 1;
  v_alternate := v_requester_role = 'ceo' and v_alt_limit is not null;
  v_alt_ok := v_alternate and p_decision = 'approved' and v_req.amount <= v_alt_limit;

  -- Fail closed: no active staff record, or no approver seat for this step (and no designated alternate).
  if v_role = 'none' or not (
       private.can_decide_step(v_step_role, auth.uid())
    or (v_alternate and p_decision <> 'approved')
    or v_alt_ok) then
    raise exception 'Your position is not allowed to decide this request (requires an approver for %)', v_step_role;
  end if;

  -- Acting approvers are capped in every case.
  if p_decision = 'approved' and not v_alt_ok and private.acting_cap_breached(v_req.amount, auth.uid()) then
    raise exception 'An acting approver cannot approve a request above the acting cap';
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_req);

  -- Step 1 of 2 approved by someone who does not also hold the second step: move to step 2.
  if p_decision = 'approved' and v_req.current_step = 1 and v_req.second_required_role is not null
     and not private.can_decide_step(v_req.second_required_role, auth.uid()) then
    update public.management_requests
    set current_step = 2,
        first_decided_by = coalesce(v_name, 'Unknown'),
        first_decided_by_user_id = auth.uid(),
        first_decided_at = now(),
        updated_at = now()
    where id = p_id
    returning * into v_req;

    perform public.write_audit_decision('management_requests', p_id, 'APPROVE', 'management_request',
      'Step 1 of 2 approved', v_before, to_jsonb(v_req));
    return v_req;
  end if;

  if p_decision = 'approved' then
    v_action := case when v_alt_ok then 'OVERRIDE' else 'APPROVE' end;
    if v_alt_ok then
      v_comment := 'alternate_ceo_authority: ' || coalesce(v_comment, 'CEO is the requester');
    elsif v_req.second_required_role is not null and v_req.current_step = 1 then
      v_comment := coalesce(v_comment, 'Both steps satisfied by one approver');
    end if;
  else
    v_action := case p_decision when 'rejected' then 'REJECT' else 'RETURN' end;
  end if;

  update public.management_requests
  set status = p_decision,
      decided_by = coalesce(v_name, 'Unknown'),
      decided_by_user_id = auth.uid(),
      decided_at = now(),
      decision_comment = v_comment,
      updated_at = now()
  where id = p_id
  returning * into v_req;

  perform public.write_audit_decision('management_requests', p_id, v_action, 'management_request',
    v_comment, v_before, to_jsonb(v_req));

  return v_req;
end $$;

revoke all on function public.decide_management_request(text, text, text) from public;
grant execute on function public.decide_management_request(text, text, text) to authenticated;

-- Project expenditure approval (011 body). Approver seat only; no role or Admin authority.
create or replace function public.decide_project_expense(p_id bigint, p_decision text, p_comment text default null)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_exp public.project_expenses;
  v_proj public.projects;
  v_committed numeric;
  v_name text;
  v_before jsonb;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only a current approver-position holder can approve project expenditure';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'pending' then raise exception 'Expenditure is already %', v_exp.status; end if;
  if v_exp.requested_by_user_id = auth.uid() then
    raise exception 'You cannot approve your own expenditure';
  end if;
  if p_decision = 'approved' and private.acting_cap_breached(v_exp.amount, auth.uid()) then
    raise exception 'An acting approver cannot approve an expenditure above the acting cap';
  end if;

  select * into v_proj from public.projects where id = v_exp.project_id;
  select coalesce(sum(amount), 0) into v_committed
    from public.project_expenses where project_id = v_exp.project_id and status in ('approved','paid');

  if p_decision = 'approved' and v_proj.budget > 0 and v_committed + v_exp.amount > v_proj.budget then
    raise exception 'Approving this would exceed the project budget (ZMW %). Use the budget override with a written reason, or raise the budget first.', v_proj.budget;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_exp);

  update public.project_expenses
    set status = p_decision, decided_by = coalesce(v_name, 'Unknown'), decided_by_user_id = auth.uid(),
        decided_at = now(), decision_comment = nullif(trim(coalesce(p_comment, '')), '')
    where id = p_id
    returning * into v_exp;

  perform public.write_audit_decision('project_expenses', p_id::text,
    case when p_decision = 'approved' then 'APPROVE' else 'REJECT' end,
    'expense', p_comment, v_before, to_jsonb(v_exp));

  return v_exp;
end $$;

-- Budget override (011 body). Requires the approver seat; Admin status alone is not enough.
create or replace function public.admin_override_expense(p_id bigint, p_reason text)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_exp public.project_expenses;
  v_proj public.projects;
  v_committed numeric;
  v_name text;
  v_before jsonb;
begin
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only a current approver-position holder can override the project budget';
  end if;
  if v_reason is null or length(v_reason) < 10 then
    raise exception 'A budget override needs a written reason of at least 10 characters';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'pending' then raise exception 'Expenditure is already %', v_exp.status; end if;
  if v_exp.requested_by_user_id = auth.uid() then
    raise exception 'You cannot approve your own expenditure';
  end if;
  if private.acting_cap_breached(v_exp.amount, auth.uid()) then
    raise exception 'An acting approver cannot override the budget for an expenditure above the acting cap';
  end if;

  select * into v_proj from public.projects where id = v_exp.project_id;
  select coalesce(sum(amount), 0) into v_committed
    from public.project_expenses where project_id = v_exp.project_id and status in ('approved','paid');
  if not (v_proj.budget > 0 and v_committed + v_exp.amount > v_proj.budget) then
    raise exception 'This expenditure is within the project budget; use normal approval instead of an override';
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_exp);

  update public.project_expenses
    set status = 'approved', decided_by = coalesce(v_name, 'Unknown'), decided_by_user_id = auth.uid(),
        decided_at = now(), decision_comment = 'Budget override: ' || v_reason
    where id = p_id
    returning * into v_exp;

  perform public.write_audit_decision('project_expenses', p_id::text, 'OVERRIDE', 'expense',
    v_reason, v_before, to_jsonb(v_exp));

  return v_exp;
end $$;

revoke all on function public.admin_override_expense(bigint, text) from public, anon;
grant execute on function public.admin_override_expense(bigint, text) to authenticated;

-- Project closure verification (011 body). Approver seat only.
create or replace function public.decide_project_closure(p_id bigint, p_decision text, p_comment text default null)
returns public.project_closure_requests
language plpgsql security definer set search_path = public as $$
declare
  v_req public.project_closure_requests;
  v_name text;
  v_before jsonb;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only a current approver-position holder can verify project closure';
  end if;
  select * into v_req from public.project_closure_requests where id = p_id for update;
  if not found then raise exception 'Closure request not found'; end if;
  if v_req.status <> 'submitted' then raise exception 'Closure request is already %', v_req.status; end if;
  if v_req.submitted_by_user_id = auth.uid() then
    raise exception 'You cannot verify your own closure request';
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_req);

  update public.project_closure_requests
    set status = p_decision, decided_by = coalesce(v_name, 'Unknown'), decided_by_user_id = auth.uid(),
        decided_at = now(), decision_comment = nullif(trim(coalesce(p_comment, '')), '')
    where id = p_id
    returning * into v_req;

  update public.projects
    set status = case when p_decision = 'approved' then 'completed' else 'in_progress' end,
        closed_at = case when p_decision = 'approved' then now() else null end,
        closed_by = case when p_decision = 'approved' then v_name else null end
    where id = v_req.project_id;

  perform public.write_audit_decision('project_closure_requests', p_id::text,
    case when p_decision = 'approved' then 'VERIFY' else 'REJECT' end,
    'project_closure', p_comment, v_before, to_jsonb(v_req));

  return v_req;
end $$;

-- Delegations are created only by the delegator. Admin status does not confer the power to delegate
-- someone else's authority. Admin may still revoke (safety control).
drop policy if exists delegations_insert on public.delegations;
create policy delegations_insert on public.delegations
  for insert to authenticated
  with check (delegator_staff_id = public.current_staff_id());

commit;
