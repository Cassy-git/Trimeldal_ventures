// Disposable PostgreSQL test for the 058 backfill (supabase/backfill/058_department_division_backfill.sql).
// Applies every migration (including 058), seeds a fixture that mirrors the reviewed Dev inventory
// (5 departments, 7 supervisory orgs, 16 positions), then checks:
//   A. a forced failure after the move rolls back everything, including the 049 trigger changes;
//   B. the real backfill applies the approved mapping and the Financial Services split;
//   C. a second run is refused and changes nothing.
// Run: $env:NODE_PATH = "$env:TEMP\tvl-pg-deps\node_modules"; node supabase\tests\run-058-backfill.js
const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-058-backfill');
const PORT = 54371; // moved off 54362: stale embedded postmasters still hold its Windows shared-memory key
fs.rmSync(dataDir, { recursive: true, force: true });

const FS_DEPT = '5b7c1e2a-9d4f-4e8b-a1c3-6f0d2e9a7b41';
const FS_ORG = 'f9f903ae-b04d-4753-b3e2-da5834c29347';
const FO = 'ff9b1b06-8ee1-49d3-88cf-487e3c33a016';
const EO_ORG = '9c039c30-7ece-488e-90ed-d094c14c026d';
const FA_DEPT = '16e8390f-ddb4-4b2d-9c24-39eaaa3be745';

const DEPTS = [
  ['f6e92267-12c4-4f36-8c47-2d339e05f90c', 'Business Development'],
  ['8ef51f9b-ea11-40b5-b786-7b995d4cabc2', 'Business Operations'],
  ['cf185919-864e-41c2-9b68-42e4ba33e52e', 'Estate & Agro'],
  [FA_DEPT, 'Finance & Administration'],
  ['3fa351b9-04b9-418c-9453-6c574b3670ce', 'Technology & ICT'],
];
const ORGS = [
  ['a83c5416-6b1c-47c4-9117-0829aafbb0f0', 'Business Development', DEPTS[0][0], false],
  ['d9fd789a-8282-4a9e-8721-e529d0611295', 'Business Operations', DEPTS[1][0], false],
  ['9ec62bfa-89b0-4339-99af-2976ce6062cc', 'Estate & Agro', DEPTS[2][0], false],
  [EO_ORG, 'Executive Office', null, true],
  ['238abfe1-91bf-412b-8589-f11a627fcfd5', 'Finance & Administration', FA_DEPT, false],
  [FS_ORG, 'Financial Services', FA_DEPT, false],
  ['d0fc5c32-88d1-4e84-9625-a27a0148d0c0', 'Technology & ICT', DEPTS[4][0], false],
];
// [id or null, title, org, department]
const POSITIONS = [
  [null, 'Business Development Officer', ORGS[0][0], DEPTS[0][0]],
  [null, 'Head of Business Development', ORGS[0][0], DEPTS[0][0]],
  [null, 'Business Operations Officer', ORGS[1][0], DEPTS[1][0]],
  [null, 'Head of Business Operations', ORGS[1][0], DEPTS[1][0]],
  [null, 'Estate Operations Officer', ORGS[2][0], DEPTS[2][0]],
  [null, 'Head of Estate & Agro', ORGS[2][0], DEPTS[2][0]],
  [null, 'Chief Executive Officer', EO_ORG, null],
  [null, 'Corporate Services Manager', EO_ORG, null],
  [null, 'Operations Manager', EO_ORG, null],
  [null, 'Accounts Assistant', ORGS[4][0], FA_DEPT],
  [null, 'Front Desk Clerk', ORGS[4][0], FA_DEPT],
  [null, 'Head of Finance & Administration', ORGS[4][0], FA_DEPT],
  [FO, 'Finance Officer', FS_ORG, FA_DEPT],
  [null, 'Head of Technology & ICT', ORGS[6][0], DEPTS[4][0]],
  [null, 'ICT Support Technician', ORGS[6][0], DEPTS[4][0]],
  [null, 'Systems Analyst', ORGS[6][0], DEPTS[4][0]],
];

const SCRIPT = fs.readFileSync(path.join(repo, 'supabase', 'backfill', '058_department_division_backfill.sql'), 'utf8');

let failures = 0;
function check(name, ok, detail) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name} ${detail || ''}`);
  if (!ok) failures++;
}

(async () => {
  const pg = new EmbeddedPostgres({ databaseDir: dataDir, user: 'postgres', password: 'postgres', port: PORT, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: PORT, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  try {
    // Same Supabase shim as run-058-departments.js.
    await c.query(`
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
    `);
    const files = fs.readdirSync(path.join(repo, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
    for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
    console.log(`applied ${files.length} migrations`);

    // Fixture: the pre-backfill state of the live Dev inventory. Departments start unmapped.
    for (const [id, name] of DEPTS) {
      await c.query(`insert into public.departments (id, name, status) values ($1, $2, 'active')`, [id, name]);
    }
    for (const [id, name, dept, isExec] of ORGS) {
      await c.query(`insert into public.supervisory_orgs (id, name, department_id, is_executive, status) values ($1, $2, $3, $4, 'active')`,
        [id, name, dept, isExec]);
    }
    for (const [id, title, org, dept] of POSITIONS) {
      await c.query(`insert into public.positions (id, title, supervisory_org_id, department_id, is_approver, approval_status)
                     values (coalesce($1::uuid, gen_random_uuid()), $2, $3, $4, false, 'approved')`, [id, title, org, dept]);
    }

    // Read-only snapshot of everything the backfill may touch.
    const snapshot = async () => JSON.stringify({
      depts: (await c.query('select id, name, division_id, status from public.departments order by id')).rows,
      orgs: (await c.query('select id, department_id from public.supervisory_orgs order by id')).rows,
      positions: (await c.query('select id, department_id, division_id, supervisory_org_id, reports_to_position_id from public.positions order by id')).rows,
      guards: (await c.query(`select tgname, tgenabled from pg_trigger where tgname in ('position_department_matches_org','supervisory_org_department_guard') order by tgname`)).rows,
    });
    const before = await snapshot();
    const totals = (await c.query(`select (select count(*)::int from public.departments) d, (select count(*)::int from public.supervisory_orgs) o, (select count(*)::int from public.positions) p`)).rows[0];
    check('fixture', totals.d === 5 && totals.o === 7 && totals.p === 16, JSON.stringify(totals));

    // A. Forced failure after the move. The final COMMIT is replaced by a division by zero.
    const failing = SCRIPT.replace(/^commit;\s*$/m, 'select 1/0;');
    let failed = false;
    try { await c.query(failing); } catch (e) { failed = /division by zero/.test(e.message); }
    await c.query('rollback');
    check('A forced failure aborts', failed);
    check('A state restored after rollback', (await snapshot()) === before);
    const guardsOn = (await c.query(`select count(*)::int n from pg_trigger where tgname in ('position_department_matches_org','supervisory_org_department_guard') and tgenabled in ('O','A')`)).rows[0].n;
    check('A 049 guards enabled after rollback', guardsOn === 2, `enabled=${guardsOn}`);

    // B. Real backfill.
    let ran = true, runErr = '';
    try { await c.query(SCRIPT); } catch (e) { ran = false; runErr = e.message; }
    check('B backfill applies', ran, runErr);
    if (ran) {
      const dv = Object.fromEntries((await c.query('select name, division_id from public.departments')).rows.map(r => [r.name, r.division_id]));
      const expectDiv = { 'Technology & ICT': 'technologies', 'Estate & Agro': 'agro', 'Business Development': 'corporate',
        'Business Operations': 'corporate', 'Finance & Administration': 'corporate', 'Financial Services': 'financial' };
      const mapOk = Object.entries(expectDiv).every(([n, d]) => dv[n] === d);
      check('B division mapping', mapOk, JSON.stringify(dv));

      const fsDept = (await c.query('select id, status, description, head_position_id from public.departments where name = $1', ['Financial Services'])).rows;
      check('B Financial Services created', fsDept.length === 1 && fsDept[0].id === FS_DEPT && fsDept[0].status === 'active' && fsDept[0].head_position_id === null);

      const fo = (await c.query('select id, title, supervisory_org_id, department_id, reports_to_position_id, status from public.positions where id = $1', [FO])).rows[0];
      check('B Finance Officer kept id, org and reporting line',
        fo && fo.department_id === FS_DEPT && fo.supervisory_org_id === FS_ORG && fo.reports_to_position_id === null, JSON.stringify(fo));

      const org = (await c.query('select department_id from public.supervisory_orgs where id = $1', [FS_ORG])).rows[0];
      check('B Financial Services org moved', org.department_id === FS_DEPT);

      const faCount = (await c.query('select count(*)::int n from public.positions where department_id = $1', [FA_DEPT])).rows[0].n;
      check('B Finance & Administration keeps 3 positions', faCount === 3, `count=${faCount}`);

      const eo = (await c.query(`select (select department_id from public.supervisory_orgs where id = $1) is null as org_unassigned,
                                        (select count(*)::int from public.positions where supervisory_org_id = $1 and department_id is null) n`, [EO_ORG])).rows[0];
      check('B Executive Office unchanged', eo.org_unassigned && eo.n === 3, JSON.stringify(eo));

      const pd = (await c.query(`select
          count(*) filter (where p.department_id is not null and p.division_id is not distinct from d.division_id)::int as matched,
          count(*) filter (where p.department_id is not null)::int as with_dept,
          count(*) filter (where p.department_id is null and p.division_id is not null)::int as stray_division,
          (select division_id from public.positions where id = $1) as fo_division
        from public.positions p left join public.departments d on d.id = p.department_id`, [FO])).rows[0];
      check('B every department position has its department division',
        pd.with_dept === 13 && pd.matched === 13 && pd.stray_division === 0 && pd.fo_division === 'financial', JSON.stringify(pd));

      const heads = (await c.query('select count(*)::int n from public.departments where head_position_id is not null')).rows[0].n;
      check('B no department head appointed', heads === 0, `heads=${heads}`);

      const audits = (await c.query(`select tgname, tgenabled from pg_trigger
        where tgname in ('trg_audit_departments','trg_audit_positions','trg_audit_supervisory_orgs')`)).rows;
      check('B audit triggers enabled', audits.length === 3 && audits.every(a => a.tgenabled === 'O'), JSON.stringify(audits));

      const guards = (await c.query(`select tgname, tgenabled from pg_trigger where tgname in ('position_department_matches_org','supervisory_org_department_guard')`)).rows;
      check('B 049 guards re-enabled', guards.length === 2 && guards.every(g => g.tgenabled === 'O'), JSON.stringify(guards));

      const audit = (await c.query(`select table_name, action, actor_id from public.audit_log
                                    where (table_name = 'positions' and record_id = $1)
                                       or (table_name = 'supervisory_orgs' and record_id = $2)
                                       or (table_name = 'departments' and action = 'INSERT' and record_id = $3)`,
        [FO, FS_ORG, FS_DEPT])).rows;
      const hasAll = audit.some(r => r.table_name === 'positions' && r.action === 'UPDATE')
        && audit.some(r => r.table_name === 'supervisory_orgs' && r.action === 'UPDATE')
        && audit.some(r => r.table_name === 'departments' && r.action === 'INSERT');
      check('B audit rows written for the move', hasAll, `rows=${audit.length}`);
      check('B audit actor not fabricated', audit.every(r => r.actor_id === null), 'no JWT in this session');
    }

    // C. A second run must be refused and change nothing.
    const afterFirst = await snapshot();
    let refused = false, refuseMsg = '';
    try { await c.query(SCRIPT); } catch (e) { refused = true; refuseMsg = e.message; }
    await c.query('rollback');
    check('C second run refused', refused && /precondition failed/.test(refuseMsg), refuseMsg);
    check('C second run changes nothing', (await snapshot()) === afterFirst);
  } finally {
    await c.end();
    // Windows can hold files briefly after stop(); cleanup failures are reported but do not change the check result.
    try { await pg.stop(); } catch (e) { console.warn(`WARN pg.stop: ${e.message}`); }
    try { fs.rmSync(dataDir, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 }); } catch (e) { console.warn(`WARN cleanup: ${e.message}`); }
  }
  console.log(failures ? `${failures} FAILED` : 'ALL PASSED');
  process.exit(failures ? 1 : 0);
})().catch(async (e) => { console.error('ERROR', e); process.exit(1); });
