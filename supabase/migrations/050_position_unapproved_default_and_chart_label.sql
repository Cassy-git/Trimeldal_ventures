-- 050: new positions start unapproved, and the organisation chart shows unapproved seats with their status.
-- Authority is unchanged: positions.status is derived (active only when approved and active, see 049), and the
-- authority views and functions (019 v_current_staff_org, 028, 031, 037, 041) filter on it, so an unapproved seat
-- grants no permissions, financial authority or approval authority. Existing rows keep their approval_status.

alter table public.positions
  alter column approval_status set default 'unapproved';

-- Chart: every active-lifecycle seat is shown. approval_status tells the front end whether the seat is operational.
-- Same columns and order as 048; the two new columns are appended.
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
  dv.name as division_name,
  p.approval_status,
  p.lifecycle_status
from public.positions p
join public.supervisory_orgs o on o.id = p.supervisory_org_id
left join current_holders h on h.position_id = p.id
left join public.departments dep on dep.id = p.department_id
left join public.divisions dv on dv.id = p.division_id
where p.lifecycle_status = 'active' and o.status = 'active';

revoke all on public.v_org_chart from anon;
grant select on public.v_org_chart to authenticated;
revoke insert, update, delete, truncate, references, trigger on public.v_org_chart from authenticated;
