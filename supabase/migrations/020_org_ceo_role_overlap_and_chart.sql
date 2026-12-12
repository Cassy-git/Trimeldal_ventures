-- 020: CEO role, no overlapping acting appointments on one seat, and the org chart view.
-- Acting appointments stay admin-written for now; the separate approver is not yet named,
-- so no acting CEO appointment can be recorded until one is confirmed.

-- The CEO is a role of its own, so "CEO-only" rules can be enforced later.
alter table public.staff drop constraint if exists staff_role_check;
alter table public.staff add constraint staff_role_check
  check (role in ('ceo', 'admin', 'manager', 'loan_officer', 'cashier', 'client'));

-- Two acting appointments on the same seat may not overlap in time.
-- Overlap is checked per seat, not per person, because the approved plan has one person
-- holding three different acting seats over the same 90 days.
create or replace function public.position_acting_no_overlap()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.kind = 'acting' and exists (
    select 1
    from public.position_assignments o
    where o.position_id = new.position_id
      and o.kind = 'acting'
      and o.id <> new.id
      and o.effective_start <= coalesce(new.effective_end, date '9999-12-31')
      and coalesce(o.effective_end, date '9999-12-31') >= new.effective_start
  ) then
    raise exception 'acting appointment overlaps another acting appointment for the same seat'
      using errcode = '23P01';
  end if;
  return new;
end;
$$;

drop trigger if exists position_acting_no_overlap on public.position_assignments;
create trigger position_acting_no_overlap
  before insert or update on public.position_assignments
  for each row execute function public.position_acting_no_overlap();

revoke all on function public.position_acting_no_overlap() from public, anon, authenticated;

-- The org chart: every active seat, including vacant ones (is_vacant = true).
-- A seat with both a substantive and an acting holder appears once per holder.
create or replace view public.v_org_chart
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
