-- ---------------------------------------------------------------------------
-- Phase 2 technical review remediation, medium findings V5-V8.
--
-- V5: D-06 recommendation is no admin bypass of business rules. Budget changes need
--     projects.edit_budget (a seat or a dated grant). The admin exemption is removed.
--     Platform administration (staff, approval_rules) is unchanged.
-- V6: a projects.edit_budget holder who is not a leadership role can now reach the
--     project UPDATE policy, but may change only the budget column.
-- V7: granted_by on seat and individual grants must be the signed-in staff member and
--     cannot be changed after insert. Owner and migration sessions (no auth.uid) are not bound.
-- V8: permission grants are visible only to admins, to the holder of the seat, and to the
--     individual the grant is for. The full authority map is no longer readable by everyone.
-- ---------------------------------------------------------------------------

-- V5: budget guard without the admin exemption (D-06: no bypass).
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
  -- Direct database-owner session: no API role in the JWT claims (migrations, SQL editor).
  if auth.uid() is null
     and coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') = '' then
    return new;
  end if;
  if public.has_permission('projects.edit_budget') then
    return new;
  end if;
  raise exception 'Changing a project budget needs the projects.edit_budget permission'
    using errcode = '42501';
end $$;

-- V6: budget holders outside the leadership roles reach the UPDATE policy.
drop policy if exists "projects_update_leadership" on public.projects;
create policy "projects_update_leadership" on public.projects for update to authenticated
using (
  public.current_staff_role() in ('admin','manager','loan_officer')
  or public.has_permission('projects.edit_budget')
)
with check (
  public.current_staff_role() in ('admin','manager','loan_officer')
  or public.has_permission('projects.edit_budget')
);

-- V6: those callers may change only the budget (updated_at is excluded because it is a side effect).
create or replace function public.enforce_project_update_scope()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return new;
  end if;
  -- Controlled spend path: mark_project_expense_paid (010/016) sets this marker and is gated by its own role checks.
  if coalesce(current_setting('app.spend_writer', true), '') = 'mark_project_expense_paid' then
    return new;
  end if;
  if public.current_staff_role() in ('admin','manager','loan_officer') then
    return new;
  end if;
  if (to_jsonb(new) - 'budget' - 'updated_at') is distinct from (to_jsonb(old) - 'budget' - 'updated_at') then
    raise exception 'With projects.edit_budget only the project budget can be changed'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists projects_update_scope on public.projects;
create trigger projects_update_scope
  before update on public.projects
  for each row execute function public.enforce_project_update_scope();

-- V7: bind granted_by to the signed-in staff member.
create or replace function public.bind_permission_grantor()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.granted_by is distinct from old.granted_by then
    raise exception 'granted_by cannot be changed' using errcode = '42501';
  end if;
  if new.granted_by is distinct from public.current_staff_id() then
    raise exception 'granted_by must be the signed-in staff member' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists position_permissions_bind_grantor on public.position_permissions;
create trigger position_permissions_bind_grantor
  before insert or update on public.position_permissions
  for each row execute function public.bind_permission_grantor();

drop trigger if exists staff_permissions_bind_grantor on public.staff_permissions;
create trigger staff_permissions_bind_grantor
  before insert or update on public.staff_permissions
  for each row execute function public.bind_permission_grantor();

-- V8: restrict grant visibility. Writes stay admin-only (031).
create or replace function public.holds_current_seat(p_position_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.position_assignments pa
    where pa.position_id = p_position_id
      and pa.staff_id = public.current_staff_id()
      and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
  )
$$;

revoke all on function public.holds_current_seat(uuid) from public, anon;
grant execute on function public.holds_current_seat(uuid) to authenticated;

drop policy if exists position_permissions_read on public.position_permissions;
create policy position_permissions_read on public.position_permissions
  for select to authenticated
  using (public.current_staff_role() = 'admin' or public.holds_current_seat(position_id));

drop policy if exists staff_permissions_read on public.staff_permissions;
create policy staff_permissions_read on public.staff_permissions
  for select to authenticated
  using (public.current_staff_role() = 'admin' or staff_id = public.current_staff_id());
