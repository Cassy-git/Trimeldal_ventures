const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition, U: ACTOR_UID } = require('./helpers/position-workflow.js');
const { withCurrentAuditActions } = require('./helpers/audit-actions.js');

// Applies every migration to an empty embedded Postgres and tests 038 (identity and access control).
// Isolated data directory and port; no production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-038-identity.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-identity');
const PORT = 54343;
fs.rmSync(dataDir, { recursive: true, force: true });

const A = '00000000-0000-0000-0000-00000000000a'; // admin, no approval seat
const S = '00000000-0000-0000-0000-000000000051'; // approver, to be suspended
const T = '00000000-0000-0000-0000-000000000052'; // approver, to be terminated
const K = '00000000-0000-0000-0000-000000000053'; // approver, stays active (control)
const N = '00000000-0000-0000-0000-000000000054'; // manager by role only, no position
const Q = '00000000-0000-0000-0000-000000000055'; // requester
const UNK = '00000000-0000-0000-0000-0000000000ff'; // no staff record at all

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

    // Fixtures: staff, one approver position per approver (position-based authority only)
    await c.query(`insert into auth.users(id,email) values ('${A}','a@t'),('${S}','s@t'),('${T}','t@t'),('${K}','k@t'),('${N}','n@t'),('${Q}','q@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role) values
      ('${A}','Admin','admin'),('${S}','Suspend Me','manager'),('${T}','Terminate Me','manager'),
      ('${K}','Control Approver','manager'),('${N}','Plain Manager','manager'),('${Q}','Requester','staff')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sS = await sid(S), sT = await sid(T), sK = await sid(K);
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Office',true) returning id`)).rows[0].id;
    // Admin may set staff status only with the dedicated permission (not the admin role).
    const sidA = await sid(A);
    await provisionWorkflowActors(c, sidA);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start)
      values ($1,'org.manage_staff_status',(select staff_id from public.staff where user_id=$2),'Fixture grant for staff-status tests',current_date - 30)`, [sidA, ACTOR_UID.GRANTOR]);
    const pos = (title) => createApprovedPosition(c, { title, supervisory_org_id: org, is_approver: true });
    const pS = await pos('Suspend Approver'), pT = await pos('Terminate Approver'), pK = await pos('Control Approver Seat');
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind) values ($1,$2,'substantive'),($3,$4,'substantive'),($5,$6,'substantive')`,
      [pS, sS, pT, sT, pK, sK]);

    const sqlReq = `insert into public.management_requests(title,request_type,amount,requested_by,requested_by_user_id,justification)
                    values ($1,'purchase',10000,'Requester',$2,'a long enough justification here') returning id`;
    const mkReq = async (title) => {
      const id = (await c.query(sqlReq, [title, Q])).rows[0].id;
      await c.query(`update public.management_requests set required_role='manager', second_required_role=null where id=$1`, [id]);
      return id;
    };
    const decide = (uid, id) => as(c, uid, () => c.query('select public.decide_management_request($1,$2,$3)', [id, 'approved', 'checked']));
    const status = async (id) => (await c.query('select status from public.management_requests where id=$1', [id])).rows[0].status;
    const setStatus = (uid, target, status, reason) => as(c, uid, () =>
      c.query('select public.set_staff_status($1,$2,$3)', [target, status, reason]));

    // 1. Control: an active approver-position holder can still decide
    const rCtl = await mkReq('control');
    const ctl = await decide(K, rCtl);
    check('I1', ctl.ok && (await status(rCtl)) === 'approved', `active position holder approves: ${ctl.ok ? 'allowed' : ctl.e}`);

    // 2. Approval fallback: admin status and a manager role without a seat are both refused
    const rFb = await mkReq('fallback');
    const adminDecide = await decide(A, rFb);
    const roleDecide = await decide(N, rFb);
    check('I2', !adminDecide.ok && !roleDecide.ok && (await status(rFb)) === 'submitted',
      `adminWithoutSeat=${adminDecide.ok ? 'approved' : 'refused: ' + adminDecide.e} managerByRole=${roleDecide.ok ? 'approved' : 'refused: ' + roleDecide.e}`);

    // 3. Control-role checks: no fallback in the helper and no null-guard hole
    const unk = await as(c, UNK, () => c.query('select public.current_staff_role() as r'));
    const unkDecide = await decide(UNK, rFb);
    check('I3', unk.ok && unk.r.rows[0].r === 'none' && !unkDecide.ok,
      `unknownRole=${unk.ok ? unk.r.rows[0].r : unk.e} unknownDecideRefused=${!unkDecide.ok}`);

    // 4. Unauthorised RPC: a non-admin cannot change account status
    const rbac = await setStatus(N, S, 'suspended', 'Attempted by a non admin account');
    check('I4', !rbac.ok && /manage_staff_status/.test(rbac.e) && (await c.query('select status from public.staff where staff_id=$1', [sS])).rows[0].status === 'active',
      `non-admin suspend refused: ${!rbac.ok} ${rbac.e || ''}`);

    // 5. Self-suspension is refused
    const self = await setStatus(A, A, 'suspended', 'Admin trying to suspend self');
    check('I5', !self.ok, `admin cannot suspend their own account: ${self.e || 'ALLOWED'}`);

    // 6. Suspension: admin suspends an approver, who is then refused and has no current role
    const sus = await setStatus(A, S, 'suspended', 'Suspended pending investigation');
    const rSus = await mkReq('suspended approver');
    const susDecide = await decide(S, rSus);
    const susRole = await as(c, S, () => c.query('select public.current_staff_role() as r'));
    check('I6', sus.ok && !susDecide.ok && (await status(rSus)) === 'submitted' && susRole.ok && susRole.r.rows[0].r === 'none',
      `suspendErr=${sus.e||''} suspendAllowed=${sus.ok} suspendedApproves=${susDecide.ok} suspendedRole=${susRole.ok ? susRole.r.rows[0].r : susRole.e}`);

    // 7. Suspension is reversible by admin; the account regains its seat
    const react = await setStatus(A, S, 'active', 'Investigation closed, reinstated');
    const rBack = await mkReq('reinstated');
    const backDecide = await decide(S, rBack);
    check('I7', react.ok && backDecide.ok, `reinstated approver decides: ${backDecide.ok ? 'allowed' : backDecide.e}`);

    // 8. Termination is final: admin terminates, then reactivation and direct is_active toggles are refused
    const term = await setStatus(A, T, 'terminated', 'Employment ended');
    const reactT = await setStatus(A, T, 'active', 'Trying to reactivate a leaver');
    const directT = await as(c, A, () => c.query('update public.staff set is_active=true where staff_id=$1', [sT]));
    const rT = await mkReq('terminated approver');
    const tDecide = await decide(T, rT);
    check('I8', term.ok && !reactT.ok && !directT.ok && !tDecide.ok,
      `terminate=${term.ok} termErr=${term.e||''} reactivateRefused=${!reactT.ok} directToggleRefused=${!directT.ok} terminatedApproves=${tDecide.ok}`);

    // 9. Hard deletion is refused; historical record is preserved
    const del = await as(c, A, () => c.query('delete from public.staff where staff_id=$1', [sT]));
    const kept = (await c.query('select status from public.staff where staff_id=$1', [sT])).rows;
    check('I9', !del.ok && kept.length === 1 && kept[0].status === 'terminated', `hardDeleteRefused=${!del.ok} rowsKept=${kept.length}`);

    // 10. Audit trail records each status change
    const audit = (await c.query(`select action from public.audit_log where table_name='staff' and record_id=$1`, [S])).rows.map(r => r.action);
    const auditT = (await c.query(`select action from public.audit_log where table_name='staff' and record_id=$1`, [T])).rows.map(r => r.action);
    check('I10', audit.includes('SUSPEND') && audit.includes('REACTIVATE') && auditT.includes('TERMINATE'),
      `suspendAudit=${audit.join(',')} terminateAudit=${auditT.join(',')}`);

    // 11. Admin cannot create a delegation on behalf of another staff member (delegations are the delegator's act only)
    const permCode = (await c.query('select code from public.permission_catalog order by code limit 1')).rows[0].code;
    const sA = await sid(A);
    const delAdmin = await as(c, A, () => c.query(
      `insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_end,granted_by)
       values ($1,$2,$3,'Admin delegating for another person',current_date+7,$4)`, [sK, sS, permCode, sA]));
    const delRows = (await c.query('select count(*)::int n from public.delegations where delegator_staff_id=$1', [sK])).rows[0].n;
    check('I12', !delAdmin.ok && delRows === 0, `adminDelegatesForAnotherRefused=${!delAdmin.ok} rowsCreated=${delRows}${delAdmin.ok ? '' : ' err=' + delAdmin.e}`);

    // 12. Acting cap applies to expense approval and budget override for every holder (Admin included), not to permanent holders
    const sN = await sid(N);
    const pAct = await pos('Acting Seat');
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+30,$3)`,
      [pAct, sN, await sid(A)]);
    const pActA = await pos('Acting Admin Seat');
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_end,authorised_by) values ($1,$2,'acting',current_date+30,$3)`,
      [pActA, await sid(A), sN]);
    await c.query(`insert into public.divisions(id,name) values ('DIV1','Div 1') on conflict do nothing`);
    const pCap = (await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('PCAP','Cap test','DIV1','Owner',0) returning id`)).rows[0].id;
    const pBud = (await c.query(`insert into public.projects(id,name,division_id,owner_name,budget) values ('PBUD','Budget test','DIV1','Owner',1000) returning id`)).rows[0].id;
    const expBig = (await c.query(`insert into public.project_expenses(project_id,description,amount,requested_by_user_id) values ($1,'big',30000,$2) returning id`, [pCap, Q])).rows[0].id;
    const expSmall = (await c.query(`insert into public.project_expenses(project_id,description,amount,requested_by_user_id) values ($1,'small',10000,$2) returning id`, [pCap, Q])).rows[0].id;
    const expOver = (await c.query(`insert into public.project_expenses(project_id,description,amount,requested_by_user_id) values ($1,'over budget',30000,$2) returning id`, [pBud, Q])).rows[0].id;
    const capBig = await as(c, N, () => c.query('select public.decide_project_expense($1,$2,$3)', [expBig, 'approved', 'checked']));
    const capSmall = await as(c, N, () => c.query('select public.decide_project_expense($1,$2,$3)', [expSmall, 'approved', 'checked']));
    const capOverride = await as(c, A, () => c.query('select public.admin_override_expense($1,$2)', [expOver, 'Budget override for test case']));
    const bigStatus = (await c.query('select status from public.project_expenses where id=$1', [expBig])).rows[0].status;
    check('I13', !capBig.ok && bigStatus === 'pending' && capSmall.ok && !capOverride.ok,
      `actingAboveCapRefused=${!capBig.ok} actingWithinCapAllowed=${capSmall.ok} actingAdminOverrideAboveCapRefused=${!capOverride.ok}${capBig.ok ? '' : ' err=' + capBig.e}`);

    // 13. Rollback and reapplication with existing data (rollback 038, then 038 again)
    const rollbackSql = fs.readFileSync(path.join(repo, 'supabase', 'rollback', '038_rollback_identity_access_control.sql'), 'utf8');
    const m038 = fs.readFileSync(path.join(repo, 'supabase', 'migrations', '038_identity_access_control.sql'), 'utf8');
    const snap = async () => ({
      audit: (await c.query('select count(*)::int n from public.audit_log')).rows[0].n,
      staffRows: (await c.query('select count(*)::int n from public.staff')).rows[0].n,
      active: (await c.query('select is_active from public.staff where user_id=$1', [S])).rows[0].is_active,
    });
    const before = await snap();
    let rbOk = true, rbErr = '';
    // A failed script inside its own BEGIN leaves the connection in an aborted transaction; roll it back so the
    // real error is reported instead of a cascade of "transaction is aborted" errors.
    try { await c.query(fs.readFileSync(path.join(repo, 'supabase', 'rollback', '048_rollback_org_directory_visibility.sql'), 'utf8')); } catch (e) { rbOk = false; rbErr = 'rollback 048 first: ' + e.message; await c.query('rollback').catch(() => {}); }
    try { await c.query(rollbackSql); } catch (e) { rbOk = false; rbErr = e.message; await c.query('rollback').catch(() => {}); }
    const rbStatusGone = (await c.query(`select count(*)::int n from information_schema.columns where table_schema='public' and table_name='staff' and column_name='status'`)).rows[0].n === 0;
    const rbDeleteBack = (await c.query(`select count(*)::int n from pg_policies where tablename='staff' and policyname='staff_admin_delete'`)).rows[0].n === 1;
    let rePlayOk = true, reErr = '';
    try { await c.query(withCurrentAuditActions(m038)); } catch (e) { rePlayOk = false; reErr = e.message; }
    const after = await snap();
    const reStatus = (await c.query('select status from public.staff where user_id=$1', [S])).rows[0].status;
    const reTerm = (await c.query('select status from public.staff where user_id=$1', [T])).rows[0].status;
    check('I14', rbOk && rbStatusGone && rbDeleteBack && rePlayOk && after.audit >= before.audit && after.staffRows === before.staffRows && after.active === before.active && reTerm === 'terminated' && reStatus === 'active',
      `rollback=${rbOk ? 'ok' : rbErr} statusColumnRemoved=${rbStatusGone} deletePolicyRestored=${rbDeleteBack} reapply=${rePlayOk ? 'ok' : reErr} auditRowsNotLost=${after.audit >= before.audit} (before=${before.audit} after=${after.audit}) staffKept=${after.staffRows === before.staffRows} isActivePreserved=${after.active === before.active} terminatedLeaverAfterReapply=${reTerm} reinstatedApproverAfterReapply=${reStatus}`);

    console.log(failures === 0 ? 'ALL 038 IDENTITY TESTS PASSED' : `${failures} FAILURE(S)`);
    process.exitCode = failures === 0 ? 0 : 1;
  } finally {
    await c.end();
    await pg.stop();
  }
})().catch(async (e) => {
  console.error('HARNESS ERROR', e);
  process.exitCode = 1;
});
