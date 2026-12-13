-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/036_g03_remediation.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Restores the bodies left by 002 (disburse_loan), 011 (mark_project_expense_paid), 010
-- (guard_project_actual_spend), 035 (enforce_project_update_scope) and 016 (guard_paid_expense,
-- reverse_project_expense), removes the loan approval/status guard, the write-token objects
-- and the approved_by_user_id column.
-- Run first in the reverse order (036, 035, 034, 033, 032, 031), inside one transaction (psql -1).
--
-- Effect: E1, E2, L1, L3, AD and DA controls are removed; the loan approver is no longer
-- recorded and direct UPDATEs to 'active' are allowed again.
--
-- Data-loss guard: refuses to drop approved_by_user_id while it holds values, unless the
-- session setting tvl.confirm_rollback_data_loss is 'on'.
-- ---------------------------------------------------------------------------

do $$
begin
  if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on'
     and exists (select 1 from public.loans where approved_by_user_id is not null) then
    raise exception 'loans.approved_by_user_id holds values. Set tvl.confirm_rollback_data_loss = on to drop it.';
  end if;
end $$;

-- 0. Restore the marker-based bodies that 036 replaced (010 guard, 035 scope, 016 guard and reversal).
create or replace function public.guard_project_actual_spend()
returns trigger
language plpgsql
set search_path = public as $$
begin
  if coalesce(current_setting('app.spend_writer', true), '') = 'mark_project_expense_paid' then
    return new;
  end if;

  if tg_op = 'INSERT' and new.actual_spend <> 0 then
    raise exception 'actual_spend can only be set by paying an approved expense';
  end if;

  if tg_op = 'UPDATE' and new.actual_spend is distinct from old.actual_spend then
    raise exception 'actual_spend can only be changed by paying an approved expense';
  end if;

  return new;
end $$;

create or replace function public.enforce_project_update_scope()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return new;
  end if;
  -- Controlled spend path: mark_project_expense_paid (010/016) sets this marker and is gated by its own role checks.
  if coalesce(current_setting('app.spend_writer', true), '') = 'mark_project_expense_paid' then
    return new;
  end if;
  if public.current_staff_role() in ('admin','manager','loan_officer') then
    return new;
  end if;
  if (to_jsonb(new) - 'budget' - 'updated_at') is distinct from (to_jsonb(old) - 'budget' - 'updated_at') then
    raise exception 'With projects.edit_budget only the project budget can be changed'
      using errcode = '42501';
  end if;
  return new;
end $$;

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

-- 1. disburse_loan back to the 002 body (no originator, approver or approved-only checks).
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
  if v_loan.status not in ('approved','submitted','assessed','draft') then
    raise exception 'Loan % cannot be disbursed from status %.', p_loan_id, v_loan.status;
  end if;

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

-- 2. Loan approval/status guard removed (this also removes the originator-immutability rule).
drop trigger if exists trg_loans_approval_guard on public.loans;
drop function if exists public.guard_loan_approval_and_status();

-- 2b. Write-token objects removed (their only users, the guards and writers above, are restored).
drop function if exists public.write_token_valid(text);
drop function if exists public.issue_write_token(text);
drop table if exists public.write_tokens;

-- 3. Approver identity column removed (guarded above).
alter table public.loans drop column if exists approved_by_user_id;

-- 4. mark_project_expense_paid back to the 011 body (no payer-separation checks).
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
