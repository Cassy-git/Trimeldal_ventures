-- Migration 045: authority for enterprise money writes (Phase 4, Step 5 - API and transaction security).
--
-- Review finding: js/enterprise.js wrote balance-changing rows straight to PostgREST. Under 003 RLS,
-- any admin, manager or cashier could insert company transactions, create wallets with an opening balance,
-- or overwrite a wallet's current_balance through a reconciliation PATCH, with no permission check.
-- Audit triggers (003) already recorded these writes, but nothing checked the authority to make them.
--
-- Fix: three security-definer RPCs gated by the central permission 'finance.records.write' (existing catalogue
-- entry, granted explicitly to positions or staff; no automatic grant to Admin). Direct INSERT/UPDATE/DELETE on
-- the three tables is removed for the client roles. Read policies are unchanged.
--
-- Not in scope (deferred, unchanged): assets_liabilities and division_budgets direct writes (not balance-changing),
-- and D-11 division-scoped RLS (still pending management approval).
-- Rollback: supabase/rollback/045_rollback_enterprise_money_authority.sql

-- 1. Drop direct write policies (reads kept).
drop policy if exists "company_tx_write_leadership" on public.company_transactions;
drop policy if exists "mm_wallets_write_leadership" on public.mobile_money_wallets;
drop policy if exists "mm_rec_write_staff" on public.mobile_money_reconciliations;

revoke insert, update, delete on public.company_transactions from anon, authenticated;
revoke insert, update, delete on public.mobile_money_wallets from anon, authenticated;
revoke insert, update, delete on public.mobile_money_reconciliations from anon, authenticated;

-- 2. Company transaction recording.
create or replace function public.record_company_transaction(
  p_division_id text,
  p_category text,
  p_amount numeric,
  p_tx_date date default current_date,
  p_method text default 'Bank Transfer',
  p_description text default null
)
returns public.company_transactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_staff text;
  v_row public.company_transactions;
begin
  if not public.has_permission('finance.records.write') then
    raise exception 'Permission denied to record company transactions.';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Transaction amount must be greater than zero.';
  end if;
  if p_description is null or length(trim(p_description)) = 0 then
    raise exception 'A description is required.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;

  insert into public.company_transactions (division_id, category, amount, tx_date, method, description, recorded_by)
  values (p_division_id, p_category, round(p_amount, 2), coalesce(p_tx_date, current_date),
          coalesce(nullif(trim(p_method), ''), 'Bank Transfer'), trim(p_description), coalesce(v_staff, 'Staff'))
  returning * into v_row;

  return v_row;
end;
$$;

-- 3. Mobile money wallet creation (sets the opening balance, so it is gated the same way).
create or replace function public.create_mobile_money_wallet(
  p_provider text,
  p_account_name text,
  p_account_number text,
  p_opening_balance numeric default 0
)
returns public.mobile_money_wallets
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.mobile_money_wallets;
begin
  if not public.has_permission('finance.records.write') then
    raise exception 'Permission denied to create mobile money wallets.';
  end if;
  if p_opening_balance is null or p_opening_balance < 0 then
    raise exception 'Opening balance cannot be negative.';
  end if;
  if p_account_number is null or length(trim(p_account_number)) = 0 then
    raise exception 'Account number is required.';
  end if;

  insert into public.mobile_money_wallets (provider, account_name, account_number, opening_balance, current_balance)
  values (trim(p_provider), trim(p_account_name), trim(p_account_number), round(p_opening_balance, 2), round(p_opening_balance, 2))
  returning * into v_row;

  return v_row;
end;
$$;

-- 4. Reconciliation: records the variance and sets the wallet balance to the actual figure in one transaction.
create or replace function public.reconcile_mobile_money_wallet(
  p_wallet_id bigint,
  p_actual_balance numeric,
  p_notes text default null
)
returns public.mobile_money_reconciliations
language plpgsql
security definer
set search_path = public
as $$
declare
  v_staff text;
  v_wallet public.mobile_money_wallets;
  v_row public.mobile_money_reconciliations;
begin
  if not public.has_permission('finance.records.write') then
    raise exception 'Permission denied to reconcile mobile money wallets.';
  end if;
  if p_actual_balance is null or p_actual_balance < 0 then
    raise exception 'Actual balance cannot be negative.';
  end if;

  select * into v_wallet from public.mobile_money_wallets where id = p_wallet_id for update;
  if not found then raise exception 'Wallet % not found.', p_wallet_id; end if;
  if not v_wallet.is_active then raise exception 'Wallet % is inactive.', p_wallet_id; end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;

  insert into public.mobile_money_reconciliations (wallet_id, system_balance, actual_balance, notes, reconciled_by)
  values (p_wallet_id, v_wallet.current_balance, round(p_actual_balance, 2), nullif(trim(coalesce(p_notes, '')), ''), coalesce(v_staff, 'Staff'))
  returning * into v_row;

  update public.mobile_money_wallets
     set current_balance = round(p_actual_balance, 2), last_reconciled_at = now()
   where id = p_wallet_id;

  return v_row;
end;
$$;

revoke all on function public.record_company_transaction(text,text,numeric,date,text,text) from public;
grant execute on function public.record_company_transaction(text,text,numeric,date,text,text) to authenticated;
revoke all on function public.create_mobile_money_wallet(text,text,text,numeric) from public;
grant execute on function public.create_mobile_money_wallet(text,text,text,numeric) to authenticated;
revoke all on function public.reconcile_mobile_money_wallet(bigint,numeric,text) from public;
grant execute on function public.reconcile_mobile_money_wallet(bigint,numeric,text) to authenticated;
