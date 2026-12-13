-- 042: least-privilege grant fixes found in the Phase 4 Step 3 security review.
--
-- 1. TRUNCATE bypasses row level security. Supabase default privileges give `authenticated`
--    TRUNCATE on every public table, so any signed-in user could empty loans, staff, projects or
--    delegations. No application code uses TRUNCATE; remove it from anon and authenticated.
--    audit_log is excluded because 013/001 already revoke every write privilege there.
-- 2. Trigger-only functions were executable by PUBLIC (and therefore anon and authenticated) through
--    default privileges. Trigger functions cannot be used as RPCs, but direct execution should not be
--    possible at all. Trigger firing does not depend on the caller's EXECUTE privilege, so behaviour is
--    unchanged.
--
-- Data-preservation risk: none. Only privileges are removed; no rows or schema objects change.
-- Rollback: supabase/rollback/042_rollback_least_privilege_grants.sql restores the previous grants.

do $$
declare
  t record;
begin
  for t in
    select tablename from pg_tables
    where schemaname = 'public' and tablename <> 'audit_log'
  loop
    execute format('revoke truncate on public.%I from public, anon, authenticated', t.tablename);
  end loop;
end $$;

revoke all on function public.assign_client_id() from public, anon, authenticated;
revoke all on function public.assign_loan_id() from public, anon, authenticated;
revoke all on function public.assign_management_request() from public, anon, authenticated;
revoke all on function public.assign_project_id() from public, anon, authenticated;
revoke all on function public.assign_receipt_no() from public, anon, authenticated;
revoke all on function public.bind_permission_grantor() from public, anon, authenticated;
revoke all on function public.block_audit_log_change() from public, anon, authenticated;
revoke all on function public.enforce_project_budget_permission() from public, anon, authenticated;
revoke all on function public.enforce_project_update_scope() from public, anon, authenticated;
revoke all on function public.guard_paid_expense() from public, anon, authenticated;
revoke all on function public.guard_project_actual_spend() from public, anon, authenticated;
revoke all on function public.notify_project_event() from public, anon, authenticated;
revoke all on function public.prevent_repayment_mutation() from public, anon, authenticated;
revoke all on function public.project_expense_fill_refs() from public, anon, authenticated;
revoke all on function public.supervisory_org_no_cycle() from public, anon, authenticated;
revoke all on function public.sync_project_progress() from public, anon, authenticated;
