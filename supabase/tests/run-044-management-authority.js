const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition, appointStaff } = require('./helpers/position-workflow');
const { withCurrentAuditActions } = require('./helpers/audit-actions');

// Applies every migration to an empty embedded Postgres and tests 044 (management authority and separation of duties):
// Admin cannot record or reverse repayments or insert ledger rows directly; repayment recording needs the explicit
// loans.record_repayment grant; reversal needs a current approver-position holder; Admin cannot hard-delete loans;
// cancel_loan is approver-seat only, reason-bearing, pre-disbursement, audited; rollback restores the 002 authority
// and refuses while cancellation records exist; reapplication removes it again.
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
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Finance Test Org',true) returning id`)).rows[0].id;
    // Positions and assignments go through the Migration 059 workflow; the workflow actors are provisioned first.
    const aStaff = (await c.query(`select staff_id from public.staff where user_id=$1`, [A])).rows[0].staff_id;
    await provisionWorkflowActors(c, aStaff);
    const seat = await createApprovedPosition(c, { title: 'Finance Approver', supervisory_org_id: org, is_approver: true });
    const pStaff = (await c.query(`select staff_id from public.staff where user_id=$1`, [P])).rows[0].staff_id;
    await appointStaff(c, seat, pStaff);

    // Cashier seat. The explicit loans.record_repayment grant is superuser setup (non-approval code, so the
    // 059 guard does not apply); Admin receives no grant.
    const cashSeat = await createApprovedPosition(c, { title: 'Cashier Seat', supervisory_org_id: org });
    const cStaff = (await c.query(`select staff_id from public.staff where user_id=$1`, [C])).rows[0].staff_id;
    await appointStaff(c, cashSeat, cStaff);
    await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'loans.record_repayment',$2,'Cashiers execute approved repayments (test grant)')`, [cashSeat, aStaff]);

    // X1: Admin is refused repayment recording (no automatic financial execution authority)
    const adminRec = await as(c, A, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X1', gateRefused(adminRec, 'Permission denied to record repayments'), `adminRecordRefused=${!adminRec.ok} ${adminRec.e || ''}`);

    // X2: a cashier with the explicit grant passes the gate (fails later on the missing loan)
    const cashRec = await as(c, C, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X2', gatePassed(cashRec) && cashRec.e.includes('not found'), `cashierWithGrantPastGate=${gatePassed(cashRec)} ${cashRec.e || ''}`);

    // X2a: a manager without the explicit grant is refused; the role alone does not grant repayment authority
    const mgrRec = await as(c, M, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X2a', gateRefused(mgrRec, 'Permission denied to record repayments'), `managerWithoutGrantRefused=${!mgrRec.ok}`);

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
    await c.query(withCurrentAuditActions(fs.readFileSync(path.join(repo, 'supabase', 'rollback', '044_rollback_management_authority.sql'), 'utf8')));
    const adminAfterRollback = await as(c, A, () => c.query(`insert into public.cashbook_entries(entry_type,amount,method) values ('adjustment',1,'Cash')`));
    const recAfterRollback = await as(c, A, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    await c.query(withCurrentAuditActions(fs.readFileSync(path.join(repo, 'supabase', 'migrations', '044_management_authority_separation.sql'), 'utf8')));
    const adminAfterReapply = await as(c, A, () => c.query(`insert into public.cashbook_entries(entry_type,amount,method) values ('adjustment',1,'Cash')`));
    const recAfterReapply = await as(c, A, () => c.query(`select public.record_repayment('L-NONE', 10)`));
    check('X7', adminAfterRollback.ok && gatePassed(recAfterRollback) && !adminAfterReapply.ok && gateRefused(recAfterReapply, 'Permission denied'),
      `rollbackRestoresAdmin=${adminAfterRollback.ok && gatePassed(recAfterRollback)} reapplyRemovesAdmin=${!adminAfterReapply.ok && gateRefused(recAfterReapply, 'Permission denied')}`);
    // Loan fixtures (superuser setup): L1 is a draft with no repayments; L2 is approved and has a repayment.
    await c.query(`insert into public.clients(id,name,phone) values ('CL-T1','Test Client','0970000000')`);
    await c.query(`insert into public.loans(id,client_id,principal,rate,weeks,status,branch) values ('L-T1','CL-T1',1000,10,4,'draft','Head Office'),('L-T2','CL-T1',1000,10,4,'approved','Head Office')`);
    await c.query(`insert into public.repayments(loan_id,amount,method,paid_on,received_by) values ('L-T2',100,'Cash',current_date,'Test')`);

    // X8: Admin cannot hard-delete a loan; the delete is denied and the record is preserved
    const adminDel = await as(c, A, () => c.query(`delete from public.loans where id='L-T1'`));
    const loanKept = (await c.query(`select count(*)::int n from public.loans where id='L-T1'`)).rows[0].n === 1;
    check('X8', !adminDel.ok && loanKept, `adminDeleteDenied=${!adminDel.ok} loanPreserved=${loanKept} ${adminDel.e || ''}`);

    // X9: cancel_loan needs a current approver-position holder; Admin, a manager without a seat and a cashier are refused
    const cancelGate = 'Only a current approver-position holder can cancel loans';
    const adminCancel = await as(c, A, () => c.query(`select public.cancel_loan('L-T1','Duplicate application')`));
    const mgrCancel = await as(c, M, () => c.query(`select public.cancel_loan('L-T1','Duplicate application')`));
    const cashCancel = await as(c, C, () => c.query(`select public.cancel_loan('L-T1','Duplicate application')`));
    check('X9', gateRefused(adminCancel, cancelGate) && gateRefused(mgrCancel, cancelGate) && gateRefused(cashCancel, cancelGate),
      `adminRefused=${gateRefused(adminCancel, cancelGate)} managerRefused=${gateRefused(mgrCancel, cancelGate)} cashierRefused=${gateRefused(cashCancel, cancelGate)}`);

    // X10: the seat holder must give a reason; a loan with repayments cannot be cancelled; a valid cancel is recorded
    const noReason = await as(c, P, () => c.query(`select public.cancel_loan('L-T1','   ')`));
    const withRepayments = await as(c, P, () => c.query(`select public.cancel_loan('L-T2','Duplicate application')`));
    const validCancel = await as(c, P, () => c.query(`select public.cancel_loan('L-T1','Duplicate application')`));
    const twice = await as(c, P, () => c.query(`select public.cancel_loan('L-T1','Duplicate application')`));
    const auditRow = (await c.query(`select count(*)::int n from public.audit_log where action='CANCEL' and record_id='L-T1' and new_data->>'reason'='Duplicate application'`)).rows[0].n === 1;
    const statusNow = (await c.query(`select status from public.loans where id='L-T1'`)).rows[0].status;
    check('X10', gateRefused(noReason, 'A cancellation reason is required') && gateRefused(withRepayments, 'has repayments')
      && validCancel.ok && statusNow === 'cancelled' && auditRow && !twice.ok,
      `noReasonRefused=${gateRefused(noReason, 'reason is required')} repaymentsBlocked=${gateRefused(withRepayments, 'has repayments')} cancelled=${statusNow === 'cancelled'} auditRow=${auditRow} repeatRefused=${!twice.ok}`);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILURE(S)`);
  process.exitCode = failures === 0 ? 0 : 1;
})().catch(e => { console.error(e); process.exitCode = 1; });
