-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/039_financial_authority.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Restores the 036 bodies of guard_loan_approval_and_status, disburse_loan,
-- mark_project_expense_paid and reverse_project_expense (admin-only, single person), and removes
-- approve_loan, request_expense_reversal, approve_expense_reversal and the reversal request columns.
-- Run in one transaction (psql -1) before rolling back 038 and below.
--
-- Effect: payment reverts to the 036 role gate (admin, manager, cashier), disbursement and
-- single-person reversal return, and loan approval by direct UPDATE is allowed again. This reopens
-- the FA1-FA3 findings; do not roll back in production without a recorded management decision.
-- Step 2b removes the finance.expenses.pay catalogue code and any position or staff grants for it.
--
-- Data-loss guard: refuses to drop the reversal request columns, the REVERSAL_REQUEST audit rows,
-- or any finance.expenses.pay grant while data depends on them, unless the session setting
-- tvl.confirm_rollback_data_loss is 'on'.
-- ---------------------------------------------------------------------------

do $$
begin
  if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on'
     and exists (select 1 from public.project_expenses
                 where reversal_requested_at is not null or reversal_approved_at is not null) then
    raise exception 'Reversal request/approval records exist. Set tvl.confirm_rollback_data_loss = on to drop them.';
  end if;
  if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on'
     and exists (select 1 from public.audit_log where action = 'REVERSAL_REQUEST') then
    raise exception 'REVERSAL_REQUEST audit rows exist. Set tvl.confirm_rollback_data_loss = on to restore the 038 audit action list (audit rows are not deleted).';
  end if;
end $$;

-- 0. Restore the 038 audit action list. Rows with REVERSAL_REQUEST are kept only when the
-- confirmation setting is on; in that case the constraint is restored as NOT VALID so history is preserved.
do $$
begin
  alter table public.audit_log drop constraint if exists audit_log_action_check;
  if exists (select 1 from public.audit_log where action = 'REVERSAL_REQUEST') then
    -- Existing REVERSAL_REQUEST rows stay (NOT VALID), but new ones are refused.
    alter table public.audit_log add constraint audit_log_action_check
      check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE')) not valid;
  else
    alter table public.audit_log add constraint audit_log_action_check
      check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE'));
  end if;
end $$;

-- 1. Restore the 036 loan guard (no approval-token check).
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

-- 2. Restore the 036 disburse_loan (admin, manager, cashier).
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
  if v_role not in ('admin','manager','cashier') then
    raise exception 'Only admin, manager, or cashier can disburse loans.';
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

-- 2b. Remove the payment permission added by 039. Refused while grants reference it unless the
-- confirmation setting is on (grants are then deleted with the code; the audit log keeps the history).
do $$
begin
  if exists (select 1 from public.position_permissions where permission_code = 'finance.expenses.pay')
     or exists (select 1 from public.staff_permissions where permission_code = 'finance.expenses.pay') then
    if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on' then
      raise exception 'finance.expenses.pay grants exist. Set tvl.confirm_rollback_data_loss = on to remove them with the permission.';
    end if;
    delete from public.position_permissions where permission_code = 'finance.expenses.pay';
    delete from public.staff_permissions where permission_code = 'finance.expenses.pay';
  end if;
  delete from public.permission_catalog where code = 'finance.expenses.pay';
end $$;

-- 3. Restore the 036 mark_project_expense_paid (admin, manager, cashier).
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

  perform public.write_audit_decision('project_expenses', p_id::text, 'PAY', 'expense',
    p_receipt_path, v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

-- 4. Restore the 036 reverse_project_expense (admin only, single person, reason of 10+ characters).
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

  perform public.issue_write_token('reverse_expense');
  update public.project_expenses
    set status = 'reversed', reversed_at = now(), reversed_by = coalesce(v_name, 'Unknown'), reversal_reason = v_reason
    where id = p_id
    returning * into v_exp;

  perform public.issue_write_token('spend');
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;

  perform public.write_audit_decision('project_expenses', p_id::text, 'REVERSE', 'expense', v_reason, v_before, to_jsonb(v_exp));
  return v_exp;
end $$;

revoke all on function public.reverse_project_expense(bigint, text) from public, anon;
grant execute on function public.reverse_project_expense(bigint, text) to authenticated, service_role;

-- 5. Remove the 039 functions and columns.
drop function if exists public.approve_expense_reversal(bigint);
drop function if exists public.request_expense_reversal(bigint, text);
drop function if exists public.approve_loan(text);

alter table public.project_expenses
  drop column if exists reversal_requested_by_user_id,
  drop column if exists reversal_requested_by,
  drop column if exists reversal_requested_at,
  drop column if exists reversal_request_reason,
  drop column if exists reversal_approved_by_user_id,
  drop column if exists reversal_approved_at;
