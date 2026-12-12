-- 013: Lock down anonymous access (replaces the unapplied draft 012)
--
-- Incident: the three reporting views run with their owner's rights, so table RLS did not
-- apply to them, and anon held full privileges on them. On 2026-12-12 the public anon key
-- got HTTP 200 from v_loan_summary and v_interest_income while public.loans returned 401.
-- Every table policy is "TO authenticated" and the app signs in before reading data, so
-- anon needs no table, view or sequence access. No app code reads these views.

-- Views obey the caller's row-level security; anon gets nothing.
alter view public.v_loan_summary set (security_invoker = true);
alter view public.v_interest_income set (security_invoker = true);
alter view public.v_shareholder_summary set (security_invoker = true);
revoke all on public.v_loan_summary, public.v_interest_income, public.v_shareholder_summary from anon, public;

-- Audit log cannot be truncated from client roles (TRUNCATE ignores RLS and row triggers).
revoke truncate on public.audit_log from anon, authenticated;

-- Least privilege for anon on everything that exists today.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;

-- New objects stop being granted to anon automatically.
alter default privileges for role postgres in schema public revoke all on tables from anon;
alter default privileges for role postgres in schema public revoke all on sequences from anon;
