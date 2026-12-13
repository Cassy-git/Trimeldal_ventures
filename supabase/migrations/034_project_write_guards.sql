-- ---------------------------------------------------------------------------
-- Phase 2 technical review remediation (high-severity findings V1-V4).
--
-- V1/V3: a budget set on INSERT (including via create_project_from_template and
--        create_project_from_request) now needs projects.edit_budget, like UPDATE (D-01).
-- V2:    projects_write_leadership was FOR ALL, which allowed DELETE by loan officers.
--        Insert and update stay with leadership roles; delete is admin-only.
-- V4:    the budget guard no longer trusts every session without auth.uid(). Only a
--        direct database-owner session (no API role in the JWT claims: migrations, SQL
--        editor) is exempt. service_role and other API roles are checked like anyone else.
-- ---------------------------------------------------------------------------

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
  -- Direct database-owner session: no API role in the JWT claims. API callers always carry a role.
  if auth.uid() is null
     and coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') = '' then
    return new;
  end if;
  if public.has_permission('projects.edit_budget') then
    return new;
  end if;
  -- Active admins keep budget rights until management decides D-06 (open item in the technical review).
  if exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin') then
    return new;
  end if;
  raise exception 'Changing a project budget needs the projects.edit_budget permission'
    using errcode = '42501';
end $$;

drop trigger if exists projects_budget_permission on public.projects;
create trigger projects_budget_permission
  before insert or update on public.projects
  for each row execute function public.enforce_project_budget_permission();

-- V2: split the FOR ALL policy so DELETE is restricted to admins.
drop policy if exists "projects_write_leadership" on public.projects;

create policy "projects_insert_leadership" on public.projects for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "projects_update_leadership" on public.projects for update to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "projects_delete_admin" on public.projects for delete to authenticated
using (public.current_staff_role() = 'admin');
