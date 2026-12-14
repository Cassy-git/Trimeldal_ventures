const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 048 (organisation visibility model):
// directory scope, chart names, unassigned staff, confidential-read gate with audit, anon and inactive users.
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-048-org-directory.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-org-directory');
const PORT = 54348;
fs.rmSync(dataDir, { recursive: true, force: true });

const E = '00000000-0000-0000-0000-0000000000e1'; // ordinary employee, no seat (unassigned)
const M = '00000000-0000-0000-0000-0000000000a1'; // manager with a seat
const C = '00000000-0000-0000-0000-0000000000c1'; // CEO with a seat
const H = '00000000-0000-0000-0000-0000000000b1'; // HR-authorised employee (grant), no seat
const A = '00000000-0000-0000-0000-0000000000d1'; // administrator, no grant, no seat
const I = '00000000-0000-0000-0000-0000000000f1'; // inactive employee who still holds a seat row
const UNK = '00000000-0000-0000-0000-0000000000ff'; // no staff record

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

let failures = 0;
const check = (id, ok, note) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${id} ${note || ''}`);
  if (!ok) failures++;
};

async function as(c, uid, fn) {
  await c.query('begin');
  try {
    await c.query(`select set_config('request.jwt.claim.sub', $1, true), set_config('request.jwt.claims', $2, true)`,
      [uid || '', JSON.stringify({ sub: uid, email: 'x@test' })]);
    await c.query(uid ? 'set local role authenticated' : 'set local role anon');
    const r = await fn();
    await c.query('commit');
    return { ok: true, r };
  } catch (e) {
    await c.query('rollback');
    return { ok: false, e: e.message };
  }
}

const rows = (c, sql, params) => async () => (await c.query(sql, params)).rows;

(async () => {
  const pg = new EmbeddedPostgres({ databaseDir: dataDir, user: 'postgres', password: 'postgres', port: PORT, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: PORT, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  try {
    await c.query(shim);
    await c.query("select set_config('request.jwt.claims','{}',false)");
    const files = fs.readdirSync(path.join(repo, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
    for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
    console.log(`applied ${files.length} migrations`);

    // Fixtures (postgres role bypasses RLS).
    await c.query(`insert into auth.users(id,email) values ('${E}','e@t'),('${M}','m@t'),('${C}','c@t'),('${H}','h@t'),('${A}','a@t'),('${I}','i@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role,phone,address,dob,em_name,em_phone,work_email,work_phone,branch) values
      ('${C}','Chief Exec','ceo','0970000001','1 Plot Lane','1970-01-01','Kin C','0970900001','ceo@trimeldal.test','0211000001','Head Office'),
      ('${M}','Ops Manager','manager','0970000002','2 Plot Lane','1980-02-02','Kin M','0970900002','mgr@trimeldal.test','0211000002','Head Office'),
      ('${E}','Ordinary Staff','staff','0970000003','3 Plot Lane','1990-03-03','Kin E','0970900003','staff@trimeldal.test','0211000003','Lusaka'),
      ('${H}','HR Officer','staff','0970000004','4 Plot Lane','1985-04-04','Kin H','0970900004','hr@trimeldal.test','0211000004','Head Office'),
      ('${A}','System Admin','admin','0970000005','5 Plot Lane','1975-05-05','Kin A','0970900005','admin@trimeldal.test','0211000005','Head Office'),
      ('${I}','Left Company','staff','0970000006','6 Plot Lane','1995-06-06','Kin I','0970900006','left@trimeldal.test','0211000006','Lusaka')`);
    await c.query(`update public.staff set is_active=false, status='terminated', status_reason='Left the company (test fixture)' where user_id='${I}'`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sC = await sid(C), sM = await sid(M), sH = await sid(H), sA = await sid(A), sI = await sid(I), sE = await sid(E);

    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Org',true) returning id`)).rows[0].id;
    const mkPos = async (title, reportsTo) => (await c.query(
      `insert into public.positions(title,supervisory_org_id,is_approver,reports_to_position_id,approval_status) values ($1,$2,true,$3,'approved') returning id`,
      [title, org, reportsTo])).rows[0].id;
    const pCEO = await mkPos('Chief Executive Officer', null);
    const pMgr = await mkPos('Operations Manager', pCEO);
    const pDept = await mkPos('Department Head Seat', pCEO);   // vacant
    const pGhost = await mkPos('Ghost Seat', pCEO);            // held by an inactive employee, so vacant
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive'),($3,$4,'substantive'),($5,$6,'substantive')`,
      [pCEO, sC, pMgr, sM, pGhost, sI]);

    // HR-authorised employee: a dated grant of the restricted-read permission (granted by the administrator).
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values ($1,'people.read_confidential',$2,'HR officer for employee records')`, [sH, sA]);

    // D1: directory returns the 5 active employees for every active account and never the inactive one.
    const dirCounts = {};
    for (const [label, uid] of [['employee', E], ['manager', M], ['ceo', C], ['hr', H], ['admin', A]]) {
      const r = await as(c, uid, rows(c, 'select full_name from public.v_staff_directory order by full_name'));
      dirCounts[label] = r.ok ? r.r.length : r.e;
    }
    const inactiveSeen = await as(c, E, rows(c, `select 1 from public.v_staff_directory where full_name='Left Company'`));
    check('D1', Object.values(dirCounts).every(v => v === 5) && inactiveSeen.ok && inactiveSeen.r.length === 0,
      `counts=${JSON.stringify(dirCounts)} inactiveVisible=${inactiveSeen.ok ? inactiveSeen.r.length : inactiveSeen.e}`);

    // D2: staff table RLS is unchanged. An ordinary employee still sees only their own row, and the directory shows no contact or pay data.
    const own = await as(c, E, rows(c, 'select staff_id from public.staff'));
    const dirCols = await as(c, E, rows(c, `select column_name from information_schema.columns where table_schema='public' and table_name='v_staff_directory' order by ordinal_position`));
    const leaked = ['phone', 'address', 'dob', 'gender', 'nationality', 'em_name', 'em_rel', 'em_phone']
      .filter(col => dirCols.ok && dirCols.r.some(x => x.column_name === col));
    check('D2', own.ok && own.r.length === 1 && dirCols.ok && leaked.length === 0,
      `ownStaffRows=${own.ok ? own.r.length : own.e} directoryColumns=${dirCols.ok ? dirCols.r.map(x => x.column_name).join(',') : dirCols.e} leaked=${leaked.join(',')}`);

    // D3: chart shows names for every holder to an ordinary employee; seats without an active holder are vacant.
    const chart = await as(c, E, rows(c, 'select position_title, full_name, is_vacant from public.v_org_chart order by position_title'));
    const named = chart.ok ? chart.r.filter(x => !x.is_vacant).map(x => x.full_name).sort() : [];
    const vacant = chart.ok ? chart.r.filter(x => x.is_vacant).map(x => x.position_title).sort() : [];
    check('D3', chart.ok && JSON.stringify(named) === JSON.stringify(['Chief Exec', 'Ops Manager']) &&
      JSON.stringify(vacant) === JSON.stringify(['Department Head Seat', 'Ghost Seat']),
      `named=${named.join('|')} vacant=${vacant.join('|')} err=${chart.e || ''}`);

    // D4: unassigned active employees are listed (no seat); seated and inactive employees are not.
    const un = await as(c, E, rows(c, 'select full_name from public.v_unassigned_staff order by full_name'));
    const unNames = un.ok ? un.r.map(x => x.full_name) : [];
    check('D4', un.ok && JSON.stringify(unNames) === JSON.stringify(['HR Officer', 'Ordinary Staff', 'System Admin']),
      `unassigned=${unNames.join('|')} err=${un.e || ''}`);

    // D5: restricted read. Only the granted HR account receives data. Others get DENIED and each attempt is audited.
    const expect = { employee: E, manager: M, ceo: C, admin: A };
    const denials = {};
    for (const [label, uid] of Object.entries(expect)) {
      const r = await as(c, uid, rows(c, 'select public.get_staff_confidential($1) as v', [sH]));
      denials[label] = r.ok && r.r[0].v.denied === true ? 'DENIED' : `UNEXPECTED ${r.ok ? JSON.stringify(r.r) : r.e}`;
    }
    const hr = await as(c, H, rows(c, 'select public.get_staff_confidential($1) as v', [sH]));
    const hrOk = hr.ok && hr.r[0].v.phone === '0970000004' && hr.r[0].v.em_phone === '0970900004';
    check('D5', Object.values(denials).every(v => v === 'DENIED') && hrOk,
      `denials=${JSON.stringify(denials)} hr=${hr.ok ? (hrOk ? 'GRANTED' : 'MISSING FIELDS') : hr.e}`);

    // D6: audit rows exist for every confidential attempt, including denials.
    const audit = await c.query(`select new_data->>'outcome' as outcome, actor_id from public.audit_log where table_name='staff_confidential' order by id`);
    const outcomes = audit.rows.map(x => x.outcome);
    check('D6', JSON.stringify(outcomes) === JSON.stringify(['DENIED', 'DENIED', 'DENIED', 'DENIED', 'GRANTED']),
      `auditOutcomes=${outcomes.join(',')}`);

    // D7: anonymous and unknown callers get nothing; inactive employee gets an empty directory.
    const anonDir = await as(c, null, rows(c, 'select 1 from public.v_staff_directory'));
    const anonChart = await as(c, null, rows(c, 'select 1 from public.v_org_chart'));
    const anonFn = await as(c, null, rows(c, 'select public.get_staff_confidential($1)', [sH]));
    const unkDir = await as(c, UNK, rows(c, 'select 1 from public.v_staff_directory'));
    const inactiveDir = await as(c, I, rows(c, 'select 1 from public.v_staff_directory'));
    check('D7', !anonDir.ok && !anonChart.ok && !anonFn.ok && unkDir.ok && unkDir.r.length === 0 && inactiveDir.ok && inactiveDir.r.length === 0,
      `anonDir=${anonDir.ok ? 'OPEN' : 'denied'} anonChart=${anonChart.ok ? 'OPEN' : 'denied'} anonFn=${anonFn.ok ? 'OPEN' : 'denied'} unknownRows=${unkDir.ok ? unkDir.r.length : unkDir.e} inactiveRows=${inactiveDir.ok ? inactiveDir.r.length : inactiveDir.e}`);

    // D8: the chart keeps its original columns in the same order; the new ones are appended.
    const cols = (await c.query(`select column_name from information_schema.columns where table_schema='public' and table_name='v_org_chart' order by ordinal_position`)).rows.map(x => x.column_name);
    const original = ['position_id','position_title','supervisory_org_id','supervisory_org_name','department_id','reports_to_position_id','is_approver','staff_id','employee_no','full_name','holder_kind','effective_start','effective_end','is_vacant'];
    check('D8', JSON.stringify(cols.slice(0, original.length)) === JSON.stringify(original) && cols.includes('department_name') && cols.includes('division_name'),
      `columns=${cols.join(',')}`);
  } catch (e) {
    failures++;
    console.log('FAIL harness', e.message);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILED`);
  process.exit(failures === 0 ? 0 : 1);
})();
