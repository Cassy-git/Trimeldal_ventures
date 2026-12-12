-- ============================================================================
-- SUPPLEMENT to live-schema-2026-12-11.sql
-- trimeldal_ventures app -> Supabase project "trimeldal-loans" (ref ajcayoluzoythuguhifk)
-- Postgres 17. Exported 2026-12-12 via read-only catalog queries. No row data.
--
-- Fills the gaps the main snapshot listed: sequences, identity columns, the
-- private schema + functions, extensions, grants.
--
-- SUGGESTED APPLY ORDER (the main file is not ordered to run top to bottom):
--   1. Section 1 (extensions), 2 (private schema), 3 (standalone sequences)
--      -> sequences MUST exist before the tables: clients.id and loans.id
--         have defaults that call nextval('client_seq') / nextval('loan_seq').
--   2. Main snapshot: tables, constraints, indexes
--   3. Section 4 (identity columns)
--   4. Main snapshot: public functions (current_staff_role etc.)
--   5. Section 5 (private.is_admin / private.is_staff) -> needs public.staff
--      (SQL function bodies are checked at create time)
--   6. Main snapshot: policies, triggers, views
--   7. Section 6 (grants)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. EXTENSIONS (live)
-- ----------------------------------------------------------------------------
-- Live also has pg_stat_statements 1.11 (extensions), supabase_vault 0.3.2 (vault),
-- plpgsql 1.0 (pg_catalog). Only these two are plausibly needed by the app schema:
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;      -- 1.3
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;   -- 1.1

-- ----------------------------------------------------------------------------
-- 2. PRIVATE SCHEMA
-- Live ACL: postgres=UC, authenticated=U  (no anon, no service_role usage)
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA private FROM PUBLIC;
GRANT USAGE ON SCHEMA private TO authenticated;

-- ----------------------------------------------------------------------------
-- 3. STANDALONE SEQUENCES (10)
-- The other 21 sequences (<table>_id_seq) are created implicitly by the
-- identity columns in section 4. Do NOT create those by hand.
-- Unused-looking but live: project_id_seq (the trigger uses tri_proj_seq).
-- ----------------------------------------------------------------------------
CREATE SEQUENCE public.client_id_seq AS bigint START WITH 1001 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.client_seq AS bigint START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.loan_id_seq AS bigint START WITH 1001 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.loan_seq AS bigint START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.management_request_id_seq AS bigint START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.project_expense_ref_seq AS bigint START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.project_id_seq AS bigint START WITH 101 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.project_payment_ref_seq AS bigint START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.receipt_seq AS bigint START WITH 100001 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;
CREATE SEQUENCE public.tri_proj_seq AS bigint START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE;

-- ----------------------------------------------------------------------------
-- 4. IDENTITY COLUMNS (21): all "id", GENERATED ALWAYS, sequence start 1, step 1
-- Apply after the tables exist. Each creates <table>_id_seq owned by the column.
-- ----------------------------------------------------------------------------
ALTER TABLE public.assets_liabilities ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.audit_log ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.branches ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.cashbook_entries ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.client_communications ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.company_transactions ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.division_budgets ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.mobile_money_reconciliations ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.mobile_money_wallets ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_closure_requests ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_documents ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_expenses ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_notifications ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_stages ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_task_comments ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_tasks ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_template_documents ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.project_template_tasks ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.repayment_schedule ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.request_approval_rules ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE public.shareholder_transactions ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;

-- ----------------------------------------------------------------------------
-- 5. PRIVATE FUNCTIONS (exact live definitions)
-- Used by policies on public.policy and public.repayments. Both are
-- SECURITY DEFINER with an empty search_path, so they read public.staff
-- regardless of the caller's own access. Note: is_staff() does NOT check
-- staff.is_active (current_staff_role() does).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff s where s.user_id = (select auth.uid()) and s.role = 'admin');
$function$
;

CREATE OR REPLACE FUNCTION private.is_staff()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff s where s.user_id = (select auth.uid()));
$function$
;

-- Live execute ACL: postgres, authenticated, service_role (not anon, not PUBLIC)
REVOKE ALL ON FUNCTION private.is_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.is_staff() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_staff() TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 6. GRANTS (public schema)
-- Live schema ACL: usage to PUBLIC, anon, authenticated, service_role.
-- Live default privileges (roles postgres and supabase_admin, schema public):
--   tables:    arwdDxtm -> anon, authenticated, service_role
--   sequences: rwU      -> anon, authenticated, service_role
--   functions: X        -> anon, authenticated, service_role
-- Reproduced below as GRANT ALL + the exceptions seen in the live ACLs.
-- ----------------------------------------------------------------------------
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon, authenticated, service_role;

GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;      -- includes the 3 views
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;

-- Exceptions (live):
-- (a) No anon access at all on these 7 tables and 2 sequences:
REVOKE ALL ON public.clients, public.collateral, public.loans, public.policy,
              public.repayments, public.staff, public.targets FROM anon;
REVOKE ALL ON SEQUENCE public.client_seq, public.loan_seq FROM anon;
-- (b) audit_log: anon and authenticated keep SELECT, TRUNCATE, REFERENCES,
--     TRIGGER, MAINTAIN only (INSERT/UPDATE/DELETE revoked):
REVOKE INSERT, UPDATE, DELETE ON public.audit_log FROM anon, authenticated;
-- (c) RPC functions have no PUBLIC execute (explicit grants only):
REVOKE EXECUTE ON FUNCTION public.create_project_from_request(text, text, date) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.create_project_from_template(text, text, text, text, text, text, text, numeric, date) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.current_staff_role() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.decide_management_request(text, text, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.decide_project_closure(bigint, text, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.decide_project_expense(bigint, text, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.disburse_loan(text, text, text, date) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.mark_project_expense_paid(bigint, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.project_build_from_template(text, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.record_repayment(text, numeric, text, date) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.request_project_closure(text, jsonb, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.reverse_repayment(uuid, text) FROM PUBLIC;
-- Trigger functions (assign_*, check_repayment_limit, log_audit_event,
-- notify_project_event, prevent_repayment_mutation, project_expense_fill_refs,
-- sync_project_progress) keep the default PUBLIC execute, as live does.

-- ----------------------------------------------------------------------------
-- OBSERVATIONS FROM THIS EXPORT (for the DEC-001 notes, not part of the schema)
-- ----------------------------------------------------------------------------
-- 1. VIEWS BYPASS RLS FOR ANON (verify, then fix): v_loan_summary,
--    v_interest_income and v_shareholder_summary are owned by postgres, have no
--    security_invoker option, and anon holds full privileges on them. Views run
--    with the owner's rights, so anon can likely read loan, client name/phone and
--    shareholder data through them even though every table policy is
--    "TO authenticated". Suggested fix (NOT applied):
--      ALTER VIEW public.v_loan_summary SET (security_invoker = true);
--      ALTER VIEW public.v_interest_income SET (security_invoker = true);
--      ALTER VIEW public.v_shareholder_summary SET (security_invoker = true);
--      REVOKE ALL ON public.v_loan_summary, public.v_interest_income,
--                    public.v_shareholder_summary FROM anon;
-- 2. clients.id / loans.id DEFAULTS vs TRIGGERS: the defaults use client_seq /
--    loan_seq (ids like CL-0001 / TL-0001), while the BEFORE triggers use
--    client_id_seq / loan_id_seq (CL-2026-1001 / TVL-2026-1001) but only when id
--    is NULL or blank. Defaults fill id first, so the trigger formats apply only
--    if a caller passes id explicitly as null/''. Confirm which format is intended.
-- 3. audit_log: anon/authenticated still hold TRUNCATE (RLS does not govern
--    TRUNCATE). Not reachable through the REST API, but worth revoking.
-- 4. private.is_staff() ignores staff.is_active; current_staff_role() honours it.
--    Policies on public.repayments and public.policy therefore still admit
--    deactivated staff.
