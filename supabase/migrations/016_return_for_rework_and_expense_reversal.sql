-- 016: (1) return a management request for rework; (2) paid expenses are immutable and can only be
-- undone by an admin reversal with a written reason. Both are audited.

-- ---------------------------------------------------------------------------
-- 1. Return for rework
-- ---------------------------------------------------------------------------
alter table public.management_requests drop constraint if exists management_requests_status_check;
alter table public.management_requests add constraint management_requests_status_check
  check (status in ('submitted','approved','rejected','cancelled','returned'));

alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE'));

create or replace function public.decide_management_request(p_id text, p_decision text, p_comment text default null)
returns public.management_requests
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_before jsonb;
  v_name text;
  v_comment text := nullif(trim(coalesce(p_comment, '')), '');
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
  if v_role is null or not (v_role = 'admin' or (v_role = 'manager' and v_req.required_role = 'manager')) then
    raise exception 'Your role is not allowed to decide this request (requires %)', v_req.required_role;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_req);

  update public.management_requests
  set status = p_decision,
      decided_by = coalesce(v_name, 'Unknown'),
      decided_by_user_id = auth.uid(),
      decided_at = now(),
      decision_comment = v_comment,
      updated_at = now()
  where id = p_id
  returning * into v_req;

  perform public.write_audit_decision('management_requests', p_id,
    case p_decision when 'approved' then 'APPROVE' when 'rejected' then 'REJECT' else 'RETURN' end,
    'management_request', v_comment, v_before, to_jsonb(v_req));

  return v_req;
end $$;

-- The requester fixes a returned request and sends it back to the approver. The approver role is
-- recomputed from the approval rules because the amount may have changed.
create or replace function public.resubmit_management_request(p_id text, p_description text default null, p_amount numeric default null)
returns public.management_requests
language plpgsql security definer set search_path = public as $$
declare
  v_req public.management_requests;
  v_before jsonb;
  v_amount numeric;
  v_role text;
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

  select r.approver_role into v_role
  from public.request_approval_rules r
  where r.is_active
    and (r.request_type is null or r.request_type = v_req.request_type)
    and (r.division_id is null or r.division_id = v_req.division_id)
    and v_amount >= r.min_amount
    and (r.max_amount is null or v_amount <= r.max_amount)
  order by (r.request_type is not null) desc, (r.division_id is not null) desc, r.min_amount desc
  limit 1;

  update public.management_requests
  set status = 'submitted',
      amount = v_amount,
      description = coalesce(nullif(trim(coalesce(p_description, '')), ''), description),
      required_role = coalesce(v_role, 'admin'),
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

-- ---------------------------------------------------------------------------
-- 2. Paid expenses are immutable; reversal is the only way back
-- ---------------------------------------------------------------------------
alter table public.project_expenses add column if not exists reversed_at timestamptz;
alter table public.project_expenses add column if not exists reversed_by text;
alter table public.project_expenses add column if not exists reversal_reason text;

alter table public.project_expenses drop constraint if exists project_expenses_status_check;
alter table public.project_expenses add constraint project_expenses_status_check
  check (status in ('pending','approved','rejected','paid','reversed'));

create or replace function public.guard_paid_expense()
returns trigger
language plpgsql
set search_path = public as $$
begin
  if old.status in ('paid','reversed')
     and coalesce(current_setting('app.expense_writer', true), '') <> 'reverse_project_expense' then
    raise exception 'A % expenditure cannot be changed or deleted; an admin must reverse it with a reason', old.status;
  end if;
  return case tg_op when 'DELETE' then old else new end;
end $$;

drop trigger if exists trg_guard_paid_expense on public.project_expenses;
create trigger trg_guard_paid_expense
  before update or delete on public.project_expenses
  for each row execute function public.guard_paid_expense();

create or replace function public.reverse_project_expense(p_id bigint, p_reason text)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_exp public.project_expenses;
  v_before jsonb;
  v_name text;
begin
  if public.current_staff_role() is distinct from 'admin' then
    raise exception 'Only an admin can reverse a paid expenditure';
  end if;
  if v_reason is null or length(v_reason) < 10 then
    raise exception 'A written reason of at least 10 characters is required';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'paid' then
    raise exception 'Only a paid expenditure can be reversed (current status: %)', v_exp.status;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_exp);

  perform set_config('app.expense_writer', 'reverse_project_expense', true);
  update public.project_expenses
    set status = 'reversed', reversed_at = now(), reversed_by = coalesce(v_name, 'Unknown'), reversal_reason = v_reason
    where id = p_id
    returning * into v_exp;

  perform set_config('app.spend_writer', 'mark_project_expense_paid', true);
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;

  perform public.write_audit_decision('project_expenses', p_id::text, 'REVERSE', 'expense', v_reason, v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

revoke all on function public.reverse_project_expense(bigint, text) from public, anon;
grant execute on function public.reverse_project_expense(bigint, text) to authenticated, service_role;
