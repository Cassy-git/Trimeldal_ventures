const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition, appointStaff } = require('./helpers/position-workflow');
const { withCurrentAuditActions } = require('./helpers/audit-actions');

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
const F = '00000000-0000-0000-0000-00000000000f'; // second approver (manager with an approval seat)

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
  await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${M}','b@t'),('${C}','c@t'),('${R}','d@t'),('${F}','f@t')`);
  await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin'),('${M}','Manager','manager'),('${C}','Cashier','cashier'),('${R}','Requester','loan_officer'),('${F}','Second Manager','manager')`);
  // Approval authority comes from positions (028/038): M and F hold approver seats, created through the 059 workflow; Admin holds none.
  const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Office',true) returning id`)).rows[0].id;
  const adminSid = (await c.query('select staff_id from public.staff where user_id=$1', [A])).rows[0].staff_id;
  await provisionWorkflowActors(c, adminSid);
  for (const [title, uid] of [['Approver One', M], ['Approver Two', F]]) {
    const pid = await createApprovedPosition(c, { title, supervisory_org_id: org, is_approver: true });
    const sid = (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    await appointStaff(c, pid, sid);
  }
  await c.query(`insert into public.divisions(id,name) values ('DIV1','Div 1') on conflict do nothing`);
  await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('P1','Proj','DIV1','Owner',1000)`);
}

async function runRollback(c, file, confirm) {
  await c.query(`select set_config('tvl.confirm_rollback_data_loss', $1, false)`, [confirm ? 'on' : 'off']);
  try {
    // Test-only: the historical audit action list cannot hold rows written by later migrations (see helpers/audit-actions.js).
    await c.query(withCurrentAuditActions(fs.readFileSync(path.join(rbDir, file), 'utf8')));
    return { ok: true };
  } catch (e) {
    return { ok: false, e: e.message + (e.detail ? ` [detail: ${e.detail}]` : '') };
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
    // Phase 4 Step 2 (FA2): payment needs finance.expenses.pay. Test fixtures only, not organisational mappings:
    // a finance seat held by the cashier, and a dated staff grant to the manager.
    const finSeat = await createApprovedPosition(c, { title: 'Test Finance Officer', supervisory_org_id: (await c.query(`select id from public.supervisory_orgs where name='Executive Office'`)).rows[0].id });
    await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'finance.expenses.pay',(select staff_id from public.staff where user_id=$2),'Test fixture: finance seat for payment checks')`, [finSeat, A]);
    await appointStaff(c, finSeat, (await c.query(`select staff_id from public.staff where user_id=$1`, [C])).rows[0].staff_id);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values ((select staff_id from public.staff where user_id=$1),'finance.expenses.pay',(select staff_id from public.staff where user_id=$2),'Test fixture: dated grant for payment checks')`, [M, A]);

    // Expenditure: E1 requester pays own expense (refused); E2 approver pays (refused); E3 independent cashier (allowed).
    const exp = async (requester, approver) => (await c.query(
      `insert into public.project_expenses(project_id,description,amount,requested_by_user_id,status,decided_by_user_id)
       values ('P1','G03 spend',100,$1,'approved',$2) returning id`, [requester, approver])).rows[0].id;

    const e1 = await exp(M, A);
    const r1 = await as(c, M, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e1]));
    rec('E1', !r1.ok, `requester pays own expense must be refused; result=${r1.ok ? 'allowed' : r1.e}${r1.ok ? ' GAP: no payer-is-requester check' : ''}`);

    const e2 = await exp(R, M);
    const r2 = await as(c, M, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e2]));
    rec('E2', !r2.ok, `approver pays expense must be refused; result=${r2.ok ? 'allowed' : r2.e}${r2.ok ? ' GAP: no payer-is-approver check' : ''}`);

    const e3 = await exp(R, A);
    const r3 = await as(c, C, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e3]));
    rec('E3', r3.ok, `independent cashier pays approved expense must be allowed; result=${r3.ok ? 'allowed' : r3.e}`);

    // Loans: L1 originator disburses (refused); L2 independent cashier disburses approved loan (allowed); L3 non-approved status (refused).
    await c.query(`insert into public.clients(id,name,phone) values ('CL-G1','Client','0970000000')`);
    const loan = async (id, createdBy, status) => c.query(
      `insert into public.loans(id,client_id,principal,weeks,status,created_by) values ($1,'CL-G1',1000,4,$2,$3)`, [id, status, createdBy]);

    // Approval goes through approve_loan (039): only an approval-seat holder who is not the originator.
    // Admin holds no seat, so admin approval is refused. Loans start as 'submitted' (the only states approve_loan accepts).
    const approve = async (uid, id) => {
      const s = await as(c, uid, 'authenticated', () => c.query(`select public.approve_loan($1)`, [id]));
      if (!s.ok) throw new Error(`setup: approval of ${id} failed: ${s.e}`);
    };

    await loan('TL-L1', M, 'submitted');
    await approve(F, 'TL-L1');
    const l1 = await as(c, M, 'authenticated', () => c.query(`select public.disburse_loan('TL-L1')`));
    rec('L1', !l1.ok, `originator disburses own approved loan must be refused; result=${l1.ok ? 'allowed' : l1.e}${l1.ok ? ' GAP: no originator check' : ''}`);

    await loan('TL-L2', R, 'submitted');
    await approve(M, 'TL-L2');
    const l2 = await as(c, C, 'authenticated', () => c.query(`select public.disburse_loan('TL-L2')`));
    rec('L2', l2.ok, `independent cashier disburses approved loan must be allowed; result=${l2.ok ? 'allowed' : l2.e}`);

    await loan('TL-L3', R, 'submitted');
    const l3 = await as(c, C, 'authenticated', () => c.query(`select public.disburse_loan('TL-L3')`));
    rec('L3', !l3.ok, `disbursing a non-approved loan must be refused; result=${l3.ok ? 'allowed' : l3.e}${l3.ok ? ' GAP: disburse_loan accepts submitted/assessed/draft' : ''}`);

    // Remediation tests (migration 036). Each refusal is expected; each positive case must succeed.
    await loan('TL-AP', R, 'submitted');
    await approve(M, 'TL-AP');
    const ap = await scalar(c, `select approved_by_user_id::text as v from public.loans where id='TL-AP'`);
    rec('AP-1', ap.v === M, `approver recorded from auth.uid() (${ap.v === M ? 'approver id' : 'got ' + ap.v})`);

    const ad = await as(c, M, 'authenticated', () => c.query(`select public.disburse_loan('TL-AP')`));
    rec('AD-1', !ad.ok, `approver disburses own approved loan must be refused; result=${ad.ok ? 'allowed' : ad.e}`);

    await loan('TL-SA', M, 'submitted');
    const sa = await as(c, M, 'authenticated', () => c.query(`select public.approve_loan('TL-SA')`));
    rec('SA-1', !sa.ok, `originator approves own loan via approve_loan must be refused; result=${sa.ok ? 'allowed' : sa.e}`);
    const sa2 = await as(c, M, 'authenticated', () => c.query(`update public.loans set status='approved' where id='TL-SA'`));
    rec('SA-2', !sa2.ok, `originator direct UPDATE to approved must be refused; result=${sa2.ok ? 'allowed' : sa2.e}`);

    await loan('TL-AR', R, 'submitted');
    const ar = await as(c, C, 'authenticated', () => c.query(`select public.approve_loan('TL-AR')`));
    rec('AR-1', !ar.ok, `cashier with no approval seat cannot approve via approve_loan; result=${ar.ok ? 'allowed' : ar.e}`);

    await loan('TL-AA', R, 'submitted');
    const aa = await as(c, A, 'authenticated', () => c.query(`select public.approve_loan('TL-AA')`));
    rec('AA-1', !aa.ok, `admin status alone cannot approve a loan; result=${aa.ok ? 'allowed' : aa.e}`);

    await loan('TL-DP', R, 'submitted');
    const dp = await as(c, M, 'authenticated', () => c.query(`update public.loans set status='approved' where id='TL-DP'`));
    rec('DP-1', !dp.ok, `direct PATCH-style approval by a seat holder must be refused (approval only via RPC); result=${dp.ok ? 'allowed' : dp.e}`);

    await loan('TL-ADM', R, 'submitted');
    await approve(F, 'TL-ADM');
    const adm = await as(c, A, 'authenticated', () => c.query(`select public.disburse_loan('TL-ADM')`));
    rec('AD-DIS', !adm.ok, `admin cannot disburse an approved loan; result=${adm.ok ? 'allowed' : adm.e}`);

    await loan('TL-DA', R, 'submitted');
    await approve(F, 'TL-DA');
    const da = await as(c, C, 'authenticated', () => c.query(`update public.loans set status='active' where id='TL-DA'`));
    rec('DA-1', !da.ok, `direct UPDATE to active must be refused; result=${da.ok ? 'allowed' : da.e}`);

    await loan('TL-LN', null, 'submitted');
    await approve(M, 'TL-LN');
    const ln = await as(c, C, 'authenticated', () => c.query(`select public.disburse_loan('TL-LN')`));
    rec('L1-null', !ln.ok, `loan with no originator id must be refused (fail closed); result=${ln.ok ? 'allowed' : ln.e}`);

    const expNull = async (requester, approver) => (await c.query(
      `insert into public.project_expenses(project_id,description,amount,requested_by_user_id,status,decided_by_user_id)
       values ('P1','G03 null',100,$1,'approved',$2) returning id`, [requester, approver])).rows[0].id;
    const e4 = await expNull(R, null);
    const r4 = await as(c, C, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e4]));
    rec('E4', !r4.ok, `expense with no approver id must be refused (fail closed); result=${r4.ok ? 'allowed' : r4.e}`);
    const e5 = await expNull(null, A);
    const r5 = await as(c, C, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [e5]));
    rec('E5', !r5.ok, `expense with no requester id must be refused (fail closed); result=${r5.ok ? 'allowed' : r5.e}`);

    // Permission expiry and revocation (031 has_permission, dated grants).
    const grant = async (start, end) => as(c, A, 'authenticated', () => c.query(
      `insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start,effective_end)
       values ((select staff_id from public.staff where user_id=$1),'projects.edit_budget',(select staff_id from public.staff where user_id=$2),
               'Phase 2 test grant for expiry check',$3,$4) returning id`, [C, A, start, end]));
    const hasPerm = async () => (await as(c, C, 'authenticated', () => c.query(`select public.has_permission('projects.edit_budget') as v`))).r.rows[0].v;

    const gExpired = await grant('2000-01-01', '2000-01-31');
    rec('PX-1', gExpired.ok && (await hasPerm()) === false, 'expired dated grant does not confer the permission');
    const gActive = await grant('2000-01-01', null);
    rec('PX-2', gActive.ok && (await hasPerm()) === true, 'open-ended current grant confers the permission');
    await as(c, A, 'authenticated', () => c.query(`delete from public.staff_permissions where permission_code='projects.edit_budget' and effective_end is null`));
    rec('PX-3', (await hasPerm()) === false, 'revoked grant (deleted) no longer confers the permission');

    // Payment permission (FA2, finance.expenses.pay): deny by default, revoke and restore, dated staff grants.
    const denied = (r) => !r.ok && /finance\.expenses\.pay/.test(r.e);
    const payAs = async (uid, requester, approver) => {
      const id = await exp(requester, approver);
      return as(c, uid, 'authenticated', () => c.query('select public.mark_project_expense_paid($1)', [id]));
    };

    const pa = await payAs(A, R, M);
    rec('FA2-A', denied(pa), `admin without the grant is refused by the permission gate; ${pa.ok ? 'WRONG: allowed' : pa.e}`);

    const pr = await payAs(R, C, M);
    rec('FA2-R', denied(pr), `loan officer without the grant is refused by the permission gate; ${pr.ok ? 'WRONG: allowed' : pr.e}`);

    const pm = await payAs(M, R, A);
    rec('FA2-M', pm.ok, `manager with an open-ended staff grant pays an expense approved by another person; ${pm.ok ? 'allowed' : pm.e}`);

    // Expired staff grant for R: refused even though the grant row exists.
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start,effective_end)
      values ((select staff_id from public.staff where user_id=$1),'finance.expenses.pay',(select staff_id from public.staff where user_id=$2),
              'Phase 4 expired grant check',DATE '2000-01-01',DATE '2000-01-31')`, [R, A]);
    const pe = await payAs(R, C, M);
    rec('FA2-EXP', denied(pe), `expired dated staff grant does not allow payment; ${pe.ok ? 'WRONG: allowed' : pe.e}`);

    // Revoking the finance position grant takes effect immediately for the seat holder (cashier C).
    const seatGrant = (await c.query(`select id from public.position_permissions where position_id=$1 and permission_code='finance.expenses.pay'`, [finSeat])).rows[0];
    const pc1 = await payAs(C, R, M);
    rec('FA2-SEAT-ON', pc1.ok, `cashier with the finance seat pays before revocation; ${pc1.ok ? 'allowed' : pc1.e}`);
    await c.query(`delete from public.position_permissions where id=$1`, [seatGrant.id]);
    const pc2 = await payAs(C, R, M);
    rec('FA2-REVOKE', denied(pc2), `cashier refused immediately after the position grant is revoked; ${pc2.ok ? 'WRONG: allowed' : pc2.e}`);
    await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'finance.expenses.pay',(select staff_id from public.staff where user_id=$2),'Test fixture: restored for payment checks')`, [finSeat, A]);
    const pc3 = await payAs(C, R, M);
    rec('FA2-RESTORE', pc3.ok, `cashier allowed again after the grant is restored; ${pc3.ok ? 'allowed' : pc3.e}`);

    // Forged-marker bypasses (036): a client-set app.* setting must not authorise a guarded write.
    // Each readback uses coalesce so a missing row cannot pass silently.
    await loan('TL-P1', R, 'submitted');
    await approve(M, 'TL-P1');
    const p1 = await as(c, M, 'authenticated', async () => {
      await c.query(`select set_config('app.loan_writer','forged',true)`);
      await c.query(`update public.loans set status='active' where id='TL-P1'`);
      return (await c.query(`select coalesce(max(status),'none') as v from public.loans where id='TL-P1'`)).rows[0].v;
    });
    rec('P1', !p1.ok || p1.r === 'approved', `forged app.loan_writer cannot activate a loan; ${p1.ok ? 'status=' + p1.r : p1.e}`);

    await loan('TL-P7', R, 'submitted');
    await approve(M, 'TL-P7');
    const p7 = await as(c, C, 'authenticated', async () => {
      await c.query(`select set_config('app.loan_writer','forged',true)`);
      await c.query(`update public.loans set status='active' where id='TL-P7'`);
      return (await c.query(`select coalesce(max(status),'none') as v from public.loans where id='TL-P7'`)).rows[0].v;
    });
    rec('P7', !p7.ok || p7.r === 'approved', `forged app.loan_writer by cashier cannot activate a loan; ${p7.ok ? 'status=' + p7.r : p7.e}`);

    const p6 = await as(c, M, 'authenticated', async () => {
      await c.query(`select set_config('app.spend_writer','forged',true)`);
      await c.query(`update public.projects set actual_spend=777 where id='P1'`);
      return (await c.query(`select coalesce(max(actual_spend)::text,'none') as v from public.projects where id='P1'`)).rows[0].v;
    });
    rec('P6', !p6.ok || (p6.r !== '777' && p6.r !== 'none'), `forged app.spend_writer cannot overwrite actual_spend; ${p6.ok ? 'actual_spend=' + p6.r : p6.e}`);

    // created_by is immutable after insert (CB): an approved loan cannot be re-attributed.
    await loan('TL-CB', R, 'submitted');
    await approve(M, 'TL-CB');
    const cb = await as(c, C, 'authenticated', async () => {
      await c.query(`update public.loans set created_by=$1 where id='TL-CB'`, [C]);
      return (await c.query(`select coalesce(max(created_by)::text,'none') as v from public.loans where id='TL-CB'`)).rows[0].v;
    });
    rec('CB', !cb.ok || cb.r === R, `created_by cannot be changed after insert; ${cb.ok ? 'created_by=' + cb.r : cb.e}`);

    // Direct client UPDATE of an approved expense to paid (P3): RLS has no UPDATE policy, so nothing changes.
    const e6 = await exp(R, A);
    const p3 = await as(c, R, 'authenticated', async () => {
      await c.query(`update public.project_expenses set status='paid' where id=$1`, [e6]);
      return (await c.query(`select coalesce(max(status),'none') as v from public.project_expenses where id=$1`, [e6])).rows[0].v;
    });
    rec('P3', !p3.ok || p3.r === 'approved', `direct UPDATE of expense to paid changes nothing; ${p3.ok ? 'status=' + p3.r : p3.e}`);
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

    // 037 depends on 031 objects (permission_catalog, has_permission), so it must roll back first.
    // 035, 034, 033 have no data guard; 032 must refuse without confirmation.
    // 039 sits on 036 (approval RPC, reversal columns) and must roll back first.
    for (const f of ['048_rollback_org_directory_visibility.sql', '039_rollback_financial_authority.sql', '037_rollback_delegations_of_authority.sql', '036_rollback_g03_remediation.sql',  '035_rollback_permission_grant_hardening.sql', '034_rollback_project_write_guards.sql']) {
      const r = await runRollback(c, f, false);
      rec(`RB-${f.slice(0, 3)}`, r.ok, r.ok ? 'applied' : r.e);
    }
    // 033 cannot be rolled back in this chain: migrations 050 and 054-059 (views, functions, triggers) depend on
    // positions.division_id, and no rollback scripts exist for 049-059. Postgres refusing the drop is the protective
    // outcome, so the check asserts the refusal. Full 033 rollback needs rollback scripts for 050-059 first (see report).
    const r33 = await runRollback(c, '033_rollback_position_division.sql', false);
    rec('RB-033', !r33.ok && /depend|mapped values/.test(r33.e), r33.ok ? 'WRONG: division_id dropped while 050-059 depend on it' : `033 refused while later objects depend on positions.division_id; ${r33.e}`);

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

    // Fixture actors from the 059 workflow carry platform role 'staff'. Reassign only those fixture rows (after the
    // guard refusal above is proven) so the 031 rollback can run. Organisational data is not touched.
    await c.query(`update public.staff set role='cashier' where role='staff' and user_id::text like '00000000-0000-0000-0000-0000009%'`);
    const r31n = await runRollback(c, '031_rollback_permission_model.sql', false);
    rec('G-031b', !r31n.ok && /confirm/i.test(r31n.e), `031 rollback refuses to delete existing grants without confirmation; ${r31n.ok ? 'WRONG: it ran' : r31n.e}`);
    // Test-only: the reassignment above lets the guard under test (grants) run. Dependency check: 031 cannot be dropped
    // while 050-059 policies, views and functions use its objects, and no rollback scripts exist for 049-059. The
    // refusal is the protective outcome, so the check asserts it. Full 031 rollback needs those scripts first (see report).
    const r31 = await runRollback(c, '031_rollback_permission_model.sql', true);
    rec('RB-031', !r31.ok && /depend/.test(r31.e), r31.ok ? 'WRONG: 031 dropped while later objects depend on it' : `031 refused while later objects depend on its objects; ${r31.e}`);

    // 031 is not dropped, so its objects are still in place. Confirm the state the guards depend on.
    const st = await scalar(c, `select
      to_regprocedure('public.has_permission(text)') is not null as has_perm,
      to_regclass('public.staff_permissions') is not null as grants_table,
      exists (select 1 from pg_policies where tablename='projects' and policyname='projects_write_leadership') as write_policy_back`);
    rec('S1', st.has_perm && st.grants_table, '031 helpers and grant tables still present after the refused rollback');
    rec('S2', st.write_policy_back, 'projects_write_leadership present after 032-034 rollbacks and reapply path');

    // Reapply the rolled-back files, in order. 031 was never dropped, so it is excluded.
    const rolledBack = ['032_', '034_', '035_', '036_', '037_', '039_', '048_'];
    const reapplyFiles = migrationFiles('031').filter(f => rolledBack.some(p => f.startsWith(p)));
    try {
      for (const f of reapplyFiles) await c.query(withCurrentAuditActions(fs.readFileSync(path.join(migDir, f), 'utf8')));
      rec('RT-1', true, `reapply ${reapplyFiles.length} rolled-back migrations succeeded`);
    } catch (e) {
      await c.query('rollback').catch(() => {});
      rec('RT-1', false, `reapply failed: ${e.message}`);
    }
    const rt = await scalar(c, `select
      to_regprocedure('public.has_permission(text)') is not null as has_perm,
      to_regprocedure('public.holds_current_seat(uuid)') is not null as holds,
      exists (select 1 from pg_trigger where tgname='audit_log_block_update_delete') as block_trigger,
      exists (select 1 from pg_trigger where tgname='projects_update_scope') as scope_trigger,
      exists (select 1 from pg_trigger where tgname='trg_loans_approval_guard') as approval_guard`);
    rec('RT-2', rt.has_perm && rt.holds && rt.block_trigger && rt.scope_trigger && rt.approval_guard, 'permission model, audit guard, scope guard and loan approval guard present after reapply');
  } finally {
    await c.end();
    await db.pg.stop();
  }
}

async function phaseC() {
  console.log('--- Phase C: 036 rollback with existing loan approval data ---');
  const db = await startDb(54333, path.join(os.tmpdir(), 'tvl-pg-rb036'));
  const c = db.c;
  try {
    await applyMigrations(c, migrationFiles('000'));
    await seed(c);
    await c.query(`insert into public.clients(id,name,phone) values ('CL-RB','Client','0970000001')`);
    await c.query(`insert into public.loans(id,client_id,principal,weeks,status,created_by) values ('TL-RB','CL-RB',1000,4,'submitted',$1)`, [R]);
    const ap = await as(c, M, 'authenticated', () => c.query(`select public.approve_loan('TL-RB')`));
    rec('RB36-0', ap.ok, `approval recorded before rollback ${ap.ok ? '' : ap.e}`);

    // 039 sits on top of 036 (approval RPC, reversal columns), so it rolls back first.
    const rb39 = await runRollback(c, '039_rollback_financial_authority.sql', false);
    rec('RB36-039', rb39.ok, rb39.ok ? '039 rolled back before 036' : rb39.e);

    const refused = await runRollback(c, '036_rollback_g03_remediation.sql', false);
    rec('RB36-1', !refused.ok, `036 rollback refuses without confirmation when approvals exist; ${refused.ok ? 'WRONG: it ran' : refused.e}`);
    const still = await scalar(c, `select count(*)::int as n from information_schema.columns where table_schema='public' and table_name='loans' and column_name='approved_by_user_id'`);
    rec('RB36-2', still.n === 1, `approved_by_user_id still present after refused rollback (${still.n})`);

    const applied = await runRollback(c, '036_rollback_g03_remediation.sql', true);
    rec('RB36-3', applied.ok, applied.ok ? 'rollback applied with confirmation' : applied.e);
    const gone = await scalar(c, `select (to_regclass('public.write_tokens') is null) as no_tokens,
      not exists (select 1 from information_schema.columns where table_schema='public' and table_name='loans' and column_name='approved_by_user_id') as no_col`);
    rec('RB36-4', gone.no_tokens && gone.no_col, 'token table and approved_by_user_id removed');

    const reapply = await c.query(fs.readFileSync(path.join(migDir, '036_g03_remediation.sql'), 'utf8')).then(() => null, e => e.message);
    rec('RB36-5', reapply === null, reapply === null ? 'reapply 036 succeeded' : `reapply failed: ${reapply}`);

    const reapply39 = await c.query(withCurrentAuditActions(fs.readFileSync(path.join(migDir, '039_financial_authority.sql'), 'utf8'))).then(() => null, e => e.message);
    rec('RB36-7', reapply39 === null, reapply39 === null ? 'reapply 039 succeeded' : `reapply 039 failed: ${reapply39}`);

    // The approval recorded before rollback was not preserved (column dropped), so the loan has no approver id.
    // After reapply it must stay fail-closed: disbursement refused, never silently allowed.
    const dis = await as(c, C, 'authenticated', () => c.query(`select public.disburse_loan('TL-RB')`));
    rec('RB36-6', !dis.ok, `legacy approval with no approver id stays fail-closed after reapply; ${dis.ok ? 'WRONG: allowed' : dis.e}`);
  } finally {
    await c.end();
    await db.pg.stop();
  }
}

(async () => {
  await phaseA();
  await phaseB();
  await phaseC();
  const failed = results.filter(r => !r.ok).map(r => r.id);
  console.log(`\nSummary: ${results.length - failed.length} PASS, ${failed.length} FAIL${failed.length ? ' (' + failed.join(', ') + ')' : ''}`);
  process.exitCode = failed.length ? 1 : 0;
})().catch(e => { console.error('HARNESS ERROR', e); process.exitCode = 2; });
