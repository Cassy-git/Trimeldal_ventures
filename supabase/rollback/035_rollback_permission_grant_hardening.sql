-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/035_permission_grant_hardening.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Restores the state left by 034. Run in reverse order (035, 034, 033, 032, 031),
-- inside one transaction (psql -1).
--
-- Effect: reopens findings V5-V8 of the technical review:
--   V5 the budget guard regains the active-admin exemption (D-06 bypass);
--   V6 budget holders outside leadership roles lose the update path;
--   V7 granted_by is no longer bound to the signed-in staff member;
--   V8 grant tables become readable by every authenticated user again.
-- Do not run against production without separate owner authorisation.
-- ---------------------------------------------------------------------------

-- 1. Budget guard back to the 034 body (includes the active-admin exemption).
create or replace function public.enforce_project_budget_permission()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' and new.budget is not distinct from old.budget then
    return new;
  end if;
  if tg_op = 'INSERT' and coalesce(new.budget, 0) = 0 then
    return new;
  end if;
  if auth.uid() is null
     and coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') = '' then
    return new;
  end if;
  if public.has_permission('projects.edit_budget') then
    return new;
  end if;
  if exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin') then
    return new;
  end if;
  raise exception 'Changing a project budget needs the projects.edit_budget permission'
    using errcode = '42501';
end $$;

-- 2. Update policy back to the 034 body (role check only).
drop policy if exists "projects_update_leadership" on public.projects;
create policy "projects_update_leadership" on public.projects for update to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

-- 3. Remove the scope guard added by 035.
drop trigger if exists projects_update_scope on public.projects;
drop function if exists public.enforce_project_update_scope();

-- 4. Remove the grantor binding added by 035.
drop trigger if exists position_permissions_bind_grantor on public.position_permissions;
drop trigger if exists staff_permissions_bind_grantor on public.staff_permissions;
drop function if exists public.bind_permission_grantor();

-- 5. Restore the 031 grant-table read policies (readable by every authenticated user).
drop policy if exists position_permissions_read on public.position_permissions;
create policy position_permissions_read on public.position_permissions
  for select to authenticated using (true);

drop policy if exists staff_permissions_read on public.staff_permissions;
create policy staff_permissions_read on public.staff_permissions
  for select to authenticated using (true);

-- 6. Remove the seat helper added by 035.
drop function if exists public.holds_current_seat(uuid);
