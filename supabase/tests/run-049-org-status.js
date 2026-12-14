const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Tests migration 049 (supervisory orgs under departments; position approval and lifecycle status).
// Applies migrations 000-048 to an empty embedded Postgres, seeds legacy-shaped rows, applies 049,
// then checks the backfill and the new approval, lifecycle and department rules.
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-049-org-status.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-org-status');
const PORT = 54349;
fs.rmSync(dataDir, { recursive: true, force: true });

const U1 = '00000000-0000-0000-0000-0000000000a1'; // CEO holder
const U2 = '00000000-0000-0000-0000-0000000000a2'; // Finance Officer holder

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

// Runs a statement on its own and returns the error message, or null on success.
const attempt = async (c, sql, params) => {
  try { await c.query(sql, params); return null; } catch (e) { return e.message; }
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
    const all = fs.readdirSync(path.join(repo, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
    const before049 = all.filter(f => f < '049_');
    for (const f of before049) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));

    // Legacy-shaped data (before 049): a CEO seat, a Finance Officer seat, an inactive seat, plus name-matched orgs.
    await c.query(`insert into auth.users(id,email) values ('${U1}','ceo@t'),('${U2}','fo@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${U1}','Chief Exec','ceo'),('${U2}','Finance Officer Holder','staff')`);
    await c.query(`insert into public.departments(name) values ('Finance & Administration'),('Business Operations'),('Technology & ICT')`);
    const orgs = {};
    for (const n of ['Financial Services', 'Executive Office', 'Business Operations', 'Technology & ICT']) {
      orgs[n] = (await c.query('insert into public.supervisory_orgs(name) values ($1) returning id', [n])).rows[0].id;
    }
    const pos = {};
    const mk = async (key, title, org, reportsTo, status) => {
      pos[key] = (await c.query(
        `insert into public.positions(title,supervisory_org_id,reports_to_position_id,status) values ($1,$2,$3,$4) returning id`,
        [title, orgs[org], reportsTo ? pos[reportsTo] : null, status || 'active'])).rows[0].id;
    };
    await mk('ceo', 'Chief Executive Officer', 'Executive Office', null);
    await mk('fo', 'Finance Officer', 'Financial Services', null);
    await mk('ops', 'Operations Head', 'Business Operations', 'ceo');
    await mk('old', 'Retired Clerk', 'Business Operations', null, 'inactive');
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind)
      select $1, staff_id, 'substantive' from public.staff where user_id=$2`, [pos.ceo, U1]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind)
      select $1, staff_id, 'substantive' from public.staff where user_id=$2`, [pos.ops, U2]);
    const snapBefore = (await c.query(`select p.title, r.title as reports_to, (select count(*)::int from public.position_assignments pa where pa.position_id=p.id) as holders
      from public.positions p left join public.positions r on r.id = p.reports_to_position_id order by p.title`)).rows;

    // Apply 049 to the populated database.
    await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', '049_org_subordinate_departments_and_position_status.sql'), 'utf8'));

    // B1: orgs mapped to departments; Financial Services maps to Finance & Administration; Executive Office is executive with no department.
    const orgRows = (await c.query(`select o.name, d.name as dept, o.is_executive from public.supervisory_orgs o left join public.departments d on d.id=o.department_id`)).rows;
    const org = Object.fromEntries(orgRows.map(r => [r.name, r]));
    check('B1', org['Financial Services'].dept === 'Finance & Administration' &&
      org['Business Operations'].dept === 'Business Operations' &&
      org['Technology & ICT'].dept === 'Technology & ICT' &&
      org['Executive Office'].is_executive === true && org['Executive Office'].dept === null,
      JSON.stringify(orgRows));

    // B2: Finance Officer seat takes its org's department; reports_to and holders are unchanged.
    const snapAfter = (await c.query(`select p.title, r.title as reports_to, (select count(*)::int from public.position_assignments pa where pa.position_id=p.id) as holders
      from public.positions p left join public.positions r on r.id = p.reports_to_position_id order by p.title`)).rows;
    const fo = (await c.query(`select d.name from public.positions p join public.departments d on d.id=p.department_id where p.id=$1`, [pos.fo])).rows[0];
    check('B2', fo && fo.name === 'Finance & Administration' && JSON.stringify(snapBefore) === JSON.stringify(snapAfter),
      `financeOfficerDept=${fo && fo.name} reportingAndHoldersUnchanged=${JSON.stringify(snapBefore) === JSON.stringify(snapAfter)}`);

    // B3: existing active seats are approved and active; the retired one keeps its status and becomes retired.
    const st = (await c.query(`select title, approval_status, lifecycle_status, status from public.positions`)).rows;
    const byTitle = Object.fromEntries(st.map(r => [r.title, r]));
    check('B3', ['Chief Executive Officer', 'Finance Officer', 'Operations Head'].every(t => byTitle[t].approval_status === 'approved' && byTitle[t].lifecycle_status === 'active' && byTitle[t].status === 'active') &&
      byTitle['Retired Clerk'].lifecycle_status === 'retired' && byTitle['Retired Clerk'].status === 'inactive' && byTitle['Retired Clerk'].approval_status === 'approved',
      JSON.stringify(st));

    // B4: existing seats stay visible on the chart (3 operational seats, one vacancy-free row per holder).
    const chartBefore = (await c.query(`select count(*)::int n from public.v_org_chart where position_id in ($1,$2,$3)`, [pos.ceo, pos.fo, pos.ops])).rows[0].n;
    check('B4', chartBefore === 3, `chartRowsForLegacySeats=${chartBefore}`);

    // Migration 050: new seats default to unapproved; the chart shows unapproved seats with their status.
    await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', '050_position_unapproved_default_and_chart_label.sql'), 'utf8'));

    // S1: a new seat defaults to unapproved and active, is inactive (not authoritative), and has a department.
    await c.query(`insert into public.positions(title,supervisory_org_id) values ('Default Seat',$1)`, [orgs['Business Operations']]);
    const dflt = (await c.query(`select approval_status, lifecycle_status, status, department_id from public.positions where title='Default Seat'`)).rows[0];
    check('S1', dflt.approval_status === 'unapproved' && dflt.lifecycle_status === 'active' && dflt.status === 'inactive' &&
      dflt.department_id !== null, JSON.stringify(dflt));

    // S2: an unapproved seat is shown on the chart with status unapproved; approving it makes it operational.
    const uid = (await c.query(`insert into public.positions(title,supervisory_org_id,approval_status) values ('Proposed Seat',$1,'unapproved') returning id`, [orgs['Business Operations']])).rows[0].id;
    const shownUnapproved = (await c.query(`select approval_status from public.v_org_chart where position_id=$1`, [uid])).rows;
    const statusWhileUnapproved = (await c.query(`select status from public.positions where id=$1`, [uid])).rows[0].status;
    await c.query(`update public.positions set approval_status='approved' where id=$1`, [uid]);
    const shownAfterApproval = (await c.query(`select approval_status from public.v_org_chart where position_id=$1`, [uid])).rows;
    check('S2', shownUnapproved.length === 1 && shownUnapproved[0].approval_status === 'unapproved' && statusWhileUnapproved === 'inactive' &&
      shownAfterApproval.length === 1 && shownAfterApproval[0].approval_status === 'approved',
      `shownUnapproved=${JSON.stringify(shownUnapproved)} statusWhileUnapproved=${statusWhileUnapproved} shownAfterApproval=${JSON.stringify(shownAfterApproval)}`);

    // S9: an unapproved seat with a holder grants no authority: not in current-org views, no approver seat, no division access.
    const holderUser = '00000000-0000-0000-0000-0000000000a3';
    await c.query(`insert into auth.users(id,email) values ($1,'proposed@t')`, [holderUser]);
    await c.query(`insert into public.staff(user_id,full_name,role) values ($1,'Proposed Holder','staff')`, [holderUser]);
    const apSeat = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,division_id,approval_status)
      values ('Unapproved Approver',$1,true,null,'unapproved') returning id`, [orgs['Business Operations']])).rows[0].id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start)
      select $1, staff_id, 'substantive', current_date - 1 from public.staff where user_id=$2`, [apSeat, holderUser]);
    const inCurrentOrg = (await c.query(`select count(*)::int n from public.v_current_staff_org where position_id=$1`, [apSeat])).rows[0].n;
    const holdsApprover = (await c.query(`select private.holds_approver_seat('manager', $1) a`, [holderUser])).rows[0].a;
    check('S9', inCurrentOrg === 0 && holdsApprover === false, `inCurrentOrg=${inCurrentOrg} holdsApproverSeat=${holdsApprover}`);

    // S3: retiring a seat removes it from the chart and keeps the row for history.
    await c.query(`update public.positions set lifecycle_status='retired' where id=$1`, [uid]);
    const retired = (await c.query(`select status, (select count(*)::int from public.v_org_chart where position_id=$1) n from public.positions where id=$1`, [uid])).rows[0];
    check('S3', retired.status === 'inactive' && retired.n === 0, JSON.stringify(retired));

    // S4: invalid status values are rejected.
    const badApproval = await attempt(c, `update public.positions set approval_status='pending' where id=$1`, [uid]);
    const badLifecycle = await attempt(c, `update public.positions set lifecycle_status='archived' where id=$1`, [uid]);
    check('S4', !!badApproval && !!badLifecycle, `badApproval=${!!badApproval} badLifecycle=${!!badLifecycle}`);

    // S5: a position in a different department from its org is rejected; a null department is filled from the org.
    const mismatch = await attempt(c, `insert into public.positions(title,supervisory_org_id,department_id) values ('Wrong Dept',$1,(select id from public.departments where name='Technology & ICT'))`, [orgs['Business Operations']]);
    const filled = await c.query(`insert into public.positions(title,supervisory_org_id) values ('Filled Dept',$1) returning department_id`, [orgs['Technology & ICT']]);
    const techDept = (await c.query(`select id from public.departments where name='Technology & ICT'`)).rows[0].id;
    check('S5', !!mismatch && filled.rows[0].department_id === techDept, `mismatchRejected=${!!mismatch} nullFilledFromOrg=${filled.rows[0].department_id === techDept}`);

    // S6: a non-executive org without a department is rejected.
    const noDept = await attempt(c, `insert into public.supervisory_orgs(name) values ('Orphan Org')`);
    check('S6', !!noDept, `orphanOrgRejected=${!!noDept}`);

    // S7: moving an org to another department is blocked while its seats are in the old department; allowed once empty.
    const moveBlocked = await attempt(c, `update public.supervisory_orgs set department_id=(select id from public.departments where name='Technology & ICT') where name='Business Operations'`);
    const moveOk = await attempt(c, `update public.supervisory_orgs set department_id=(select id from public.departments where name='Technology & ICT') where name='Executive Office'`);
    check('S7', !!moveBlocked && moveOk === null, `moveBlocked=${!!moveBlocked} executiveOrgCanBeGivenDept=${moveOk === null}`);

    // S8: the status trigger functions are not callable by API roles.
    const exec = (await c.query(`select has_function_privilege('authenticated','public.position_sync_status()','execute') a,
      has_function_privilege('anon','public.supervisory_org_department_guard()','execute') b`)).rows[0];
    check('S8', exec.a === false && exec.b === false, `authenticatedExecute=${exec.a} anonExecute=${exec.b}`);

    console.log(failures === 0 ? 'ALL 049 ORG STATUS TESTS PASSED' : `${failures} FAILURE(S)`);
    process.exitCode = failures === 0 ? 0 : 1;
  } finally {
    await c.end();
    await pg.stop();
  }
})().catch(async (e) => {
  console.error('HARNESS ERROR', e);
  process.exitCode = 1;
});
