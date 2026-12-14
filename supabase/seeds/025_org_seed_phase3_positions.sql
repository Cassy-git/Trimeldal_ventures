-- 025: Phase 3 organisation seed (DEC-006). Data only. Run once against live.
-- Proposed positions are created inactive, non-approver and unassigned until management approves them.
begin;

-- 1. Finance Manager seat is renamed to the plan's title (no duplicate created).
update public.positions p
set title = 'Financial Services Manager'
from public.supervisory_orgs o
where o.id = p.supervisory_org_id
  and o.name = 'Financial Services'
  and p.title = 'Finance Manager'
  and not exists (
    select 1 from public.positions x
    where x.title = 'Financial Services Manager' and x.supervisory_org_id = p.supervisory_org_id
  );

-- 2. Supervisory orgs for the new departments that have none yet.
insert into public.supervisory_orgs (name) values ('Insurance'), ('Mobile Money Operations')
on conflict (name) do nothing;

-- 3. Proposed positions (plan 3.C). Inactive until approved.
insert into public.positions (title, supervisory_org_id, department_id, is_approver, status, approval_status)
select v.title, o.id, d.id, false, 'inactive', 'unapproved'
from (values
  ('Technology Officer',            'Technology'),
  ('Insurance Manager',             'Insurance'),
  ('Insurance Officer',             'Insurance'),
  ('Mobile Money Operations Manager','Mobile Money Operations'),
  ('Branch Supervisor',             'Mobile Money Operations'),
  ('Mobile Money Cashier',          'Mobile Money Operations'),
  ('Prime Finance Manager',         'Financial Services'),
  ('Finance Cashier',               'Financial Services')
) as v(title, org_name)
join public.supervisory_orgs o on o.name = v.org_name
join public.departments d on d.name = v.org_name
on conflict (title, supervisory_org_id) do nothing;

-- 4. Technology Officer reports to the Head of Technologies seat (plan: reports to Castrol, who is acting in that seat).
update public.positions p
set reports_to_position_id = h.id
from public.positions h
join public.supervisory_orgs o on o.id = h.supervisory_org_id and o.name = 'Technology'
where p.title = 'Technology Officer'
  and h.title = 'Head of Technologies'
  and p.reports_to_position_id is null;

commit;
