-- 012: Close anonymous access to reporting views and audit_log TRUNCATE
--
-- The views v_loan_summary, v_interest_income and v_shareholder_summary run with their
-- owner's rights, so table RLS does not apply to them. Live grants gave anon full privileges
-- on them, which let anyone holding the public anon key read them (confirmed 2026-12-12:
-- the anon key got 200 on the loan and interest views, 401 on public.loans).
-- The app only reads them after sign-in, so anon never needs access.
-- security_invoker is deliberately not set here: it would apply table RLS to signed-in roles
-- and change what loan officers see. Decide that separately (DECISIONS.md).
--
-- audit_log: TRUNCATE ignores RLS and row triggers, so it is revoked from client roles.

revoke all on public.v_loan_summary, public.v_interest_income, public.v_shareholder_summary
  from anon, public;
grant select on public.v_loan_summary, public.v_interest_income, public.v_shareholder_summary
  to authenticated, service_role;

revoke truncate on public.audit_log from anon, authenticated;
