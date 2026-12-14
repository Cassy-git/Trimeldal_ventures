-- ---------------------------------------------------------------------------
-- 051: employee profile and Unassigned access rules (permission-based, enforced in the database).
--
-- 1. Confidential staff columns are no longer readable by any authenticated user through the table.
--    Staff RLS (001) lets admin and manager read every row; column privileges are the only way to
--    hide columns from those roles. Restricted values are read only through get_staff_confidential(),
--    which requires people.read_confidential and writes an audit row on every call.
-- 2. Unassigned staff are visible only to people.view_unassigned.
-- 3. Profile edits go through update_staff_profile(): own record, or any record with people.edit_profile.
-- 4. Assignments are written only by holders of org.manage_appointments (existing permission, reused as
--    people.manage_assignments). The role-based write policies from 019 (admin) and 027 (CEO) are replaced.
-- No existing rows are changed.
-- ---------------------------------------------------------------------------

-- 1. Permission catalogue: new codes only. people.read_confidential already exists (048).
insert into public.permission_catalog (code, description) values
  ('people.read_summary', 'View employee summary: name, employee number, title, department, division, reporting manager, status'),
  ('people.read_job', 'View employee job information: position, job title, work contact details'),
  ('people.edit_profile', 'Edit another employee''s profile fields (contact, address, emergency contact, personal details)'),
  ('people.view_unassigned', 'View the Unassigned employees list')
on conflict (code) do nothing;

-- 2. Restricted staff columns: the table-level SELECT grant must be removed first, because a column-level
--    REVOKE does not override it. Authenticated users then get SELECT on every other column only.
revoke select on public.staff from anon, authenticated;
grant select (user_id, full_name, role, created_at, is_active, branch, updated_at, pref_name, title,
              work_phone, work_email, work_address, staff_id, employee_no, status, status_reason,
              status_changed_at, status_changed_by)
  on public.staff to authenticated;

-- 3. Restricted information, permission-gated, audited on every read.
create or replace function public.get_staff_confidential(p_staff uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_own boolean := private.is_staff() and public.current_staff_id() = p_staff;
  v_allowed boolean := v_own or (private.is_staff() and public.has_permission('people.read_confidential'));
  v_result jsonb;
begin
  insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role)
  values ('staff_confidential', p_staff::text, 'INSERT',
          jsonb_build_object('outcome', case when v_allowed then 'GRANTED' else 'DENIED' end, 'own_record', v_own),
          auth.uid(), public.current_staff_role());

  if not v_allowed then
    return jsonb_build_object('denied', true, 'reason', 'people.read_confidential required');
  end if;

  select jsonb_build_object(
    'staff_id', s.staff_id,
    'email', s.email,
    'dob', s.dob,
    'gender', s.gender,
    'nationality', s.nationality,
    'phone', s.phone,
    'address', s.address,
    'em_name', s.em_name,
    'em_rel', s.em_rel,
    'em_phone', s.em_phone)
  into v_result
  from public.staff s
  where s.staff_id = p_staff;

  return coalesce(v_result, jsonb_build_object('denied', false, 'reason', 'not found'));
end;
$$;

revoke all on function public.get_staff_confidential(uuid) from public, anon;
grant execute on function public.get_staff_confidential(uuid) to authenticated;

-- 4. The caller's people permissions, for the interface only. The database still enforces each one.
create or replace function public.my_people_access()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'read_summary', public.has_permission('people.read_summary'),
    'read_job', public.has_permission('people.read_job'),
    'read_confidential', public.has_permission('people.read_confidential'),
    'edit_profile', public.has_permission('people.edit_profile'),
    'view_unassigned', public.has_permission('people.view_unassigned'),
    'manage_assignments', public.has_permission('org.manage_appointments'),
    'staff_id', public.current_staff_id())
$$;

revoke all on function public.my_people_access() from public, anon;
grant execute on function public.my_people_access() to authenticated;

-- 5. Unassigned list: gated by people.view_unassigned.
create or replace view public.v_unassigned_staff
with (security_invoker = true) as
select d.staff_id, d.employee_no, d.full_name, d.branch, d.work_email, d.work_phone
from public.v_staff_directory d
where public.has_permission('people.view_unassigned')
  and not exists (
    select 1
    from public.position_assignments pa
    join public.positions p on p.id = pa.position_id and p.status = 'active'
    join public.supervisory_orgs o on o.id = p.supervisory_org_id and o.status = 'active'
    where pa.staff_id = d.staff_id
      and pa.effective_start <= current_date
      and (pa.effective_end is null or pa.effective_end >= current_date)
  );

revoke all on public.v_unassigned_staff from anon;
grant select on public.v_unassigned_staff to authenticated;

-- 6. Profile edits. An employee may edit their own record; editing another employee requires people.edit_profile.
-- Returns {denied: true} instead of raising, so the denial audit row is kept (a raised error would roll it back).
drop function if exists public.update_staff_profile(uuid, jsonb);
create function public.update_staff_profile(p_staff uuid, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (private.is_staff() and (public.current_staff_id() = p_staff or public.has_permission('people.edit_profile'))) then
    insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role)
    values ('staff_profile', p_staff::text, 'UPDATE', jsonb_build_object('outcome', 'DENIED'),
            auth.uid(), public.current_staff_role());
    return jsonb_build_object('denied', true, 'message', 'people.edit_profile required');
  end if;

  update public.staff s set
    email = case when p_patch ? 'email' then p_patch->>'email' else s.email end,
    phone = case when p_patch ? 'phone' then p_patch->>'phone' else s.phone end,
    address = case when p_patch ? 'address' then p_patch->>'address' else s.address end,
    dob = case when p_patch ? 'dob' then (p_patch->>'dob')::date else s.dob end,
    gender = case when p_patch ? 'gender' then p_patch->>'gender' else s.gender end,
    nationality = case when p_patch ? 'nationality' then p_patch->>'nationality' else s.nationality end,
    em_name = case when p_patch ? 'em_name' then p_patch->>'em_name' else s.em_name end,
    em_rel = case when p_patch ? 'em_rel' then p_patch->>'em_rel' else s.em_rel end,
    em_phone = case when p_patch ? 'em_phone' then p_patch->>'em_phone' else s.em_phone end,
    pref_name = case when p_patch ? 'pref_name' then p_patch->>'pref_name' else s.pref_name end,
    work_phone = case when p_patch ? 'work_phone' then p_patch->>'work_phone' else s.work_phone end,
    work_email = case when p_patch ? 'work_email' then p_patch->>'work_email' else s.work_email end,
    work_address = case when p_patch ? 'work_address' then p_patch->>'work_address' else s.work_address end
  where s.staff_id = p_staff;

  if not found then
    return jsonb_build_object('denied', false, 'message', 'staff record not found');
  end if;

  insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role)
  values ('staff_profile', p_staff::text, 'UPDATE', jsonb_build_object('outcome', 'GRANTED', 'fields', (select jsonb_agg(k) from jsonb_object_keys(p_patch) k)),
          auth.uid(), public.current_staff_role());

  return jsonb_build_object('denied', false);
end;
$$;

revoke all on function public.update_staff_profile(uuid, jsonb) from public, anon;
grant execute on function public.update_staff_profile(uuid, jsonb) to authenticated;

-- 7. Assignment writes: org.manage_appointments only. Replaces the admin-role (019) and CEO-role (027) write policies.
drop policy if exists position_assignments_admin_write on public.position_assignments;
drop policy if exists position_assignments_ceo_write on public.position_assignments;
drop policy if exists position_assignments_permission_write on public.position_assignments;
create policy position_assignments_permission_write on public.position_assignments
  for all to authenticated
  using (public.has_permission('org.manage_appointments'))
  with check (public.has_permission('org.manage_appointments'));

-- Functions that place or end an employee in a seat. Both require org.manage_appointments and rely on the
-- table constraints and triggers (single substantive holder, 90-day acting limit, no self-authorised acting).
create or replace function public.assign_staff_to_position(
  p_staff uuid, p_position uuid, p_kind text, p_start date, p_end date default null,
  p_authorised_by uuid default null, p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if not public.has_permission('org.manage_appointments') then
    raise exception 'org.manage_appointments required' using errcode = '42501';
  end if;

  insert into public.position_assignments
    (position_id, staff_id, kind, effective_start, effective_end, authorised_by, reason)
  values
    (p_position, p_staff, p_kind, coalesce(p_start, current_date), p_end,
     case when p_kind = 'acting' then coalesce(p_authorised_by, public.current_staff_id()) else p_authorised_by end,
     p_reason)
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.assign_staff_to_position(uuid, uuid, text, date, date, uuid, text) from public, anon;
grant execute on function public.assign_staff_to_position(uuid, uuid, text, date, date, uuid, text) to authenticated;

create or replace function public.end_staff_assignment(p_assignment uuid, p_end date)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('org.manage_appointments') then
    raise exception 'org.manage_appointments required' using errcode = '42501';
  end if;

  update public.position_assignments
     set effective_end = p_end
   where id = p_assignment
     and (effective_end is null or effective_end > p_end);

  if not found then
    raise exception 'assignment not found or already ended' using errcode = 'P0002';
  end if;
end;
$$;

revoke all on function public.end_staff_assignment(uuid, date) from public, anon;
grant execute on function public.end_staff_assignment(uuid, date) to authenticated;
