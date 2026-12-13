-- ---------------------------------------------------------------------------
-- Migration 036: G-03 remediation (separation of duties at database level).
-- Closes E1, E2 (expenditure payer), L1, L3 (loan disbursement) and the
-- approver-identity gap (loans.approved_by was text, not a user id).
--
-- Rules added:
--   E1  a requester cannot pay their own expenditure (also fails closed if no requester id);
--   E2  an approver cannot pay the expenditure they approved (fails closed if no approver id);
--   L1  an originator cannot disburse their own loan (fails closed if no originator id);
--   L3  only loans with status 'approved' can be disbursed;
--   AP  loans.approved_by_user_id is set by the database to auth.uid() on the transition to
--       'approved'; clients cannot write it. Nobody can approve a loan they originated;
--   AD  an approver cannot disburse the loan they approved (fails closed if no approver id);
--   DA  loans cannot be moved to 'active' by a direct UPDATE; only disburse_loan can do it.
--   WT  the write guards (loans, projects.actual_spend, expense reversal) no longer trust
--       session settings, which any signed-in user can set. Each controlled writer obtains a
--       server-issued token (public.write_tokens, no client grants or policies) that is valid
--       only in the transaction that issued it. Forged or stale settings fail closed.
--   CB  loans.created_by is immutable, so the originator cannot be reassigned to bypass L1.
--   Expense payment writes are already blocked for clients by RLS (no UPDATE policy on
--   project_expenses); mark_project_expense_paid and reverse_project_expense are the only writers.
--
-- Data-preservation risk: rows that predate this migration may lack the user ids used by the
-- checks (project_expenses.requested_by_user_id / decided_by_user_id, loans.created_by,
-- loans.approved_by_user_id). Those rows fail closed: they cannot be paid or disbursed until
-- a formally accepted exception is recorded. No existing rows are changed by this migration.
-- Rollback: supabase/rollback/036_rollback_g03_remediation.sql.
-- ---------------------------------------------------------------------------

-- 0. Write tokens (WT). Only security definer code can create tokens: no client grants,
--    no RLS policies, and issue_write_token is not executable by clients.
create table if not exists public.write_tokens (
  id uuid primary key default gen_random_uuid(),
  purpose text not null,
  issued_at timestamptz not null default now()
);
alter table public.write_tokens enable row level security;
revoke all on public.write_tokens from public, anon, authenticated;

create or replace function public.issue_write_token(p_purpose text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  insert into public.write_tokens (purpose) values (p_purpose) returning id into v_id;
  perform set_config('app.write_token.' || p_purpose, v_id::text, true);
  return v_id;
end $$;
revoke all on function public.issue_write_token(text) from public, anon, authenticated;

-- A token is valid only for the purpose it was issued for, and only in the transaction
-- that issued it (issued_at = now() is the transaction start time).
create or replace function public.write_token_valid(p_purpose text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_raw text := coalesce(current_setting('app.write_token.' || p_purpose, true), '');
begin
  if v_raw = '' then
    return false;
  end if;
  return exists (
    select 1 from public.write_tokens t
    where t.id::text = v_raw and t.purpose = p_purpose and t.issued_at = now()
  );
end $$;
-- Executable by authenticated and service_role only (guard triggers run as the caller).
-- It reveals only whether a token for this purpose was issued in the current transaction; clients cannot
-- read write_tokens or issue tokens, so they cannot make it return true. anon is explicitly excluded.
revoke all on function public.write_token_valid(text) from public, anon;
grant execute on function public.write_token_valid(text) to authenticated, service_role;

-- 1. Approver identity.
alter table public.loans add column if not exists approved_by_user_id uuid;

-- 2. Approval and status guard for loans (approval identity, self-approval, direct 'active',
--    immutable originator).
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

drop trigger if exists trg_loans_approval_guard on public.loans;
create trigger trg_loans_approval_guard
  before insert or update on public.loans
  for each row execute function public.guard_loan_approval_and_status();
revoke all on function public.guard_loan_approval_and_status() from public, anon, authenticated;

-- 3. Disbursement: approved loans only (L3), not by the originator (L1), not by the approver (AD).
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

-- 4. Expenditure payment: not by the requester (E1) or the approver (E2). Fails closed when
--    either user id is missing. Body otherwise as 011 (spend writer marker and audit row kept).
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

-- 5. Token-checked replacements for the earlier marker guards (010, 035, 016). Same behaviour,
--    except that the controlled writers must hold a valid token (WT).
create or replace function public.guard_project_actual_spend()
returns trigger
language plpgsql
set search_path = public as $$
begin
  if public.write_token_valid('spend') then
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
  -- Controlled spend path (WT): only mark_project_expense_paid / reverse_project_expense hold this token.
  if public.write_token_valid('spend') then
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
  if old.status in ('paid','reversed') and not public.write_token_valid('reverse_expense') then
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
