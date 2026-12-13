-- 026: reporting lines for the active seats (DEC-006 and the previous hardcoded chart). Data only.
-- Needed so v_org_chart renders one tree instead of separate roots. Only rows with no reporting line are set.
begin;

with links(child_title, child_org, parent_title, parent_org) as (values
  ('Business Operations Manager',  'Business Operations',   'CEO / Managing Director',    'Executive Office'),
  ('Business Development Manager', 'Business Development',  'CEO / Managing Director',    'Executive Office'),
  ('Financial Services Manager',   'Financial Services',    'Business Operations Manager','Business Operations'),
  ('Head of Technologies',         'Technology',            'Business Development Manager','Business Development'),
  ('Head of Properties',           'Estate Management',     'Business Development Manager','Business Development'),
  ('Head of Agro',                 'Agriculture',           'Business Development Manager','Business Development')
)
update public.positions c
set reports_to_position_id = p.id
from links l
join public.supervisory_orgs co on co.name = l.child_org
join public.supervisory_orgs po on po.name = l.parent_org
join public.positions p on p.title = l.parent_title and p.supervisory_org_id = po.id
where c.title = l.child_title
  and c.supervisory_org_id = co.id
  and c.reports_to_position_id is null;

commit;
