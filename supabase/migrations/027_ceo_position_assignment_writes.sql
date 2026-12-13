-- 027: CEO may create and change position assignments (acting and substantive).
-- Admin write access from 019 stays in place; policies are permissive, so the two combine with OR.
-- Deactivated staff are excluded by the is_active check.

CREATE OR REPLACE FUNCTION private.is_ceo()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff s where s.user_id = (select auth.uid()) and s.role = 'ceo' and s.is_active);
$function$;

REVOKE ALL ON FUNCTION private.is_ceo() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_ceo() TO authenticated, service_role;

DROP POLICY IF EXISTS position_assignments_ceo_write ON public.position_assignments;
CREATE POLICY position_assignments_ceo_write ON public.position_assignments
  FOR ALL TO authenticated
  USING (private.is_ceo())
  WITH CHECK (private.is_ceo());
