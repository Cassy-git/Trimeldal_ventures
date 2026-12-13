const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 042 (least-privilege grant fixes):
// TRUNCATE removed from authenticated, trigger-only functions not executable by anon/authenticated,
// rollback restores the previous grants, and reapplication re-removes them. Rows are preserved.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-042-grants.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-grants');
const PORT = 54346;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a';
const TRIGGER_FUNCTIONS = ['public.assign_loan_id()', 'public.sync_project_progress()', 'public.block_audit_log_change()'];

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

const applyMigrations = async (c, files) => {
  for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
};

const tableTruncate = (c, role, table) =>
  c.query('select has_table_privilege($1, $2, $3) as v', [role, `public.${table}`, 'TRUNCATE']).then(r => r.rows[0].v);
const fnExec = (c, role, fn) =>
  c.query('select has_function_privilege($1, $2, $3) as v', [role, fn, 'EXECUTE']).then(r => r.rows[0].v);

// Probe a TRUNCATE as authenticated and always roll back, so probing never destroys data.
async function truncateProbe(c, table) {
  await c.query('begin');
  try {
    await c.query('set local role authenticated');
    await c.query(`truncate public.${table}`);
    return 'allowed';
  } catch (e) {
    return /permission denied/.test(e.message) ? 'denied' : `error:${e.message}`;
  } finally {
    await c.query('rollback');
  }
}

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

    // Fixture: one staff row, so row preservation can be checked across rollback and reapplication.
    await c.query(`insert into auth.users(id,email) values ('${A}','a@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin')`);
    const staffCount = async () => (await c.query('select count(*)::int n from public.staff')).rows[0].n;
    const before = await staffCount();

    // G1: authenticated cannot TRUNCATE business tables (TRUNCATE bypasses RLS). Catalog and functional checks.
    const trunc = ['loans', 'staff', 'projects', 'delegations', 'project_expenses'];
    const catalogDenied = [];
    for (const t of trunc) catalogDenied.push(!(await tableTruncate(c, 'authenticated', t)));
    const probes = [];
    for (const t of trunc) probes.push(await truncateProbe(c, t));
    check('G1', catalogDenied.every(Boolean) && probes.every(p => p === 'denied'),
      `catalogDenied=${catalogDenied.every(Boolean)} functionalProbes=${probes.join(',')}`);

    // G2: anon cannot execute trigger-only functions directly.
    const anonExec = [];
    for (const f of TRIGGER_FUNCTIONS) anonExec.push(await fnExec(c, 'anon', f));
    const authExec = [];
    for (const f of TRIGGER_FUNCTIONS) authExec.push(await fnExec(c, 'authenticated', f));
    check('G2', anonExec.every(v => v === false) && authExec.every(v => v === false),
      `anonExec=${anonExec.join(',')} authExec=${authExec.join(',')}`);

    // G3: positive controls. Reads and the authenticated RPC path still work; the audit log stays append-only.
    const read = await as(c, A, async () => (await c.query('select count(*)::int n from public.staff')).rows[0].n);
    const auditWrite = await as(c, A, () => c.query(`insert into public.audit_log(action) values ('x')`));
    const auditDenied = !auditWrite.ok && /permission denied/.test(auditWrite.e);
    check('G3', read.ok && read.r === 1 && auditDenied,
      `staffReadAsAuthenticated=${read.ok ? read.r : read.e} auditDirectWriteDenied=${auditDenied} ${auditWrite.ok ? '' : auditWrite.e}`);

    // G4: rollback restores the prior grants (authenticated may TRUNCATE again; anon/authenticated may execute
    // trigger functions as before), row counts are unchanged, then reapplication removes them again.
    const rollbackSql = fs.readFileSync(path.join(repo, 'supabase', 'rollback', '042_rollback_least_privilege_grants.sql'), 'utf8');
    await c.query(rollbackSql);
    // Catalog checks are used here: a functional TRUNCATE on loans is blocked by collateral's foreign key first.
    const restoredTruncate = await tableTruncate(c, 'authenticated', 'loans');
    const restoredExec = (await fnExec(c, 'anon', 'public.assign_loan_id()')) === true;
    await applyMigrations(c, ['042_least_privilege_grants.sql']);
    const reDenied = !(await tableTruncate(c, 'authenticated', 'loans'));
    const reExec = (await fnExec(c, 'anon', 'public.assign_loan_id()')) === false;
    const after = await staffCount();
    check('G4', restoredTruncate && restoredExec && reDenied && reExec && before === after,
      `rollbackTruncateAllowed=${restoredTruncate} rollbackExecRestored=${restoredExec} reapplyTruncateDenied=${reDenied} reapplyExecDenied=${reExec} rowsPreserved=${before === after}`);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILURE(S)`);
  process.exitCode = failures === 0 ? 0 : 1;
})().catch(e => { console.error(e); process.exitCode = 1; });
