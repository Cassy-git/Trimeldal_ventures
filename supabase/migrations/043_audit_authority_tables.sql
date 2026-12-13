-- 043: audit coverage for authority-control tables.
--
-- Review finding: positions, position_assignments, position_permissions, staff_permissions,
-- permission_catalog, supervisory_orgs and departments had no audit trigger. Admin can write the org
-- tables directly (019 *_admin_write policies), so those changes, which decide who holds approval
-- authority and which permissions exist, left no trail. This migration attaches the same generic
-- trg_audit_<table> trigger used elsewhere. Admin's access is unchanged.
--
-- Data-preservation risk: none. Triggers only write new audit_log rows. Existing rows are untouched.
-- Rollback: supabase/rollback/043_rollback_audit_authority_tables.sql drops only these triggers.
-- Audit rows already written are kept by design (audit_log is append-only).

-- Drop-then-create keeps this idempotent on reapply after a rollback that did not remove these triggers
-- (same pattern as 037 and the 001-007 audit loops).
drop trigger if exists trg_audit_positions on public.positions;
create trigger trg_audit_positions after insert or update or delete on public.positions
  for each row execute function public.log_audit_event();
drop trigger if exists trg_audit_position_assignments on public.position_assignments;
create trigger trg_audit_position_assignments after insert or update or delete on public.position_assignments
  for each row execute function public.log_audit_event();
drop trigger if exists trg_audit_position_permissions on public.position_permissions;
create trigger trg_audit_position_permissions after insert or update or delete on public.position_permissions
  for each row execute function public.log_audit_event();
drop trigger if exists trg_audit_staff_permissions on public.staff_permissions;
create trigger trg_audit_staff_permissions after insert or update or delete on public.staff_permissions
  for each row execute function public.log_audit_event();
drop trigger if exists trg_audit_permission_catalog on public.permission_catalog;
create trigger trg_audit_permission_catalog after insert or update or delete on public.permission_catalog
  for each row execute function public.log_audit_event();
drop trigger if exists trg_audit_supervisory_orgs on public.supervisory_orgs;
create trigger trg_audit_supervisory_orgs after insert or update or delete on public.supervisory_orgs
  for each row execute function public.log_audit_event();
drop trigger if exists trg_audit_departments on public.departments;
create trigger trg_audit_departments after insert or update or delete on public.departments
  for each row execute function public.log_audit_event();
