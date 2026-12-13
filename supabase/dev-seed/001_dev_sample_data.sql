-- =============================================================================
-- DEV ONLY: fake sample data for the trimeldal-dev preview project.
-- NEVER run this against trimeldal-loans (ajcayoluzoythuguhifk).
--
-- Run AFTER migrations 000-046 have been applied and AFTER the test users
-- listed in docs/dev-preview-setup.md have been created in
-- Authentication > Users. The script links staff/client rows to those
-- auth users by email and stops with an error if any user is missing.
--
-- All names, phone numbers and amounts are invented. Emails use the reserved
-- .test domain. Only roles that already exist in staff_role_check are used.
-- No positions, permission grants or delegations are created here; those are
-- set up in the app's organisation screens so the security model is unchanged.
-- =============================================================================

do $$
declare
  r record;
  v_uid uuid;
  v_loan_active text;
begin
  -- 1. Every test user must already exist in auth.users.
  for r in
    select * from (values
      ('admin.test@trimeldal.test'::text),
      ('manager.test@trimeldal.test'),
      ('loanofficer.test@trimeldal.test'),
      ('cashier.test@trimeldal.test'),
      ('client.test@trimeldal.test')
    ) as t(email)
  loop
    if not exists (select 1 from auth.users where lower(email) = r.email) then
      raise exception 'Test user % is missing. Create it in Authentication > Users first.', r.email;
    end if;
  end loop;

  -- 2. Staff rows (user_id is the login link). The app treats role 'client' as the client portal.
  insert into public.staff (user_id, full_name, role, email, branch)
  select u.id, s.full_name, s.role, s.email, 'Head Office'
  from (values
    ('admin.test@trimeldal.test',       'Dev Admin',        'admin'),
    ('manager.test@trimeldal.test',     'Dev Manager',      'manager'),
    ('loanofficer.test@trimeldal.test', 'Dev Loan Officer', 'loan_officer'),
    ('cashier.test@trimeldal.test',     'Dev Cashier',      'cashier'),
    ('client.test@trimeldal.test',      'Dev Client',       'client')
  ) as s(email, full_name, role)
  join auth.users u on lower(u.email) = s.email
  where not exists (select 1 from public.staff st where st.user_id = u.id);

  -- 3. Fake clients. One client record is linked to the client test login.
  select id into v_uid from auth.users where lower(email) = 'client.test@trimeldal.test';

  insert into public.clients (name, phone, nrc, occupation, address, status, branch, user_id, monthly_income)
  select c.name, c.phone, c.nrc, c.occupation, c.address, c.status, c.branch, c.user_id, c.monthly_income
  from (values
    ('Sample Client One',   '+260900000001', '000000/00/1', 'Trader', 'Sample Street 1', 'active', 'Head Office', v_uid, 4500.00),
    ('Sample Client Two',   '+260900000002', '000000/00/2', 'Farmer', 'Sample Road 2',   'active', 'Head Office', null::uuid, 3200.00),
    ('Sample Client Three', '+260900000003', '000000/00/3', 'Driver', 'Sample Lane 3',   'active', 'Head Office', null::uuid, 2800.00)
  ) as c(name, phone, nrc, occupation, address, status, branch, user_id, monthly_income)
  where not exists (select 1 from public.clients x where x.phone = c.phone);

  -- 4. Fake loans: one approved loan with collateral, one draft.
  -- Loans cannot be inserted as 'active' (guarded by disburse_loan). Disburse the
  -- approved loan as the Cashier in the app to exercise the real flow.
  select id into v_loan_active from public.loans where purpose = 'DEV SAMPLE approved loan' limit 1;
  if v_loan_active is null then
    insert into public.loans (client_id, principal, weeks, rate, purpose, status, branch,
                              approved_by, approved_at)
    select c.id, 10000.00, 12, 10, 'DEV SAMPLE approved loan', 'approved', 'Head Office',
           'Dev Manager', now()
    from public.clients c where c.phone = '+260900000002'
    returning id into v_loan_active;

    insert into public.collateral (loan_id, type, description, value, condition, location, status)
    values (v_loan_active, 'Vehicle', 'DEV SAMPLE collateral (fake)', 15000.00, 'Good', 'Head Office', 'held');
  end if;

  if not exists (select 1 from public.loans where purpose = 'DEV SAMPLE draft loan') then
    insert into public.loans (client_id, principal, weeks, rate, purpose, status, branch)
    select c.id, 5000.00, 8, 10, 'DEV SAMPLE draft loan', 'draft', 'Head Office'
    from public.clients c where c.phone = '+260900000003';
  end if;
end $$;
