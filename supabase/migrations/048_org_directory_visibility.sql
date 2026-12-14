-- ---------------------------------------------------------------------------
-- 048: organisation visibility model.
-- All active employees see names, positions, departments, divisions, reporting
-- lines, vacancies and unassigned staff. Restricted employee data is only
-- readable through get_staff_confidential(), which requires the
-- people.read_confidential permission and always writes an audit row.
-- No grant on public.staff is widened; staff RLS is unchanged.
-- ---------------------------------------------------------------------------

-- 1. Permission for restricted employee information (no existing HR permission covers it).
insert into public.permission_catalog (code, description) values
  ('people.read_confidential', 'Read restricted employee information (personal contact, address, date of birth, emergency contact)')
on conflict (code) do nothing;

-- 2. Directory: approved fields only, active employees only.
-- Owned by the migration role so it can read names that staff RLS hides from ordinary users.
-- security_barrier + the private.is_staff() guard keep it closed to anyone who is not an active employee.
create or replace view public.v_staff_directory
with (security_barrier = true) as
select s.staff_id, s.employee_no, s.full_name, s.branch, s.work_email, s.work_phone
from public.staff s
where private.is_staff()
  and s.is_active
  and s.status = 'active';

revoke all on public.v_staff_directory from anon;
grant select on public.v_staff_directory to authenticated;

-- 3. Organisation chart: same seats, same reporting lines, same substantive/acting rows.
-- Holder names now come from the directory, so holders are visible to every active employee.
-- New columns are appended so the existing column order is preserved.
create or replace view public.v_org_chart
with (security_invoker = true) as
with current_holders as (
  select pa.id as assignment_id, pa.kind, pa.staff_id, pa.position_id, pa.effective_start, pa.effective_end,
         d.employee_no, d.full_name
  from public.position_assignments pa
  join public.v_staff_directory d on d.staff_id = pa.staff_id
  where pa.effective_start <= current_date
    and (pa.effective_end is null or pa.effective_end >= current_date)
)
select
  p.id as position_id,
  p.title as position_title,
  o.id as supervisory_org_id,
  o.name as supervisory_org_name,
  p.department_id,
  p.reports_to_position_id,
  p.is_approver,
  h.staff_id,
  h.employee_no,
  h.full_name,
  h.kind as holder_kind,
  h.effective_start,
  h.effective_end,
  (h.assignment_id is null) as is_vacant,
  dep.name as department_name,
  p.division_id,
  dv.name as division_name
from public.positions p
join public.supervisory_orgs o on o.id = p.supervisory_org_id
left join current_holders h on h.position_id = p.id
left join public.departments dep on dep.id = p.department_id
left join public.divisions dv on dv.id = p.division_id
where p.status = 'active' and o.status = 'active';

revoke all on public.v_org_chart from anon;
grant select on public.v_org_chart to authenticated;
revoke insert, update, delete, truncate, references, trigger on public.v_org_chart from authenticated;

-- 4. Unassigned: active employees with no current seat (substantive or acting). No artificial positions.
create or replace view public.v_unassigned_staff
with (security_invoker = true) as
select d.staff_id, d.employee_no, d.full_name, d.branch, d.work_email, d.work_phone
from public.v_staff_directory d
where not exists (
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

-- 5. Restricted employee information (personal contact, address, date of birth, emergency contact).
-- Returns jsonb rather than raising, so the denial audit row is kept.
create or replace function public.get_staff_confidential(p_staff uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_allowed boolean := private.is_staff() and public.has_permission('people.read_confidential');
  v_result jsonb;
begin
  insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role, entity_type, actor_staff_id)
  values ('staff_confidential', p_staff::text, 'INSERT',
          jsonb_build_object('outcome', case when v_allowed then 'GRANTED' else 'DENIED' end),
          auth.uid(), public.current_staff_role(), 'staff_confidential', public.current_staff_id());

  if not v_allowed then
    return jsonb_build_object('denied', true, 'reason', 'people.read_confidential required');
  end if;

  select jsonb_build_object(
    'staff_id', s.staff_id,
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
