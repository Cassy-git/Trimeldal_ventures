-- 015: anon must not execute functions in public (DEC-003). Not yet applied to live.
-- Live default privileges grant EXECUTE on every new public function to anon, and
-- project_build_from_template (SECURITY DEFINER, no role guard) was confirmed callable by anon.
-- Signed-in users keep their grants, except on project_build_from_template, which is only
-- called from other SECURITY DEFINER functions (007) and never from the app.

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon;

REVOKE EXECUTE ON FUNCTION public.project_build_from_template(text, text) FROM PUBLIC, authenticated;

-- Granted to PUBLIC by default; keep it for signed-in users, whose audit triggers call it.
REVOKE EXECUTE ON FUNCTION public.audit_request_ip() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.audit_request_ip() TO authenticated, service_role;
