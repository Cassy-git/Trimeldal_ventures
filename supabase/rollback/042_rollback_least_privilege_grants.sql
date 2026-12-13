-- Rollback for 042_least_privilege_grants.sql.
-- Restores the Supabase default privileges that 042 removed: TRUNCATE for authenticated on public tables
-- (audit_log stays excluded, as it was before 042) and EXECUTE for PUBLIC on the trigger functions.
-- Rolling back re-opens the review findings; run it only for a controlled reversal.
-- Data-preservation risk: none. No rows or schema objects change.

do $$
declare
  t record;
begin
  for t in
    select tablename from pg_tables
    where schemaname = 'public' and tablename <> 'audit_log'
  loop
    execute format('grant truncate on public.%I to authenticated', t.tablename);
  end loop;
end $$;

grant execute on function public.assign_client_id() to public, anon, authenticated;
grant execute on function public.assign_loan_id() to public, anon, authenticated;
grant execute on function public.assign_management_request() to public, anon, authenticated;
grant execute on function public.assign_project_id() to public, anon, authenticated;
grant execute on function public.assign_receipt_no() to public, anon, authenticated;
grant execute on function public.bind_permission_grantor() to public, anon, authenticated;
grant execute on function public.block_audit_log_change() to public, anon, authenticated;
grant execute on function public.enforce_project_budget_permission() to public, anon, authenticated;
grant execute on function public.enforce_project_update_scope() to public, anon, authenticated;
grant execute on function public.guard_paid_expense() to public, anon, authenticated;
grant execute on function public.guard_project_actual_spend() to public, anon, authenticated;
grant execute on function public.notify_project_event() to public, anon, authenticated;
grant execute on function public.prevent_repayment_mutation() to public, anon, authenticated;
grant execute on function public.project_expense_fill_refs() to public, anon, authenticated;
grant execute on function public.supervisory_org_no_cycle() to public, anon, authenticated;
grant execute on function public.sync_project_progress() to public, anon, authenticated;
