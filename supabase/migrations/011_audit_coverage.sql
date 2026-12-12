-- 011: Audit coverage for decisions and budget overrides (Phase 1.2)
--
-- The row trigger (log_audit_event) records every INSERT/UPDATE/DELETE, but it cannot record
-- why a decision was made. Each deciding RPC now writes one explicit audit row, from inside
-- the same function that performs the action, with the reason and the before/after state.
-- Budget overrides are only possible through admin_override_expense, which requires a reason.
-- Rows written before this migration keep entity_type NULL (audit_log is append-only, so
-- they are not backfilled); read them with coalesce(entity_type, table_name).
-- Storage objects are not audited here; see DECISIONS.md.

alter table public.audit_log
  add column if not exists reason text,
  add column if not exists entity_type text,
  add column if not exists business_process_type text,
  add column if not exists ip inet;

alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE'));

-- Client IP from the forwarded header; NULL when absent or unparseable (never blocks a write).
create or replace function public.audit_request_ip()
returns inet
language plpgsql stable
set search_path = public as $$
begin
  return nullif(trim(split_part(coalesce(current_setting('request.headers', true)::jsonb ->> 'x-forwarded-for', ''), ',', 1)), '')::inet;
exception when others then
  return null;
end $$;

-- Row trigger: same as migration 001, plus entity_type and ip.
create or replace function public.log_audit_event()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) else null end;
  v_new jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) else null end;
  v_rec_id text := coalesce(
    v_new ->> 'id',
    v_old ->> 'id',
    v_new ->> 'user_id',
    v_old ->> 'user_id',
    v_new ->> 'month',
    v_old ->> 'month'
  );
  v_uid uuid := auth.uid();
  v_email text := nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'email', '');
  v_role text;
begin
  if v_uid is not null then
    select role into v_role from public.staff where user_id = v_uid limit 1;
  end if;

  insert into public.audit_log (
    table_name, record_id, action, old_data, new_data, actor_id, actor_email, actor_role, entity_type, ip
  ) values (
    tg_table_name, v_rec_id, tg_op, v_old, v_new, v_uid, v_email, v_role, tg_table_name, public.audit_request_ip()
  );

  return coalesce(new, old);
end;
$$;

-- Explicit row for a decision. Called only from the RPCs below, never from the client.
create or replace function public.write_audit_decision(
  p_table text,
  p_record_id text,
  p_action text,
  p_business_process text,
  p_reason text,
  p_before jsonb,
  p_after jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_email text := nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'email', '');
  v_role text;
begin
  select role into v_role from public.staff where user_id = v_uid limit 1;

  insert into public.audit_log (
    table_name, record_id, action, old_data, new_data, actor_id, actor_email, actor_role,
    reason, entity_type, business_process_type, ip
  ) values (
    p_table, p_record_id, p_action, p_before, p_after, v_uid, v_email, v_role,
    nullif(trim(coalesce(p_reason, '')), ''), p_table, p_business_process, public.audit_request_ip()
  );
end $$;

-- Default privileges on public functions grant EXECUTE to anon/authenticated/service_role directly,
-- so revoking from public alone is not enough: any signed-in user could forge audit rows.
revoke all on function public.write_audit_decision(text, text, text, text, text, jsonb, jsonb) from public, anon, authenticated, service_role;

-- Management request decision (body from migration 006 + explicit audit row).
create or replace function public.decide_management_request(p_id text, p_decision text, p_comment text default null)
returns public.management_requests
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_before jsonb;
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
  v_before := to_jsonb(v_req);

  update public.management_requests
  set status = p_decision,
      decided_by = coalesce(v_name, 'Unknown'),
      decided_by_user_id = auth.uid(),
      decided_at = now(),
      decision_comment = nullif(trim(coalesce(p_comment, '')), ''),
      updated_at = now()
  where id = p_id
  returning * into v_req;

  perform public.write_audit_decision('management_requests', p_id,
    case when p_decision = 'approved' then 'APPROVE' else 'REJECT' end,
    'management_request', p_comment, v_before, to_jsonb(v_req));

  return v_req;
end $$;

-- Expenditure decision. Budget overruns are no longer approved silently, for any role:
-- they must go through admin_override_expense with a reason.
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

-- Admin-only: approve a pending expenditure that would exceed the project budget.
-- Requires a written reason (at least 10 characters). Refuses overrides that are not needed.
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

-- Payment (010 body, including the guard marker, + explicit audit row).
create or replace function public.mark_project_expense_paid(p_id bigint, p_receipt_path text default null)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_exp public.project_expenses;
  v_before jsonb;
begin
  if public.current_staff_role() not in ('admin','manager','cashier') then
    raise exception 'Only finance staff, managers or admins can record payments';
  end if;
  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'approved' then
    raise exception 'Only approved expenditure can be paid (current status: %)', v_exp.status;
  end if;
  v_before := to_jsonb(v_exp);

  update public.project_expenses
    set status = 'paid', paid_at = now(), receipt_path = coalesce(p_receipt_path, receipt_path),
        payment_ref = coalesce(payment_ref, 'PAY-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_payment_ref_seq')::text, 3, '0'))
    where id = p_id
    returning * into v_exp;

  -- Mark this transaction as the only permitted writer of actual_spend (read by the 010 guard).
  perform set_config('app.spend_writer', 'mark_project_expense_paid', true);
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;

  perform public.write_audit_decision('project_expenses', p_id::text, 'PAY', 'expense',
    p_receipt_path, v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

-- Closure verification (body from migration 007 + explicit audit row).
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
