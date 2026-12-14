-- Rollback for migration 048: removes the organisation directory views and the confidential-read function,
-- and restores the org chart view as defined by migration 020.
-- Must run before any rollback of migrations 000-047 because the chart and directory depend on their columns.
-- Data-preservation risk: none for staff, positions or assignments. Audit rows are kept.
-- Removes the people.read_confidential grants and catalog entry added by 048.

drop view if exists public.v_unassigned_staff;
drop view if exists public.v_org_chart;
drop view if exists public.v_staff_directory;
drop function if exists public.get_staff_confidential(uuid);

create view public.v_org_chart
with (security_invoker = true) as
select
  p.id as position_id,
  p.title as position_title,
  o.id as supervisory_org_id,
  o.name as supervisory_org_name,
  p.department_id,
  p.reports_to_position_id,
  p.is_approver,
  c.staff_id,
  c.employee_no,
  c.full_name,
  c.kind as holder_kind,
  c.effective_start,
  c.effective_end,
  (c.assignment_id is null) as is_vacant
from public.positions p
join public.supervisory_orgs o on o.id = p.supervisory_org_id
left join public.v_current_staff_org c on c.position_id = p.id
where p.status = 'active' and o.status = 'active';

revoke all on public.v_org_chart from anon;
grant select on public.v_org_chart to authenticated;

delete from public.staff_permissions where permission_code = 'people.read_confidential';
delete from public.permission_catalog where code = 'people.read_confidential';
