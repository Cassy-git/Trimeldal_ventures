-- 023: approval routing follows the confirmed tiers.
--   0 – 5,000 ZMW        Divisional Manager
--   5,001 – 25,000 ZMW   Divisional Manager, then CEO (two steps)
--   over 25,000 ZMW      CEO
-- Bands are lower-exclusive (a request of exactly 5,000 is in the first band). The acting cap (K25,000)
-- applies to acting approvers. The designated alternate may approve up to the alternate limit (K50,000)
-- when the CEO is the requester; that approval is audited as an OVERRIDE.

-- ---------------------------------------------------------------------------
-- 1. Schema
-- ---------------------------------------------------------------------------
alter table public.request_approval_rules drop constraint if exists request_approval_rules_approver_role_check;
alter table public.request_approval_rules add constraint request_approval_rules_approver_role_check
  check (approver_role in ('manager','admin','ceo'));

alter table public.request_approval_rules
  add column if not exists second_approver_role text,
  add column if not exists designated_user_id uuid;

alter table public.request_approval_rules drop constraint if exists request_approval_rules_second_role_check;
alter table public.request_approval_rules add constraint request_approval_rules_second_role_check
  check (second_approver_role is null or second_approver_role in ('manager','admin','ceo'));

alter table public.management_requests drop constraint if exists management_requests_required_role_check;
alter table public.management_requests add constraint management_requests_required_role_check
  check (required_role in ('manager','admin','ceo'));

alter table public.management_requests
  add column if not exists second_required_role text,
  add column if not exists current_step integer not null default 1,
  add column if not exists first_decided_by text,
  add column if not exists first_decided_by_user_id uuid,
  add column if not exists first_decided_at timestamptz;

alter table public.management_requests drop constraint if exists management_requests_second_role_check;
alter table public.management_requests add constraint management_requests_second_role_check
  check (second_required_role is null or second_required_role in ('manager','admin','ceo'));

alter table public.management_requests drop constraint if exists management_requests_current_step_check;
alter table public.management_requests add constraint management_requests_current_step_check
  check (current_step in (1,2));

-- ---------------------------------------------------------------------------
-- 2. Standard tiers (the 022 acting and alternate rows are not standard and are left alone)
-- ---------------------------------------------------------------------------
update public.request_approval_rules
  set second_approver_role = 'ceo'
  where rule_type = 'standard' and request_type is null and division_id is null
    and min_amount = 5000 and max_amount = 25000;

update public.request_approval_rules
  set approver_role = 'ceo'
  where rule_type = 'standard' and request_type is null and division_id is null
    and min_amount = 25000 and max_amount is null;

-- ---------------------------------------------------------------------------
-- 3. Route lookup: first and second approver for a type, division and amount
-- ---------------------------------------------------------------------------
create or replace function public.approval_route(p_request_type text, p_division_id text, p_amount numeric)
returns table(first_role text, second_role text)
language sql stable security definer set search_path = public as $$
  select r.approver_role, r.second_approver_role
  from public.request_approval_rules r
  where r.is_active
    and r.rule_type = 'standard'
    and (r.request_type is null or r.request_type = p_request_type)
    and (r.division_id is null or r.division_id = p_division_id)
    and (r.min_amount = 0 or p_amount > r.min_amount)
    and (r.max_amount is null or p_amount <= r.max_amount)
  order by (r.request_type is not null) desc, (r.division_id is not null) desc, r.min_amount desc
  limit 1
$$;

revoke all on function public.approval_route(text, text, numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Assign routing on insert (same checks as 017, new routing)
-- ---------------------------------------------------------------------------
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
    if new.request_type <> 'other' then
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

-- ---------------------------------------------------------------------------
-- 5. Decide: two steps, skip when one person holds both, acting cap, alternate CEO authority
-- ---------------------------------------------------------------------------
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
    or v_role = v_step_role
    or (v_step_role = 'manager' and v_role = 'ceo')
    or (v_alternate and p_decision <> 'approved')
    or v_alt_ok) then
    raise exception 'Your role is not allowed to decide this request (requires %)', v_step_role;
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

  -- Step 1 of 2 approved by someone who does not also hold the second role: move to step 2.
  if p_decision = 'approved' and v_req.current_step = 1 and v_req.second_required_role is not null
     and not (v_role = v_req.second_required_role or (v_req.second_required_role = 'manager' and v_role = 'ceo')) then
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

-- ---------------------------------------------------------------------------
-- 6. Resubmit: re-route from the rules and restart the approval steps
-- ---------------------------------------------------------------------------
create or replace function public.resubmit_management_request(p_id text, p_description text default null, p_amount numeric default null)
returns public.management_requests
language plpgsql security definer set search_path = public as $$
declare
  v_req public.management_requests;
  v_before jsonb;
  v_amount numeric;
  v_first text;
  v_second text;
begin
  select * into v_req from public.management_requests where id = p_id for update;
  if not found then raise exception 'Request not found'; end if;
  if v_req.requested_by_user_id is distinct from auth.uid() then
    raise exception 'Only the requester can resubmit this request';
  end if;
  if v_req.status <> 'returned' then
    raise exception 'Only a returned request can be resubmitted (current status: %)', v_req.status;
  end if;
  if p_amount is not null and p_amount < 0 then raise exception 'Amount cannot be negative'; end if;

  v_before := to_jsonb(v_req);
  v_amount := coalesce(p_amount, v_req.amount);

  select r.first_role, r.second_role into v_first, v_second
  from public.approval_route(v_req.request_type, v_req.division_id, v_amount) r;

  update public.management_requests
  set status = 'submitted',
      amount = v_amount,
      description = coalesce(nullif(trim(coalesce(p_description, '')), ''), description),
      required_role = coalesce(v_first, 'admin'),
      second_required_role = v_second,
      current_step = 1,
      first_decided_by = null, first_decided_by_user_id = null, first_decided_at = null,
      decided_by = null, decided_by_user_id = null, decided_at = null,
      updated_at = now()
  where id = p_id
  returning * into v_req;

  perform public.write_audit_decision('management_requests', p_id, 'RESUBMIT', 'management_request',
    v_before ->> 'decision_comment', v_before, to_jsonb(v_req));
  return v_req;
end $$;

revoke all on function public.resubmit_management_request(text, text, numeric) from public, anon;
grant execute on function public.resubmit_management_request(text, text, numeric) to authenticated, service_role;
