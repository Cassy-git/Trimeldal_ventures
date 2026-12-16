-- ---------------------------------------------------------------------------
-- 058 backfill: approved department-to-division mapping and Financial Services split.
-- ONE-TIME SCRIPT. NOT a migration. Do not place it in supabase/migrations.
-- Run only after 058_departments_management.sql is applied and the mapping is approved.
--
-- Mapping (approved):
--   Technology & ICT            -> technologies
--   Estate & Agro               -> agro
--   Business Development        -> corporate
--   Business Operations         -> corporate
--   Finance & Administration    -> corporate
--   Financial Services (new)    -> financial   (department carved out of Finance & Administration)
--
-- Financial Services move:
--   * Create department 5b7c1e2a-... "Financial Services" under division financial.
--   * Move supervisory org f9f903ae-... "Financial Services" to that department.
--   * Move Finance Officer ff9b1b06-... to that department and set its division to financial
--     in the same statement. Position id, history and reporting lines are kept (it has no
--     direct reports and no assignments today).
--   The two 049 triggers (position_department_matches_org, supervisory_org_department_guard)
--   block this move in either order, because the org and the position each still reference
--   Finance & Administration. They are disabled only for the move, then re-enabled and verified.
--   Everything runs in one transaction.
--
-- Positions: every position with a department gets its department's division_id explicitly
-- (13 positions after the move). Executive Office positions (3) keep null department and null
-- division. No department head is appointed: every departments.head_position_id stays null.
-- Audit: audit_log rows written by the audit triggers record the database role. Without a
-- signed-in JWT the actor is null. This script does not fabricate an actor.
-- If any check fails, the whole transaction rolls back, including the trigger changes.
-- ---------------------------------------------------------------------------

begin;

-- Preconditions. Abort unless the live state matches the reviewed inventory.
do $$
declare
  v_unmapped int;
begin
  if (select count(*) from public.divisions
       where id in ('corporate', 'agro', 'financial', 'technologies') and is_active) <> 4 then
    raise exception 'precondition failed: required divisions are missing or inactive';
  end if;

  select count(*) into v_unmapped from public.departments
  where (id, name) in (
    ('f6e92267-12c4-4f36-8c47-2d339e05f90c'::uuid, 'Business Development'),
    ('8ef51f9b-ea11-40b5-b786-7b995d4cabc2'::uuid, 'Business Operations'),
    ('cf185919-864e-41c2-9b68-42e4ba33e52e'::uuid, 'Estate & Agro'),
    ('16e8390f-ddb4-4b2d-9c24-39eaaa3be745'::uuid, 'Finance & Administration'),
    ('3fa351b9-04b9-418c-9453-6c574b3670ce'::uuid, 'Technology & ICT'))
  and division_id is null;
  if v_unmapped <> 5 then
    raise exception 'precondition failed: expected 5 unmapped departments, found %', v_unmapped;
  end if;

  if exists (select 1 from public.departments where name = 'Financial Services') then
    raise exception 'precondition failed: a Financial Services department already exists';
  end if;
  if exists (select 1 from public.departments where id = '5b7c1e2a-9d4f-4e8b-a1c3-6f0d2e9a7b41') then
    raise exception 'precondition failed: target department id is already in use';
  end if;

  if not exists (select 1 from public.supervisory_orgs
                 where id = 'f9f903ae-b04d-4753-b3e2-da5834c29347'
                   and name = 'Financial Services' and department_id = '16e8390f-ddb4-4b2d-9c24-39eaaa3be745') then
    raise exception 'precondition failed: Financial Services org is not under Finance & Administration';
  end if;
  if not exists (select 1 from public.positions
                 where id = 'ff9b1b06-8ee1-49d3-88cf-487e3c33a016'
                   and title = 'Finance Officer'
                   and supervisory_org_id = 'f9f903ae-b04d-4753-b3e2-da5834c29347'
                   and department_id = '16e8390f-ddb4-4b2d-9c24-39eaaa3be745') then
    raise exception 'precondition failed: Finance Officer is not in Financial Services under Finance & Administration';
  end if;
  if (select count(*) from public.positions where supervisory_org_id = 'f9f903ae-b04d-4753-b3e2-da5834c29347') <> 1 then
    raise exception 'precondition failed: Financial Services org must contain only the Finance Officer';
  end if;
  if not exists (select 1 from public.supervisory_orgs
                 where id = '9c039c30-7ece-488e-90ed-d094c14c026d' and department_id is null) then
    raise exception 'precondition failed: Executive Office must have no department';
  end if;
end;
$$;

-- 1. Division mapping for the five existing departments.
update public.departments set division_id = 'technologies' where id = '3fa351b9-04b9-418c-9453-6c574b3670ce';
update public.departments set division_id = 'agro'         where id = 'cf185919-864e-41c2-9b68-42e4ba33e52e';
update public.departments set division_id = 'corporate'
  where id in ('f6e92267-12c4-4f36-8c47-2d339e05f90c',
               '8ef51f9b-ea11-40b5-b786-7b995d4cabc2',
               '16e8390f-ddb4-4b2d-9c24-39eaaa3be745');

-- 2. Create Financial Services under the financial division.
insert into public.departments (id, name, division_id, status)
values ('5b7c1e2a-9d4f-4e8b-a1c3-6f0d2e9a7b41', 'Financial Services', 'financial', 'active');

-- 3. Move the org and its Finance Officer together. The two 049 guards are disabled only here.
alter table public.supervisory_orgs disable trigger supervisory_org_department_guard;
alter table public.positions disable trigger position_department_matches_org;

update public.supervisory_orgs set department_id = '5b7c1e2a-9d4f-4e8b-a1c3-6f0d2e9a7b41'
  where id = 'f9f903ae-b04d-4753-b3e2-da5834c29347';
update public.positions set department_id = '5b7c1e2a-9d4f-4e8b-a1c3-6f0d2e9a7b41',
                            division_id = 'financial'
  where id = 'ff9b1b06-8ee1-49d3-88cf-487e3c33a016';

alter table public.positions enable trigger position_department_matches_org;
alter table public.supervisory_orgs enable trigger supervisory_org_department_guard;

-- 4. Explicit division_id for every position that has a department. Runs after the
--    department mapping (step 1) and the move (step 3), so trg_position_department_division_consistent
--    sees matching values.
update public.positions p
   set division_id = d.division_id
  from public.departments d
 where d.id = p.department_id
   and p.division_id is distinct from d.division_id;

-- Postconditions. Any failure raises, which rolls back the whole transaction.
do $$
declare
  v_fs uuid := '5b7c1e2a-9d4f-4e8b-a1c3-6f0d2e9a7b41';
  v_bad int;
begin
  -- Every department is mapped to the approved division.
  select count(*) into v_bad from public.departments d
  where not (
       (d.name = 'Technology & ICT'          and d.division_id = 'technologies')
    or (d.name = 'Estate & Agro'             and d.division_id = 'agro')
    or (d.name in ('Business Development', 'Business Operations', 'Finance & Administration')
                                             and d.division_id = 'corporate')
    or (d.name = 'Financial Services'        and d.division_id = 'financial'));
  if v_bad <> 0 or (select count(*) from public.departments) <> 6 then
    raise exception 'postcondition failed: department to division mapping is incomplete';
  end if;
  if (select status from public.departments where id = v_fs) <> 'active' then
    raise exception 'postcondition failed: Financial Services is not active';
  end if;

  -- Org, position and department agree everywhere (null matches null: Executive Office).
  select count(*) into v_bad from public.positions p
  join public.supervisory_orgs s on s.id = p.supervisory_org_id
  where p.department_id is distinct from s.department_id;
  if v_bad <> 0 then
    raise exception 'postcondition failed: % position(s) disagree with their org department', v_bad;
  end if;

  if (select department_id from public.supervisory_orgs where id = 'f9f903ae-b04d-4753-b3e2-da5834c29347') <> v_fs then
    raise exception 'postcondition failed: Financial Services org did not move';
  end if;
  if (select department_id from public.positions where id = 'ff9b1b06-8ee1-49d3-88cf-487e3c33a016') <> v_fs then
    raise exception 'postcondition failed: Finance Officer did not move';
  end if;

  -- Finance & Administration keeps its three positions. Executive Office stays unassigned.
  if (select count(*) from public.positions where department_id = '16e8390f-ddb4-4b2d-9c24-39eaaa3be745') <> 3 then
    raise exception 'postcondition failed: Finance & Administration should keep 3 positions';
  end if;
  if (select count(*) from public.positions where supervisory_org_id = '9c039c30-7ece-488e-90ed-d094c14c026d'
                                              and department_id is null) <> 3
     or (select department_id from public.supervisory_orgs where id = '9c039c30-7ece-488e-90ed-d094c14c026d') is not null then
    raise exception 'postcondition failed: Executive Office must remain unassigned';
  end if;

  -- Position divisions: every department-linked position has its department's division;
  -- Executive Office positions have no division.
  select count(*) into v_bad from public.positions p
  join public.departments d on d.id = p.department_id
  where p.division_id is distinct from d.division_id;
  if v_bad <> 0 then
    raise exception 'postcondition failed: % position(s) have a division different from their department', v_bad;
  end if;
  if (select count(*) from public.positions where department_id is not null and division_id is not null) <> 13
     or (select count(*) from public.positions where division_id is not null and department_id is null) <> 0 then
    raise exception 'postcondition failed: expected 13 positions with a division and none without a department';
  end if;
  if (select count(*) from public.positions where id = 'ff9b1b06-8ee1-49d3-88cf-487e3c33a016'
                                              and division_id = 'financial') <> 1 then
    raise exception 'postcondition failed: Finance Officer is not in the financial division';
  end if;

  -- No department head is appointed by this backfill.
  if exists (select 1 from public.departments where head_position_id is not null) then
    raise exception 'postcondition failed: a department head_position_id was set';
  end if;

  -- Both 049 guards are enabled again (checked by name, not by count).
  if (select count(*) from pg_trigger
      where tgname in ('position_department_matches_org', 'supervisory_org_department_guard')
        and tgenabled in ('O', 'A')) <> 2 then
    raise exception 'postcondition failed: 049 department guards are not re-enabled';
  end if;

  -- Audit triggers stay enabled, so every change above is recorded.
  if (select count(*) from pg_trigger
      where tgname in ('trg_audit_departments', 'trg_audit_positions', 'trg_audit_supervisory_orgs')
        and tgenabled in ('O', 'A')) <> 3 then
    raise exception 'postcondition failed: an audit trigger is disabled';
  end if;
end;
$$;

commit;
