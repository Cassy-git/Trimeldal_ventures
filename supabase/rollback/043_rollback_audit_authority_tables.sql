-- Rollback for 043_audit_authority_tables.sql.
-- Drops only the audit triggers that 043 added. No table, row, policy or audit_log entry is changed.
-- After rollback these tables are no longer audited; use only for a controlled reversal.

drop trigger if exists trg_audit_positions on public.positions;
drop trigger if exists trg_audit_position_assignments on public.position_assignments;
drop trigger if exists trg_audit_position_permissions on public.position_permissions;
drop trigger if exists trg_audit_staff_permissions on public.staff_permissions;
drop trigger if exists trg_audit_permission_catalog on public.permission_catalog;
drop trigger if exists trg_audit_supervisory_orgs on public.supervisory_orgs;
drop trigger if exists trg_audit_departments on public.departments;
