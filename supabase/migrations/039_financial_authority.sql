-- ---------------------------------------------------------------------------
-- Migration 039: financial authority (Phase 4 Step 1 corrections).
--
-- Rules added:
--   FA1 loan approval requires an active holder of the 'manager' approval position
--       (approve_loan). A direct UPDATE that sets status 'approved' is refused: the loan guard
--       accepts the transition only with a server-issued 'approve_loan' token. Admin status alone
--       grants no approval authority.
--   FA2 admin is removed from mark_project_expense_paid and disburse_loan. Payment and disbursement
--       execution belong to designated finance staff (cashier, manager). Admin has no automatic
--       financial authority. An approver still cannot pay or disburse what they approved (E2, AD).
--       mark_project_expense_paid is authorised by the catalogue permission finance.expenses.pay
--       (has_permission). No platform role grants payment. Management assigns the permission to
--       finance positions or named staff; until then payment is unavailable (deny by default).
--   FA3 a paid expenditure is reversed in two steps by different people:
--       request_expense_reversal (cashier or manager, written reason) and
--       approve_expense_reversal (approval position holder who is not the requester of the reversal,
--       the requester of the expense, or the approver of the expense).
--       reverse_project_expense is retired: it refuses and points to the two-step route.
--
-- Data-preservation risk: no existing rows are changed. Loans already in status 'approved' keep
-- their status. Expenses with a pending reversal request (none exist before this migration) are
-- not affected. New reversal columns are null for all existing rows.
-- Rollback: supabase/rollback/039_rollback_financial_authority.sql (data-loss guard on the new
-- reversal request columns).
-- ---------------------------------------------------------------------------

-- 1. Reversal request columns (FA3). Written only by the controlled writers below.
alter table public.project_expenses
  add column if not exists reversal_requested_by_user_id uuid,
  add column if not exists reversal_requested_by text,
  add column if not exists reversal_requested_at timestamptz,
  add column if not exists reversal_request_reason text,
  add column if not exists reversal_approved_by_user_id uuid,
  add column if not exists reversal_approved_at timestamptz;

-- 1a. Audit actions for the two-step reversal (FA3). Same list as 038 plus REVERSAL_REQUEST.
alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE','REVERSAL_REQUEST'));

-- 1b. Payment permission (FA2). Granted by management to finance positions or named staff only.
insert into public.permission_catalog (code, description) values
  ('finance.expenses.pay', 'Record payment of approved project expenditure (FA2)')
on conflict (code) do nothing;

-- 2. Loan approval guard (FA1). Same rules as 036; additionally the approval transition needs the
--    'approve_loan' token when a user is signed in. Server-side callers without a user (migrations,
--    service role) are not affected by the token check, as with the other guards.
create or replace function public.guard_loan_approval_and_status()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' and new.created_by is distinct from old.created_by then
    raise exception 'The originator of loan % cannot be changed', new.id using errcode = '42501';
  end if;

  -- The status 'active' is reachable only through disburse_loan (which holds a valid token).
  if new.status = 'active'
     and (tg_op = 'INSERT' or old.status is distinct from 'active')
     and not public.write_token_valid('disburse_loan') then
    raise exception 'Loan % can only become active through disburse_loan', new.id using errcode = '42501';
  end if;

  if new.status = 'approved' and (tg_op = 'INSERT' or old.status is distinct from 'approved') then
    -- Approval must go through approve_loan (FA1). Direct writes to the status are refused.
    if auth.uid() is not null and not public.write_token_valid('approve_loan') then
      raise exception 'Loan % can only be approved through approve_loan by an authorised approver', new.id
        using errcode = '42501';
    end if;
    -- Approval transition: the approver is the signed-in user; client values are ignored.
    if auth.uid() is not null and new.created_by is not distinct from auth.uid() then
      raise exception 'A loan cannot be approved by the person who originated it' using errcode = '42501';
    end if;
    new.approved_by_user_id := auth.uid();
  elsif tg_op = 'UPDATE' then
    -- Not an approval transition: keep the recorded approver, whatever the client sent.
    new.approved_by_user_id := old.approved_by_user_id;
  else
    new.approved_by_user_id := null;
  end if;
  return new;
end $$;
revoke all on function public.guard_loan_approval_and_status() from public, anon, authenticated;

-- 3. approve_loan (FA1). Requires an active approval position for the 'manager' step, the loan
--    must be awaiting approval, and the originator cannot approve their own loan.
create or replace function public.approve_loan(p_loan_id text)
returns public.loans
language plpgsql
security definer
set search_path = public
as $$
declare
  v_loan public.loans;
begin
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only an active holder of an authorised approval position can approve a loan'
      using errcode = '42501';
  end if;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found then raise exception 'Loan % not found.', p_loan_id; end if;
  if v_loan.status not in ('submitted', 'assessed') then
    raise exception 'Loan % cannot be approved from status % (only submitted or assessed loans)', p_loan_id, v_loan.status;
  end if;
  if v_loan.created_by is not distinct from auth.uid() then
    raise exception 'A loan cannot be approved by the person who originated it' using errcode = '42501';
  end if;

  perform public.issue_write_token('approve_loan');
  update public.loans
    set status = 'approved', approved_at = now(), approved_by = coalesce(
          (select full_name from public.staff where user_id = auth.uid() limit 1), 'Staff'),
        updated_at = now()
    where id = p_loan_id
    returning * into v_loan;
  return v_loan;
end $$;

revoke all on function public.approve_loan(text) from public, anon;
grant execute on function public.approve_loan(text) to authenticated, service_role;

-- 4. Disbursement (FA2): admin removed. Cashier and manager execute; the originator (L1), the
--    approver (AD) and non-approved loans (L3) are still refused. Body otherwise as 036.
create or replace function public.disburse_loan(
  p_loan_id text,
  p_method text default 'Cash',
  p_ref text default null,
  p_disbursed_on date default current_date
)
returns public.loans
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_loan public.loans;
  v_total numeric(14,2);
  v_prin_inst numeric(14,2);
  v_int_inst numeric(14,2);
  v_inst numeric(14,2);
  i integer;
begin
  if v_role not in ('manager','cashier') then
    raise exception 'Only a cashier or manager can disburse loans. Administrators have no automatic financial authority.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found then raise exception 'Loan % not found.', p_loan_id; end if;
  if v_loan.status <> 'approved' then
    raise exception 'Loan % cannot be disbursed from status % (only approved loans can be disbursed).', p_loan_id, v_loan.status;
  end if;
  if v_loan.created_by is null or v_loan.created_by = auth.uid() then
    raise exception 'Loan % cannot be disbursed by the person who originated it.', p_loan_id using errcode = '42501';
  end if;
  if v_loan.approved_by_user_id is null or v_loan.approved_by_user_id = auth.uid() then
    raise exception 'Loan % cannot be disbursed by the person who approved it.', p_loan_id using errcode = '42501';
  end if;

  perform public.issue_write_token('disburse_loan');
  update public.loans
  set status = 'active',
      loan_date = coalesce(p_disbursed_on, loan_date),
      disbursed_by = coalesce(v_staff, 'Staff'),
      disbursed_at = now(),
      disbursement_method = coalesce(p_method, 'Cash'),
      disbursement_ref = p_ref,
      updated_at = now()
  where id = p_loan_id
  returning * into v_loan;

  delete from public.repayment_schedule where loan_id = p_loan_id;
  v_total := round(v_loan.principal * (1 + (v_loan.rate / 100.0) * v_loan.weeks), 2);
  v_prin_inst := round(v_loan.principal / v_loan.weeks, 2);
  v_inst := round(v_total / v_loan.weeks, 2);
  v_int_inst := v_inst - v_prin_inst;

  for i in 1..v_loan.weeks loop
    insert into public.repayment_schedule (
      loan_id, installment_no, due_date, principal_due, interest_due, total_due
    ) values (
      p_loan_id, i, v_loan.loan_date + (i * 7), v_prin_inst, v_int_inst, v_inst
    );
  end loop;

  insert into public.cashbook_entries (entry_date, entry_type, amount, method, reference, description, branch, created_by)
  values (v_loan.loan_date, 'disbursement', -v_loan.principal, coalesce(p_method,'Cash'), coalesce(p_ref, p_loan_id), 'Loan disbursement ' || p_loan_id, v_loan.branch, v_staff);

  return v_loan;
end;
$$;

-- 5. Expenditure payment (FA2): authorised by finance.expenses.pay only; E1 and E2 unchanged.
create or replace function public.mark_project_expense_paid(p_id bigint, p_receipt_path text default null)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_exp public.project_expenses;
  v_before jsonb;
begin
  -- FA2: payment needs the catalogue permission (seat or dated grant). Roles and admin status grant nothing.
  -- A denied attempt raises, which rolls back the transaction, so denials are not written to the audit log.
  if not public.has_permission('finance.expenses.pay') then
    raise exception 'Recording a payment needs the finance.expenses.pay permission' using errcode = '42501';
  end if;
  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'approved' then
    raise exception 'Only approved expenditure can be paid (current status: %)', v_exp.status;
  end if;
  if v_exp.requested_by_user_id is null or v_exp.requested_by_user_id = auth.uid() then
    raise exception 'Expenditure % cannot be paid by the person who requested it', p_id using errcode = '42501';
  end if;
  if v_exp.decided_by_user_id is null or v_exp.decided_by_user_id = auth.uid() then
    raise exception 'Expenditure % cannot be paid by the person who approved it', p_id using errcode = '42501';
  end if;
  v_before := to_jsonb(v_exp);

  update public.project_expenses
    set status = 'paid', paid_at = now(), receipt_path = coalesce(p_receipt_path, receipt_path),
        payment_ref = coalesce(payment_ref, 'PAY-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_payment_ref_seq')::text, 3, '0'))
    where id = p_id
    returning * into v_exp;

  -- Controlled writer of actual_spend: the 010 guard and 035 scope trigger accept this token only.
  perform public.issue_write_token('spend');
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;

  -- Audit records the permission used and the receipt reference.
  perform public.write_audit_decision('project_expenses', p_id::text, 'PAY', 'expense',
    'Authorised by finance.expenses.pay; receipt: ' || coalesce(p_receipt_path, 'none'), v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

-- 6. Reversal step 1 (FA3): a cashier or manager records the request with a written reason.
--    Nothing is reversed yet, so the expenditure stays 'paid' and actual_spend is unchanged.
create or replace function public.request_expense_reversal(p_id bigint, p_reason text)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_exp public.project_expenses;
  v_before jsonb;
  v_name text;
begin
  if public.current_staff_role() not in ('manager','cashier') or auth.uid() is null then
    raise exception 'Only a cashier or manager can request a reversal. Administrators have no automatic financial authority.';
  end if;
  if v_reason is null or length(v_reason) < 10 then
    raise exception 'A written reason of at least 10 characters is required';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'paid' then
    raise exception 'Only a paid expenditure can be reversed (current status: %)', v_exp.status;
  end if;
  if v_exp.reversal_requested_at is not null then
    raise exception 'A reversal of expenditure % is already awaiting independent approval', p_id;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_exp);

  -- Paid rows are protected by guard_paid_expense; the reversal writer holds the reverse_expense token.
  perform public.issue_write_token('reverse_expense');
  update public.project_expenses
    set reversal_requested_by_user_id = auth.uid(), reversal_requested_by = coalesce(v_name, 'Unknown'),
        reversal_requested_at = now(), reversal_request_reason = v_reason
    where id = p_id
    returning * into v_exp;

  perform public.write_audit_decision('project_expenses', p_id::text, 'REVERSAL_REQUEST', 'expense', v_reason, v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

-- 7. Reversal step 2 (FA3): an approval position holder, independent of the requester of the
--    reversal, the requester of the expenditure and its approver, completes the reversal.
create or replace function public.approve_expense_reversal(p_id bigint)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_exp public.project_expenses;
  v_before jsonb;
  v_name text;
begin
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only an active holder of an authorised approval position can approve a reversal'
      using errcode = '42501';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'paid' or v_exp.reversal_requested_at is null then
    raise exception 'Expenditure % has no pending reversal request', p_id;
  end if;
  if v_exp.reversal_requested_by_user_id is null or v_exp.reversal_requested_by_user_id = auth.uid() then
    raise exception 'A reversal cannot be approved by the person who requested it' using errcode = '42501';
  end if;
  if v_exp.requested_by_user_id is null or v_exp.requested_by_user_id = auth.uid() then
    raise exception 'A reversal cannot be approved by the person who requested the expenditure' using errcode = '42501';
  end if;
  if v_exp.decided_by_user_id is null or v_exp.decided_by_user_id = auth.uid() then
    raise exception 'A reversal cannot be approved by the person who approved the expenditure' using errcode = '42501';
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_exp);

  perform public.issue_write_token('reverse_expense');
  update public.project_expenses
    set status = 'reversed', reversed_at = now(), reversed_by = coalesce(v_name, 'Unknown'),
        reversal_reason = v_exp.reversal_request_reason,
        reversal_approved_by_user_id = auth.uid(), reversal_approved_at = now()
    where id = p_id
    returning * into v_exp;

  perform public.issue_write_token('spend');
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;

  perform public.write_audit_decision('project_expenses', p_id::text, 'REVERSE', 'expense', v_exp.reversal_reason, v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

revoke all on function public.request_expense_reversal(bigint, text) from public, anon;
grant execute on function public.request_expense_reversal(bigint, text) to authenticated, service_role;
revoke all on function public.approve_expense_reversal(bigint) from public, anon;
grant execute on function public.approve_expense_reversal(bigint) to authenticated, service_role;

-- 8. Retire the single-person reversal (FA3). It refuses for every caller.
create or replace function public.reverse_project_expense(p_id bigint, p_reason text)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
begin
  raise exception 'Reversal now needs two people: request_expense_reversal, then approve_expense_reversal by an independent approver';
end $$;

revoke all on function public.reverse_project_expense(bigint, text) from public, anon;
grant execute on function public.reverse_project_expense(bigint, text) to authenticated, service_role;
