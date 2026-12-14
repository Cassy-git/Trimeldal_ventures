const fs = require('fs');
const path = require('path');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies migrations 000-011 to an empty embedded Postgres and runs tests T1-T6 (TESTING.md section E).
// Setup (outside the repo): npm i embedded-postgres pg   in a temp folder, then
// set NODE_PATH to that folder's node_modules and run: node supabase/tests/run-010-011.js
const os = require('os');
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-data');
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a'; // admin
const M = '00000000-0000-0000-0000-00000000000b'; // manager
const C = '00000000-0000-0000-0000-00000000000c'; // cashier
const R = '00000000-0000-0000-0000-00000000000d'; // requester (loan_officer)
const P = '00000000-0000-0000-0000-0000000000f0'; // approver-position holder (no admin/manager role)
const RF = '00000000-0000-0000-0000-0000000000f1'; // manager with its own approval seat (reversal requester, 039)
const RG = '00000000-0000-0000-0000-0000000000f2'; // manager with its own approval seat (independent reversal approver, 039)

const shim = `
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
create schema auth;
create table auth.users (id uuid primary key, email text);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create schema storage;
create table storage.buckets (id text primary key, name text, public boolean default false);
create table storage.objects (id uuid default gen_random_uuid(), bucket_id text, name text);
alter table storage.objects enable row level security;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
grant usage on schema public, auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;
`;

const results = [];
const rec = (id, ok, note) => { results.push({ id, ok, note }); console.log(`${ok ? 'PASS' : 'FAIL'} ${id} ${note || ''}`); };

async function as(c, uid, role, fn) {
  await c.query('begin');
  try {
    await c.query(`select set_config('request.jwt.claim.sub', $1, true), set_config('request.jwt.claims', $2, true)`,
      [uid, JSON.stringify({ sub: uid, email: uid.slice(-1) + '@test' })]);
    await c.query(`set local role ${role}`);
    const r = await fn();
    await c.query('commit');
    return { ok: true, r };
  } catch (e) {
    await c.query('rollback');
    return { ok: false, e: e.message };
  }
}

(async () => {
  const pg = new EmbeddedPostgres({ databaseDir: dataDir, user: 'postgres', password: 'postgres', port: 54330, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: 54330, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  try {
    await c.query(shim); await c.query("select set_config('request.jwt.claims','{}',false)");
    const files = fs.readdirSync(path.join(repo, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
    for (const f of files) {
      try {
        await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
        console.log('applied', f);
      } catch (e) {
        console.log('MIGRATION FAIL', f, e.message, e.position || '');
        throw e;
      }
    }

    await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${M}','b@t'),('${C}','c@t'),('${R}','d@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin'),('${M}','Manager','manager'),('${C}','Cashier','cashier'),('${R}','Requester','loan_officer')`);
    // Approvals now require a current approver-position seat (038). P holds one from the start.
    await c.query(`insert into auth.users(id,email) values ('${P}','p@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${P}','Approver','manager')`);
    const finOrg = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Early Finance Org',true) returning id`)).rows[0].id;
    const finPos = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('Finance Approver',$1,true,'approved') returning id`, [finOrg])).rows[0].id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,(select staff_id from public.staff where user_id=$2),'substantive')`, [finPos, P]);
    // Two more seat holders for the reversal checks (039): each on its own position.
    await c.query(`insert into auth.users(id,email) values ('${RF}','f1@t'),('${RG}','f2@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${RF}','Reversal Requester','manager'),('${RG}','Reversal Approver','manager')`);
    for (const [title, uid] of [['Reversal Requester Seat', RF], ['Reversal Approver Seat', RG]]) {
      const rp = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ($1,$2,true,'approved') returning id`, [title, finOrg])).rows[0].id;
      await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,(select staff_id from public.staff where user_id=$2),'substantive')`, [rp, uid]);
    }
    await c.query(`insert into public.divisions(id,name) values ('DIV1','Div 1') on conflict do nothing`);
    // Payment permission fixture (FA2): payment seat for the cashier only. Test fixture, not an organisational mapping.
    const payPos = (await c.query(`insert into public.positions(title,supervisory_org_id,approval_status) values ('Payment Officer',$1,'approved') returning id`, [finOrg])).rows[0].id;
    await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'finance.expenses.pay',(select staff_id from public.staff where user_id=$2),'Test fixture: payment seat for T1/T2')`, [payPos, A]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,(select staff_id from public.staff where user_id=$2),'substantive')`, [payPos, C]);
    const pid = (await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P1','Proj','DIV1','Owner',1000) returning id`)).rows[0].id;
    let pidGlobal; const exp = async (amount) => (await c.query(
      `insert into public.project_expenses(project_id,description,amount,requested_by_user_id) values ($2,'e',$1,'${R}') returning id`, [amount, pidGlobal])).rows[0].id;
    const proj = async () => (await c.query(`select id, actual_spend from public.projects where id = $1`, [pid])).rows[0];
    pidGlobal = pid;
    await c.query(`update public.projects set id=id`); // sanity

    // T1 / T2 / T4(PAY)
    const e1 = await exp(100);
    await as(c, P, 'authenticated', () => c.query('select public.decide_project_expense($1,$2,$3)', [e1, 'approved', 'ok to spend']));
    const pay = await as(c, C, 'authenticated', async () => {
      await c.query('select public.mark_project_expense_paid($1,$2)', [e1, 'rcpt.pdf']);
      const inTx = (await c.query(`select current_setting('app.write_token.spend', true) v`)).rows[0].v;
      return inTx;
    });
    const after = (await c.query(`select current_setting('app.write_token.spend', true) v`)).rows[0].v;
    rec('T1', pay.ok && /^[0-9a-f-]{36}$/.test(pay.r || '') && !after, `in-tx token issued=${!!pay.r} after-commit=${JSON.stringify(after)}${pay.e ? ' err=' + pay.e : ''}`);
    const spend = Number((await proj()).actual_spend);
    rec('T2', pay.ok && spend === 100, `actual_spend=${spend}`);

    // T2b (FA2): a loan officer without finance.expenses.pay cannot record a payment.
    const e1b = await exp(20);
    await as(c, P, 'authenticated', () => c.query('select public.decide_project_expense($1,$2,$3)', [e1b, 'approved', 'ok']));
    const t2b = await as(c, R, 'authenticated', () => c.query('select public.mark_project_expense_paid($1,$2)', [e1b, 'rcpt.pdf']));
    rec('T2b', !t2b.ok && /finance\.expenses\.pay/.test(t2b.e), `loan officer without the grant refused; ${t2b.ok ? 'WRONG: allowed' : t2b.e}`);

    // T3
    const t3 = [];
    for (const role of ['authenticated', 'service_role']) {
      const r = await as(c, A, role, () => c.query(`update public.projects set actual_spend = 999 where id = $1`, [pid]));
      t3.push(`${role}:${r.ok ? 'ALLOWED' : 'rejected(' + r.e.slice(0, 40) + ')'}`);
    }
    const r3p = await c.query(`update public.projects set actual_spend = 999 where id = $1`, [pid]).then(() => 'ALLOWED', e => 'rejected');
    t3.push('postgres:' + r3p);
    rec('T3', t3.every(x => x.includes('rejected')), t3.join(' '));

    // T4: APPROVE / REJECT / PAY / VERIFY write audit rows with reason
    const e2 = await exp(50);
    await as(c, P, 'authenticated', () => c.query('select public.decide_project_expense($1,$2,$3)', [e2, 'rejected', 'not needed now']));
    const e3 = await exp(10);
    await as(c, P, 'authenticated', () => c.query('select public.decide_project_expense($1,$2,$3)', [e3, 'approved', 'small ok']));
    const cr = (await c.query(`insert into public.project_closure_requests(project_id,submitted_by,submitted_by_user_id) values ($1,'Requester','${R}') returning id`, [pid])).rows[0].id;
    const ver = await as(c, P, 'authenticated', () => c.query('select public.decide_project_closure($1,$2,$3)', [cr, 'approved', 'verified closure']));
    const rows = (await c.query(`select action, reason, entity_type, business_process_type from public.audit_log where action in ('APPROVE','REJECT','PAY','VERIFY')`)).rows;
    const by = a => rows.filter(r => r.action === a);
    const ok4 = ver.ok && by('APPROVE').some(r => r.reason) && by('REJECT').some(r => r.reason === 'not needed now') &&
      by('PAY').some(r => r.reason && r.reason.includes('rcpt.pdf')) && by('VERIFY').some(r => r.reason === 'verified closure');
    rec('T4', ok4, `APPROVE=${by('APPROVE').length} REJECT=${by('REJECT').length} PAY=${by('PAY').length} VERIFY=${by('VERIFY').length}${ver.e ? ' err=' + ver.e : ''}`);

    // T5: admin_override_expense
    const eo = await exp(5000); // committed 110 + 5000 > 1000
    // Non-approver (requester R, no seat) is refused even though the override reason is valid.
    const nonAdmin = await as(c, R, 'authenticated', () => c.query('select public.admin_override_expense($1,$2)', [eo, 'long enough reason here']));
    const shortReason = await as(c, P, 'authenticated', () => c.query('select public.admin_override_expense($1,$2)', [eo, 'short']));
    const within = await exp(1);
    const notNeeded = await as(c, P, 'authenticated', () => c.query('select public.admin_override_expense($1,$2)', [within, 'long enough reason here']));
    const anon = await as(c, A, 'anon', () => c.query('select public.admin_override_expense($1,$2)', [eo, 'long enough reason here']));
    const good = await as(c, P, 'authenticated', () => c.query('select public.admin_override_expense($1,$2)', [eo, 'board approved overspend']));
    const ov = (await c.query(`select reason from public.audit_log where action='OVERRIDE'`)).rows;
    rec('T5', !nonAdmin.ok && !shortReason.ok && !notNeeded.ok && !anon.ok && good.ok && ov.length === 1 && ov[0].reason === 'board approved overspend',
      `nonAdmin=${!nonAdmin.ok} short=${!shortReason.ok} withinBudget=${!notNeeded.ok} anon=${!anon.ok} adminOk=${good.ok}${good.e ? ' err=' + good.e : ''} overrideRows=${ov.length}`);

    // T6: over-budget decide_project_expense refused for all roles
    const eb = await exp(5000);
    const t6 = [];
    for (const [u, n] of [[A, 'admin'], [M, 'manager']]) {
      const r = await as(c, u, 'authenticated', () => c.query('select public.decide_project_expense($1,$2,$3)', [eb, 'approved', 'try']));
      t6.push(`${n}:${r.ok ? 'ALLOWED' : 'refused'}`);
    }
    const st = (await c.query('select status from public.project_expenses where id=$1', [eb])).rows[0].status;
    rec('T6', t6.every(x => x.endsWith('refused')) && st === 'pending', t6.join(' ') + ` status=${st}`);

    // T7 (012): anon cannot read the reporting views or truncate audit_log; signed-in roles keep view access
    const t7 = [];
    for (const v of ['v_loan_summary', 'v_interest_income', 'v_shareholder_summary']) {
      const an = await as(c, A, 'anon', () => c.query(`select 1 from public.${v} limit 1`));
      const au = await as(c, A, 'authenticated', () => c.query(`select 1 from public.${v} limit 1`));
      t7.push(`${v}: anon=${an.ok ? 'ALLOWED' : 'denied'} authenticated=${au.ok ? 'ok' : 'DENIED'}`);
    }
    const tr = await as(c, A, 'authenticated', () => c.query('truncate public.audit_log'));
    t7.push(`truncate=${tr.ok ? 'ALLOWED' : 'denied'}`);
    rec('T7', t7.every(x => !x.includes('ALLOWED') && !x.includes('DENIED')), t7.join('; '));

    // T8 (013, regression guard): anon holds no privilege on any public table, view or sequence,
    // and every view runs with the caller's rights, except v_staff_directory (048). It is owner-run on purpose
    // so employees can read approved directory fields without widening staff RLS; it is guarded by private.is_staff()
    // and security_barrier, and anon has no privilege on it.
    const anonPriv = (await c.query(`
      select c.relname, c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind in ('r','v','m','p','S')
        and (has_table_privilege('anon', c.oid, 'select,insert,update,delete,truncate,references,trigger')
             or (c.relkind = 'S' and has_sequence_privilege('anon', c.oid, 'usage,select,update')))`)).rows;
    const badViews = (await c.query(`
      select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind = 'v'
        and coalesce((select option_value from pg_options_to_table(c.reloptions) where option_name = 'security_invoker'), 'false') <> 'true'
        and c.relname <> 'v_staff_directory'`)).rows;
    rec('T8', anonPriv.length === 0 && badViews.length === 0,
      `anon-privileged=${anonPriv.map(r => r.relname).join(',') || 'none'} views-without-security_invoker=${badViews.map(r => r.relname).join(',') || 'none'}`);

    // T9 (014): deactivated staff fail private.is_staff()/is_admin(); active staff still pass
    const chk = async (u) => (await as(c, u, 'authenticated', () => c.query('select private.is_staff() s, private.is_admin() a'))).r.rows[0];
    const t9b = [await chk(A), await chk(C)];
    await c.query(`update public.staff set is_active=false where user_id in ('${A}','${C}')`);
    const t9a = [await chk(A), await chk(C)];
    await c.query(`update public.staff set is_active=true where user_id in ('${A}','${C}')`);
    rec('T9', t9b[0].s && t9b[0].a && t9b[1].s && !t9b[1].a && !t9a[0].s && !t9a[0].a && !t9a[1].s,
      `active admin s/a=${t9b[0].s}/${t9b[0].a} active cashier s/a=${t9b[1].s}/${t9b[1].a}; deactivated admin=${t9a[0].s}/${t9a[0].a} cashier=${t9a[1].s}`);

    // T10 (015): anon cannot execute any non-trigger function in public
    const anonFn = (await c.query(`
      select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.prorettype <> 'trigger'::regtype
        and has_function_privilege('anon', p.oid, 'EXECUTE')`)).rows;
    rec('T10', anonFn.length === 0, `anon-executable=${anonFn.map(r => r.proname).join(',') || 'none'}`);

    // T11 (016): return for rework, requester resubmits, comment required, only requester resubmits
    const rq = (await c.query(`insert into public.management_requests(title,request_type,amount,requested_by,requested_by_user_id) values ('Rework test','other',100,'Requester','${R}') returning id`)).rows[0].id;
    const noComment = await as(c, P, 'authenticated', () => c.query('select public.decide_management_request($1,$2,$3)', [rq, 'returned', '']));
    const ret = await as(c, P, 'authenticated', () => c.query('select public.decide_management_request($1,$2,$3)', [rq, 'returned', 'add a quote']));
    const wrongUser = await as(c, C, 'authenticated', () => c.query('select public.resubmit_management_request($1,$2,$3)', [rq, 'x', 100]));
    const resub = await as(c, R, 'authenticated', () => c.query('select public.resubmit_management_request($1,$2,$3)', [rq, 'quote attached', 150]));
    const again = await as(c, R, 'authenticated', () => c.query('select public.resubmit_management_request($1,$2,$3)', [rq, 'x', 150]));
    const st11 = (await c.query('select status, amount, decided_at from public.management_requests where id=$1', [rq])).rows[0];
    const act11 = (await c.query(`select action from public.audit_log where record_id=$1 and action in ('RETURN','RESUBMIT')`, [rq])).rows.map(r => r.action).sort().join(',');
    rec('T11', !noComment.ok && ret.ok && !wrongUser.ok && resub.ok && !again.ok && st11.status === 'submitted' && Number(st11.amount) === 150 && st11.decided_at === null && act11 === 'RESUBMIT,RETURN',
      `noComment=${!noComment.ok} returned=${ret.ok} wrongUser=${!wrongUser.ok} resubmitted=${resub.ok} again=${!again.ok} status=${st11.status} audit=${act11}${resub.e ? ' err=' + resub.e : ''}${ret.e ? ' err=' + ret.e : ''}`);

    // T12 (016, 039): paid expense is immutable. Reversal is two-step: a manager or cashier requests it, and a
    // different manager-seat holder approves it. Direct reversal is refused for every caller, admin included.
    const sp0 = Number((await proj()).actual_spend);
    const editPaid = await as(c, A, 'service_role', () => c.query(`update public.project_expenses set amount = 1 where id = $1`, [e1]));
    const delPaid = await as(c, A, 'service_role', () => c.query(`delete from public.project_expenses where id = $1`, [e1]));
    const revDirectA = await as(c, A, 'authenticated', () => c.query('select public.reverse_project_expense($1,$2)', [e1, 'long enough reason here']));
    const revDirectM = await as(c, M, 'authenticated', () => c.query('select public.reverse_project_expense($1,$2)', [e1, 'long enough reason here']));
    const reqAdmin = await as(c, A, 'authenticated', () => c.query('select public.request_expense_reversal($1,$2)', [e1, 'paid to wrong payee']));
    const reqShort = await as(c, C, 'authenticated', () => c.query('select public.request_expense_reversal($1,$2)', [e1, 'short']));
    const reqOk = await as(c, RF, 'authenticated', () => c.query('select public.request_expense_reversal($1,$2)', [e1, 'paid to wrong payee']));
    const selfApprove = await as(c, RF, 'authenticated', () => c.query('select public.approve_expense_reversal($1)', [e1]));
    const expApprover = await as(c, P, 'authenticated', () => c.query('select public.approve_expense_reversal($1)', [e1]));
    const noSeat = await as(c, C, 'authenticated', () => c.query('select public.approve_expense_reversal($1)', [e1]));
    const reqTwice = await as(c, C, 'authenticated', () => c.query('select public.request_expense_reversal($1,$2)', [e1, 'paid to wrong payee']));
    const revOk = await as(c, RG, 'authenticated', () => c.query('select public.approve_expense_reversal($1)', [e1]));
    const revAgain = await as(c, RG, 'authenticated', () => c.query('select public.approve_expense_reversal($1)', [e1]));
    const sp1 = Number((await proj()).actual_spend);
    const rv = (await c.query(`select reason from public.audit_log where action='REVERSE'`)).rows;
    const rqAudit = (await c.query(`select count(*)::int as n from public.audit_log where action='REVERSAL_REQUEST'`)).rows[0].n;
    rec('T12', !editPaid.ok && !delPaid.ok && !revDirectA.ok && !revDirectM.ok && !reqAdmin.ok && !reqShort.ok && reqOk.ok
      && !selfApprove.ok && !expApprover.ok && !noSeat.ok && !reqTwice.ok && revOk.ok && !revAgain.ok
      && sp0 - sp1 === 100 && rv.length === 1 && rv[0].reason === 'paid to wrong payee' && rqAudit === 1,
      `editPaid=${!editPaid.ok} deletePaid=${!delPaid.ok} directAdmin=${!revDirectA.ok} directManager=${!revDirectM.ok} requestAdmin=${!reqAdmin.ok} requestShort=${!reqShort.ok} requestOk=${reqOk.ok} selfApprove=${!selfApprove.ok} expenseApprover=${!expApprover.ok} noSeat=${!noSeat.ok} requestTwice=${!reqTwice.ok} independentApprove=${revOk.ok} repeat=${!revAgain.ok} spend ${sp0}->${sp1} reversalAudit=${rv.length} requestAudit=${rqAudit}${revOk.e ? ' err=' + revOk.e : ''}${reqOk.e ? ' reqErr=' + reqOk.e : ''}`);

    // T13 (017): request form fields are validated on the server
    const ins = (cols, vals) => c.query(`insert into public.management_requests(${cols}) values (${vals}) returning id`);
    const base = "title,request_type,amount,requested_by,requested_by_user_id";
    const noJust = await ins(base, `'t','expenditure',500,'x','${R}'`).then(() => 'ALLOWED', () => 'refused');
    const zeroAmt = await ins(base + ',justification', `'t','purchase',0,'x','${R}','a long enough justification here'`).then(() => 'ALLOWED', () => 'refused');
    const badCat = await ins(base + ',category,justification', `'t','purchase',10,'x','${R}','bogus','a long enough justification here'`).then(() => 'ALLOWED', () => 'refused');
    const badAtt = await ins(base + ',justification,attachments', `'t','purchase',10,'x','${R}','a long enough justification here','{"a":1}'::jsonb`).then(() => 'ALLOWED', () => 'refused');
    const goodReq = await ins(base + ',category,priority,needed_by,justification,attachments',
      `'t','purchase',10,'x','${R}','equipment','high','2027-01-31','a long enough justification here','[{"name":"q.pdf","path":"requests/2026/q.pdf"}]'::jsonb`).then(r => r.rows[0].id, e => 'ERR ' + e.message);
    const other = await ins(base, `'t','other',0,'x','${R}'`).then(() => 'ok', () => 'REFUSED');
    rec('T13', noJust === 'refused' && zeroAmt === 'refused' && badCat === 'refused' && badAtt === 'refused' && String(goodReq).startsWith('REQ-') && other === 'ok',
      `noJustification=${noJust} zeroAmount=${zeroAmt} badCategory=${badCat} badAttachments=${badAtt} valid=${goodReq} otherType=${other}`);

    // T14 (018): employee numbers are generated in order and cannot be changed
    // (seven staff: the original five plus the two reversal approvers RF and RG)
    const nos = (await c.query(`select employee_no from public.staff order by employee_no`)).rows.map(r => r.employee_no);
    const editNo = await as(c, A, 'service_role', () => c.query(`update public.staff set employee_no='TRI-EMP-999' where user_id=$1`, [A]));
    const editSid = await as(c, A, 'service_role', () => c.query(`update public.staff set staff_id=gen_random_uuid() where user_id=$1`, [A]));
    rec('T14', JSON.stringify(nos) === JSON.stringify(['TRI-EMP-001', 'TRI-EMP-002', 'TRI-EMP-003', 'TRI-EMP-004', 'TRI-EMP-005', 'TRI-EMP-006', 'TRI-EMP-007']) && !editNo.ok && !editSid.ok,
      `numbers=${nos.join(',')} editEmployeeNo=${!editNo.ok} editStaffId=${!editSid.ok}`);

    // T15 (019): org hierarchy and assignment rules
    const exec = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Office',true) returning id`)).rows[0].id;
    const ops = (await c.query(`insert into public.supervisory_orgs(name,parent_org_id,is_executive) values ('Operations',$1,true) returning id`, [exec])).rows[0].id;
    const ceo = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('CEO',$1,true,'approved') returning id`, [exec])).rows[0].id;
    const bom = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('Business Operations Manager',$1,true,'approved') returning id`, [ops])).rows[0].id;
    const sid = async (u) => (await c.query(`select staff_id from public.staff where user_id=$1`, [u])).rows[0].staff_id;
    const sA = await sid(A), sM = await sid(M);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive')`, [ceo, sA]);
    const cycle = await as(c, A, 'service_role', () => c.query(`update public.supervisory_orgs set parent_org_id=$1 where id=$2`, [ops, exec]));
    const ins2 = (sql, params) => c.query(sql, params).then(() => 'ALLOWED', () => 'refused');
    const dupHolder = await ins2(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive')`, [ceo, sM]);
    const actNoEnd = await ins2(`insert into public.position_assignments(position_id,staff_id,kind,authorised_by) values ($1,$2,'acting',$3)`, [bom, sM, sA]);
    const actLong = await ins2(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+91,$3)`, [bom, sM, sA]);
    const actSelf = await ins2(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+30,$2)`, [bom, sM]);
    const actOk = await ins2(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+90,$3)`, [bom, sM, sA]);
    const viewRows = (await c.query(`select count(*)::int n from public.v_current_staff_org where staff_id=$1`, [sM])).rows[0].n;
    rec('T15', cycle.ok === false && dupHolder === 'refused' && actNoEnd === 'refused' && actLong === 'refused' && actSelf === 'refused' && actOk === 'ALLOWED' && viewRows === 1,
      `cycle=${!cycle.ok} secondHolder=${dupHolder} actingNoEnd=${actNoEnd} acting91d=${actLong} selfAuthorised=${actSelf} acting90d=${actOk} viewRows=${viewRows}`);

    // T16 (019): staff can read the chart, requesters cannot write it, anon cannot read it
    const readPos = await as(c, R, 'authenticated', () => c.query(`select count(*)::int n from public.positions`));
    const writePos = await as(c, R, 'authenticated', () => c.query(`insert into public.positions(title,supervisory_org_id) values ('Rogue',$1)`, [ops]));
    const anonPos = await as(c, A, 'anon', () => c.query(`select count(*) from public.positions`));
    const anonView = await as(c, A, 'anon', () => c.query(`select count(*) from public.v_current_staff_org`));
    rec('T16', readPos.ok && readPos.r.rows[0].n > 0 && !writePos.ok && !anonPos.ok && !anonView.ok,
      `staffRead=${readPos.ok ? readPos.r.rows[0].n : 'denied'} requesterWrite=${!writePos.ok} anonPositions=${!anonPos.ok} anonView=${!anonView.ok}`);

    // T17 (020): acting windows on one seat cannot overlap; back-to-back windows are fine
    const bomId = (await c.query(`select id from public.positions where title='Business Operations Manager'`)).rows[0].id;
    const actOverlap = await ins2(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end,authorised_by) values ($1,$2,'acting',current_date+10,current_date+20,$3)`, [bomId, sM, sA]);
    const actAfter = await ins2(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end,authorised_by) values ($1,$2,'acting',current_date+91,current_date+100,$3)`, [bomId, sM, sA]);
    rec('T17', actOverlap === 'refused' && actAfter === 'ALLOWED', `overlap=${actOverlap} afterWindow=${actAfter}`);

    // T18 (020): CEO role is accepted; the org chart shows vacant seats; anon cannot read it
    const headTech = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('Head of Technologies',$1,true,'approved') returning id`, [ops])).rows[0].id;
    await c.query('begin');
    const ceoRole = await c.query(`update public.staff set role='ceo' where user_id=$1 returning role`, [A]).then(r => r.rows[0].role, () => 'refused');
    await c.query('rollback');
    const vacant = (await c.query(`select is_vacant from public.v_org_chart where position_id=$1`, [headTech])).rows;
    const anonChart = await as(c, A, 'anon', () => c.query(`select count(*) from public.v_org_chart`));
    rec('T18', ceoRole === 'ceo' && vacant.length === 1 && vacant[0].is_vacant === true && !anonChart.ok,
      `ceoRole=${ceoRole} vacantRows=${vacant.length} anonChart=${!anonChart.ok}`);

    // T20 (022): acting cap and alternate CEO authority rules are seeded; unknown rule types refused
    const rules = (await c.query(`select rule_type, limit_amount from public.request_approval_rules where rule_type <> 'standard' order by rule_type`)).rows;
    const ruleSeeded = rules.length === 2 && rules.some(r => r.rule_type === 'acting_cap' && Number(r.limit_amount) === 25000) && rules.some(r => r.rule_type === 'alternate_ceo_authority' && Number(r.limit_amount) === 50000);
    await c.query('begin');
    const badType = await c.query(`insert into public.request_approval_rules (min_amount, approver_role, rule_type, limit_amount) values (0,'manager','bogus',1)`).then(() => 'ALLOWED', () => 'refused');
    await c.query('rollback');
    const auditActions = (await c.query(`select pg_get_constraintdef(oid) as d from pg_constraint where conname='audit_log_action_check'`)).rows[0].d;
    rec('T20', ruleSeeded && badType === 'refused' && auditActions.includes("'APPOINT'"), `seeded=${ruleSeeded} badType=${badType} appointAudited=${auditActions.includes("'APPOINT'")}`);

    // T21 (023): tier bands, two-step approval, single-person skip and block, acting cap, alternate CEO authority
    const E = '00000000-0000-0000-0000-00000000000e'; // CEO
    await c.query(`insert into auth.users(id,email) values ('${E}','e@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${E}','CEO','ceo')`);
    // Step 2 of two-step routes is decided by the CEO seat (position title match), not the 'ceo' role.
    const ceoPos = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('CEO / Managing Director',$1,true,'approved') returning id`, [exec])).rows[0].id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,(select staff_id from public.staff where user_id=$2),'substantive')`, [ceoPos, E]);
    const band = async (amt) => (await c.query(`select first_role, second_role from public.approval_route('purchase', null, $1)`, [amt])).rows[0];
    const bands = [await band(5000), await band(5001), await band(25000), await band(25001)];
    const routeOk = bands[0].first_role === 'manager' && bands[0].second_role === null
      && bands[1].first_role === 'manager' && bands[1].second_role === 'ceo'
      && bands[2].first_role === 'manager' && bands[2].second_role === 'ceo'
      && bands[3].first_role === 'ceo' && bands[3].second_role === null;
    const mk = async (amount, by) => (await c.query(
      `insert into public.management_requests(title,request_type,amount,requested_by,requested_by_user_id,justification) values ('T21','purchase',$1,'x',$2,'a long enough justification here') returning id`,
      [amount, by])).rows[0].id;
    const reqRow = async (id) => (await c.query('select status, current_step from public.management_requests where id=$1', [id])).rows[0];
    const acts = async (id) => (await c.query(`select action from public.audit_log where record_id=$1 and action in ('APPROVE','REJECT','RETURN','OVERRIDE')`, [id])).rows.map(r => r.action).sort().join(',');
    const decide = (u, id) => as(c, u, 'authenticated', () => c.query('select public.decide_management_request($1,$2,$3)', [id, 'approved', 'checked']));

    const r1 = await mk(10000, R);
    await decide(M, r1);
    const r1mid = await reqRow(r1);
    await decide(E, r1);
    const r1end = await reqRow(r1);
    const r1acts = await acts(r1);

    const r2 = await mk(10000, R);
    const r2one = await decide(E, r2);
    const r2st = await reqRow(r2);

    const r3 = await mk(10000, R);
    const r3a = await decide(A, r3);
    const r3b = await decide(A, r3);
    const r3st = await reqRow(r3);

    const r4 = await mk(30000, R);
    await c.query(`update public.management_requests set required_role='manager', second_required_role=null where id=$1`, [r4]);
    const capRes = await decide(M, r4);

    await c.query(`update public.request_approval_rules set designated_user_id=$1 where rule_type='alternate_ceo_authority'`, [M]);
    const r5 = await mk(30000, E);
    const r5res = await decide(M, r5);
    const r5st = await reqRow(r5);
    const r5acts = await acts(r5);
    const r6 = await mk(60000, E);
    const r6res = await decide(M, r6);

    const flowOk = r1mid.status === 'submitted' && r1mid.current_step === 2 && r1end.status === 'approved' && r1acts === 'APPROVE,APPROVE';
    const singleOk = r2one.ok && r2st.status === 'approved' && r2st.current_step === 1;
    const twiceOk = r3a.ok && !r3b.ok && /both steps/.test(r3b.e) && r3st.status === 'submitted' && r3st.current_step === 2;
    const capOk = !capRes.ok && /acting approver/.test(capRes.e);
    const altOk = r5res.ok && r5st.status === 'approved' && r5acts.includes('OVERRIDE');
    const altLimitOk = !r6res.ok;
    rec('T21', routeOk && flowOk && singleOk && twiceOk && capOk && altOk && altLimitOk,
      `bands=${bands.map(b => `${b.first_role}/${b.second_role}`).join(' ')} flow=${flowOk} singlePerson=${singleOk} sameTwice=${twiceOk} acting30k=${capOk} alternate30k=${altOk} alternate60k=${altLimitOk}`);

    // T22 (027): only the CEO (or admin) can write position assignments; a manager is refused
    const F = '00000000-0000-0000-0000-00000000000f'; // CEO (second account)
    await c.query(`insert into auth.users(id,email) values ('${F}','f@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${F}','CEO2','ceo')`);
    const sF = await sid(F);
    const appoint = (by) => as(c, by, 'authenticated', () => c.query(
      `insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+30,$3)`,
      [headTech, sM, sA]));
    const mgrWrite = await appoint(M);
    const ceoWrite = await appoint(F);
    rec('T22', !mgrWrite.ok && ceoWrite.ok, `managerWrite=${mgrWrite.ok ? 'allowed' : 'refused'} ceoWrite=${ceoWrite.ok ? 'allowed' : 'refused'} ceoStaff=${sF}`);

    // T23 (028): a current approver-position holder can decide a step; once that seat is filled, a manager by role alone is refused
    const G = '00000000-0000-0000-0000-000000000010'; // loan_officer role, holds an approver position
    await c.query(`insert into auth.users(id,email) values ('${G}','g@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${G}','Approver','loan_officer')`);
    const sG = await sid(G);
    const orgOfHead = (await c.query('select supervisory_org_id from public.positions where id=$1', [headTech])).rows[0].supervisory_org_id;
    const pAppr = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('T23 Approver',$1,true,'approved') returning id`, [orgOfHead])).rows[0].id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+30,$3)`, [pAppr, sG, sF]);
    const r7 = await mk(10000, R);
    const r8 = await mk(10000, R);
    await c.query(`update public.management_requests set required_role='manager', second_required_role=null where id in ($1,$2)`, [r7, r8]);
    const byPos = await decide(G, r7);
    // M already holds Head of Technologies (T21), so use a manager with no position for the refusal case
    const N = '00000000-0000-0000-0000-000000000011';
    await c.query(`insert into auth.users(id,email) values ('${N}','n@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${N}','Plain Manager','manager')`);
    const byRole = await decide(N, r8);
    const r7st = await reqRow(r7);
    rec('T23', byPos.ok && r7st.status === 'approved' && !byRole.ok && /not allowed/.test(byRole.e),
      `positionHolderApproved=${byPos.ok} r7=${r7st.status} managerByRoleRefused=${!byRole.ok}`);

    // T24 (029): the CEO can see management requests in the dashboard and submit one (the CEO role was missing from the 006 policies)
    const rq24 = await mk(5000, R);
    const ceoSees = await as(c, F, 'authenticated', () => c.query('select count(*)::int as n from public.management_requests where id=$1', [rq24]));
    const ceoSubmits = await as(c, F, 'authenticated', () => c.query(
      `insert into public.management_requests(title,request_type,amount,requested_by,requested_by_user_id,justification) values ('T24','purchase',1000,'Fridah',$1,'a long enough justification here') returning id`, [F]));
    rec('T24', ceoSees.ok && ceoSees.r.rows[0].n === 1 && ceoSubmits.ok,
      `ceoReads=${ceoSees.ok ? ceoSees.r.rows[0].n : 'error'} ceoSubmits=${ceoSubmits.ok}`);

    // T25-T27 (030) were retired with migration 030, which is superseded (DEC-008, D-05). CEO project access now comes from a seat grant; see T32-T36.
    // fresh project so earlier budget overrides do not affect later tests
    const pid26 = (await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P26','Proj26','DIV1','Owner',1000) returning id`)).rows[0].id;

    // T28-T31 (Phase 9 demo): demo staff use the reserved TRI-EMP-901..910 range (the format check only allows TRI-EMP-###); each has its own auth identity and staff record; an approver seat and
    // self-approval block; cross-role isolation enforced by RLS and RPC checks; audit rows show actor, role and before/after state
    const demoUid = (n) => '00000000-0000-0000-0000-' + ('e' + String(n).padStart(11, '0'));
    const demoRoles = { 1: 'ceo', 2: 'manager', 3: 'manager', 4: 'loan_officer', 5: 'cashier', 6: 'loan_officer', 7: 'loan_officer', 8: 'loan_officer', 9: 'cashier', 10: 'loan_officer' };
    for (let n = 1; n <= 10; n++) {
      await c.query(`insert into auth.users(id,email) values ($1,$2)`, [demoUid(n), `demo${n}@test`]);
      await c.query(`insert into public.staff(user_id,full_name,role,employee_no) values ($1,$2,$3,$4)`,
        [demoUid(n), `Demo ${n}`, demoRoles[n], `TRI-EMP-${900 + n}`]);
    }
    const demoOrg = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Demo Business Development',true) returning id`)).rows[0].id;
    const demoSeat = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status) values ('Demo BD Manager',$1,true,'approved') returning id`, [demoOrg])).rows[0].id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+30,$3)`,
      [demoSeat, await sid(demoUid(2)), await sid(demoUid(1))]);
    const demoCount = (await c.query(`select count(*)::int n, count(distinct user_id)::int u from public.staff where full_name like 'Demo %'`)).rows[0];
    rec('T28', demoCount.n === 10 && demoCount.u === 10, `demoStaff=${demoCount.n} distinctAuthIds=${demoCount.u}`);

    const dReq = await mk(10000, demoUid(10));
    await c.query(`update public.management_requests set required_role='manager', second_required_role=null where id=$1`, [dReq]);
    const dApprove = await decide(demoUid(2), dReq);
    const dOwn = await mk(10000, demoUid(2));
    await c.query(`update public.management_requests set required_role='manager', second_required_role=null where id=$1`, [dOwn]);
    const dSelf = await decide(demoUid(2), dOwn);
    rec('T29', dApprove.ok && (await reqRow(dReq)).status === 'approved' && !dSelf.ok && /own request/.test(dSelf.e),
      `seatApprovesOthers=${dApprove.ok} selfRefused=${!dSelf.ok}`);

    const dExp = (await c.query(`insert into public.project_expenses(project_id,description,amount,requested_by_user_id) values ($1,'demo spend',10,$2) returning id`, [pid26, R])).rows[0].id;
    const cashierDecides = await as(c, demoUid(5), 'authenticated', () => c.query('select public.decide_project_expense($1,$2,$3)', [dExp, 'approved', 'try']));
    const loUpdates = await as(c, demoUid(4), 'authenticated', () => c.query(`update public.projects set budget = 1 where id = 'P26'`));
    const budgetNow = (await c.query(`select budget from public.projects where id='P26'`)).rows[0].budget;
    rec('T30', !cashierDecides.ok && !loUpdates.ok && /budget permission/.test(loUpdates.e) && Number(budgetNow) === 1000,
      `cashierDecidesExpense=${cashierDecides.ok ? 'allowed' : 'refused'} loanOfficerBudgetChange=${loUpdates.ok ? 'allowed' : 'refused'} budget=${budgetNow}`);

    const aud = (await c.query(`select actor_id, actor_role, old_data, new_data from public.audit_log where table_name='management_requests' and record_id=$1`, [dReq])).rows;
    rec('T31', aud.some(r => r.actor_id === demoUid(2) && r.actor_role === 'manager' && r.old_data && r.new_data),
      `auditRows=${aud.length} actorRole=${aud.map(r => r.actor_role).join('|')}`);

    // T32-T36 (031-032, Phase 2): authority comes from seats and explicit grants; budget changes need a permission (D-01);
    // audit rows carry the actor's seat; the audit log is append-only; the audit trigger function is not executable by app roles
    const orgP2 = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Phase 2 Test Org',true) returning id`)).rows[0].id;
    const seatBudget = (await c.query(`insert into public.positions(title,supervisory_org_id,approval_status) values ('Phase 2 Project Lead',$1,'approved') returning id`, [orgP2])).rows[0].id;
    const seatPlain = (await c.query(`insert into public.positions(title,supervisory_org_id,approval_status) values ('Phase 2 Desk Clerk',$1,'approved') returning id`, [orgP2])).rows[0].id;
    await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'projects.edit_budget',$2,'test seat grant')`, [seatBudget, await sid(demoUid(1))]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start) values ($1,$2,'substantive',current_date-30)`, [seatBudget, await sid(demoUid(3))]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start) values ($1,$2,'substantive',current_date-30)`, [seatPlain, await sid(demoUid(4))]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end,authorised_by) values ($1,$2,'acting',current_date-1,current_date+10,$3)`, [seatBudget, await sid(demoUid(7)), await sid(demoUid(1))]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end,authorised_by) values ($1,$2,'acting',current_date-20,current_date-2,$3)`, [seatBudget, await sid(demoUid(6)), await sid(demoUid(1))]);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start,effective_end) values ($1,'projects.edit_budget',$2,'Temporary cover for budget review',current_date-1,current_date+5)`, [await sid(demoUid(8)), await sid(demoUid(1))]);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start,effective_end) values ($1,'projects.edit_budget',$2,'Expired cover for budget review',current_date-20,current_date-1)`, [await sid(demoUid(9)), await sid(demoUid(1))]);
    const hasBudget = async (uid) => {
      const x = await as(c, uid, 'authenticated', () => c.query(`select public.has_permission('projects.edit_budget') as ok`));
      return x.ok && x.r.rows[0].ok === true;
    };
    const perm = { seat: await hasBudget(demoUid(3)), seatWithoutGrant: await hasBudget(demoUid(4)), activeActing: await hasBudget(demoUid(7)),
      expiredActing: await hasBudget(demoUid(6)), activeGrant: await hasBudget(demoUid(8)), expiredGrant: await hasBudget(demoUid(9)) };
    rec('T32', perm.seat && !perm.seatWithoutGrant && perm.activeActing && !perm.expiredActing && perm.activeGrant && !perm.expiredGrant, JSON.stringify(perm));

    const budgetOk = await as(c, demoUid(3), 'authenticated', () => c.query(`update public.projects set budget = 1200 where id = 'P26'`));
    const budgetDenied = await as(c, demoUid(9), 'authenticated', () => c.query(`update public.projects set budget = 1 where id = 'P26'`));
    const budgetAfter = Number((await c.query(`select budget from public.projects where id='P26'`)).rows[0].budget);
    rec('T33', budgetOk.ok && budgetOk.r.rowCount === 1 && (!budgetDenied.ok || budgetDenied.r.rowCount === 0) && budgetAfter === 1200,
      `seatHolderBudgetChange=${budgetOk.ok ? 'allowed' : 'refused: ' + budgetOk.e} expiredGrantBudgetChange=${budgetDenied.ok ? 'rows=' + budgetDenied.r.rowCount : 'refused'} budget=${budgetAfter}`);

    const aud34 = (await c.query(`select actor_staff_id, actor_position_id, actor_role from public.audit_log
      where table_name='projects' and record_id='P26' and (new_data->>'budget')::numeric = 1200 limit 1`)).rows[0];
    rec('T34', !!aud34 && aud34.actor_staff_id === (await sid(demoUid(3))) && aud34.actor_position_id === seatBudget && aud34.actor_role === 'manager',
      `actorPosition=${aud34 ? aud34.actor_position_id : 'none'}`);

    const updAudit = await c.query('update public.audit_log set actor_email = actor_email').then(() => 'ALLOWED', e => e.message);
    const delAudit = await c.query('delete from public.audit_log').then(() => 'ALLOWED', e => e.message);
    rec('T35', /append-only/.test(updAudit) && /append-only/.test(delAudit), `update=${updAudit.slice(0, 60)} delete=${delAudit.slice(0, 60)}`);

    const execAudit = (await c.query(`select has_function_privilege('anon','public.log_audit_event()','EXECUTE') a,
      has_function_privilege('authenticated','public.log_audit_event()','EXECUTE') b,
      exists (select 1 from pg_proc p, aclexplode(p.proacl) x where p.oid='public.log_audit_event()'::regprocedure and x.grantee=0) pub`)).rows[0];
    rec('T36', !execAudit.a && !execAudit.b && !execAudit.pub, `anon=${execAudit.a} authenticated=${execAudit.b} public=${execAudit.pub}`);

    // T19 (021): signed-in users can only read the org chart view
    const vg = (await c.query(`select privilege_type from information_schema.role_table_grants where table_name='v_org_chart' and grantee='authenticated'`)).rows.map(r => r.privilege_type);
    rec('T19', vg.length === 1 && vg[0] === 'SELECT', `authenticatedGrants=${vg.join(',')}`);

    // T37-T41 (034, review remediation): budget guard covers INSERT and RPCs; only admins delete projects; service_role gets no D-01 bypass
    const lo37 = await as(c, demoUid(4), 'authenticated', () => c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P37','Unfunded','DIV1','Owner',500)`));
    const p37Exists = (await c.query(`select count(*)::int n from public.projects where id='P37'`)).rows[0].n;
    rec('T37', !lo37.ok && /budget permission/.test(lo37.e) && p37Exists === 0, `loanOfficerInsertBudget=${lo37.ok ? 'allowed' : 'refused'} stored=${p37Exists}`);

    const lo38 = await as(c, demoUid(4), 'authenticated', () => c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P38','Zero budget','DIV1','Owner',0)`));
    rec('T38', lo38.ok, `zeroBudgetInsert=${lo38.ok ? 'allowed' : 'refused: ' + lo38.e}`);

    const lo39 = await as(c, demoUid(4), 'authenticated', () => c.query(`delete from public.projects where id = 'P38'`));
    const p38Left = (await c.query(`select count(*)::int n from public.projects where id='P38'`)).rows[0].n;
    rec('T39', lo39.ok && lo39.r.rowCount === 0 && p38Left === 1, `loanOfficerDelete=rows=${lo39.ok ? lo39.r.rowCount : 'refused'} stillExists=${p38Left === 1}`);

    const m2Budget = await hasBudget(demoUid(2));
    const tplNoGrant = await as(c, demoUid(2), 'authenticated', () => c.query(`select public.create_project_from_template('company-registration','Gated A','Owner','Sponsor','DIV1','Dept','Obj',500,current_date)`));
    const tplGrant = await as(c, demoUid(3), 'authenticated', () => c.query(`select public.create_project_from_template('company-registration','Gated B','Owner','Sponsor','DIV1','Dept','Obj',500,current_date)`));
    rec('T40', !m2Budget && !tplNoGrant.ok && /budget permission/.test(tplNoGrant.e) && tplGrant.ok,
      `managerNoGrant=${tplNoGrant.ok ? 'allowed' : 'refused: ' + tplNoGrant.e} managerWithGrant=${tplGrant.ok ? 'allowed' : 'refused: ' + tplGrant.e}`);

    let svc41;
    await c.query('begin');
    try {
      await c.query(`select set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '{"role":"service_role"}', true)`);
      await c.query('set local role service_role');
      await c.query(`update public.projects set budget = 1 where id = 'P26'`);
      await c.query('commit');
      svc41 = 'allowed';
    } catch (e) {
      await c.query('rollback');
      svc41 = e.message;
    }
    const p26Budget = Number((await c.query(`select budget from public.projects where id='P26'`)).rows[0].budget);
    rec('T41', /budget permission/.test(svc41) && p26Budget === 1200, `serviceRoleBudgetChange=${svc41.slice(0, 80)} budget=${p26Budget}`);

    // T42-T46 (035, review V5-V8): request-based project creation needs the budget permission; admins get no budget bypass (D-06);
    // grants must be attributed to the caller; a budget-only grant cannot change other project fields; grants are visible only to admins and the holder
    const rqNo = (await c.query(`insert into public.management_requests(title,request_type,amount,division_id,status,requested_by,justification) values ('T42 no grant','project',500,'DIV1','approved','Manager','a long enough justification here') returning id`)).rows[0].id;
    const rqGr = (await c.query(`insert into public.management_requests(title,request_type,amount,division_id,status,requested_by,justification) values ('T42 grant','project',500,'DIV1','approved','Manager','a long enough justification here') returning id`)).rows[0].id;
    const reqNoGrant = await as(c, demoUid(2), 'authenticated', () => c.query(`select public.create_project_from_request($1,'Owner',current_date)`, [rqNo]));
    const reqGrant = await as(c, demoUid(3), 'authenticated', () => c.query(`select public.create_project_from_request($1,'Owner',current_date)`, [rqGr]));
    const reqNoRows = (await c.query(`select count(*)::int n from public.projects where request_id=$1`, [rqNo])).rows[0].n;
    const reqGrBudget = Number((await c.query(`select budget from public.projects where request_id=$1`, [rqGr])).rows[0]?.budget);
    rec('T42', !reqNoGrant.ok && /budget permission/.test(reqNoGrant.e) && reqNoRows === 0 && reqGrant.ok && reqGrBudget === 500,
      `managerNoGrant=${reqNoGrant.ok ? 'allowed' : 'refused: ' + reqNoGrant.e} managerWithGrant=${reqGrant.ok ? 'allowed' : 'refused: ' + reqGrant.e} budget=${reqGrBudget}`);

    const b43Before = Number((await c.query(`select budget from public.projects where id='P26'`)).rows[0].budget);
    const adm43 = await as(c, A, 'authenticated', () => c.query(`update public.projects set budget = 1 where id='P26'`));
    const b43After = Number((await c.query(`select budget from public.projects where id='P26'`)).rows[0].budget);
    rec('T43', !adm43.ok && /budget permission/.test(adm43.e) && b43After === b43Before,
      `adminNoSeatBudgetChange=${adm43.ok ? 'rows=' + adm43.r.rowCount : 'refused'} budget=${b43After}`);

    const sidA = await sid(A), sidLO = await sid(demoUid(4)), sidCEO = await sid(demoUid(1));
    const g44Mismatch = await as(c, A, 'authenticated', () => c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values ($1,'finance.records.read',$2,'attribution test grant')`, [sidLO, sidCEO]));
    const g44Own = await as(c, A, 'authenticated', () => c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values ($1,'finance.records.read',$2,'attribution test grant')`, [sidLO, sidA]));
    const g44Stored = (await c.query(`select count(*)::int n from public.staff_permissions where staff_id=$1 and granted_by=$2 and reason='attribution test grant'`, [sidLO, sidA])).rows[0].n;
    const sidC = await sid(C);
    const g44Cashier = await as(c, C, 'authenticated', () => c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values ($1,'finance.records.read',$2,'cashier attempt grant')`, [sidLO, sidC]));
    rec('T44', !g44Mismatch.ok && /granted_by/.test(g44Mismatch.e) && g44Own.ok && g44Stored === 1 && !g44Cashier.ok,
      `mismatchGrantor=${g44Mismatch.ok ? 'allowed' : 'refused'} ownGrantor=${g44Own.ok ? 'allowed' : 'refused: ' + g44Own.e} cashierGrant=${g44Cashier.ok ? 'allowed' : 'refused'}`);

    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start,effective_end) values ($1,'projects.edit_budget',$2,'Cashier budget cover for test',current_date-1,current_date+5)`, [await sid(demoUid(5)), sidCEO]);
    const name45Before = (await c.query(`select name from public.projects where id='P26'`)).rows[0].name;
    const cashBudget = await as(c, demoUid(5), 'authenticated', () => c.query(`update public.projects set budget = 1300 where id='P26'`));
    const cashName = await as(c, demoUid(5), 'authenticated', () => c.query(`update public.projects set name = 'Renamed by cashier' where id='P26'`));
    const p45 = (await c.query(`select budget, name from public.projects where id='P26'`)).rows[0];
    rec('T45', cashBudget.ok && cashBudget.r.rowCount === 1 && !cashName.ok && /only the project budget/.test(cashName.e)
      && Number(p45.budget) === 1300 && p45.name === name45Before,
      `cashierBudget=${cashBudget.ok ? 'rows=' + cashBudget.r.rowCount : 'refused: ' + cashBudget.e} cashierName=${cashName.ok ? 'allowed' : 'refused'} budget=${p45.budget}`);

    const countAs = async (uid, sql, params) => (await as(c, uid, 'authenticated', () => c.query(sql, params))).r?.rows[0].n;
    const pp = `select count(*)::int n from public.position_permissions where position_id=$1`;
    const sp = `select count(*)::int n from public.staff_permissions where staff_id<>$1`;
    const pp4 = await countAs(demoUid(4), pp, [seatBudget]), pp3 = await countAs(demoUid(3), pp, [seatBudget]), ppA = await countAs(A, pp, [seatBudget]);
    const sp4 = await countAs(demoUid(4), sp, [sidLO]), spA = await countAs(A, sp, [sidA]);
    rec('T46', pp4 === 0 && pp3 >= 1 && ppA >= 1 && sp4 === 0 && spA >= 1,
      `seatGrantsLoanOfficerNonHolder=${pp4} seatGrantsHolder=${pp3} seatGrantsAdmin=${ppA} otherStaffGrantsLoanOfficer=${sp4} otherStaffGrantsAdmin=${spA}`);

    const wsa = await c.query(`select grantee from information_schema.routine_privileges where routine_name='write_audit_decision' and grantee in ('anon','authenticated','service_role','PUBLIC')`);
    console.log('write_audit_decision grants:', wsa.rows.length);
  } catch (e) {
    console.log('ABORT', e.message);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(JSON.stringify(results));
  const failed = results.filter(r => !r.ok).length;
  if (failed || !results.length) { console.log(`FAILED: ${failed} failing check(s) of ${results.length}`); process.exitCode = 1; }
  else console.log(`ALL ${results.length} CHECKS PASS`);
})();

