do $live$
declare
  seqs jsonb;
  s record;
  res text := '';
  ok boolean := true;
  a uuid := gen_random_uuid(); m uuid := gen_random_uuid(); c uuid := gen_random_uuid(); r uuid := gen_random_uuid();
  rq text; pid text; e1 bigint; e2 bigint; v_msg text; v_n int; v_spend numeric; v_status text; v_amt numeric;

  procedure_dummy int;
begin
  select coalesce(jsonb_agg(jsonb_build_object('n', schemaname || '.' || sequencename, 'l', last_value, 's', start_value)), '[]')
    into seqs from pg_sequences where schemaname = 'public';

  perform set_config('request.jwt.claims', '{}', true);
  set local role postgres;
  insert into auth.users(id, aud, role, email) values (a,'authenticated','authenticated','zz-a@test.invalid'),(m,'authenticated','authenticated','zz-m@test.invalid'),(c,'authenticated','authenticated','zz-c@test.invalid'),(r,'authenticated','authenticated','zz-r@test.invalid');
  insert into public.staff(user_id, full_name, role, email) values
    (a, 'ZZ Admin', 'admin', 'zz-a@test.invalid'), (m, 'ZZ Manager', 'manager', 'zz-m@test.invalid'),
    (c, 'ZZ Cashier', 'cashier', 'zz-c@test.invalid'), (r, 'ZZ Requester', 'loan_officer', 'zz-r@test.invalid');
  insert into public.divisions(id, name) values ('ZZDIV', 'ZZ Test Division');
  insert into public.projects(id, name, division_id, owner_name, budget) values ('ZZP', 'ZZ Test Project', 'ZZDIV', 'ZZ', 1000) returning id into pid;
  insert into public.management_requests(title, request_type, amount, requested_by, requested_by_user_id) values ('ZZ rework', 'other', 100, 'ZZ Requester', r) returning id into rq;
  insert into public.project_expenses(project_id, description, amount, requested_by_user_id) values (pid, 'ZZ e1', 100, r) returning id into e1;

  -- L1: return without a comment is refused
  perform set_config('request.jwt.claim.sub', a::text, true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'email', 'zz-a@test.invalid')::text, true);
  set local role authenticated;
  begin perform public.decide_management_request(rq, 'returned', ''); ok := false; res := res || 'L1 FAIL(no refusal); ';
  exception when others then res := res || 'L1 ok; '; end;
  -- L2: admin returns with a comment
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

  -- L7: approve, pay (as manager, cashier) the expense
  perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('request.jwt.claims', json_build_object('sub', m)::text, true);
  set local role authenticated;
  begin perform public.decide_project_expense(e1, 'approved', 'zz ok'); res := res || 'L7 ok; ';
  exception when others then ok := false; res := res || 'L7 FAIL(' || sqlerrm || '); '; end;
  perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('request.jwt.claims', json_build_object('sub', c)::text, true);
  begin perform public.mark_project_expense_paid(e1, null); res := res || 'L8 ok; ';
  exception when others then ok := false; res := res || 'L8 FAIL(' || sqlerrm || '); '; end;
  set local role postgres;
  select actual_spend into v_spend from public.projects where id = pid;
  if v_spend = 100 then res := res || 'L9 ok(spend 100); '; else ok := false; res := res || 'L9 FAIL(spend ' || v_spend || '); '; end if;

  -- L10: paid expense cannot be edited or deleted, even as the owner role
  begin update public.project_expenses set amount = 1 where id = e1; ok := false; res := res || 'L10 FAIL(edit allowed); ';
  exception when others then res := res || 'L10 ok(edit blocked); '; end;
  begin delete from public.project_expenses where id = e1; ok := false; res := res || 'L11 FAIL(delete allowed); ';
  exception when others then res := res || 'L11 ok(delete blocked); '; end;
  -- direct spend edit still blocked
  perform set_config('app.spend_writer', '', true);
  begin update public.projects set actual_spend = 999 where id = pid; ok := false; res := res || 'L12 FAIL(spend edit allowed); ';
  exception when others then res := res || 'L12 ok(spend edit blocked); '; end;

  -- L13: manager and short reason refused; admin reversal works
  perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('request.jwt.claims', json_build_object('sub', m)::text, true);
  set local role authenticated;
  begin perform public.reverse_project_expense(e1, 'long enough reason here'); ok := false; res := res || 'L13 FAIL(manager allowed); ';
  exception when others then res := res || 'L13 ok(manager refused); '; end;
  perform set_config('request.jwt.claim.sub', a::text, true); perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
  begin perform public.reverse_project_expense(e1, 'short'); ok := false; res := res || 'L14 FAIL(short allowed); ';
  exception when others then res := res || 'L14 ok(short refused); '; end;
  begin perform public.reverse_project_expense(e1, 'paid to wrong payee'); res := res || 'L15 ok(admin reversed); ';
  exception when others then ok := false; res := res || 'L15 FAIL(' || sqlerrm || '); '; end;
  begin perform public.reverse_project_expense(e1, 'paid to wrong payee'); ok := false; res := res || 'L16 FAIL(double reverse); ';
  exception when others then res := res || 'L16 ok(double refused); '; end;
  set local role postgres;
  select actual_spend into v_spend from public.projects where id = pid;
  select count(*) into v_n from public.audit_log where record_id = e1::text and action = 'REVERSE';
  if v_spend = 0 and v_n = 1 then res := res || 'L17 ok(spend 0, audit 1); '; else ok := false; res := res || 'L17 FAIL(spend ' || v_spend || ', audit ' || v_n || '); '; end if;

  -- put every sequence back so the test leaves no gaps in reference numbers
  for s in select x ->> 'n' as n, x ->> 'l' as l, x ->> 's' as st from jsonb_array_elements(seqs) x loop
    if s.l is null then perform setval(s.n::regclass, s.st::bigint, false); else perform setval(s.n::regclass, s.l::bigint, true); end if;
  end loop;

  raise exception 'LIVE_TEST % :: %', case when ok then 'ALL PASS' else 'FAILURES' end, res;
end
$live$;
