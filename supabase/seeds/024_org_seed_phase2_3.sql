-- 024: organisation seed for plan phases 2 and 3 (DEC-006). Data only, not a schema migration.
-- Run once against live after management approval. Ids are preserved; no rows are deleted.
begin;

-- 1. Departments (plan 3.1).
insert into public.departments (name) values
  ('Business Development'), ('Business Operations'), ('Technology'),
  ('Financial Services'), ('Insurance'), ('Mobile Money Operations'),
  ('Estate Management'), ('Agriculture')
on conflict (name) do nothing;

-- 2. Rename existing supervisory orgs to the plan's department names.
update public.supervisory_orgs set name = 'Business Operations' where name = 'Operations';
update public.supervisory_orgs set name = 'Estate Management'   where name = 'Properties';
update public.supervisory_orgs set name = 'Agriculture'         where name = 'Agro';
update public.supervisory_orgs set name = 'Financial Services'  where name = 'Finance';

-- 3. Link positions to the department with the same name as their supervisory org.
update public.positions p
set department_id = d.id
from public.supervisory_orgs o
join public.departments d on d.name = o.name
where o.id = p.supervisory_org_id
  and p.department_id is null;

-- 4. Fridah was seeded as substantive CEO. Plan 2.1 makes her substantive Business Operations
--    Manager and Acting CEO, so end the CEO substantive row (kept for history) and leave the seat substantively vacant.
update public.position_assignments pa
set effective_end = current_date
from public.positions p, public.staff s
where pa.position_id = p.id
  and p.title = 'CEO / Managing Director'
  and pa.staff_id = s.staff_id and s.employee_no = 'TRI-EMP-001'
  and pa.kind = 'substantive' and pa.effective_end is null;

-- 5. Fridah's Acting CEO appointment, authorised by Castrol (Admin). Same 90-day term as the other acting seats.
--    The CEO role is exempt from the acting cap (023), so her CEO-tier approvals are unaffected.
insert into public.position_assignments
  (position_id, staff_id, kind, effective_start, effective_end, authorised_by, reason)
select p.id, fr.staff_id, 'acting', date '2026-12-12', date '2027-03-12', ca.staff_id,
       'Acting CEO. Requested by Fridah Chishimba (CEO); authorised by Castrol Chilambe (Admin). DEC-006.'
from public.positions p
join public.staff fr on fr.employee_no = 'TRI-EMP-001'
join public.staff ca on ca.employee_no = 'TRI-EMP-002'
where p.title = 'CEO / Managing Director'
  and not exists (
    select 1 from public.position_assignments x
    where x.position_id = p.id and x.kind = 'acting' and x.effective_end is null
  );

commit;
