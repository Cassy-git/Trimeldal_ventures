const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition } = require('./helpers/position-workflow');

// Applies every migration to an empty embedded Postgres and tests 041 (fail-closed division access helper),
// including rollback and reapplication. Isolated data directory and port; no production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-041-division.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-division');
const PORT = 54344;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a'; // admin, no position
const H = '00000000-0000-0000-0000-000000000061'; // holder of a mapped position (corporate)
const U = '00000000-0000-0000-0000-000000000062'; // holder of an unmapped position (division_id null)
const X = '00000000-0000-0000-0000-000000000063'; // holder of a mapped position with an expired assignment
const P = '00000000-0000-0000-0000-000000000064'; // holder of a mapped position who gets suspended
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

const hasAccess = (c, uid, division) => as(c, uid, async () =>
  (await c.query('select public.has_division_access($1) as v', [division])).rows[0].v);

const applyMigrations = async (c, files) => {
  for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
};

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
    await applyMigrations(c, files);
    console.log(`applied ${files.length} migrations`);

    // Fixtures. Divisions are referenced by id only; no division is invented for a position.
    await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${H}','h@t'),('${U}','u@t'),('${X}','x@t'),('${P}','p@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values
      ('${A}','Admin','admin'),('${H}','Mapped Holder','manager'),('${U}','Unmapped Holder','manager'),
      ('${X}','Expired Holder','manager'),('${P}','Suspend Holder','manager')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sA = await sid(A);
    const sH = await sid(H), sU = await sid(U), sX = await sid(X), sP = await sid(P);
    await c.query(`insert into public.divisions(id,name) values ('corporate','Corporate'),('financial','Financial') on conflict do nothing`);
    // Departments are seeded directly (they are not under test here); positions are created through the workflow.
    const deptCorp = (await c.query(`insert into public.departments(name,division_id,status) values ('Corporate Dept','corporate','active') returning id`)).rows[0].id;
    const deptFin = (await c.query(`insert into public.departments(name,division_id,status) values ('Financial Dept','financial','active') returning id`)).rows[0].id;
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Division Test Org',true) returning id`)).rows[0].id;
    const { sid: actorSid } = await provisionWorkflowActors(c, sA);
    // Admin may suspend, but only through the dedicated permission, granted by a different actor (no self-grant).
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start)
      values ($1,'org.manage_staff_status',$2,'Test fixture grant for suspension',current_date-30)`, [sA, actorSid.GRANTOR]);
    const pH = await createApprovedPosition(c, { title: 'Corporate Seat', supervisory_org_id: org, department_id: deptCorp, is_approver: true });
    const pU = await createApprovedPosition(c, { title: 'Unmapped Seat', supervisory_org_id: org, is_approver: true });
    const pX = await createApprovedPosition(c, { title: 'Expired Seat', supervisory_org_id: org, department_id: deptFin, is_approver: true });
    const pP = await createApprovedPosition(c, { title: 'Suspend Seat', supervisory_org_id: org, department_id: deptCorp, is_approver: true });
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive'),($3,$4,'substantive'),($5,$6,'substantive')`,
      [pH, sH, pU, sU, pP, sP]);
    // Expired: started 10 days ago, ended yesterday.
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end)
      values ($1,$2,'substantive',current_date-10,current_date-1)`, [pX, sX]);

    // D1: mapped holder gets exactly their own division
    const h1 = await hasAccess(c, H, 'corporate');
    const h2 = await hasAccess(c, H, 'financial');
    check('D1', h1.ok && h1.r === true && h2.ok && h2.r === false,
      `ownDivision=${h1.ok ? h1.r : h1.e} otherDivision=${h2.ok ? h2.r : h2.e}`);

    // D2: unmapped position (division null) grants no division; null argument is refused
    const u1 = await hasAccess(c, U, 'corporate');
    const u2 = await hasAccess(c, U, null);
    check('D2', u1.ok && u1.r === false && u2.ok && u2.r === false, `unmappedHolder=${u1.ok ? u1.r : u1.e} nullArg=${u2.ok ? u2.r : u2.e}`);

    // D3: Admin status with no position grants no division access
    const a1 = await hasAccess(c, A, 'corporate');
    check('D3', a1.ok && a1.r === false, `adminNoPosition=${a1.ok ? a1.r : a1.e}`);

    // D4: expired assignment grants nothing
    const x1 = await hasAccess(c, X, 'financial');
    check('D4', x1.ok && x1.r === false, `expiredAssignment=${x1.ok ? x1.r : x1.e}`);

    // D5: unknown user (no staff record) and anonymous callers are denied
    const unk = await hasAccess(c, UNK, 'corporate');
    const anon = await hasAccess(c, null, 'corporate');
    check('D5', unk.ok && unk.r === false && !anon.ok, `unknownUser=${unk.ok ? unk.r : unk.e} anonDenied=${!anon.ok}`);

    // D6: suspended holder loses access immediately (admin suspends, then re-check)
    const before = await hasAccess(c, P, 'corporate');
    const sus = await as(c, A, () => c.query('select public.set_staff_status($1,$2,$3)', [P, 'suspended', 'Division test suspension']));
    const after = await hasAccess(c, P, 'corporate');
    check('D6', before.ok && before.r === true && sus.ok && after.ok && after.r === false,
      `beforeSuspend=${before.ok ? before.r : before.e} suspendOk=${sus.ok} afterSuspend=${after.ok ? after.r : after.e}`);

    // D7: rollback 041 drops the helpers, then reapplying 041 restores them with the same behaviour
    const rollbackSql = fs.readFileSync(path.join(repo, 'supabase', 'rollback', '041_rollback_division_access_helper.sql'), 'utf8');
    await c.query(rollbackSql);
    const gone = (await c.query(`select count(*)::int n from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where (n.nspname='public' and p.proname='has_division_access') or (n.nspname='private' and p.proname='user_division_ids')`)).rows[0].n;
    await applyMigrations(c, ['041_division_access_helper.sql']);
    const re = await hasAccess(c, H, 'corporate');
    const reDeny = await hasAccess(c, U, 'corporate');
    check('D7', gone === 0 && re.ok && re.r === true && reDeny.ok && reDeny.r === false,
      `helpersDroppedOnRollback=${gone === 0} reappliedOwnDivision=${re.ok ? re.r : re.e} reappliedUnmappedDenied=${reDeny.ok ? !reDeny.r : reDeny.e}`);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILURE(S)`);
  process.exitCode = failures === 0 ? 0 : 1;
})().catch(e => { console.error(e); process.exitCode = 1; });
