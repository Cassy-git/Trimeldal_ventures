-- Rollback for migration 045: restores the direct-write policies on enterprise money tables.
-- Use only if the RPC route must be withdrawn. This reinstates the unchecked direct-write behaviour.
-- Data-preservation risk: none. Rows are not removed; only functions, policies and grants change.

drop function if exists public.record_company_transaction(text,text,numeric,date,text,text);
drop function if exists public.create_mobile_money_wallet(text,text,text,numeric);
drop function if exists public.reconcile_mobile_money_wallet(bigint,numeric,text);

grant insert, update, delete on public.company_transactions to authenticated;
grant insert, update, delete on public.mobile_money_wallets to authenticated;
grant insert, update, delete on public.mobile_money_reconciliations to authenticated;

create policy "company_tx_write_leadership" on public.company_transactions for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));
create policy "mm_wallets_write_leadership" on public.mobile_money_wallets for all to authenticated
using (public.current_staff_role() in ('admin','manager','cashier'))
with check (public.current_staff_role() in ('admin','manager','cashier'));
create policy "mm_rec_write_staff" on public.mobile_money_reconciliations for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','cashier'));
