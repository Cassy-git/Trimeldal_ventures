const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 044 (management authority and separation of duties):
// Admin cannot record or reverse repayments or insert ledger rows directly; cashiers still execute; reversal needs a
// current approver-position holder; rollback restores the 002 authority; reapplication removes it again.
// Authority is checked by the gate error: a caller past the gate fails on the later loan/repayment lookup instead.
// Isolated data directory and port; no production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-044-management-authority.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-audit044');
const PORT = 54349;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a'; // admin
const C = '00000000-0000-0000-0000-00000000000c'; // cashier
const M = '00000000-0000-0000-0000-00000000000d'; // manager without an approver seat
const P = '00000000-0000-0000-0000-00000000000e'; // loan officer holding an approver seat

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
      [uid || '', JSON.stringify({ sub: uid, email: 'test@test' })]);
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

const runSql = async (c, file) => c.query(fs.readFileSync(path.join(repo, 'supabase', file), 'utf8'));

const gateRefused = (res, msg) => !res.ok && res.e.includes(msg);
const gatePassed = (res) => !res.ok && !res.e.includes('Permission denied') && !res.e.includes('approver-position holder');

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

    // Fixtures: staff with roles, and one approver seat held by P (loan officer) through a substantive assignment.
    for (const [uid, name, role] of [[A, 'Admin', 'admin'], [C, 'Cashier', 'cashier'], [M, 'Manager', 'manager'], [P, 'Approver', 'loan_officer']]) {
      await c.query(`insert into auth.users(id,email) values ($1,$2)`, [uid, `${name.toLowerCase()}@test`]);
      await c.query(`insert into public.staff(user_id,full_name,role) values ($1,$2,$3)`, [uid, name, role]);
    }
    const org = (await c.query(`insert into public.supervisory_orgs(name) values ('Finance Test Org') returning id`)).rows[0].id;
    const seat = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver) values ('Finance Approver',$1,true) returning id`, [org])).rows[0].id;
    const pStaff = (await c.query(`select staff_id from public.staff where user_id=$1`, [P])).rows[0].staff_id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive')`, [seat, pStaff]);

    // X1: Admin is refused repayment recording (no automatic financial execution authority)
    const adminRec = await as(c, A, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X1', gateRefused(adminRec, 'Permission denied to record repayments'), `adminRecordRefused=${!adminRec.ok} ${adminRec.e || ''}`);

    // X2: a cashier passes the gate (fails later on the missing loan), so cashiers still execute repayments
    const cashRec = await as(c, C, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X2', gatePassed(cashRec) && cashRec.e.includes('not found'), `cashierPastGate=${gatePassed(cashRec)} ${cashRec.e || ''}`);

    // X3: Admin is refused repayment reversal; the check is position-based, not role-based
    const adminRev = await as(c, A, () => c.query(`select public.reverse_repayment(gen_random_uuid(), 'test')`));
    check('X3', gateRefused(adminRev, 'Only a current approver-position holder'), `adminReversalRefused=${!adminRev.ok} ${adminRev.e || ''}`);

    // X4: a manager without an approver seat is refused reversal
    const mgrRev = await as(c, M, () => c.query(`select public.reverse_repayment(gen_random_uuid(), 'test')`));
    check('X4', gateRefused(mgrRev, 'Only a current approver-position holder'), `managerWithoutSeatRefused=${!mgrRev.ok}`);

    // X5: the approver-seat holder passes the reversal gate (fails later on the missing repayment)
    const seatRev = await as(c, P, () => c.query(`select public.reverse_repayment(gen_random_uuid(), 'test')`));
    check('X5', gatePassed(seatRev) && seatRev.e.includes('Repayment not found'), `seatHolderPastGate=${gatePassed(seatRev)} ${seatRev.e || ''}`);

    // X6: Admin cannot insert ledger rows directly; a cashier still can
    const adminLedger = await as(c, A, () => c.query(`insert into public.cashbook_entries(entry_type,amount,method) values ('adjustment',1,'Cash')`));
    const cashLedger = await as(c, C, () => c.query(`insert into public.cashbook_entries(entry_type,amount,method) values ('adjustment',1,'Cash')`));
    check('X6', !adminLedger.ok && adminLedger.e.includes('row-level security') && cashLedger.ok,
      `adminDirectInsertRefused=${!adminLedger.ok} cashierInsertAllowed=${cashLedger.ok}`);

    // X7: rollback restores the 002 authority (Admin can insert ledger rows again), then reapply removes it
    await runSql(c, 'rollback/044_rollback_management_authority.sql');
    const adminAfterRollback = await as(c, A, () => c.query(`insert into public.cashbook_entries(entry_type,amount,method) values ('adjustment',1,'Cash')`));
    const recAfterRollback = await as(c, A, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    await runSql(c, 'migrations/044_management_authority_separation.sql');
    const adminAfterReapply = await as(c, A, () => c.query(`insert into public.cashbook_entries(entry_type,amount,method) values ('adjustment',1,'Cash')`));
    const recAfterReapply = await as(c, A, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X7', adminAfterRollback.ok && gatePassed(recAfterRollback) && !adminAfterReapply.ok && gateRefused(recAfterReapply, 'Permission denied'),
      `rollbackRestoresAdmin=${adminAfterRollback.ok && gatePassed(recAfterRollback)} reapplyRemovesAdmin=${!adminAfterReapply.ok && gateRefused(recAfterReapply, 'Permission denied')}`);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILURE(S)`);
  process.exitCode = failures === 0 ? 0 : 1;
})().catch(e => { console.error(e); process.exitCode = 1; });
