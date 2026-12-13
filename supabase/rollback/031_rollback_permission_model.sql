-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/031_permission_model.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Restores the pre-031 state (run 032 rollback first).
--
-- Removes the permission catalogue, seat/individual grants, the has_permission
-- helpers and the budget guard. Restores staff_role_check to the 020 list.
--
-- Guards (both raise an exception, the whole rollback is then aborted):
--   * any staff row with role 'staff' must be reassigned first (never automatic);
--   * grant rows in position_permissions or staff_permissions are deleted only
--     when tvl.confirm_rollback_data_loss is 'on'.
-- Do not run against production without separate owner authorisation.
-- ---------------------------------------------------------------------------

do $$
begin
  if exists (select 1 from public.staff where role = 'staff') then
    raise exception 'Staff with platform role "staff" exist. Reassign them before rolling back 031.';
  end if;
  if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on'
     and (exists (select 1 from public.position_permissions) or exists (select 1 from public.staff_permissions)) then
    raise exception 'Permission grants exist and would be deleted. Set tvl.confirm_rollback_data_loss = on to proceed.';
  end if;
end $$;

-- 1. Budget guard (introduced by 031) and its trigger.
drop trigger if exists projects_budget_permission on public.projects;
drop function if exists public.enforce_project_budget_permission();

-- 2. Grant tables: policies, then tables (position_permissions references permission_catalog).
drop policy if exists position_permissions_read on public.position_permissions;
drop policy if exists position_permissions_admin_write on public.position_permissions;
drop policy if exists staff_permissions_read on public.staff_permissions;
drop policy if exists staff_permissions_admin_write on public.staff_permissions;
drop table if exists public.staff_permissions;
drop table if exists public.position_permissions;
drop table if exists public.permission_catalog;

-- 3. Helpers.
drop function if exists public.has_permission(text);
drop function if exists public.current_position_id();
drop function if exists public.current_staff_id();

-- 4. Platform role check back to the 020 list (no 'staff').
alter table public.staff drop constraint if exists staff_role_check;
alter table public.staff add constraint staff_role_check
  check (role in ('ceo','admin','manager','loan_officer','cashier','client'));
