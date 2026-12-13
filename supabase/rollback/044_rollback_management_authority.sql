-- Rollback for migration 044: restores the 002 definitions of record_repayment, reverse_repayment and the
-- cashbook insert policy (Admin can record repayments, reverse them by role, and insert ledger rows directly).
-- Also restores the Admin loan hard-delete policy and DELETE grant, and removes cancel_loan. Refused while
-- cancelled loans or CANCEL audit rows exist. Account, audit and repayment history is not altered.
-- Use only if 044 must be reverted.

create or replace function public.record_repayment(
  p_loan_id text,
  p_amount numeric,
  p_method text default 'Cash',
  p_paid_on date default current_date
)
returns public.repayments
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_loan public.loans;
  v_total_due numeric(14,2);
  v_paid_so_far numeric(14,2);
  v_outstanding numeric(14,2);
  v_rep public.repayments;
  v_rem numeric(14,2);
  sch record;
  v_apply numeric(14,2);
begin
  if v_role not in ('admin','manager','loan_officer','cashier') then
    raise exception 'Permission denied to record repayments.';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Repayment amount must be greater than zero.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;
  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found then raise exception 'Loan % not found.', p_loan_id; end if;

  v_total_due := round(v_loan.principal * (1 + (v_loan.rate / 100.0) * v_loan.weeks), 2) + coalesce(v_loan.penalty_accrued, 0);
  select coalesce(sum(amount), 0) into v_paid_so_far from public.repayments where loan_id = p_loan_id;
  v_outstanding := greatest(0, v_total_due - v_paid_so_far);

  if p_amount > v_outstanding + 0.01 then
    raise exception 'Overpayment rejected: outstanding balance is ZMW %.', v_outstanding;
  end if;

  insert into public.repayments (loan_id, amount, method, paid_on, received_by, created_by)
  values (p_loan_id, round(p_amount, 2), coalesce(p_method, 'Cash'), coalesce(p_paid_on, current_date), coalesce(v_staff, 'Staff'), auth.uid())
  returning * into v_rep;

  -- Allocate payment across schedule rows
  v_rem := round(p_amount, 2);
  for sch in
    select * from public.repayment_schedule
    where loan_id = p_loan_id and status <> 'paid'
    order by installment_no asc
    for update
  loop
    exit when v_rem <= 0;
    v_apply := least(v_rem, sch.total_due + sch.penalty_due - sch.paid_amount);
    if v_apply > 0 then
      update public.repayment_schedule
      set paid_amount = paid_amount + v_apply,
          status = case when paid_amount + v_apply >= total_due + penalty_due - 0.01 then 'paid' else 'partial' end
      where id = sch.id;
      v_rem := v_rem - v_apply;
    end if;
  end loop;

  if v_outstanding - p_amount <= 0.01 then
    update public.loans set status = 'cleared', updated_at = now() where id = p_loan_id;
  end if;

  insert into public.cashbook_entries (entry_date, entry_type, amount, method, reference, description, branch, created_by)
  values (v_rep.paid_on, 'repayment', v_rep.amount, v_rep.method, v_rep.receipt, 'Repayment for ' || p_loan_id, v_loan.branch, v_staff);

  return v_rep;
end;
$$;

create or replace function public.reverse_repayment(
  p_repayment_id uuid,
  p_reason text
)
returns public.repayments
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_orig public.repayments;
  v_loan public.loans;
  v_rev public.repayments;
begin
  if v_role not in ('admin','manager') then
    raise exception 'Only admin or manager can reverse repayments.';
  end if;
  if p_reason is null or trim(p_reason) = '' then
    raise exception 'A reversal reason is required.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;
  select * into v_orig from public.repayments where id = p_repayment_id;
  if not found then raise exception 'Repayment not found.'; end if;
  if v_orig.is_reversal or v_orig.amount <= 0 then
    raise exception 'Cannot reverse a reversal entry.';
  end if;
  if exists (select 1 from public.repayments where reversal_of_id = p_repayment_id) then
    raise exception 'Repayment has already been reversed.';
  end if;

  select * into v_loan from public.loans where id = v_orig.loan_id for update;

  insert into public.repayments (
    loan_id, amount, method, paid_on, received_by, is_reversal, reversal_of_id, reversal_reason, reversed_by, reversed_at, created_by
  ) values (
    v_orig.loan_id, -v_orig.amount, v_orig.method, current_date, coalesce(v_staff,'Staff'), true, p_repayment_id, trim(p_reason), v_staff, now(), auth.uid()
  ) returning * into v_rev;

  if v_loan.status = 'cleared' then
    update public.loans set status = 'active', updated_at = now() where id = v_loan.id;
  end if;

  insert into public.cashbook_entries (entry_date, entry_type, amount, method, reference, description, branch, created_by)
  values (current_date, 'reversal', v_rev.amount, v_orig.method, v_rev.receipt, 'Reversal of ' || v_orig.receipt || ': ' || trim(p_reason), v_loan.branch, v_staff);

  return v_rev;
end;
$$;

revoke all on function public.record_repayment(text,numeric,text,date) from public;
grant execute on function public.record_repayment(text,numeric,text,date) to authenticated;
revoke all on function public.reverse_repayment(uuid,text) from public;
grant execute on function public.reverse_repayment(uuid,text) to authenticated;

drop policy if exists "cashbook_staff_insert" on public.cashbook_entries;
create policy "cashbook_staff_insert" on public.cashbook_entries for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','cashier'));

-- Loan cancellation and delete (044 section 4). Refused while cancelled loans or CANCEL audit rows exist,
-- so cancellation records are never dropped. The cancellation RPC is removed with the restored constraints.
do $$
begin
  if exists (select 1 from public.loans where status = 'cancelled')
     or exists (select 1 from public.audit_log where action = 'CANCEL') then
    raise exception 'Rollback 044 refused: cancelled loans or CANCEL audit records exist and must be preserved.';
  end if;
end $$;

drop function if exists public.cancel_loan(text,text);

alter table public.loans drop constraint if exists loans_status_check;
alter table public.loans add constraint loans_status_check
  check (status in ('draft','submitted','assessed','approved','disbursed','active','overdue','cleared','restructured','rejected'));

alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE','REVERSAL_REQUEST'));

drop policy if exists "loans_delete_admin" on public.loans;
create policy "loans_delete_admin" on public.loans for delete to authenticated
using (public.current_staff_role() = 'admin');
grant delete on public.loans to anon, authenticated;
