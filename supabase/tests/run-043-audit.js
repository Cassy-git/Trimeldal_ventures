const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 043 (audit coverage for authority tables):
// triggers attached, Admin writes still allowed and audited, rollback removes triggers without deleting audit
// rows, and reapplication restores coverage. Isolated data directory and port; no production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-043-audit.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-audit043');
const PORT = 54348;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a';
const AUDITED = ['positions', 'position_assignments', 'position_permissions', 'staff_permissions',
  'permission_catalog', 'supervisory_orgs', 'departments'];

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
      [uid || '', JSON.stringify({ sub: uid, email: 'admin@test' })]);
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

const auditTriggers = async (c) => (await c.query(`select c.relname t from pg_trigger tg
  join pg_class c on c.oid=tg.tgrelid join pg_proc p on p.oid=tg.tgfoid
  where not tg.tgisinternal and p.proname='log_audit_event' and c.relname = any($1)`, [AUDITED])).rows.map(r => r.t);

const auditRows = async (c, table) => (await c.query(
  'select count(*)::int n from public.audit_log where table_name=$1', [table])).rows[0].n;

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

    await c.query(`insert into auth.users(id,email) values ('${A}','admin@test')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin')`);

    // A1: every authority table has an audit trigger after migration 043
    const attached = await auditTriggers(c);
    check('A1', attached.length === AUDITED.length, `attached=${attached.length}/${AUDITED.length}`);

    // A2: Admin keeps organisational write access, and the write is audited with the actor recorded
    const before = await auditRows(c, 'supervisory_orgs');
    const ins = await as(c, A, () => c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Audit Test Org',true)`));
    const after = await auditRows(c, 'supervisory_orgs');
    const row = (await c.query(`select action, actor_id from public.audit_log
      where table_name='supervisory_orgs' order by id desc limit 1`)).rows[0];
    check('A2', ins.ok && after === before + 1 && row && row.action === 'INSERT' && row.actor_id === A,
      `adminInsertAllowed=${ins.ok} ${ins.ok ? '' : ins.e} auditedRows=${after - before} action=${row && row.action} actor=${row && row.actor_id}`);

    // A3: an UPDATE to a position is audited as UPDATE. Positions can no longer be written directly by an
    // admin (059 removed that bypass), so the fixture row is seeded as superuser; the audit trigger is what is tested.
    const org = (await c.query(`select id from public.supervisory_orgs where name='Audit Test Org'`)).rows[0].id;
    const pos = { ok: true, e: null };
    await c.query(`insert into public.positions(title,supervisory_org_id) values ('Audit Seat',$1)`, [org]);
    const upd = { ok: true, e: null };
    try { await c.query(`update public.positions set title='Audit Seat 2' where title='Audit Seat'`); }
    catch (e) { upd.ok = false; upd.e = e.message; }
    const posUpd = (await c.query(`select action from public.audit_log where table_name='positions' order by id desc limit 1`)).rows[0];
    check('A3', pos.ok && upd.ok && posUpd && posUpd.action === 'UPDATE',
      `insertOk=${pos.ok} updateOk=${upd.ok} ${upd.e || ''} lastAction=${posUpd && posUpd.action}`);

    // A4: rollback removes the triggers but keeps audit rows; reapplication restores coverage
    const rowsBeforeRollback = await auditRows(c, 'positions');
    await c.query(fs.readFileSync(path.join(repo, 'supabase', 'rollback', '043_rollback_audit_authority_tables.sql'), 'utf8'));
    const droppedCount = (await auditTriggers(c)).length;
    const rowsAfterRollback = await auditRows(c, 'positions');
    await applyMigrations(c, ['043_audit_authority_tables.sql']);
    const restoredCount = (await auditTriggers(c)).length;
    check('A4', droppedCount === 0 && rowsAfterRollback === rowsBeforeRollback && restoredCount === AUDITED.length,
      `afterRollbackTriggers=${droppedCount} auditRowsKept=${rowsAfterRollback === rowsBeforeRollback} afterReapplyTriggers=${restoredCount}`);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILURE(S)`);
  process.exitCode = failures === 0 ? 0 : 1;
})().catch(e => { console.error(e); process.exitCode = 1; });
