-- Manual live check for management requests, project expense payments and two-step reversals (migrations 016 to 039).
-- Not run by the harness. Run only against a disposable test database. The block always ends with a raise,
-- so the transaction is rolled back and nothing is kept.
do $live$
declare
  seqs jsonb;
  s record;
  res text := '';
  ok boolean := true;
  a uuid := gen_random_uuid(); m uuid := gen_random_uuid(); c uuid := gen_random_uuid(); r uuid := gen_random_uuid(); f uuid := gen_random_uuid();
  org uuid;
  rq text; pid text; e1 bigint; v_msg text; v_n int; v_spend numeric; v_status text; v_amt numeric;
begin
  select coalesce(jsonb_agg(jsonb_build_object('n', schemaname || '.' || sequencename, 'l', last_value, 's', start_value)), '[]')
    into seqs from pg_sequences where schemaname = 'public';

  perform set_config('request.jwt.claims', '{}', true);
  set local role postgres;
  insert into auth.users(id, email) values (a,'zz-a@test.invalid'),(m,'zz-m@test.invalid'),(c,'zz-c@test.invalid'),(r,'zz-r@test.invalid'),(f,'zz-f@test.invalid');
  insert into public.staff(user_id, full_name, role, email) values
    (a, 'ZZ Admin', 'admin', 'zz-a@test.invalid'), (m, 'ZZ Manager', 'manager', 'zz-m@test.invalid'),
    (c, 'ZZ Cashier', 'cashier', 'zz-c@test.invalid'), (r, 'ZZ Requester', 'loan_officer', 'zz-r@test.invalid'),
    (f, 'ZZ Second Manager', 'manager', 'zz-f@test.invalid');

  -- Test-only organisation and seats. No real organisational mapping is implied.
  insert into public.supervisory_orgs(name,is_executive) values ('ZZ Test Org',true) returning id into org;
  insert into public.positions(title, supervisory_org_id, is_approver, approval_status) values ('ZZ Test Approver One', org, true, 'approved'), ('ZZ Test Approver Two', org, true, 'approved');
  insert into public.position_assignments(position_id, staff_id, kind)
    select p.id, (select staff_id from public.staff where user_id = m), 'substantive' from public.positions p where p.title = 'ZZ Test Approver One';
  insert into public.position_assignments(position_id, staff_id, kind)
    select p.id, (select staff_id from public.staff where user_id = f), 'substantive' from public.positions p where p.title = 'ZZ Test Approver Two';
  -- Payment needs finance.expenses.pay through a position (not through the cashier role).
  insert into public.positions(title, supervisory_org_id, approval_status) values ('ZZ Test Finance Officer', org, 'approved');
  insert into public.position_permissions(position_id, permission_code, granted_by, reason)
    select p.id, 'finance.expenses.pay', (select staff_id from public.staff where user_id = a), 'ZZ live test: finance seat for payment check'
    from public.positions p where p.title = 'ZZ Test Finance Officer';
  insert into public.position_assignments(position_id, staff_id, kind)
    select p.id, (select staff_id from public.staff where user_id = c), 'substantive' from public.positions p where p.title = 'ZZ Test Finance Officer';

  insert into public.divisions(id, name) values ('ZZDIV', 'ZZ Test Division');
  insert into public.projects(id, name, division_id, owner_name, budget) values ('ZZP', 'ZZ Test Project', 'ZZDIV', 'ZZ', 1000) returning id into pid;
  insert into public.management_requests(title, request_type, amount, requested_by, requested_by_user_id) values ('ZZ rework', 'other', 100, 'ZZ Requester', r) returning id into rq;
  insert into public.project_expenses(project_id, description, amount, requested_by_user_id) values (pid, 'ZZ e1', 100, r) returning id into e1;

  -- L1: return without a comment is refused
  perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('request.jwt.claims', json_build_object('sub', m, 'email', 'zz-m@test.invalid')::text, true);
  set local role authenticated;
  begin perform public.decide_management_request(rq, 'returned', ''); ok := false; res := res || 'L1 FAIL(no refusal); ';
  exception when others then res := res || 'L1 ok; '; end;
  -- L2: approver-position holder returns with a comment
  begin perform public.decide_management_request(rq, 'returned', 'add a quote'); res := res || 'L2 ok; ';
  exception when others then ok := false; res := res || 'L2 FAIL(' || sqlerrm || '); '; end;
  -- L3: someone else cannot resubmit
  perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('request.jwt.claims', json_build_object('sub', c)::text, true);
  begin perform public.resubmit_management_request(rq, 'x', 100); ok := false; res := res || 'L3 FAIL(allowed); ';
  exception when others then res := res || 'L3 ok; '; end;
  -- L4: requester resubmits with a new amount
  perform set_config('request.jwt.claim.sub', r::text, true); perform set_config('request.jwt.claims', json_build_object('sub', r)::text, true);
  begin perform public.resubmit_management_request(rq, 'quote attached', 150); res := res || 'L4 ok; ';
  exception when others then ok := false; res := res || 'L4 FAIL(' || sqlerrm || '); '; end;
  set local role postgres;
  select status, amount into v_status, v_amt from public.management_requests where id = rq;
  if v_status = 'submitted' and v_amt = 150 then res := res || 'L5 ok(status+amount); '; else ok := false; res := res || 'L5 FAIL(' || v_status || '/' || v_amt || '); '; end if;
  select count(*) into v_n from public.audit_log where record_id = rq and action in ('RETURN', 'RESUBMIT');
  if v_n = 2 then res := res || 'L6 ok(audit 2); '; else ok := false; res := res || 'L6 FAIL(audit ' || v_n || '); '; end if;

  -- L7: approver F approves the expense (M is not used here so M can approve the reversal later)
  perform set_config('request.jwt.claim.sub', f::text, true); perform set_config('request.jwt.claims', json_build_object('sub', f)::text, true);
  set local role authenticated;
  begin perform public.decide_project_expense(e1, 'approved', 'zz ok'); res := res || 'L7 ok; ';
  exception when others then ok := false; res := res || 'L7 FAIL(' || sqlerrm || '); '; end;
  -- L7b: admin without finance.expenses.pay cannot record payment
  perform set_config('request.jwt.claim.sub', a::text, true); perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
  begin perform public.mark_project_expense_paid(e1, 'zz-rcpt'); ok := false; res := res || 'L7b FAIL(admin paid); ';
  exception when others then res := res || 'L7b ok(admin payment refused); '; end;
  -- L8: cashier holds finance.expenses.pay through the finance seat
  perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('request.jwt.claims', json_build_object('sub', c)::text, true);
  begin perform public.mark_project_expense_paid(e1, null); res := res || 'L8 ok; ';
  exception when others then ok := false; res := res || 'L8 FAIL(' || sqlerrm || '); '; end;
  set local role postgres;
  select actual_spend into v_spend from public.projects where id = pid;
  if v_spend = 100 then res := res || 'L9 ok(spend 100); '; else ok := false; res := res || 'L9 FAIL(spend ' || v_spend || '); '; end if;

  -- L10-L12: paid expense and project spend cannot be changed directly (checked as the cashier, not the owner)
  perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('request.jwt.claims', json_build_object('sub', c)::text, true);
  set local role authenticated;
  begin update public.project_expenses set amount = 1 where id = e1; exception when others then null; end;
  begin delete from public.project_expenses where id = e1; exception when others then null; end;
  begin update public.projects set actual_spend = 999 where id = pid; exception when others then null; end;
  set local role postgres;
  select amount into v_amt from public.project_expenses where id = e1;
  select actual_spend into v_spend from public.projects where id = pid;
  if v_amt = 100 and v_spend = 100 and exists (select 1 from public.project_expenses where id = e1) then res := res || 'L10-12 ok(paid row and spend unchanged); ';
  else ok := false; res := res || 'L10-12 FAIL(amount ' || v_amt || ', spend ' || v_spend || '); '; end if;

  -- L13: administrators have no automatic financial authority: cannot request a reversal
  perform set_config('request.jwt.claim.sub', a::text, true); perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
  set local role authenticated;
  begin perform public.request_expense_reversal(e1, 'long enough reason here'); ok := false; res := res || 'L13 FAIL(admin requested); ';
  exception when others then res := res || 'L13 ok(admin request refused); '; end;
  -- L14: a short reason is refused
  perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('request.jwt.claims', json_build_object('sub', c)::text, true);
  begin perform public.request_expense_reversal(e1, 'short'); ok := false; res := res || 'L14 FAIL(short allowed); ';
  exception when others then res := res || 'L14 ok(short refused); '; end;
  -- L15: cashier requests the reversal
  begin perform public.request_expense_reversal(e1, 'paid to wrong payee'); res := res || 'L15 ok(requested); ';
  exception when others then ok := false; res := res || 'L15 FAIL(' || sqlerrm || '); '; end;
  -- L16: a second request while one is pending is refused
  begin perform public.request_expense_reversal(e1, 'paid to wrong payee'); ok := false; res := res || 'L16 FAIL(double request); ';
  exception when others then res := res || 'L16 ok(double refused); '; end;
  -- L16b: the person who approved the expenditure (F) cannot approve its reversal
  perform set_config('request.jwt.claim.sub', f::text, true); perform set_config('request.jwt.claims', json_build_object('sub', f)::text, true);
  begin perform public.approve_expense_reversal(e1); ok := false; res := res || 'L16b FAIL(expense approver approved reversal); ';
  exception when others then res := res || 'L16b ok(expense approver refused); '; end;
  -- L17: independent approver-position holder (M) approves the reversal
  perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('request.jwt.claims', json_build_object('sub', m)::text, true);
  begin perform public.approve_expense_reversal(e1); res := res || 'L17 ok(approved); ';
  exception when others then ok := false; res := res || 'L17 FAIL(' || sqlerrm || '); '; end;
  set local role postgres;
  select actual_spend into v_spend from public.projects where id = pid;
  select count(*) into v_n from public.audit_log where record_id = e1::text and action = 'REVERSE';
  if v_spend = 0 and v_n = 1 then res := res || 'L18 ok(spend 0, audit 1); '; else ok := false; res := res || 'L18 FAIL(spend ' || v_spend || ', audit ' || v_n || '); '; end if;

  -- L19: direct reversal is retired for every caller
  perform set_config('request.jwt.claim.sub', a::text, true); perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
  set local role authenticated;
  begin perform public.reverse_project_expense(e1, 'long enough reason here'); ok := false; res := res || 'L19 FAIL(direct reversal allowed); ';
  exception when others then res := res || 'L19 ok(direct reversal refused); '; end;
  set local role postgres;

  -- put every sequence back so the test leaves no gaps in reference numbers
  for s in select x ->> 'n' as n, x ->> 'l' as l, x ->> 's' as st from jsonb_array_elements(seqs) x loop
    if s.l is null then perform setval(s.n::regclass, s.st::bigint, false); else perform setval(s.n::regclass, s.l::bigint, true); end if;
  end loop;

  raise exception 'LIVE_TEST % :: %', case when ok then 'ALL PASS' else 'FAILURES' end, res;
end
$live$;
