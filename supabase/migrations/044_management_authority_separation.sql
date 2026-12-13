-- Migration 044: management authority and separation of duties (Phase 4, Step 4).
--
-- Admin status does not grant financial execution or reversal authority.
-- 1. record_repayment: gated by the central permission 'loans.record_repayment' (granted explicitly to positions
--    or named staff). Admin holds no automatic grant.
-- 2. reverse_repayment: reversing cash needs a current approver-position holder, not a role string.
--    The two-person rule is not introduced here; it stays deferred until formally approved.
-- 3. cashbook_entries: Admin can no longer insert ledger rows directly. The RPCs are the route for repayments.
-- 4. loans: the Admin hard-delete policy is removed and DELETE is revoked. cancel_loan is the audited route:
--    approver seat only, reason required, pre-disbursement only, no repayments. Loan records are preserved.
-- Admin keeps its organisational write access (019). Approval RPCs were already position-only in 038.
-- Rollback: supabase/rollback/044_rollback_management_authority.sql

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
  if not public.has_permission('loans.record_repayment') then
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
  v_staff text;
  v_orig public.repayments;
  v_loan public.loans;
  v_rev public.repayments;
begin
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only a current approver-position holder can reverse repayments.';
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

-- Direct ledger inserts: Admin is removed. Manager and cashier keep their existing direct access.
drop policy if exists "cashbook_staff_insert" on public.cashbook_entries;
create policy "cashbook_staff_insert" on public.cashbook_entries for insert to authenticated
with check (public.current_staff_role() in ('manager','cashier'));

-- Loan cancellation status and audit action (the 039 action list plus CANCEL).
alter table public.loans drop constraint if exists loans_status_check;
alter table public.loans add constraint loans_status_check
  check (status in ('draft','submitted','assessed','approved','disbursed','active','overdue','cleared','restructured','rejected','cancelled'));

alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE','SUSPEND','REACTIVATE','TERMINATE','REVERSAL_REQUEST','CANCEL'));

-- Loan hard delete is removed (003 loans_delete_admin). Records are preserved; cancel_loan is the route.
drop policy if exists "loans_delete_admin" on public.loans;
revoke delete on public.loans from anon, authenticated;

-- Audited loan cancellation. Requires a current approver-position holder, a reason, a pre-disbursement status,
-- and no repayments. The generic loan audit trigger records the UPDATE; this writes an explicit CANCEL row with the reason.
create or replace function public.cancel_loan(
  p_loan_id text,
  p_reason text
)
returns public.loans
language plpgsql
security definer
set search_path = public
as $$
declare
  v_loan public.loans;
begin
  if not private.can_decide_step('manager', auth.uid()) then
    raise exception 'Only a current approver-position holder can cancel loans.';
  end if;
  if p_reason is null or trim(p_reason) = '' then
    raise exception 'A cancellation reason is required.';
  end if;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found then raise exception 'Loan % not found.', p_loan_id; end if;
  if v_loan.status not in ('draft','submitted','assessed','approved') then
    raise exception 'Loan % cannot be cancelled from status % (only before disbursement).', p_loan_id, v_loan.status;
  end if;
  if exists (select 1 from public.repayments where loan_id = p_loan_id) then
    raise exception 'Loan % has repayments and cannot be cancelled.', p_loan_id;
  end if;

  update public.loans set status = 'cancelled', updated_at = now()
  where id = p_loan_id
  returning * into v_loan;

  insert into public.audit_log (
    table_name, record_id, action, old_data, new_data, actor_id, actor_role, entity_type, ip,
    actor_staff_id, actor_position_id
  ) values (
    'loans', p_loan_id, 'CANCEL', jsonb_build_object('status', 'pre-disbursement'),
    jsonb_build_object('status', 'cancelled', 'reason', trim(p_reason)), auth.uid(),
    public.current_staff_role(), 'loans', public.audit_request_ip(),
    public.current_staff_id(), public.current_position_id()
  );

  return v_loan;
end;
$$;

revoke all on function public.cancel_loan(text,text) from public;
grant execute on function public.cancel_loan(text,text) to authenticated;
