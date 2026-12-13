const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Local-only checks for migrations 031-035 (G-03 spec tests and rollback round trip).
// Phase A: all migrations applied, G-03 spec tests. Expected FAILs are real gaps in the
//          current code (no payer/originator/approved-only checks), not regressions.
// Phase B: rollbacks 035->031 in order with data-loss guards, then reapply 031-035.
// Runs only against embedded Postgres under the OS temp folder. Never touches Supabase.
// Setup as in run-010-011.js: NODE_PATH must point to a folder with embedded-postgres and pg.
// Run: node supabase/tests/run-031-035-rollback-g03.js

const repo = path.resolve(__dirname, '..', '..');
const migDir = path.join(repo, 'supabase', 'migrations');
const rbDir = path.join(repo, 'supabase', 'rollback');

const A = '00000000-0000-0000-0000-00000000000a'; // admin
const M = '00000000-0000-0000-0000-00000000000b'; // manager
const C = '00000000-0000-0000-0000-00000000000c'; // cashier
const R = '00000000-0000-0000-0000-00000000000d'; // loan officer (requester / originator)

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

async function startDb(port, dir) {
  fs.rmSync(dir, { recursive: true, force: true });
  const pg = new EmbeddedPostgres({ databaseDir: dir, user: 'postgres', password: 'postgres', port, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  await c.query(shim);
  await c.query("select set_config('request.jwt.claims','{}',false)");
  return { pg, c };
}

function migrationFiles(from) {
  return fs.readdirSync(migDir).filter(f => f.endsWith('.sql') && f >= from).sort();
}

async function applyMigrations(c, files) {
  for (const f of files) await c.query(fs.readFileSync(path.join(migDir, f), 'utf8'));
}

async function seed(c) {
  await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${M}','b@t'),('${C}','c@t'),('${R}','d@t')`);
  await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin'),('${M}','Manager','manager'),('${C}','Cashier','cashier'),('${R}','Requester','loan_officer')`);
  await c.query(`insert into public.divisions(id,name) values ('DIV1','Div 1') on conflict do nothing`);
  await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P1','Proj','DIV1','Owner',1000)`);
}

async function runRollback(c, file, confirm) {
  await c.query(`select set_config('tvl.confirm_rollback_data_loss', $1, false)`, [confirm ? 'on' : 'off']);
  try {
    await c.query(fs.readFileSync(path.join(rbDir, file), 'utf8'));
    return { ok: true };
  } catch (e) {
    return { ok: false, e: e.message };
  } finally {
    // Tolerates an aborted transaction (the 031 guard case); the caller issues the rollback.
    await c.query(`select set_config('tvl.confirm_rollback_data_loss', 'off', false)`).catch(() => {});
  }
}

const scalar = async (c, sql, params) => (await c.query(sql, params)).rows[0];

async function phaseA() {
  console.log('--- Phase A: G-03 spec tests (all migrations 000-035 applied) ---');
  const db = await startDb(54331, path.join(os.tmpdir(), 'tvl-pg-g03-a'));
  const c = db.c;
  try {
    await applyMigrations(c, migrationFiles('000'));
    await seed(c);

    // Expenditure: E1 requester pays own expense (refused); E2 approver pays (refused); E3 independent cashier (allowed).
    const exp = async (requester, approver) => (await c.query(
      `insert into public.project_expenses(project_id,description,amount,requested_by_user_id,status,decided_by_user_id)
       values ('P1','G03 spend',100,$1,'approved',$2) returning id`, [requester, approver])).rows[0].id;

    const e1 = await exp(M, A);
    const r1 = await as(c, M, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e1]));
    rec('E1', !r1.ok, `requester pays own expense must be refused; result=${r1.ok ? 'allowed' : r1.e}${r1.ok ? ' GAP: no payer-is-requester check' : ''}`);

    const e2 = await exp(R, A);
    const r2 = await as(c, A, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e2]));
    rec('E2', !r2.ok, `approver pays expense must be refused; result=${r2.ok ? 'allowed' : r2.e}${r2.ok ? ' GAP: no payer-is-approver check' : ''}`);

    const e3 = await exp(R, A);
    const r3 = await as(c, C, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e3]));
    rec('E3', r3.ok, `independent cashier pays approved expense must be allowed; result=${r3.ok ? 'allowed' : r3.e}`);

    // Loans: L1 originator disburses (refused); L2 independent cashier disburses approved loan (allowed); L3 non-approved status (refused).
    await c.query(`insert into public.clients(id,name,phone) values ('CL-G1','Client','0970000000')`);
    const loan = async (id, createdBy, status) => c.query(
      `insert into public.loans(id,client_id,principal,weeks,status,created_by) values ($1,'CL-G1',1000,4,$2,$3)`, [id, status, createdBy]);

    await loan('TL-L1', M, 'approved');
    const l1 = await as(c, M, 'authenticated', () => c.query(`select public.disburse_loan('TL-L1')`));
    rec('L1', !l1.ok, `originator disburses own approved loan must be refused; result=${l1.ok ? 'allowed' : l1.e}${l1.ok ? ' GAP: no originator check' : ''}`);

    await loan('TL-L2', R, 'approved');
    const l2 = await as(c, C, 'authenticated', () => c.query(`select public.disburse_loan('TL-L2')`));
    rec('L2', l2.ok, `independent cashier disburses approved loan must be allowed; result=${l2.ok ? 'allowed' : l2.e}`);

    await loan('TL-L3', R, 'submitted');
    const l3 = await as(c, C, 'authenticated', () => c.query(`select public.disburse_loan('TL-L3')`));
    rec('L3', !l3.ok, `disbursing a non-approved loan must be refused; result=${l3.ok ? 'allowed' : l3.e}${l3.ok ? ' GAP: disburse_loan accepts submitted/assessed/draft' : ''}`);

    console.log('NOTE: loan approver-not-disburser is not testable: loans.approved_by is text, not a user id (schema change not approved).');
  } finally {
    await c.end();
    await db.pg.stop();
  }
}

async function phaseB() {
  console.log('--- Phase B: rollback 035->031 with guards, state checks, reapply round trip ---');
  const db = await startDb(54332, path.join(os.tmpdir(), 'tvl-pg-rollback'));
  const c = db.c;
  try {
    await applyMigrations(c, migrationFiles('000'));
    await seed(c);
    // Authenticated admin write so audit rows carry actor columns (032 guard needs real data).
    const upd = await as(c, A, 'authenticated', () => c.query(`update public.projects set name='Proj 2' where id='P1'`));
    rec('B0', upd.ok, `admin audit-producing write before rollback ${upd.ok ? '' : upd.e}`);

    const up = await scalar(c, `select count(*)::int as n from public.audit_log where actor_staff_id is not null`);
    rec('B0b', up.n > 0, `audit rows carry actor_staff_id (${up.n})`);

    // 035, 034, 033 have no data guard; 032 must refuse without confirmation.
    for (const f of ['035_rollback_permission_grant_hardening.sql', '034_rollback_project_write_guards.sql', '033_rollback_position_division.sql']) {
      const r = await runRollback(c, f, false);
      rec(`RB-${f.slice(0, 3)}`, r.ok, r.ok ? 'applied' : r.e);
    }

    const r32 = await runRollback(c, '032_rollback_audit_accountability.sql', false);
    rec('G-032', !r32.ok, `032 rollback refuses without confirmation when actor data exists; ${r32.ok ? 'WRONG: it ran' : r32.e}`);
    const cols = await scalar(c, `select count(*)::int as n from information_schema.columns where table_schema='public' and table_name='audit_log' and column_name in ('actor_staff_id','actor_position_id','actor_department_id')`);
    rec('G-032b', cols.n === 3, `actor columns still present after refused rollback (${cols.n})`);

    const r32c = await runRollback(c, '032_rollback_audit_accountability.sql', true);
    rec('RB-032', r32c.ok, r32c.ok ? 'applied with confirmation' : r32c.e);

    // 031 guard: a 'staff' platform role must block the rollback. Run inside a transaction and discard it.
    await c.query('begin');
    await c.query(`insert into auth.users(id,email) values ('00000000-0000-0000-0000-0000000000ff','ff@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('00000000-0000-0000-0000-0000000000ff','Temp','staff')`);
    const r31g = await runRollback(c, '031_rollback_permission_model.sql', true);
    await c.query('rollback');
    rec('G-031', !r31g.ok, `031 rollback refuses while a 'staff' role exists; ${r31g.ok ? 'WRONG: it ran' : r31g.e}`);

    const r31 = await runRollback(c, '031_rollback_permission_model.sql', false);
    rec('RB-031', r31.ok, r31.ok ? 'applied' : r31.e);

    // Restored state after the full rollback.
    const st = await scalar(c, `select
      to_regprocedure('public.has_permission(text)') is null as no_has_permission,
      to_regclass('public.staff_permissions') is null as no_grants_table,
      to_regprocedure('public.enforce_project_budget_permission()') is null as no_budget_guard,
      exists (select 1 from pg_policies where tablename='projects' and policyname='projects_write_leadership') as write_policy_back,
      has_function_privilege('authenticated','public.log_audit_event()','EXECUTE') as audit_exec,
      not exists (select 1 from pg_trigger where tgname='audit_log_block_update_delete') as no_block_trigger`);
    rec('S1', st.no_has_permission && st.no_grants_table && st.no_budget_guard, 'helpers, grant tables and budget guard removed');
    rec('S2', st.write_policy_back, 'projects_write_leadership restored');
    rec('S3', st.audit_exec && st.no_block_trigger, 'log_audit_event executable and append-only guard removed');

    await c.query(`insert into auth.users(id,email) values ('00000000-0000-0000-0000-0000000000fe','fe@t')`);
    const roleOld = await c.query(`insert into public.staff(user_id,full_name,role) values ('00000000-0000-0000-0000-0000000000fe','Temp2','staff')`).then(() => true, () => false);
    rec('S4', !roleOld, `staff_role_check back to 020 list (role 'staff' rejected)`);

    // Reapply 031-035 in order (round trip).
    try {
      await applyMigrations(c, migrationFiles('031'));
      rec('RT-1', true, 'reapply 031-035 succeeded');
    } catch (e) {
      rec('RT-1', false, `reapply failed: ${e.message}`);
    }
    const rt = await scalar(c, `select
      to_regprocedure('public.has_permission(text)') is not null as has_perm,
      to_regprocedure('public.holds_current_seat(uuid)') is not null as holds,
      exists (select 1 from pg_trigger where tgname='audit_log_block_update_delete') as block_trigger,
      exists (select 1 from pg_trigger where tgname='projects_update_scope') as scope_trigger`);
    rec('RT-2', rt.has_perm && rt.holds && rt.block_trigger && rt.scope_trigger, 'permission model, audit guard and scope guard present after reapply');
  } finally {
    await c.end();
    await db.pg.stop();
  }
}

(async () => {
  await phaseA();
  await phaseB();
  const failed = results.filter(r => !r.ok).map(r => r.id);
  console.log(`\nSummary: ${results.length - failed.length} PASS, ${failed.length} FAIL${failed.length ? ' (' + failed.join(', ') + ')' : ''}`);
  process.exitCode = failed.length ? 1 : 0;
})().catch(e => { console.error('HARNESS ERROR', e); process.exitCode = 2; });
