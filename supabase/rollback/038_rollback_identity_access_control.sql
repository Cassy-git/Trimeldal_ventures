-- Rollback for 038_identity_access_control.sql.
-- Restores the pre-038 function bodies (001, 011, 028), the staff hard-delete policy and grant, and removes
-- the status lifecycle objects.
--
-- DATA-PRESERVATION RISK: dropping staff.status, status_reason, status_changed_at and status_changed_by
-- discards the recorded status reasons and timestamps. The audit_log rows written for status changes are
-- kept. is_active is kept and is left as it was, so account access is unchanged by the rollback itself.
-- Rolling back re-enables approval by Admin status and the vacant-seat role fallback. Use only with an
-- explicit management decision.
-- audit_log_action_check is deliberately left including SUSPEND, REACTIVATE and TERMINATE so that audit rows
-- already written for status changes remain valid after rollback.

begin;

drop trigger if exists staff_block_delete on public.staff;
drop trigger if exists staff_status_guard on public.staff;
drop function if exists private.staff_block_delete();
drop function if exists private.staff_status_guard();
drop function if exists public.set_staff_status(uuid, text, text);
drop function if exists private.acting_cap_breached(numeric, uuid);

-- Restore the 037 delegations_insert policy (Admin may insert on behalf of any delegator).
drop policy if exists delegations_insert on public.delegations;
create policy delegations_insert on public.delegations
  for insert to authenticated
  with check (
    delegator_staff_id = public.current_staff_id()
    or exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin')
  );

-- Restore hard-delete policy and grant (001).
create policy "staff_admin_delete" on public.staff
for delete to authenticated
using (public.current_staff_role() = 'admin');
grant delete on public.staff to authenticated;

alter table public.staff drop constraint if exists staff_status_check;
alter table public.staff drop column if exists status_changed_by;
alter table public.staff drop column if exists status_changed_at;
alter table public.staff drop column if exists status_reason;
alter table public.staff drop column if exists status;

-- 001 current_staff_role body (NULL when no active staff record).
create or replace function public.current_staff_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select role
  from public.staff
  where user_id = auth.uid()
    and is_active = true
  limit 1;
$$;

revoke all on function public.current_staff_role() from public;
grant execute on function public.current_staff_role() to authenticated;

-- 028 can_decide_step body (position first, role fallback when the seat is vacant).
create or replace function private.can_decide_step(p_step text, p_user uuid)
returns boolean
language plpgsql stable security definer set search_path = public as $$
declare
  v_role text;
begin
  select s.role into v_role from public.staff s where s.user_id = p_user and s.is_active limit 1;
  if p_step = 'manager' and v_role = 'ceo' then
    return true;
  end if;
  if private.holds_approver_seat(p_step, p_user) then
    return true;
  end if;
  if private.holds_approver_seat(p_step, null) then
    return false;
  end if;
  return v_role = p_step;
end $$;

revoke all on function private.can_decide_step(text, uuid) from public;

-- 028 decide_management_request body.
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
  v_cap numeric;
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

  select r.limit_amount into v_alt_limit
  from public.request_approval_rules r
  where r.rule_type = 'alternate_ceo_authority' and r.is_active and r.designated_user_id = auth.uid()
  limit 1;
  select s.role into v_requester_role from public.staff s where s.user_id = v_req.requested_by_user_id limit 1;
  v_alternate := v_requester_role = 'ceo' and v_alt_limit is not null;
  v_alt_ok := v_alternate and p_decision = 'approved' and v_req.amount <= v_alt_limit;

  if v_role is null or not (
       v_role = 'admin'
    or private.can_decide_step(v_step_role, auth.uid())
    or (v_alternate and p_decision <> 'approved')
    or v_alt_ok) then
    raise exception 'Your position or role is not allowed to decide this request (requires %)', v_step_role;
  end if;

  if p_decision = 'approved' and not v_alt_ok and v_role not in ('admin','ceo')
     and exists (select 1 from public.position_assignments pa
                 join public.staff s on s.staff_id = pa.staff_id
                 where s.user_id = auth.uid() and pa.kind = 'acting'
                   and current_date between pa.effective_start and pa.effective_end) then
    select r.limit_amount into v_cap from public.request_approval_rules r
    where r.rule_type = 'acting_cap' and r.is_active order by r.id limit 1;
    if v_cap is not null and v_req.amount > v_cap then
      raise exception 'An acting approver cannot approve above ZMW %', v_cap;
    end if;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_req);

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

-- 011 decide_project_expense body.
create or replace function public.decide_project_expense(p_id bigint, p_decision text, p_comment text default null)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_exp public.project_expenses;
  v_proj public.projects;
  v_committed numeric;
  v_name text;
  v_before jsonb;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if v_role not in ('admin','manager') then
    raise exception 'Only managers or admins can approve project expenditure';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'pending' then raise exception 'Expenditure is already %', v_exp.status; end if;
  if v_exp.requested_by_user_id = auth.uid() then
    raise exception 'You cannot approve your own expenditure';
  end if;

  select * into v_proj from public.projects where id = v_exp.project_id;
  select coalesce(sum(amount), 0) into v_committed
    from public.project_expenses where project_id = v_exp.project_id and status in ('approved','paid');

  if p_decision = 'approved' and v_proj.budget > 0 and v_committed + v_exp.amount > v_proj.budget then
    raise exception 'Approving this would exceed the project budget (ZMW %). Use the admin budget override with a written reason, or raise the budget first.', v_proj.budget;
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

-- 011 admin_override_expense body.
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
  if public.current_staff_role() is distinct from 'admin' then
    raise exception 'Only an admin can override the project budget';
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

-- 011 decide_project_closure body.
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
  if public.current_staff_role() not in ('admin','manager') then
    raise exception 'Only managers or admins can verify project closure';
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

commit;
