-- 014: private.is_staff() / private.is_admin() must ignore deactivated staff.
-- Before this, a staff row with is_active = false still passed every policy
-- that calls these helpers (repayments, policy, ...). See DECISIONS.md finding 4.
-- On live the private schema and both functions already exist; CREATE OR REPLACE keeps
-- their grants. The schema/grants below only matter when building from empty.

CREATE SCHEMA IF NOT EXISTS private;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff s where s.user_id = (select auth.uid()) and s.role = 'admin' and s.is_active);
$function$;

CREATE OR REPLACE FUNCTION private.is_staff()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff s where s.user_id = (select auth.uid()) and s.is_active);
$function$;

REVOKE ALL ON FUNCTION private.is_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.is_staff() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_staff() TO authenticated, service_role;
