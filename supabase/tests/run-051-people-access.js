const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 051 (employee profile and Unassigned access rules).
// Covers restricted staff columns, Unassigned gating, profile edit gating, assignment writes and the people access flags.
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-051-people-access.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-people-access');
const PORT = 54351;
fs.rmSync(dataDir, { recursive: true, force: true });

const E = '00000000-0000-0000-0000-0000000000e1'; // ordinary employee, no seat, no grants
const M = '00000000-0000-0000-0000-0000000000a1'; // manager role, no seat, no grants
const C = '00000000-0000-0000-0000-0000000000c1'; // CEO role with a seat, no grants
const H = '00000000-0000-0000-0000-0000000000b1'; // HR-assigned employee (dated grants), no seat
const A = '00000000-0000-0000-0000-0000000000d1'; // administrator role, no grants, no seat
const D = '00000000-0000-0000-0000-0000000000f1'; // designated management user: seat carries view_unassigned + manage_appointments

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
    await c.query(`insert into auth.users(id,email) values ('${E}','e@t'),('${M}','m@t'),('${C}','c@t'),('${H}','h@t'),('${A}','a@t'),('${D}','d@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role,phone,address,dob,em_name,em_phone,work_email,work_phone,branch) values
      ('${C}','Chief Exec','ceo','0970000001','1 Plot Lane','1970-01-01','Kin C','0970900001','ceo@trimeldal.test','0211000001','Head Office'),
      ('${M}','Ops Manager','manager','0970000002','2 Plot Lane','1980-02-02','Kin M','0970900002','mgr@trimeldal.test','0211000002','Head Office'),
      ('${E}','Ordinary Staff','staff','0970000003','3 Plot Lane','1990-03-03','Kin E','0970900003','staff@trimeldal.test','0211000003','Lusaka'),
      ('${H}','HR Officer','staff','0970000004','4 Plot Lane','1985-04-04','Kin H','0970900004','hr@trimeldal.test','0211000004','Head Office'),
      ('${A}','System Admin','admin','0970000005','5 Plot Lane','1975-05-05','Kin A','0970900005','admin@trimeldal.test','0211000005','Head Office'),
      ('${D}','Personnel Lead','staff','0970000007','7 Plot Lane','1972-07-07','Kin D','0970900007','personnel@trimeldal.test','0211000007','Head Office')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sC = await sid(C), sM = await sid(M), sE = await sid(E), sH = await sid(H), sA = await sid(A), sD = await sid(D);

    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Org',true) returning id`)).rows[0].id;
    const mkPos = async (title, reportsTo) => (await c.query(
      `insert into public.positions(title,supervisory_org_id,is_approver,reports_to_position_id,approval_status) values ($1,$2,true,$3,'approved') returning id`,
      [title, org, reportsTo])).rows[0].id;
    const pCEO = await mkPos('Chief Executive Officer', null);
    const pPersonnel = await mkPos('Personnel Lead', pCEO);
    const pVacant = await mkPos('Vacant Seat', pCEO);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive'),($3,$4,'substantive')`,
      [pCEO, sC, pPersonnel, sD]);
    // Designated management: the seat carries the Unassigned and assignment permissions.
    for (const code of ['people.view_unassigned', 'org.manage_appointments']) {
      await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,$2,$3,'Designated management (test fixture)')`, [pPersonnel, code, sA]);
    }
    // HR-assigned employee: dated grants (granted by the administrator).
    for (const code of ['people.read_confidential', 'people.edit_profile', 'people.view_unassigned']) {
      await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values ($1,$2,$3,'HR duties (test fixture)')`, [sH, code, sA]);
    }

    // U1: restricted columns are not readable through the table by any role that used to read them.
    const colPriv = await c.query(`select has_column_privilege('authenticated','public.staff','phone','SELECT') as p, has_column_privilege('authenticated','public.staff','dob','SELECT') as d, has_column_privilege('authenticated','public.staff','full_name','SELECT') as n`);
    const mgrPhone = await as(c, M, rows(c, 'select phone from public.staff'));
    const adminPhone = await as(c, A, rows(c, 'select em_phone from public.staff'));
    check('U1', !colPriv.rows[0].p && !colPriv.rows[0].d && colPriv.rows[0].n && !mgrPhone.ok && !adminPhone.ok,
      `phoneGrant=${colPriv.rows[0].p} dobGrant=${colPriv.rows[0].d} nameGrant=${colPriv.rows[0].n} managerPhone=${mgrPhone.ok ? 'READ' : 'DENIED'} adminEmPhone=${adminPhone.ok ? 'READ' : 'DENIED'}`);

    // U2: row access is unchanged. Managers and admins still see every row's non-confidential columns.
    const mgrRows = await as(c, M, rows(c, 'select full_name, branch from public.staff order by full_name'));
    check('U2', mgrRows.ok && mgrRows.r.length === 6, `managerRows=${mgrRows.ok ? mgrRows.r.length : mgrRows.e}`);

    // U3: Unassigned list is gated. Only people.view_unassigned holders receive rows.
    const unassigned = {};
    for (const [label, uid] of [['employee', E], ['manager', M], ['ceo', C], ['admin', A], ['hr', H], ['designated', D]]) {
      const r = await as(c, uid, rows(c, 'select full_name from public.v_unassigned_staff order by full_name'));
      unassigned[label] = r.ok ? r.r.map(x => x.full_name).join('|') : `ERR ${r.e}`;
    }
    const list = 'HR Officer|Ops Manager|Ordinary Staff|System Admin';
    check('U3', ['employee', 'manager', 'ceo', 'admin'].every(k => unassigned[k] === '') &&
      unassigned.hr === list && unassigned.designated === list, JSON.stringify(unassigned));

    // U4: the people access flags match each account's grants.
    const access = {};
    for (const [label, uid] of [['employee', E], ['manager', M], ['ceo', C], ['admin', A], ['hr', H], ['designated', D]]) {
      const r = await as(c, uid, rows(c, 'select public.my_people_access() as v'));
      access[label] = r.ok ? r.r[0].v : { error: r.e };
    }
    const flag = (who, k) => access[who] && access[who][k] === true;
    check('U4', !flag('employee', 'view_unassigned') && !flag('manager', 'edit_profile') && !flag('admin', 'read_confidential') &&
      !flag('admin', 'manage_assignments') && flag('hr', 'edit_profile') && flag('hr', 'read_confidential') &&
      flag('designated', 'view_unassigned') && flag('designated', 'manage_assignments') && !flag('designated', 'edit_profile'),
      `employee=${JSON.stringify(access.employee)} admin=${JSON.stringify(access.admin)}`);

    // P1: editing another employee's profile requires people.edit_profile. Role or seat alone is not enough.
    // An employee may edit their own record.
    const patch = JSON.stringify({ phone: '0971111111' });
    const denied = {};
    for (const [label, uid] of [['manager', M], ['ceo', C], ['admin', A], ['designated', D]]) {
      const r = await as(c, uid, rows(c, 'select public.update_staff_profile($1, $2::jsonb) as v', [sE, patch]));
      denied[label] = r.ok && r.r[0].v.denied === true ? 'DENIED' : `UNEXPECTED ${r.ok ? JSON.stringify(r.r) : r.e}`;
    }
    const empOther = await as(c, E, rows(c, 'select public.update_staff_profile($1, $2::jsonb) as v', [sH, patch]));
    denied.employeeOnOther = empOther.ok && empOther.r[0].v.denied === true ? 'DENIED' : `UNEXPECTED ${empOther.ok ? JSON.stringify(empOther.r) : empOther.e}`;
    const selfEdit = await as(c, E, rows(c, 'select public.update_staff_profile($1, $2::jsonb) as v', [sE, JSON.stringify({ phone: '0972222222' })]));
    const hrEdit = await as(c, H, rows(c, 'select public.update_staff_profile($1, $2::jsonb) as v', [sE, patch]));
    const phoneNow = (await c.query('select phone from public.staff where staff_id=$1', [sE])).rows[0].phone;
    check('P1', Object.values(denied).every(v => v === 'DENIED') && selfEdit.ok && selfEdit.r[0].v.denied === false &&
      hrEdit.ok && hrEdit.r[0].v.denied === false && phoneNow === '0971111111',
      `denied=${JSON.stringify(denied)} self=${selfEdit.ok ? JSON.stringify(selfEdit.r[0].v) : selfEdit.e} hr=${hrEdit.ok ? JSON.stringify(hrEdit.r[0].v) : hrEdit.e} phone=${phoneNow}`);

    // P2: denied edit attempts are audited (5 denials: 4 on the employee's record, 1 employee editing another).
    const audit = await c.query(`select actor_id, new_data->>'outcome' as outcome from public.audit_log where table_name='staff_profile' order by id`);
    const deniedRows = audit.rows.filter(x => x.outcome === 'DENIED').length;
    const grantedRows = audit.rows.filter(x => x.outcome === 'GRANTED').length;
    check('P2', deniedRows === 5 && grantedRows === 2, `denied=${deniedRows} granted=${grantedRows}`);

    // P3: restricted fields are read through the audited function by HR (granted) and by the owner (own record).
    // A manager cannot read another employee's restricted fields; an employee cannot read another's.
    const hrRead = await as(c, H, rows(c, 'select public.get_staff_confidential($1) as v', [sE]));
    const mgrRead = await as(c, M, rows(c, 'select public.get_staff_confidential($1) as v', [sE]));
    const selfRead = await as(c, E, rows(c, 'select public.get_staff_confidential($1) as v', [sE]));
    const empReadOther = await as(c, E, rows(c, 'select public.get_staff_confidential($1) as v', [sH]));
    check('P3', hrRead.ok && hrRead.r[0].v.phone === '0971111111' && mgrRead.ok && mgrRead.r[0].v.denied === true &&
      selfRead.ok && selfRead.r[0].v.phone === '0971111111' && empReadOther.ok && empReadOther.r[0].v.denied === true,
      `hr=${hrRead.ok ? 'GRANTED' : hrRead.e} manager=${mgrRead.ok ? (mgrRead.r[0].v.denied ? 'DENIED' : 'READ') : mgrRead.e} self=${selfRead.ok ? 'GRANTED' : selfRead.e} employeeOther=${empReadOther.ok ? (empReadOther.r[0].v.denied ? 'DENIED' : 'READ') : empReadOther.e}`);

    // A1: assignment writes need org.manage_appointments. Direct table writes are blocked for everyone else.
    const directInsert = await as(c, E, rows(c, `insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive') returning id`, [pVacant, sE]));
    const directInsertMgr = await as(c, M, rows(c, `insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive') returning id`, [pVacant, sE]));
    const fnDenied = await as(c, A, rows(c, 'select public.assign_staff_to_position($1,$2,$3,current_date,null,null,null)', [sE, pVacant, 'substantive']));
    const rowsAfterDenied = (await c.query(`select count(*)::int n from public.position_assignments where position_id=$1`, [pVacant])).rows[0].n;
    check('A1', !directInsert.ok && !directInsertMgr.ok && !fnDenied.ok && rowsAfterDenied === 0,
      `employeeDirect=${directInsert.ok ? 'WROTE' : 'DENIED'} managerDirect=${directInsertMgr.ok ? 'WROTE' : 'DENIED'} adminFunction=${fnDenied.ok ? 'WROTE' : 'DENIED'} rows=${rowsAfterDenied}`);

    // A2: the designated management user can assign, change placement, and end an assignment.
    const assigned = await as(c, D, rows(c, 'select public.assign_staff_to_position($1,$2,$3,current_date,null,null,null) as id', [sE, pVacant, 'substantive']));
    const assignId = assigned.ok ? assigned.r[0].id : null;
    const ended = assignId ? await as(c, D, rows(c, 'select public.end_staff_assignment($1,$2)', [assignId, new Date(Date.now() + 86400000).toISOString().slice(0, 10)])) : { ok: false, e: 'no assignment' };
    const sE_check = await as(c, D, rows(c, 'select 1 from public.v_unassigned_staff')); // designated user still reads the list
    check('A2', assigned.ok && ended.ok && sE_check.ok, `assign=${assigned.ok ? 'OK' : assigned.e} end=${ended.ok ? 'OK' : ended.e}`);

    // A3: acting appointments keep the 90-day limit and cannot be self-authorised, even through the function.
    const longActing = await as(c, D, rows(c, `select public.assign_staff_to_position($1,$2,'acting',current_date,current_date + 120,$3,'test') as id`, [sE, pVacant, sD]));
    const selfActing = await as(c, D, rows(c, `select public.assign_staff_to_position($1,$2,'acting',current_date,current_date + 30,$3,'test') as id`, [sD, pVacant, sD]));
    check('A3', !longActing.ok && !selfActing.ok, `over90=${longActing.ok ? 'ALLOWED' : 'DENIED'} selfAuthorised=${selfActing.ok ? 'ALLOWED' : 'DENIED'}`);

    console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILED`);
  } catch (e) {
    failures++;
    console.log('ERROR', e.message);
  } finally {
    await c.end();
    await pg.stop();
    fs.rmSync(dataDir, { recursive: true, force: true });
    process.exit(failures === 0 ? 0 : 1);
  }
})();
