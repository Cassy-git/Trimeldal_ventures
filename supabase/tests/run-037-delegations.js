const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 037 (delegations of authority)
// and its rollback. Isolated data directory and port; no production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-037-delegations.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-delegations');
const PORT = 54340;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a'; // admin
const D = '00000000-0000-0000-0000-00000000000d'; // delegator (holds approvals.delegate)
const T = '00000000-0000-0000-0000-00000000000e'; // delegate
const X = '00000000-0000-0000-0000-00000000000f'; // staff without approvals.delegate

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

const rec = (id, ok, note) => { console.log(`${ok ? 'PASS' : 'FAIL'} ${id} ${note || ''}`); return ok; };
let failures = 0;
const check = (id, ok, note) => { if (!rec(id, ok, note)) failures++; };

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
    for (const f of files) {
      try {
        await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
      } catch (e) {
        console.log('MIGRATION FAIL', f, e.message);
        throw e;
      }
    }
    console.log(`applied ${files.length} migrations`);

    await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${D}','d@t'),('${T}','t@t'),('${X}','x@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values ('${A}','Admin','admin'),('${D}','Delegator','staff'),('${T}','Delegate','staff'),('${X}','Other','staff')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sA = await sid(A), sD = await sid(D), sT = await sid(T), sX = await sid(X);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values
      ($1,'approvals.delegate',$2,'Delegation test authority'),
      ($1,'loans.read',$2,'Delegation test authority'),
      ($1,'loans.record_repayment',$2,'Delegation test authority')`, [sD, sA]);

    const helper = async (uid, code) => (await as(c, uid, () => c.query('select public.has_delegated_permission($1) as v', [code])))
      .r?.rows[0]?.v === true;

    // Grant-time rules
    const ins = (uid, delegator, sql, params) => as(c, uid, () => c.query(sql, params));
    const INS = `insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
                 values ($1,$2,$3,'Covering approvals during leave',current_date,current_date + 7,$1) returning id`;

    const d1 = await ins(D, sD, INS, [sD, sT, 'loans.read']);
    const delegationId = d1.ok ? d1.r.rows[0].id : null;
    check('D1', d1.ok && !!delegationId, `delegator passes a permission they hold: ${d1.ok ? 'allowed' : d1.e}`);

    const d2 = await ins(D, sD, INS.replace("'Covering", "'Covering").replace('$3', '$3'), [sD, sT, 'loans.disburse']);
    check('D2', !d2.ok && /does not hold|cannot delegate/.test(d2.e), 'delegating a permission the delegator does not hold is refused');

    const d3 = await ins(X, sX, INS, [sX, sT, 'loans.read']);
    check('D3', !d3.ok && /does not hold approvals.delegate/.test(d3.e), 'staff without approvals.delegate cannot delegate');

    const d4 = await ins(D, sD, INS, [sD, sD, 'loans.read']);
    check('D4', !d4.ok, 'self-delegation is refused');

    const d5 = await as(c, D, () => c.query(`insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,granted_by)
                                            values ($1,$2,'loans.read','Covering approvals during leave',$1)`, [sD, sT]));
    check('D5', !d5.ok, 'a delegation without an explicit end date is refused');

    const d6 = await ins(X, sX, INS, [sD, sT, 'loans.read']);
    check('D6', !d6.ok, 'a staff member cannot create a delegation in another delegator\'s name');

    // Grantor binding (040): granted_by must be the signed-in staff member, and admin cannot delegate for others
    const INSG = `insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
                  values ($1,$2,'loans.read','Covering approvals during leave',current_date,current_date + 7,$3) returning id`;
    const d6b = await ins(D, sD, INSG, [sD, sT, sX]);
    check('D6b', !d6b.ok && /granted_by must be the signed-in staff member/.test(d6b.e), `a delegation cannot record another person as grantor (${d6b.ok ? 'allowed' : d6b.e})`);
    const d6c = await ins(A, sA, INSG, [sD, sT, sA]);
    check('D6c', !d6c.ok && /row-level security/.test(d6c.e), 'admin cannot create a delegation in another delegator\'s name');

    // Active use and expiry
    check('D7a', await helper(T, 'loans.read'), 'delegate holds the delegated permission during the period');
    check('D7b', !(await helper(T, 'loans.disburse')), 'delegate does not gain permissions that were not delegated');

    const expired = await ins(D, sD, `insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
                                      values ($1,$2,'loans.record_repayment','Past cover period',current_date - 10,current_date - 1,$1) returning id`, [sD, sT]);
    const expiredId = expired.ok ? expired.r.rows[0].id : null;
    check('D8', expired.ok && !(await helper(T, 'loans.record_repayment')), 'an expired delegation confers no authority');

    // Revocation and immutability
    const rv = await as(c, D, () => c.query(`update public.delegations set revoked_at = now(), revoked_by = $2, revoke_reason = 'Returned from leave' where id = $1`, [delegationId, sD]));
    check('D9', rv.ok && !(await helper(T, 'loans.read')), 'the delegator can revoke, and authority ends immediately');

    const rv2 = await as(c, D, () => c.query(`update public.delegations set revoked_at = now(), revoked_by = $2 where id = $1`, [delegationId, sD]));
    check('D10', !rv2.ok && /already revoked/.test(rv2.e), 'a revoked delegation cannot be revoked again');

    const chg = await as(c, D, () => c.query(`update public.delegations set permission_code = 'loans.disburse' where id = $1`, [expiredId]));
    check('D11', !chg.ok && /cannot be changed/.test(chg.e), 'delegation terms cannot be changed after creation');

    const del = await as(c, D, () => c.query('delete from public.delegations where id = $1', [expiredId]));
    const still = (await c.query('select count(*)::int n from public.delegations where id = $1', [expiredId])).rows[0].n;
    check('D12', still === 1, `delegations cannot be deleted (ok=${del.ok}, remaining=${still})`);

    const auditRows = (await c.query(`select count(*)::int n from public.audit_log where table_name = 'delegations'`)).rows[0].n;
    check('D13', auditRows >= 3, `delegation inserts and revocations are audited (rows=${auditRows})`);

    // 30-day maximum period
    const INSP = `insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
                  values ($1,$2,$3,'Covering approvals during leave',current_date,current_date + $4::int,$1) returning id`;
    const cap31 = await ins(D, sD, INSP, [sD, sT, 'loans.read', 31]);
    check('D14', !cap31.ok && /violates check constraint/.test(cap31.e), 'a delegation longer than 30 days is refused');

    const cap30 = await ins(D, sD, INSP, [sD, sT, 'loans.read', 30]);
    const liveId = cap30.ok ? cap30.r.rows[0].id : null;
    check('D14b', !!liveId, 'a delegation of exactly 30 days is allowed');

    // Central resolver integration (added after the rules above were tested)
    const hasPerm = async (uid, code) => {
      const r = await as(c, uid, () => c.query('select public.has_permission($1) as v', [code]));
      return r.ok && r.r.rows[0].v === true;
    };
    check('D15a', await hasPerm(T, 'loans.read'), 'central resolver grants the delegate the delegated permission');
    check('D15b', !(await hasPerm(T, 'loans.disburse')), 'central resolver does not grant undelegated permissions');
    check('D15c', await hasPerm(D, 'loans.read'), 'the delegator keeps their own authority unchanged');

    const rvLive = await as(c, D, () => c.query(`update public.delegations set revoked_at = now(), revoked_by = $2 where id = $1`, [liveId, sD]));
    check('D15d', rvLive.ok && !(await hasPerm(T, 'loans.read')), 'revocation removes the delegate\'s access through the central resolver at once');

    // Delegator loses the underlying permission: the delegate loses it although the delegation is not revoked
    const recDel = await ins(D, sD, INSP, [sD, sT, 'loans.record_repayment', 10]);
    check('D16a', recDel.ok && await helper(T, 'loans.record_repayment'), 'precondition: delegate holds the record_repayment delegation');
    await c.query(`delete from public.staff_permissions where staff_id = $1 and permission_code = 'loans.record_repayment'`, [sD]);
    check('D16', !(await helper(T, 'loans.record_repayment')), 'delegate loses access when the delegator loses the permission');

    // Delegator deactivated: the delegate loses access; reactivation restores it while the delegation is live
    await ins(D, sD, INSP, [sD, sT, 'loans.read', 10]);
    check('D17a', await hasPerm(T, 'loans.read'), 'precondition: delegate holds a live loans.read delegation');
    await c.query(`update public.staff set is_active = false, status_reason = 'Suspended for the delegation test' where staff_id = $1`, [sD]);
    check('D17', !(await hasPerm(T, 'loans.read')), 'delegate loses access when the delegator is deactivated');
    await c.query(`update public.staff set is_active = true, status_reason = 'Reinstated after the delegation test' where staff_id = $1`, [sD]);
    check('D17c', await hasPerm(T, 'loans.read'), 'delegate regains access when the delegator is reactivated and the delegation is still live');

    // Delegate deactivated: their own access ends
    await c.query(`update public.staff set is_active = false, status_reason = 'Suspended for the delegation test' where staff_id = $1`, [sT]);
    check('D18', !(await hasPerm(T, 'loans.read')), 'a deactivated delegate has no delegated access');
    await c.query(`update public.staff set is_active = true, status_reason = 'Reinstated after the delegation test' where staff_id = $1`, [sT]);

    // Rollback 037: refused with data, succeeds with confirmation, reapplies cleanly
    const rollbackSql = fs.readFileSync(path.join(repo, 'supabase', 'rollback', '037_rollback_delegations_of_authority.sql'), 'utf8');
    const migrationSql = fs.readFileSync(path.join(repo, 'supabase', 'migrations', '037_delegations_of_authority.sql'), 'utf8');

    await c.query('begin');
    const refused = await c.query(rollbackSql).then(() => null, e => e.message);
    await c.query('rollback');
    check('RB1', refused !== null && /confirm_rollback_data_loss/.test(refused), 'rollback is refused without confirmation when delegation records exist');

    await c.query('begin');
    await c.query(`select set_config('tvl.confirm_rollback_data_loss', 'on', true)`);
    await c.query(rollbackSql);
    const gone = (await c.query(`select to_regclass('public.delegations') is null as v`)).rows[0].v;
    const restored = !(await c.query(`select pg_get_functiondef('public.has_permission(text)'::regprocedure) like '%has_delegated%' as v`)).rows[0].v;
    check('RB2a', restored, 'rollback restores the 031 has_permission body with no reference to delegations');
    await c.query(migrationSql);
    const back = (await c.query(`select to_regclass('public.delegations') is not null as v`)).rows[0].v;
    await c.query('rollback');
    check('RB2', gone && back, 'rollback with confirmation removes the table, and the migration reapplies');

    const stillThere = (await c.query(`select to_regclass('public.delegations') is not null as v`)).rows[0].v;
    check('RB3', stillThere, 'the rollback test left the database unchanged');

    // Migration 040 (grantor binding): rollback removes only the check; reapplication restores it
    const rb040 = fs.readFileSync(path.join(repo, 'supabase', 'rollback', '040_rollback_delegation_grantor_binding.sql'), 'utf8');
    const m040 = fs.readFileSync(path.join(repo, 'supabase', 'migrations', '040_delegation_grantor_binding.sql'), 'utf8');
    const spoofAsD = async () => {
      await c.query('begin');
      try {
        await c.query(`select set_config('request.jwt.claim.sub', $1, true), set_config('request.jwt.claims', $2, true)`,
          [D, JSON.stringify({ sub: D })]);
        await c.query('set local role authenticated');
        await c.query(`insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
                       values ($1,$2,'loans.read','Covering approvals during leave',current_date,current_date + 7,$3)`, [sD, sT, sX]);
        return true;
      } catch (e) {
        return false;
      } finally {
        await c.query('rollback');
      }
    };
    await c.query(m040);
    const pre040 = !(await spoofAsD());
    await c.query(rb040);
    const post040Rollback = await spoofAsD();
    await c.query(m040);
    const post040Reapply = !(await spoofAsD());
    check('RB4', pre040 && post040Rollback && post040Reapply,
      `040 rollback removes only the grantor check and reapplication restores it (pre=${pre040}, rolled-back=${post040Rollback}, reapplied=${post040Reapply})`);
  } catch (e) {
    failures++;
    console.log('HARNESS ERROR', e.message);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASS' : `${failures} FAILURE(S)`);
  process.exit(failures === 0 ? 0 : 1);
})();
