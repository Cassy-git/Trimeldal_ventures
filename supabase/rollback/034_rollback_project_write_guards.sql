-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/034_project_write_guards.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Restores the state left by 033 (run 035 rollback first).
--
-- Effect: reopens V1-V4:
--   V1/V3 a budget set on INSERT no longer needs projects.edit_budget;
--   V2    projects_write_leadership (FOR ALL) is restored, so loan officers can DELETE;
--   V4    the budget guard again trusts every session without auth.uid().
-- Do not run against production without separate owner authorisation.
-- ---------------------------------------------------------------------------

-- 1. Budget guard back to the 031 body (UPDATE only, no INSERT check).
create or replace function public.enforce_project_budget_permission()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.budget is distinct from old.budget then
    if auth.uid() is null then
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
  end if;
  return new;
end $$;

drop trigger if exists projects_budget_permission on public.projects;
create trigger projects_budget_permission
  before update on public.projects
  for each row execute function public.enforce_project_budget_permission();

-- 2. Replace the split policies with the 003 FOR ALL policy.
drop policy if exists "projects_delete_admin" on public.projects;
drop policy if exists "projects_update_leadership" on public.projects;
drop policy if exists "projects_insert_leadership" on public.projects;

create policy "projects_write_leadership" on public.projects for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));
