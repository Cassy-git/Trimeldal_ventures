const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition } = require('./helpers/position-workflow.js');
const { withCurrentAuditActions } = require('./helpers/audit-actions.js');

// Local-only test of the 039 rollback when reversal history exists (REVERSAL_REQUEST audit rows and a pending request).
// Checks: refusal without tvl.confirm_rollback_data_loss; with confirmation the history is kept and the
// audit constraint is NOT VALID (new REVERSAL_REQUEST rows refused); reapplication of 039 keeps the history.
// Runs only against embedded Postgres under the OS temp folder. Never touches Supabase.
// Setup as in run-031-035-rollback-g03.js: NODE_PATH must point to a folder with embedded-postgres and pg.
// Run: node supabase/tests/run-039-rollback-history.js

const repo = path.resolve(__dirname, '..', '..');
const migDir = path.join(repo, 'supabase', 'migrations');
const rbDir = path.join(repo, 'supabase', 'rollback');

const A = '00000000-0000-0000-0000-00000000000a'; // admin
const M = '00000000-0000-0000-0000-00000000000b'; // manager with an approver seat
const C = '00000000-0000-0000-0000-00000000000c'; // cashier with the test finance seat
const R = '00000000-0000-0000-0000-00000000000d'; // requester
const F = '00000000-0000-0000-0000-00000000000f'; // second manager with an approver seat (expense approver)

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
const check = (id, ok, note) => { results.push({ id, ok }); console.log(`${ok ? 'PASS' : 'FAIL'} ${id} ${note || ''}`); };

async function as(c, uid, fn) {
  await c.query('begin');
  try {
    await c.query(`select set_config('request.jwt.claim.sub', $1, true), set_config('request.jwt.claims', $2, true)`,
      [uid, JSON.stringify({ sub: uid, email: uid.slice(-1) + '@test' })]);
    await c.query('set local role authenticated');
    const r = await fn();
    await c.query('commit');
    return { ok: true, r };
  } catch (e) {
    await c.query('rollback');
    return { ok: false, e: e.message };
  }
}

async function runRollback(c, confirm) {
  await c.query(`select set_config('tvl.confirm_rollback_data_loss', $1, false)`, [confirm ? 'on' : 'off']);
  try {
    await c.query(fs.readFileSync(path.join(rbDir, '039_rollback_financial_authority.sql'), 'utf8'));
    return { ok: true };
  } catch (e) {
    return { ok: false, e: e.message };
  } finally {
    await c.query(`select set_config('tvl.confirm_rollback_data_loss', 'off', false)`).catch(() => {});
  }
}

async function seed(c) {
  await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${M}','b@t'),('${C}','c@t'),('${R}','d@t'),('${F}','f@t')`);
  await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin'),('${M}','Manager','manager'),('${C}','Cashier','cashier'),('${R}','Requester','loan_officer'),('${F}','Second Manager','manager')`);
  const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Office',true) returning id`)).rows[0].id;
  const adminStaff = (await c.query('select staff_id from public.staff where user_id=$1', [A])).rows[0].staff_id;
  await provisionWorkflowActors(c, adminStaff);
  // Test-only seats (no organisational mapping implied). M and F approve; C holds the payment permission.
  for (const [title, uid] of [['Approver One', M], ['Approver Two', F]]) {
    const pid = await createApprovedPosition(c, { title, supervisory_org_id: org, is_approver: true });
    const sid = (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive')`, [pid, sid]);
  }
  const finSeat = await createApprovedPosition(c, { title: 'Test Finance Officer', supervisory_org_id: org });
  const cStaff = (await c.query('select staff_id from public.staff where user_id=$1', [C])).rows[0].staff_id;
  await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'finance.expenses.pay',$2,'Test fixture: finance seat for rollback history test')`, [finSeat, adminStaff]);
  await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive')`, [finSeat, cStaff]);
  await c.query(`insert into public.divisions(id,name) values ('DIV1','Div 1') on conflict do nothing`);
  await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P1','Proj','DIV1','Owner',1000)`);
  const exp = (await c.query(`insert into public.project_expenses(project_id,description,amount,requested_by_user_id) values ('P1','Rollback history expense',100,$1) returning id`, [R])).rows[0].id;
  return exp;
}

async function main() {
  const dir = path.join(os.tmpdir(), 'tvl-pg-039-rb');
  fs.rmSync(dir, { recursive: true, force: true });
  const pg = new EmbeddedPostgres({ databaseDir: dir, user: 'postgres', password: 'postgres', port: 54339, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: 54339, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  let failed = 0;
  try {
    await c.query(shim);
    await c.query("select set_config('request.jwt.claims','{}',false)");
    for (const f of fs.readdirSync(migDir).filter(f => f.endsWith('.sql')).sort()) {
      await c.query(fs.readFileSync(path.join(migDir, f), 'utf8'));
    }
    const exp = await seed(c);

    // Build the history: approved, paid, then a pending reversal request (REVERSAL_REQUEST audit row).
    const steps = [
      ['approve expense (F)', () => as(c, F, () => c.query(`select public.decide_project_expense($1,'approved','ok')`, [exp]))],
      ['pay expense (C)', () => as(c, C, () => c.query(`select public.mark_project_expense_paid($1,null)`, [exp]))],
      ['request reversal (C)', () => as(c, C, () => c.query(`select public.request_expense_reversal($1,'paid to wrong payee')`, [exp]))],
    ];
    for (const [name, fn] of steps) {
      const r = await fn();
      if (!r.ok) { check('SETUP ' + name, false, r.e); failed++; }
    }
    const hist = await c.query(`select count(*)::int n from public.audit_log where action='REVERSAL_REQUEST'`);
    check('SETUP history', hist.rows[0].n === 1, `REVERSAL_REQUEST rows=${hist.rows[0].n}`);
    if (hist.rows[0].n !== 1) failed++;

    // 1. Refused without confirmation; nothing changes.
    const refused = await runRollback(c, false);
    const stillThere = await c.query(`select count(*)::int n from public.audit_log where action='REVERSAL_REQUEST'`);
    const stillCols = await c.query(`select count(*)::int n from information_schema.columns where table_name='project_expenses' and column_name='reversal_requested_at'`);
    const ok1 = !refused.ok && /tvl\.confirm_rollback_data_loss/.test(refused.e) && stillThere.rows[0].n === 1 && stillCols.rows[0].n === 1;
    check('RB1 refused without confirmation', ok1, refused.ok ? 'rollback ran' : refused.e);
    if (!ok1) failed++;

    // 2. Confirmed rollback: history kept, constraint NOT VALID, reversal columns removed.
    const done = await runRollback(c, true);
    check('RB2 confirmed rollback runs', done.ok, done.ok ? '' : done.e);
    if (!done.ok) failed++;
    if (done.ok) {
      const kept = await c.query(`select count(*)::int n from public.audit_log where action='REVERSAL_REQUEST'`);
      const con = await c.query(`select convalidated, pg_get_constraintdef(oid) def from pg_constraint where conname='audit_log_action_check'`);
      const cols = await c.query(`select count(*)::int n from information_schema.columns where table_name='project_expenses' and column_name='reversal_requested_at'`);
      const ok2 = kept.rows[0].n === 1 && con.rows[0].convalidated === false && /REVERSAL_REQUEST/.test(con.rows[0].def) === false && cols.rows[0].n === 0;
      check('RB3 history kept, constraint NOT VALID, columns dropped', ok2, `rows=${kept.rows[0].n} validated=${con.rows[0].convalidated} cols=${cols.rows[0].n}`);
      if (!ok2) failed++;

      // 3. New REVERSAL_REQUEST rows are refused after rollback (the 038 action list applies to new rows).
      const ins = await c.query(`select public.write_audit_decision('project_expenses', $1, 'REVERSAL_REQUEST', 'expense', 'late attempt', null, null)`, [exp]).then(() => ({ ok: true }), e => ({ ok: false, e: e.message }));
      check('RB4 new REVERSAL_REQUEST refused after rollback', !ins.ok && /audit_log_action_check/.test(ins.e), ins.ok ? 'insert accepted' : ins.e);
      if (ins.ok) failed++;

      // 4. Reapplying 039 keeps the history and validates the constraint.
      let reapplied;
      try {
        await c.query(withCurrentAuditActions(fs.readFileSync(path.join(migDir, '039_financial_authority.sql'), 'utf8')));
        reapplied = { ok: true };
      } catch (e) { reapplied = { ok: false, e: e.message }; }
      const kept2 = await c.query(`select count(*)::int n from public.audit_log where action='REVERSAL_REQUEST'`);
      const con2 = await c.query(`select convalidated from pg_constraint where conname='audit_log_action_check'`);
      const ok4 = reapplied.ok && kept2.rows[0].n === 1 && con2.rows[0].convalidated === true;
      check('RB5 reapply 039 keeps history and validates constraint', ok4, reapplied.ok ? `rows=${kept2.rows[0].n}` : reapplied.e);
      if (!ok4) failed++;
    }
  } catch (e) {
    console.log('ERROR', e.message);
    failed++;
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failed === 0 ? 'ALL PASS' : `FAILURES: ${failed}`);
  process.exit(failed === 0 ? 0 : 1);
}

main();
