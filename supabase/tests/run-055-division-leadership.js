const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition } = require('./helpers/position-workflow');

// Applies every migration to an empty embedded Postgres and tests 055 (division leadership).
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-055-division-leadership.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-leadership');
const PORT = 54355;
fs.rmSync(dataDir, { recursive: true, force: true });

const E = '00000000-0000-0000-0000-0000000000e5'; // ordinary employee, no grants
const M = '00000000-0000-0000-0000-0000000000a5'; // manager role, no grants
const A = '00000000-0000-0000-0000-0000000000d5'; // administrator role, no grants
const H = '00000000-0000-0000-0000-0000000000b5'; // explicit org.manage_divisions grant
const P = '00000000-0000-0000-0000-0000000000c5'; // explicit org.manage_appointments grant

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

const denied = (r) => !r.ok && /required|row-level security|42501/.test(r.e);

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

    await c.query(`insert into auth.users(id,email) values ('${E}','e@t'),('${M}','m@t'),('${A}','a@t'),('${H}','h@t'),('${P}','p@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role,email,phone,work_email,branch) values
      ('${E}','Ordinary Staff','staff','staff@t','0970000003','staff@t','Lusaka'),
      ('${M}','Ops Manager','manager','mgr@t','0970000002','mgr@t','Head Office'),
      ('${A}','System Admin','admin','admin@t','0970000005','admin@t','Head Office'),
      ('${H}','Division Manager','staff','div@t','0970000004','div@t','Head Office'),
      ('${P}','Appointments Officer','staff','app@t','0970000006','app@t','Head Office')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sA = await sid(A), sH = await sid(H), sP = await sid(P), sE = await sid(E), sM = await sid(M);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values
      ($1,'org.manage_divisions',$2,'Division management (test fixture)'),
      ($3,'org.manage_appointments',$2,'Appointments (test fixture)')`, [sH, sA, sP]);

    await provisionWorkflowActors(c, sA);
    // Fixture: a supervisory org, a Corporate head seat, and a Financial head seat (for cross-division checks).
    // Seats are created through the position workflow; divisions are derived from each department.
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Test Executive Office',true) returning id`)).rows[0].id;
    const deptCorp = (await c.query(`insert into public.departments(name,division_id,status) values ('Leadership Corporate Dept','corporate','active') returning id`)).rows[0].id;
    const deptFin = (await c.query(`insert into public.departments(name,division_id,status) values ('Leadership Financial Dept','financial','active') returning id`)).rows[0].id;
    const headCorp = await createApprovedPosition(c, { title: 'Head of Corporate', supervisory_org_id: org, department_id: deptCorp, is_approver: true });
    const headFin = await createApprovedPosition(c, { title: 'Head of Financial', supervisory_org_id: org, department_id: deptFin, is_approver: true });

    // L1: the new reads are closed to anonymous callers.
    const anonHist = await as(c, null, async () => (await c.query(`select * from public.v_division_head_history`)).rows);
    const anonGrants = await as(c, null, async () => (await c.query(`select * from public.v_division_manage_grants`)).rows);
    check('L1', !anonHist.ok && !anonGrants.ok, `anonHistory=${anonHist.ok ? 'READ' : 'DENIED'} anonGrants=${anonGrants.ok ? 'READ' : 'DENIED'}`);

    // L2: choosing the head seat needs org.manage_divisions. Titles and roles grant nothing.
    const setM = await as(c, M, async () => c.query(`select public.set_division_head_position('corporate', $1)`, [headCorp]));
    const setA = await as(c, A, async () => c.query(`select public.set_division_head_position('corporate', $1)`, [headCorp]));
    const setE = await as(c, E, async () => c.query(`select public.set_division_head_position('corporate', $1)`, [headCorp]));
    check('L2', denied(setM) && denied(setA) && denied(setE), `manager=${setM.ok ? 'SET' : 'DENIED'} admin=${setA.ok ? 'SET' : 'DENIED'} staff=${setE.ok ? 'SET' : 'DENIED'}`);

    // L3: a permitted holder sets the head seat. A seat from another division is rejected.
    const setOk = await as(c, H, async () => c.query(`select public.set_division_head_position('corporate', $1)`, [headCorp]));
    const crossBad = await as(c, H, async () => c.query(`select public.set_division_head_position('corporate', $1)`, [headFin]));
    const headId = (await c.query(`select head_position_id from public.divisions where id='corporate'`)).rows[0].head_position_id;
    check('L3', setOk.ok && headId === headCorp && !crossBad.ok && /active position in this division/.test(crossBad.e),
      `set=${setOk.ok} crossDivision=${crossBad.ok ? 'ACCEPTED' : 'REJECTED'}`);

    // L4: appointing a head needs org.manage_appointments. The division permission alone is not enough.
    const appH = await as(c, H, async () => c.query(`select public.appoint_division_head('corporate', $1, current_date - 10, 'Initial appointment of head')`, [sE]));
    const appE = await as(c, E, async () => c.query(`select public.appoint_division_head('corporate', $1, current_date - 10, 'Initial appointment of head')`, [sE]));
    check('L4', denied(appH) && denied(appE), `divisionOnly=${appH.ok ? 'APPOINTED' : 'DENIED'} staff=${appE.ok ? 'APPOINTED' : 'DENIED'}`);

    // L5: appointment rules. Short reason rejected. Valid appointment ends the prior head the day before.
    const shortR = await as(c, P, async () => c.query(`select public.appoint_division_head('corporate', $1, current_date - 10, 'short')`, [sE]));
    const first = await as(c, P, async () => (await c.query(`select public.appoint_division_head('corporate', $1, current_date - 10, 'Initial appointment of head') as id`, [sE])).rows[0].id);
    const second = await as(c, P, async () => (await c.query(`select public.appoint_division_head('corporate', $1, current_date - 1, 'Transfer of headship') as id`, [sM])).rows[0].id);
    const late = await as(c, P, async () => c.query(`select public.appoint_division_head('corporate', $1, current_date - 1, 'Same-day clash')`, [sH]));
    const rows = (await c.query(`select staff_id, effective_start, effective_end, kind from public.position_assignments where position_id=$1 order by effective_start`, [headCorp])).rows;
    const endedDayBefore = (await c.query(`select (effective_end = current_date - 2) as ok from public.position_assignments where position_id=$1 and staff_id=$2`, [headCorp, sE])).rows[0].ok === true;
    const currentIsSecond = rows.length === 2 && rows[1].staff_id === sM && rows[1].effective_end === null;
    check('L5', !shortR.ok && first.ok && second.ok && !late.ok && /later start date/.test(late.e) && currentIsSecond && endedDayBefore,
      `shortReason=${shortR.ok ? 'ACCEPTED' : 'REJECTED'} handover=${currentIsSecond ? 'OK' : 'WRONG'} sameDayClash=${late.ok ? 'ACCEPTED' : 'REJECTED'} endedDayBefore=${endedDayBefore}`);

    // L6: head history keeps every past holder. Only one is current. Ordinary staff can read it, anonymous cannot.
    const hist = await as(c, E, async () => (await c.query(`select full_name, kind, effective_end, is_current from public.v_division_head_history where division_id='corporate' order by effective_start`)).rows);
    const curCount = hist.ok ? hist.r.filter(r => r.is_current).length : -1;
    check('L6', hist.ok && hist.r.length === 2 && curCount === 1 && hist.r[1].full_name === 'Ops Manager',
      `rows=${hist.ok ? hist.r.length : 'denied'} current=${curCount} currentHolder=${hist.ok && hist.r[1] ? hist.r[1].full_name : '-'}`);

    // L7: granting org.manage_divisions. Manager cannot grant. Permitted holder grants with a reason.
    const grantM = await as(c, M, async () => c.query(`select public.grant_division_manage($1, 'Division lead appointment')`, [sM]));
    const grantOk = await as(c, H, async () => c.query(`select public.grant_division_manage($1, 'Division lead appointment')`, [sM]));
    const grantDup = await as(c, H, async () => c.query(`select public.grant_division_manage($1, 'Division lead appointment')`, [sM]));
    const grantNoReason = await as(c, H, async () => c.query(`select public.grant_division_manage($1, '')`, [sE]));
    const mCanCreate = await as(c, M, async () => (await c.query(`select public.create_division('Granted Division Test')`)).rows);
    check('L7', denied(grantM) && grantOk.ok && /already has/.test(grantDup.e || '') && !grantNoReason.ok && mCanCreate.ok,
      `managerGrant=${grantM.ok ? 'GRANTED' : 'DENIED'} grant=${grantOk.ok ? 'OK' : 'FAILED'} duplicate=${grantDup.ok ? 'ACCEPTED' : 'REJECTED'} emptyReason=${grantNoReason.ok ? 'ACCEPTED' : 'REJECTED'} grantedCanCreate=${mCanCreate.ok}`);

    // L8: revoking. Self-revoke rejected. Revoked person loses access. Grant rows are ended, not deleted.
    const selfRev = await as(c, H, async () => c.query(`select public.revoke_division_manage($1)`, [sH]));
    const sameDay = await as(c, H, async () => c.query(`select public.revoke_division_manage($1)`, [sM]));
    // Fixture: the grant was made yesterday, the normal case. Superuser change, as in a history backfill.
    await c.query(`update public.staff_permissions set effective_start = current_date - 1 where staff_id=$1 and permission_code='org.manage_divisions'`, [sM]);
    const rev = await as(c, H, async () => c.query(`select public.revoke_division_manage($1)`, [sM]));
    const mAfter = await as(c, M, async () => c.query(`select public.create_division('Should Fail Division')`));
    const revAgain = await as(c, H, async () => c.query(`select public.revoke_division_manage($1)`, [sM]));
    const mRows = (await c.query(`select count(*)::int as n from public.staff_permissions where staff_id=$1 and permission_code='org.manage_divisions'`, [sM])).rows[0].n;
    check('L8', !selfRev.ok && !sameDay.ok && /starts today/.test(sameDay.e) && rev.ok && denied(mAfter) && !revAgain.ok && /no active/.test(revAgain.e) && mRows === 1,
      `selfRevoke=${selfRev.ok ? 'ALLOWED' : 'REJECTED'} sameDay=${sameDay.ok ? 'ALLOWED' : 'REJECTED'} revoked=${rev.ok} afterRevoke=${mAfter.ok ? 'CREATED' : 'DENIED'} rowsKept=${mRows}`);

    // L9: the grant list shows current status to an administrator. Migration 059 made the view invoker-run, so an
    //      ordinary employee sees only their own grant rows (reasons stay protected). Anonymous cannot read it.
    const grants = await as(c, A, async () => (await c.query(`select full_name, is_current from public.v_division_manage_grants where staff_id=$1 order by effective_start`, [sM])).rows);
    const grantsH = await as(c, A, async () => (await c.query(`select full_name, is_current from public.v_division_manage_grants where staff_id=$1`, [sH])).rows);
    const grantsE = await as(c, E, async () => (await c.query(`select grant_id from public.v_division_manage_grants where staff_id=$1`, [sM])).rows);
    check('L9', grants.ok && grants.r.length === 1 && grants.r.every(r => !r.is_current) && grantsH.ok && grantsH.r[0].is_current === true && grantsE.ok && grantsE.r.length === 0,
      `managerGrantRows=${grants.ok ? grants.r.length : 'denied'} managerCurrent=${grants.ok && grants.r.some(r => r.is_current)} holderCurrent=${grantsH.ok && grantsH.r[0] ? grantsH.r[0].is_current : 'n/a'} employeeOthersRows=${grantsE.ok ? grantsE.r.length : 'denied'}`);

    // L10: a seat cannot be reassigned to another division by changing the division's head link alone.
    //      Clearing the head is allowed for a permitted holder and keeps history rows.
    const clear = await as(c, H, async () => c.query(`select public.set_division_head_position('corporate', null)`));
    const histAfter = (await c.query(`select count(*)::int as n from public.position_assignments where position_id=$1`, [headCorp])).rows[0].n;
    check('L10', clear.ok && histAfter === 2, `cleared=${clear.ok} historyRowsKept=${histAfter}`);
  } catch (e) {
    failures++;
    console.log('FAIL unexpected error:', e.message);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASSED' : `${failures} FAILED`);
  process.exit(failures === 0 ? 0 : 1);
})();
