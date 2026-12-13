-- 028: approval authority follows organisational positions.
-- The Divisional Manager step is held by any current holder of an approver position (positions.is_approver).
-- The CEO step is held by the current holder of 'CEO / Managing Director'.
-- staff.role is used only as a fallback when no current holder exists for that step.
-- Admin remains unrestricted (decision recorded in DECISIONS.md, DEC-007).

begin;

-- Approver positions (decision DEC-007). Titles that do not exist are simply not matched.
update public.positions
set is_approver = true
where title in (
  'CEO / Managing Director',
  'Business Operations Manager',
  'Business Development Manager',
  'Head of Technologies',
  'Head of Properties',
  'Head of Agro',
  'Financial Services Manager'
);

-- True when a current position holder fills the step. p_user null = any holder (seat is filled).
create or replace function private.holds_approver_seat(p_step text, p_user uuid default null)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1
    from public.v_current_staff_org c
    join public.staff s on s.staff_id = c.staff_id
    where (p_user is null or s.user_id = p_user)
      and case when p_step = 'ceo' then c.position_title = 'CEO / Managing Director'
               else c.is_approver end
  );
$$;

-- Position first; role only when no current holder fills the step.
create or replace function private.can_decide_step(p_step text, p_user uuid)
returns boolean
language plpgsql stable security definer set search_path = public as $$
declare
  v_role text;
begin
  select s.role into v_role from public.staff s where s.user_id = p_user and s.is_active limit 1;
  -- The CEO can always decide a manager step (unchanged from 023).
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

revoke all on function private.holds_approver_seat(text, uuid) from public;
revoke all on function private.can_decide_step(text, uuid) from public;

-- Decide: same rules as 023, except authority for each step comes from can_decide_step().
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

  -- Alternate CEO authority: the designated alternate acts for the CEO when the CEO is the requester.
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

  -- Acting approvers are capped; the alternate CEO authority is the explicit exception.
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

commit;
