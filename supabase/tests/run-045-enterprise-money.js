const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition, appointStaff } = require('./helpers/position-workflow');

// Applies every migration to an empty embedded Postgres and tests 045 (enterprise money writes):
// balance-changing writes go through permission-gated RPCs using 'finance.records.write'. Admin without the grant
// is refused; a cashier with the explicit grant can record, create and reconcile; direct table writes by client roles
// are refused; inputs are validated; reconciliation records the variance and sets the wallet balance atomically.
// Isolated data directory and port; no production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-045-enterprise-money.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-money045');
const PORT = 54351;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a'; // admin, no grant
const C = '00000000-0000-0000-0000-00000000000c'; // cashier with the explicit grant
const M = '00000000-0000-0000-0000-00000000000d'; // manager without the grant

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
    for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
    console.log(`applied ${files.length} migrations`);

    // Fixtures: staff, a division, and a cashier seat holding the explicit finance.records.write grant.
    for (const [uid, name, role] of [[A, 'Admin', 'admin'], [C, 'Cashier', 'cashier'], [M, 'Manager', 'manager']]) {
      await c.query(`insert into auth.users(id,email) values ($1,$2)`, [uid, `${name.toLowerCase()}@test`]);
      await c.query(`insert into public.staff(user_id,full_name,role) values ($1,$2,$3)`, [uid, name, role]);
    }
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Finance Test Org',true) returning id`)).rows[0].id;
    const aStaff = (await c.query(`select staff_id from public.staff where user_id=$1`, [A])).rows[0].staff_id;
    // The seat and the cashier's assignment go through the Migration 059 workflow; the workflow actors are provisioned first.
    await provisionWorkflowActors(c, aStaff);
    const cashSeat = await createApprovedPosition(c, { title: 'Cashier Seat', supervisory_org_id: org });
    const cStaff = (await c.query(`select staff_id from public.staff where user_id=$1`, [C])).rows[0].staff_id;
    await appointStaff(c, cashSeat, cStaff);
    // The finance.records.write grant is superuser setup (non-approval code, so the 059 guard does not apply).
    await c.query(`insert into public.position_permissions(position_id,permission_code,granted_by,reason) values ($1,'finance.records.write',$2,'Cashiers record finance entries (test grant)')`, [cashSeat, aStaff]);
    await c.query(`insert into public.divisions(id,name) values ('D-TEST','Test Division')`);

    // E1: Admin without the grant is refused every money write RPC
    const adminTx = await as(c, A, () => c.query(`select public.record_company_transaction('D-TEST','income',100,current_date,'Bank Transfer','x')`));
    const adminWallet = await as(c, A, () => c.query(`select public.create_mobile_money_wallet('MTN MoMo','Acct','0970000001',50)`));
    const adminRec = await as(c, A, () => c.query(`select public.reconcile_mobile_money_wallet(1,10,null)`));
    check('E1', !adminTx.ok && adminTx.e.includes('Permission denied') && !adminWallet.ok && adminWallet.e.includes('Permission denied')
      && !adminRec.ok && adminRec.e.includes('Permission denied'), 'admin refused on all three RPCs');

    // E2: manager without the grant is refused
    const mgrTx = await as(c, M, () => c.query(`select public.record_company_transaction('D-TEST','income',100,current_date,'Bank Transfer','x')`));
    check('E2', !mgrTx.ok && mgrTx.e.includes('Permission denied'), `manager refused=${!mgrTx.ok}`);

    // E3: client roles cannot write the tables directly (no privilege and no write policy)
    const directTx = await as(c, C, () => c.query(`insert into public.company_transactions(division_id,category,amount,description) values ('D-TEST','income',5,'direct')`));
    const directBal = await as(c, C, () => c.query(`update public.mobile_money_wallets set current_balance = 999999`));
    const directRec = await as(c, C, () => c.query(`insert into public.mobile_money_reconciliations(wallet_id,system_balance,actual_balance) values (1,0,0)`));
    check('E3', !directTx.ok && !directBal.ok && !directRec.ok, `directWritesRefused=${!directTx.ok && !directBal.ok && !directRec.ok}`);

    // E4: the cashier with the grant records a company transaction; recorded_by is derived from the session
    const cTx = await as(c, C, () => c.query(`select public.record_company_transaction('D-TEST','income',250.5,current_date,'Bank Transfer','Sales') as r`));
    const cTxRow = cTx.ok && (await c.query(`select recorded_by, amount from public.company_transactions where description='Sales'`)).rows[0];
    check('E4', cTx.ok && cTxRow && cTxRow.recorded_by === 'Cashier' && Number(cTxRow.amount) === 250.5, `recordedBy=${cTxRow && cTxRow.recorded_by}`);

    // E5: validation: zero or negative amounts and blank descriptions are refused
    const zeroTx = await as(c, C, () => c.query(`select public.record_company_transaction('D-TEST','income',0,current_date,'Bank Transfer','x')`));
    const blankTx = await as(c, C, () => c.query(`select public.record_company_transaction('D-TEST','income',10,current_date,'Bank Transfer','  ')`));
    const negWallet = await as(c, C, () => c.query(`select public.create_mobile_money_wallet('MTN MoMo','Acct','0970000002',-1)`));
    check('E5', !zeroTx.ok && zeroTx.e.includes('greater than zero') && !blankTx.ok && blankTx.e.includes('description')
      && !negWallet.ok && negWallet.e.includes('negative'), 'amount, description and opening balance validated');

    // E6: the cashier with the grant creates a wallet (audited by trg_audit_mobile_money_wallets) and reconciles it.
    const auditBefore = Number((await c.query(`select count(*) n from public.audit_log`)).rows[0].n);
    const wallet = await as(c, C, () => c.query(`select public.create_mobile_money_wallet('MTN MoMo','Trimeldal','0970000003',500) as w`));
    const walletId = wallet.ok && (await c.query(`select id from public.mobile_money_wallets where account_number='0970000003'`)).rows[0].id;
    const auditAfter = Number((await c.query(`select count(*) n from public.audit_log`)).rows[0].n);
    check('E6', wallet.ok && auditAfter > auditBefore, `walletCreated=${wallet.ok} auditRowsAdded=${auditAfter - auditBefore}`);

    // E7: reconciliation records system vs actual and sets the wallet balance to the actual figure
    const rec = await as(c, C, () => c.query(`select public.reconcile_mobile_money_wallet($1, 420, 'Daily check')`, [walletId]));
    const w = (await c.query(`select current_balance, last_reconciled_at from public.mobile_money_wallets where id=$1`, [walletId])).rows[0];
    const r = (await c.query(`select system_balance, actual_balance, variance, reconciled_by from public.mobile_money_reconciliations where wallet_id=$1`, [walletId])).rows[0];
    check('E7', rec.ok && Number(w.current_balance) === 420 && w.last_reconciled_at !== null
      && Number(r.system_balance) === 500 && Number(r.variance) === -80 && r.reconciled_by === 'Cashier',
      `balance=${w.current_balance} system=${r.system_balance} variance=${r.variance}`);

    // E8: reconciliation refuses a negative actual, an unknown wallet, and an inactive wallet
    const negRec = await as(c, C, () => c.query(`select public.reconcile_mobile_money_wallet($1, -5, null)`, [walletId]));
    const unknownRec = await as(c, C, () => c.query(`select public.reconcile_mobile_money_wallet(999999, 5, null)`));
    await c.query(`update public.mobile_money_wallets set is_active=false where id=$1`, [walletId]);
    const inactiveRec = await as(c, C, () => c.query(`select public.reconcile_mobile_money_wallet($1, 5, null)`, [walletId]));
    check('E8', !negRec.ok && negRec.e.includes('negative') && !unknownRec.ok && unknownRec.e.includes('not found')
      && !inactiveRec.ok && inactiveRec.e.includes('inactive'), 'negative, unknown and inactive refused');

    // E9: client roles can still read the money tables (reads unchanged)
    const readRes = await as(c, M, () => c.query(`select count(*) from public.mobile_money_wallets`));
    check('E9', readRes.ok, 'staff read access unchanged');
  } catch (e) {
    failures++;
    console.log('FAIL setup', e.message);
  } finally {
    await c.end();
    await pg.stop();
    fs.rmSync(dataDir, { recursive: true, force: true });
  }
  console.log(failures === 0 ? 'ALL PASSED' : `${failures} FAILED`);
  process.exit(failures === 0 ? 0 : 1);
})();
