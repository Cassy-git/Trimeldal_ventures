const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Migration 059 tests. Applies 000-058, seeds pre-059 Executive Office data, applies 059 (backfill check),
// then exercises position management and the approval-authority model. Disposable embedded Postgres only.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-059-positions.js
const repo = path.resolve(__dirname, '..', '..');
const migDir = path.join(repo, 'supabase', 'migrations');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-positions');
const PORT = 54359;
fs.rmSync(dataDir, { recursive: true, force: true });

const REASON = 'Appointment to the QA Officer seat for testing purposes';
const uid = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const people = {
  PREP: 1, MA: 2, HR: 3, ADM: 4, C: 5, DIR: 6, SIDE: 7, IND: 8, MGR: 9, MID: 10, DR: 11, EXP: 12, INACT: 13, HIST: 14, EX2: 15, HRO: 16,
  MA2: 17, SS: 26, HR2: 27, T: 21, T2: 22, T3: 23, T4: 24, T5: 25,
};
const U = Object.fromEntries(Object.entries(people).map(([k, n]) => [k, uid(n)]));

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

async function as(c, userId, fn) {
  await c.query('begin');
  try {
    await c.query(`select set_config('request.jwt.claim.sub', $1, true), set_config('request.jwt.claims', $2, true)`,
      [userId || '', JSON.stringify({ sub: userId, email: 'x@test' })]);
    await c.query(userId ? 'set local role authenticated' : 'set local role anon');
    const r = await fn();
    await c.query('commit');
    return { ok: true, r };
  } catch (e) {
    await c.query('rollback');
    return { ok: false, e: e.message };
  }
}

const denied = (r) => !r.ok && /required|row-level security|permission denied|42501/.test(r.e);

(async () => {
  const pg = new EmbeddedPostgres({ databaseDir: dataDir, user: 'postgres', password: 'postgres', port: PORT, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: PORT, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  const S = {};
  try {
    await c.query(shim);
    await c.query("select set_config('request.jwt.claims','{}',false)");
    const files = fs.readdirSync(migDir).filter(f => f.endsWith('.sql')).sort();
    const m059 = files.find(f => f.startsWith('059_'));
    for (const f of files.filter(f => f < '059_')) await c.query(fs.readFileSync(path.join(migDir, f), 'utf8'));

    // Pre-059 data: staff, one ended assignment and three Executive Office positions with no department or division.
    await c.query(`insert into auth.users(id,email) values ${Object.keys(people).map(k => `('${U[k]}','${k.toLowerCase()}@t')`).join(',')}`);
    const rows = Object.keys(people).map((k, i) => `('${U[k]}','${k === 'ADM' ? 'Administrator Test' : 'Test ' + k}','${k === 'ADM' ? 'admin' : 'staff'}','${k.toLowerCase()}@t','0971${String(i).padStart(6, '0')}','${k.toLowerCase()}@t','Head Office')`).join(',');
    await c.query(`insert into public.staff(user_id,full_name,role,email,phone,work_email,branch) values ${rows}`);
    for (const k of Object.keys(people)) S[k] = (await c.query('select staff_id from public.staff where user_id=$1', [U[k]])).rows[0].staff_id;

    const exoExisting = (await c.query(`select id from public.supervisory_orgs where name = 'Executive Office'`)).rows[0];
    const exoId = exoExisting ? exoExisting.id
      : (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Executive Office',true) returning id`)).rows[0].id;
    const preIds = [];
    for (const t of ['Pre-059 Executive Seat A', 'Pre-059 Executive Seat B', 'Pre-059 Executive Seat C']) {
      preIds.push((await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status,lifecycle_status)
        values ($1,$2,false,'approved','active') returning id`, [t, exoId])).rows[0].id);
    }
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end,reason)
      values ($1,$2,'substantive','2020-01-01','2021-06-30','Historic assignment fixture (ended)')`, [preIds[0], S.HIST]);
    const unapprovedPre = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status,lifecycle_status)
      values ('Pre-059 Unapproved Seat',$1,false,'unapproved','active') returning id`, [exoId])).rows[0].id;
    const retiredPre = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status,lifecycle_status)
      values ('Pre-059 Retired Seat',$1,false,'approved','retired') returning id`, [exoId])).rows[0].id;

    // Apply 059 to the populated database (backfill).
    await c.query(fs.readFileSync(path.join(migDir, m059), 'utf8'));
    const bf = (await c.query(`select id, workflow_state, status, department_id, division_id, grants_approval_authority
      from public.positions where id = any($1::uuid[])`, [preIds])).rows;
    const hist = (await c.query('select count(*)::int n from public.position_assignments where staff_id=$1', [S.HIST])).rows[0].n;
    check('B1', bf.length === 3 && bf.every(p => p.workflow_state === 'approved_open' && p.status === 'active'
      && p.department_id === null && p.division_id === null && p.grants_approval_authority === false) && hist === 1,
      `positions=${bf.length}/3 approvedOpen=${bf.filter(p => p.workflow_state === 'approved_open').length} historyRows=${hist}`);

    // B2: backfill defaults. An unapproved position becomes draft and is not active; a retired one stays retired.
    const b2 = (await c.query(`select id, workflow_state, status from public.positions where id = any($1::uuid[])`,
      [[unapprovedPre, retiredPre]])).rows;
    const bu = b2.find(p => p.id === unapprovedPre), br = b2.find(p => p.id === retiredPre);
    check('B2', !!bu && bu.workflow_state === 'draft' && bu.status !== 'active' && !!br && br.workflow_state === 'retired' && br.status !== 'active',
      `unapproved=${bu && bu.workflow_state}/${bu && bu.status} retired=${br && br.workflow_state}/${br && br.status}`);

    // Fixtures. Non-approval permissions are inserted directly; approval permissions go through the RPC.
    const today = (await c.query(`select current_date::text as today, (current_date + 1)::text as tomorrow,
      (current_date - 1)::text as yesterday`)).rows[0];
    const perm = (k, code) => c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start)
      values ($1,$2,$3,'Test fixture grant (non-approval)',current_date - 30)`, [S[k], code, S.ADM]);
    await perm('PREP', 'org.manage_positions');
    await perm('PREP', 'org.manage_appointments');
    await perm('MA', 'org.manage_approval_authority');
    await perm('MA2', 'org.manage_approval_authority');
    await perm('SS', 'org.manage_staff_status');

    const dept = (await c.query(`insert into public.departments(name,division_id) values ('QA Operations Department','technologies') returning id`)).rows[0].id;
    const orgOrd = (await c.query(`insert into public.supervisory_orgs(name,department_id,is_executive) values ('QA Operations Unit',$1,false) returning id`, [dept])).rows[0].id;
    const pos = async (title, org, o = {}) => (await c.query(
      `insert into public.positions(title,supervisory_org_id,department_id,division_id,reports_to_position_id,is_approver,approval_status,lifecycle_status,workflow_state,grants_approval_authority,requires_dual_approval)
       values ($1,$2,$3,$4,$5,false,$6,'active',$7,$8,$9) returning id`,
      [title, org, o.dept || null, o.div || null, o.parent || null, o.wf === 'draft' ? 'unapproved' : 'approved', o.wf || 'approved_open', !!o.grants, !!o.dual])).rows[0].id;
    const od = { dept, div: 'technologies' };
    const P = {};
    P.CEO = await pos('QA Chief Executive', exoId, { grants: true });
    P.SIDE = await pos('QA Finance Lead', exoId, { grants: true, parent: P.CEO });
    P.SR = await pos('QA Senior Director', exoId, { parent: P.CEO });
    P.DIR = await pos('QA Operations Director', orgOrd, { ...od, parent: P.CEO, grants: true });
    P.MGR = await pos('Manager', orgOrd, { ...od, parent: P.DIR });
    P.MID = await pos('QA Operations Manager', orgOrd, { ...od, parent: P.DIR, grants: true });
    P.OFF = await pos('QA Officer', orgOrd, { ...od, parent: P.DIR });
    P.OFF2 = await pos('QA Officer Two', orgOrd, { ...od, parent: P.MGR });
    P.OFF3 = await pos('QA Officer Three', orgOrd, { ...od, parent: P.MID, dual: true });
    P.MV = await pos('QA Officer Move', orgOrd, { ...od, parent: P.DIR });
    P.DRAFT = await pos('QA Draft Head', orgOrd, { ...od, wf: 'draft', grants: true });
    P.KID = await pos('QA Draft Child', orgOrd, { ...od, parent: P.DRAFT });

    const seat = (k, p) => c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,reason)
      values ($1,$2,'substantive',current_date - 30,'Seat fixture for testing')`, [p, S[k]]);
    await seat('C', P.CEO); await seat('DIR', P.DIR); await seat('SIDE', P.SIDE);
    await seat('MID', P.MID); await seat('MGR', P.MGR); await seat('DR', P.DRAFT);

    const Q = (k, sql, p) => as(c, U[k], () => c.query(sql, p));
    const ga = (k, code, div = 'technologies', orgWide = false) => Q('MA', 'select public.grant_approval_permission($1,$2,$3,$4,$5,$6) as id',
      [S[k], code, '2099-12-31', 'Approval authority granted for testing', div, orgWide]);
    // Division-scoped approvers cover technologies requests. Executive (division-less) requests need org-wide grants.
    const approvalGrants = [['SIDE', 'org.approve_appointments', null, true], ['SIDE', 'org.approve_positions'],
      ['IND', 'org.approve_appointments'], ['INACT', 'org.approve_appointments'], ['EXP', 'org.approve_appointments'],
      ['EX2', 'org.approve_appointments', null, true], ['PREP', 'org.approve_appointments'], ['HR', 'org.review_appointments'],
      ['HRO', 'org.review_appointments', null, true]];
    for (const [k, code, div, orgWide] of approvalGrants) {
      const g = await ga(k, code, div === undefined ? 'technologies' : div, orgWide || false);
      if (!g.ok) console.log(`setup grant failed ${k} ${code}: ${g.e}`);
      if (g.ok && k === 'HRO') {
        // Organisation-wide HR review is inactive until a different authorised person confirms it.
        const conf = await Q('MA2', 'select public.confirm_org_wide_review_grant($1,$2)', [g.r.rows[0].id, 'Independent confirmation of org-wide HR review for testing']);
        if (!conf.ok) console.log(`setup HRO confirmation failed: ${conf.e}`);
      }
    }

    const sub = (k, kind, p, target, payload, dual = false, asg = null) => Q(k,
      'select public.submit_position_request($1,$2,$3,$4,$5::jsonb,$6,$7) as id', [kind, p, target, asg, JSON.stringify(payload || {}), REASON, dual]);
    const decide = (k, id, d, cm) => Q(k, 'select public.decide_position_request($1,$2,$3)', [id, d, cm || null]);
    const review = (k, id, d, cm) => Q(k, 'select public.review_position_request($1,$2,$3)', [id, d, cm || null]);
    const apply = (k, id) => Q(k, 'select public.apply_position_request($1) as res', [id]);
    const idOf = (r) => (r.ok ? r.r.rows[0].id : null);
    const st = async (id) => (await c.query('select status, round, requires_dual from public.position_requests where id=$1', [id])).rows[0];
    const mgStatus = async (id) => (await c.query(`select m.status from public.management_requests m
      join public.position_requests p on p.management_request_id = m.id where p.id=$1`, [id])).rows[0].status;
    const openSeat = async (p, k) => (await c.query(`select count(*)::int n from public.position_assignments
      where position_id=$1 and staff_id=$2 and effective_end is null`, [p, S[k]])).rows[0].n;

    // G1: ordinary appointment. Preparer (even holding approval), title-only administrator and admin role cannot approve.
    const req1 = idOf(await sub('PREP', 'appointment', P.OFF, S.T, { kind: 'substantive' }));
    const g1Prep = await decide('PREP', req1, 'approve');
    const g1Adm = await decide('ADM', req1, 'approve');
    check('G1', !!req1 && denied(g1Prep) && /already|cannot|approval/.test(g1Prep.e || '') && denied(g1Adm),
      `preparer=${g1Prep.ok ? 'APPROVED' : 'DENIED'} adminRole=${g1Adm.ok ? 'APPROVED' : 'DENIED'}`);

    // G2: one approval is enough for an ordinary request; HR review is the gate before application.
    const dir1 = await decide('DIR', req1, 'approve');
    const s1 = await st(req1);
    const early = await apply('PREP', req1);
    const hr1 = await review('HR', req1, 'approve');
    const app1 = await apply('PREP', req1);
    check('G2', dir1.ok && s1.status === 'pending_hr' && !early.ok && /HR review is required/.test(early.e)
      && hr1.ok && app1.ok && app1.r.rows[0].res.status === 'applied' && await openSeat(P.OFF, 'T') === 1,
      `approvalStatus=${s1.status} applyBeforeHR=${early.ok ? 'APPLIED' : 'BLOCKED'} applied=${app1.ok}`);

    // G3: executive senior post needs two independent approvals. A subordinate of the first approver is refused.
    const req2 = idOf(await sub('PREP', 'appointment', P.SR, S.T2, { kind: 'substantive' }));
    const s2a = await st(req2);
    const c1 = await decide('C', req2, 'approve');
    const s2b = await st(req2);
    const sideSecond = await decide('SIDE', req2, 'approve');
    const cAgain = await decide('C', req2, 'approve');
    const ind2 = await decide('EX2', req2, 'approve');
    const s2c = await st(req2);
    const hr2 = await review('HRO', req2, 'approve'); // executive posts are reviewed by an org-wide HR reviewer
    const app2 = await apply('PREP', req2);
    check('G3', s2a.requires_dual && c1.ok && s2b.status === 'pending_approval'
      && !sideSecond.ok && /cannot manage/.test(sideSecond.e) && !cAgain.ok && /already approved/.test(cAgain.e)
      && ind2.ok && s2c.status === 'pending_hr' && hr2.ok && app2.ok && app2.r.rows[0].res.status === 'applied',
      `requiresDual=${s2a.requires_dual} secondSubordinate=${sideSecond.ok ? 'ACCEPTED' : 'REFUSED:' + sideSecond.e} repeat=${cAgain.ok ? 'ACCEPTED' : 'REFUSED:' + cAgain.e} ind2=${ind2.ok ? 'OK' : ind2.e} status=${s2c.status} hr=${hr2.ok} app=${app2.ok}`);

    // G4: indirect independence. CEO manages the first approver (Operations Manager) through the Director.
    // The dual requirement comes from the position's own flag (dual: true), not from the browser.
    const reqInd = idOf(await sub('PREP', 'appointment', P.OFF3, S.T4, { kind: 'substantive' }));
    // V3: a management-chain approver (seat with approval authority above the position) can read the pending request.
    const chainRead = await Q('MID', 'select id from public.position_requests where id=$1', [reqInd]);
    check('V3', chainRead.ok && chainRead.r.rows.length === 1,
      `chainApproverSeesPendingRequest=${chainRead.ok ? chainRead.r.rows.length : 'ERR ' + chainRead.e}`);

    const m1 = await decide('MID', reqInd, 'approve');
    const c2 = await decide('C', reqInd, 'approve');
    const ind4 = await decide('IND', reqInd, 'approve');
    const s4 = await st(reqInd);
    check('G4', m1.ok && !c2.ok && /cannot manage/.test(c2.e) && ind4.ok && s4.status === 'pending_hr',
      `indirectManagerRefused=${!c2.ok && /cannot manage/.test(c2.e)} secondIndependent=${ind4.ok}`);

    // G5: approver loses authority before application. Request is returned, history kept, and it needs fresh approvals.
    const req4 = idOf(await sub('PREP', 'appointment', P.OFF2, S.T3, { kind: 'substantive' }));
    const mgr4 = await decide('MGR', req4, 'approve');
    const ind4a = await decide('IND', req4, 'approve');
    const hr4 = await review('HR', req4, 'approve');
    const indGrant = (await c.query(`select id from public.staff_permissions where staff_id=$1
      and permission_code='org.approve_appointments' and revoked_at is null`, [S.IND])).rows[0].id;
    const rev = await Q('MA', 'select public.revoke_approval_permission($1,$2)', [indGrant, 'Approver removed from role before application']);
    const app4 = await apply('PREP', req4);
    const s4b = await st(req4);
    const hist4 = (await c.query('select count(*)::int n from public.position_request_decisions where request_id=$1', [req4])).rows[0].n;
    const revokedKept = (await c.query('select revoked_at is not null as r from public.staff_permissions where id=$1', [indGrant])).rows[0].r;
    check('G5', !mgr4.ok && /approval authority required/.test(mgr4.e) && ind4a.ok && hr4.ok && rev.ok
      && app4.ok && app4.r.rows[0].res.status === 'returned' && s4b.status === 'returned' && s4b.round === 1
      && hist4 === 2 && await mgStatus(req4) === 'returned' && await openSeat(P.OFF2, 'T3') === 0 && revokedKept,
      `titleOnlyManagerRefused=${!mgr4.ok} applyResult=${app4.ok ? app4.r.rows[0].res.status : app4.e} decisionsKept=${hist4}`);

    // G10 (continuation of G5): resubmission gives a new round; old approvals do not count; expired and inactive approvers are refused.
    await c.query(`select set_config('tvl.approval_rpc','on',false)`);
    await c.query(`update public.staff_permissions set effective_start = current_date - 2, effective_end = current_date - 1
      where staff_id=$1 and permission_code='org.approve_appointments'`, [S.EXP]);
    await c.query(`select set_config('tvl.approval_rpc','',false)`);
    await c.query(`update public.staff set is_active=false, status_reason='Suspended for the INACT fixture test' where staff_id=$1`, [S.INACT]);
    const res = await Q('PREP', 'select public.resubmit_position_request($1)', [req4]);
    const s4c = await st(req4);
    const fresh = (await c.query('select count(*)::int n from public.position_request_decisions where request_id=$1 and round=2', [req4])).rows[0].n;
    const applyR2 = await apply('PREP', req4);
    const indR2 = await decide('IND', req4, 'approve');
    const expR2 = await decide('EXP', req4, 'approve');
    const inactR2 = await decide('INACT', req4, 'approve');
    check('G10', res.ok && s4c.status === 'pending_approval' && s4c.round === 2 && fresh === 0
      && !applyR2.ok && /HR review is required/.test(applyR2.e) && !indR2.ok && !expR2.ok && !inactR2.ok,
      `round=${s4c.round} freshApprovals=${fresh} revokedApproverRefused=${!indR2.ok} expiredRefused=${!expR2.ok} inactiveRefused=${!inactR2.ok}`);

    // G6: position creation. Approving positions is separate from approving appointments; creation needs manage_positions.
    const sideSubmit = await sub('SIDE', 'position_create', null, null, { title: 'QA Side Post', supervisory_org_id: orgOrd });
    const posPayload = { title: 'QA Analyst Post', supervisory_org_id: orgOrd, department_id: dept, reports_to_position_id: P.DIR };
    const req5 = idOf(await sub('PREP', 'position_create', null, null, posPayload));
    const indPos = await decide('IND', req5, 'approve');
    const sidePos = await decide('SIDE', req5, 'approve');
    const hr5 = await review('HR', req5, 'approve');
    const app5 = await apply('PREP', req5);
    const newPos = (await c.query(`select workflow_state, status, division_id, grants_approval_authority from public.positions
      where title='QA Analyst Post' and supervisory_org_id=$1`, [orgOrd])).rows[0];
    check('G6', !sideSubmit.ok && /manage_positions required/.test(sideSubmit.e) && !indPos.ok && sidePos.ok && hr5.ok && app5.ok
      && newPos && newPos.workflow_state === 'approved_open' && newPos.status === 'active' && newPos.division_id === 'technologies'
      && newPos.grants_approval_authority === false,
      `approverOfAppointmentsRefusedForPosition=${!indPos.ok} positionApplied=${app5.ok} division=${newPos && newPos.division_id}`);

    // G7: a draft position grants nothing, even when its holder has a grant-approved classification.
    const req6 = idOf(await sub('PREP', 'appointment', P.KID, S.T5, { kind: 'substantive' }));
    const drDeny = await decide('DR', req6, 'approve');
    check('G7', !!req6 && denied(drDeny), `draftSeatApproval=${drDeny.ok ? 'ACCEPTED' : 'REFUSED'}`);

    // G8: movement through an approved request. The prior assignment ends the day before the new one starts.
    const priorT = (await c.query(`select id from public.position_assignments where position_id=$1 and staff_id=$2
      and effective_end is null`, [P.OFF, S.T])).rows[0].id;
    const req7 = idOf(await sub('PREP', 'movement', P.MV, S.T, { kind: 'substantive', effective_start: today.tomorrow, prior_assignment_id: priorT }));
    const sideMv = await decide('SIDE', req7, 'approve');
    const hr7 = await review('HR', req7, 'approve');
    const app7 = await apply('PREP', req7);
    const priorEnd = (await c.query('select effective_end::text e from public.position_assignments where id=$1', [priorT])).rows[0].e;
    check('G8', sideMv.ok && hr7.ok && app7.ok && priorEnd === today.today && await openSeat(P.MV, 'T') === 1,
      `priorEnd=${priorEnd} newSeatOpen=${await openSeat(P.MV, 'T')}`);

    // G9: ending a manager's assignment through an approved request removes their approval authority at once.
    const dirAsg = (await c.query(`select id from public.position_assignments where position_id=$1 and staff_id=$2
      and effective_end is null`, [P.DIR, S.DIR])).rows[0].id;
    // effective_end is the last day of service (inclusive), so ending on yesterday removes authority from today.
    const req8 = idOf(await sub('PREP', 'assignment_end', null, null, { effective_end: today.yesterday }, false, dirAsg));
    const cEnd = await decide('C', req8, 'approve');
    const hr8 = await review('HR', req8, 'approve');
    const app8 = await apply('PREP', req8);
    const dirEnded = (await c.query('select effective_end::text e from public.position_assignments where id=$1', [dirAsg])).rows[0].e;
    const dirDeny = await decide('DIR', req4, 'approve');
    check('G9', !!req8 && cEnd.ok && hr8.ok && app8.ok && dirEnded === today.yesterday && denied(dirDeny),
      `endedRow=${dirEnded} directorApprovalAfterEnd=${dirDeny.ok ? 'ACCEPTED' : 'REFUSED'}`);

    // S: separation of duties and direct-write protections.
    const grantTry = (k) => Q(k, 'select public.grant_approval_permission($1,$2,$3,$4,$5,$6)',
      [S.HR, 'org.approve_positions', '2099-12-31', 'Attempted grant by a user without approval authority', 'technologies', false]);
    const s1g = await grantTry('PREP');
    const s2g = await grantTry('ADM');
    const s3g = await Q('MA', 'select public.grant_approval_permission($1,$2,$3,$4,$5,$6)',
      [S.MA, 'org.approve_positions', '2099-12-31', 'Attempted self grant of approval authority', 'technologies', false]);
    const s4a = await Q('ADM', `insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start)
      values ($1,'org.approve_appointments',$2,'Direct insert attempt test',current_date)`, [S.IND, S.ADM]);
    const s4b2 = await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start)
      values ($1,'org.approve_appointments',$2,'Superuser direct insert attempt',current_date)`, [S.IND, S.ADM]).then(() => 'OK', e => e.message);
    check('S1', denied(s1g) && denied(s2g) && /cannot be granted to yourself/.test(s3g.e || ''),
      `preparerGrant=${s1g.ok ? 'GRANTED' : 'DENIED'} adminGrant=${s2g.ok ? 'GRANTED' : 'DENIED'} selfGrant=${s3g.ok ? 'GRANTED' : 'DENIED'}`);
    check('S2', denied(s4a) && /approval permissions are granted only/.test(s4b2),
      `adminDirectInsert=${s4a.ok ? 'WROTE' : 'DENIED'} superuserDirectInsert=${s4b2 === 'OK' ? 'WROTE' : 'BLOCKED'}`);

    const adminSubmit = await sub('ADM', 'appointment', P.OFF, S.T, { kind: 'substantive' });
    const adminPos = await Q('ADM', `insert into public.positions(title,supervisory_org_id,is_approver,approval_status,lifecycle_status)
      values ('Admin Bypass Post',$1,false,'approved','active')`, [exoId]);
    const prepPosUpd = await Q('PREP', 'update public.positions set title = title || $1 where id = $2', [' edited', P.OFF]);
    const prepSeat = await Q('PREP', `update public.position_assignments set effective_end = current_date where position_id=$1`, [P.OFF]);
    const admSeat = await Q('ADM', `insert into public.position_assignments(position_id,staff_id,kind,effective_start,reason)
      values ($1,$2,'substantive',current_date,'Admin direct write attempt')`, [P.MV, S.C]);
    const prepDirectReq = await Q('PREP', `insert into public.management_requests(title,request_type,amount,justification,requested_by,status)
      values ('Direct','position',0,'Direct position insert attempt test','Test','submitted')`, []);
    check('S3', !adminSubmit.ok && /manage_appointments required/.test(adminSubmit.e) && denied(adminPos) && denied(prepPosUpd)
      && denied(prepSeat) && denied(admSeat) && denied(prepDirectReq),
      `adminSubmit=${adminSubmit.ok ? 'OK' : 'DENIED'} directWrites=all denied:${[adminPos, prepPosUpd, prepSeat, admSeat, prepDirectReq].every(denied)}`);

    const sideCreateDirect = await sub('SIDE', 'position_create', null, null, { title: 'QA Side Post 2', supervisory_org_id: orgOrd });
    const circular = await c.query('update public.positions set reports_to_position_id=$1 where id=$2', [P.OFF, P.CEO])
      .then(() => 'ACCEPTED', e => e.message);
    check('S4', !sideCreateDirect.ok && /manage_positions required/.test(sideCreateDirect.e) && /cycle/.test(circular),
      `approverCreatesPosition=${sideCreateDirect.ok ? 'YES' : 'NO'} circularReporting=${circular === 'ACCEPTED' ? 'ACCEPTED' : 'BLOCKED'}`);

    // N1: new positions default to draft and grant nothing. Direct updates cannot approve them.
    const dp = (await c.query(`insert into public.positions(title,supervisory_org_id) values ('QA Default Post',$1)
      returning workflow_state, status, grants_approval_authority`, [orgOrd])).rows[0];
    const upP = await Q('PREP', `update public.positions set workflow_state='approved_open' where title='QA Default Post'`);
    const rawOpen = (await c.query(`update public.positions set workflow_state='approved_open' where title='QA Default Post'
      returning status`)).rows[0];
    check('N1', dp.workflow_state === 'draft' && dp.status !== 'active' && !dp.grants_approval_authority && !upP.ok
      && rawOpen.status !== 'active', `default=${dp.workflow_state}/${dp.status} directUpdate=${upP.ok ? 'WROTE' : 'DENIED'} unapprovedStatus=${rawOpen.status}`);

    // N2: immediate termination through an approved request removes the seat and its authority the same day, keeps the row.
    const midAsg = (await c.query(`select id from public.position_assignments where position_id=$1 and staff_id=$2
      and effective_end is null`, [P.MID, S.MID])).rows[0].id;
    const midBasisBefore = (await c.query('select private.approval_basis($1,$2,$3) b', [S.MID, reqInd, 'approval'])).rows[0].b;
    const reqT = idOf(await sub('PREP', 'assignment_end', null, null, { immediate: true }, false, midAsg));
    const eT = await decide('EX2', reqT, 'approve');
    const hrT = await review('HR', reqT, 'approve');
    const appT = await apply('PREP', reqT);
    const midRow = (await c.query(`select effective_end::text e, authority_ended_at is not null as ended
      from public.position_assignments where id=$1`, [midAsg])).rows[0];
    const midBasisAfter = (await c.query('select private.approval_basis($1,$2,$3) b', [S.MID, reqInd, 'approval'])).rows[0].b;
    const midSeats = (await c.query('select count(*)::int n from private.current_seats($1)', [S.MID])).rows[0].n;
    check('N2', !!reqT && eT.ok && hrT.ok && appT.ok && midRow && midRow.ended && midRow.e === today.today
      && midBasisBefore === 'management_chain' && midBasisAfter === null && midSeats === 0,
      `basisBefore=${midBasisBefore} basisAfter=${midBasisAfter} endedOn=${midRow && midRow.e} seatsNow=${midSeats}`);

    // N3: scheduled ending keeps authority until the last day of service (inclusive). T2 gets a current seat on MV first,
    // because T's MV seat only starts tomorrow (G8).
    const actingEnd = (await c.query(`select (current_date + 10)::text d`)).rows[0].d;
    const reqA = idOf(await sub('PREP', 'appointment', P.MV, S.T2, { kind: 'acting', effective_end: actingEnd }));
    const eA = await decide('EX2', reqA, 'approve');
    const hrA = await review('HR', reqA, 'approve');
    const appA = await apply('PREP', reqA);
    const mvAsg = (await c.query(`select id from public.position_assignments where position_id=$1 and staff_id=$2
      and kind='acting' and effective_end = $3`, [P.MV, S.T2, actingEnd])).rows[0].id;
    const reqS = idOf(await sub('PREP', 'assignment_end', null, null, { effective_end: today.tomorrow }, false, mvAsg));
    const eS = await decide('EX2', reqS, 'approve');
    const hrS = await review('HR', reqS, 'approve');
    const appS = await apply('PREP', reqS);
    const mvRow = (await c.query(`select effective_end::text e, authority_ended_at is null as open
      from public.position_assignments where id=$1`, [mvAsg])).rows[0];
    const mvSeat = (await c.query('select exists(select 1 from private.current_seats($1) as s(seat) where s.seat=$2) x',
      [S.T2, P.MV])).rows[0].x;
    check('N3', !!reqA && eA.ok && hrA.ok && appA.ok && !!reqS && eS.ok && hrS.ok && appS.ok && mvRow.e === today.tomorrow && mvRow.open && mvSeat,
      `scheduledEnd=${mvRow.e} authorityOpen=${mvRow.open} seatStillHeld=${mvSeat}`);

    // N4: revocation keeps the original effective dates and records who revoked and when.
    const indRow = (await c.query(`select effective_start::text s, effective_end::text e, revoked_at is not null r,
      revoked_by is not null b from public.staff_permissions where id=$1`, [indGrant])).rows[0];
    const indNow = (await c.query(`select private.approval_permission_in_scope($1,'org.approve_appointments','technologies') x`,
      [S.IND])).rows[0].x;
    check('N4', indRow.r && indRow.b && indRow.s !== null && indRow.e === '2099-12-31' && indNow === false,
      `revoked=${indRow.r} revokedBy=${indRow.b} start=${indRow.s} end=${indRow.e} stillInScope=${indNow}`);

    // N5: HR and approver authority respect their scope. HR technologies review does not reach executive or other divisions.
    const sc = (await c.query(`select
      private.approval_permission_in_scope($1,'org.review_appointments',null) hr_exec,
      private.approval_permission_in_scope($1,'org.review_appointments','technologies') hr_tech,
      private.approval_permission_in_scope($1,'org.review_appointments','corporate') hr_corp,
      private.approval_permission_in_scope($2,'org.approve_appointments','corporate') ex_org,
      private.approval_permission_in_scope($3,'org.approve_positions','corporate') side_corp`,
      [S.HR, S.EX2, S.SIDE])).rows[0];
    check('N5', sc.hr_exec === false && sc.hr_tech === true && sc.hr_corp === false && sc.ex_org === true && sc.side_corp === false,
      `hrExec=${sc.hr_exec} hrTech=${sc.hr_tech} hrCorp=${sc.hr_corp} orgWideApprover=${sc.ex_org} divisionApproverCorp=${sc.side_corp}`);

    // N6: legacy approval bypass. The legacy decision path and direct status writes cannot approve a position request.
    const mrId = (await c.query('select management_request_id m from public.position_requests where id=$1', [reqInd])).rows[0].m;
    const legacyC = await Q('C', 'select public.decide_management_request($1,$2,$3)', [mrId, 'approved', null]);
    const legacyAdm = await Q('ADM', 'select public.decide_management_request($1,$2,$3)', [mrId, 'approved', null]);
    const legacyWrite = await Q('ADM', 'update public.management_requests set status=$2 where id=$1 returning id', [mrId, 'approved']);
    const mrNow = (await c.query('select status from public.management_requests where id=$1', [mrId])).rows[0].status;
    // Legacy decide refuses on its own seat check before the guard; either refusal is acceptable, approval is not.
    check('N6', !legacyC.ok && !legacyAdm.ok
      && (!legacyWrite.ok || legacyWrite.r.rows.length === 0) && mrNow !== 'approved',
      `legacyDecideCEO=${legacyC.ok ? 'ACCEPTED' : 'REFUSED:' + legacyC.e} legacyDecideAdmin=${legacyAdm.ok ? 'ACCEPTED' : 'REFUSED:' + legacyAdm.e} directStatusWrite=${legacyWrite.ok ? 'rows=' + legacyWrite.r.rows.length : 'REFUSED'} finalStatus=${mrNow}`);

    // N7: suspension (is_active=false) removes approval authority at once, even for a permission-based approver.
    const exBefore = (await c.query('select private.approval_basis($1,$2,$3) b', [S.EX2, reqInd, 'approval'])).rows[0].b;
    await c.query(`update public.staff set is_active=false, status_reason='Suspended for the N7 suspension test' where staff_id=$1`, [S.EX2]);
    const exAfter = (await c.query('select private.approval_basis($1,$2,$3) b', [S.EX2, reqInd, 'approval'])).rows[0].b;
    const exDecide = await decide('EX2', reqInd, 'approve');
    check('N7', exBefore === 'permission:org.approve_appointments' && exAfter === null && !exDecide.ok,
      `basisBefore=${exBefore} basisAfter=${exAfter} suspendedDecision=${exDecide.ok ? 'ACCEPTED' : 'REFUSED'}`);

    // N8: existing positions and assignment history are preserved.
    const keep = (await c.query(`select count(*)::int n from public.positions where id = any($1::uuid[])
      and title like 'Pre-059%' and status = 'active'`, [preIds])).rows[0].n;
    const histNow = (await c.query('select effective_end::text e from public.position_assignments where staff_id=$1', [S.HIST])).rows;
    check('N8', keep === 3 && histNow.length === 1 && histNow[0].e === '2021-06-30',
      `preservedPositions=${keep}/3 historyRows=${histNow.length} historyEnd=${histNow[0] && histNow[0].e}`);

    // V1: assignment reasons and authorisers are hidden from staff; general assignment columns stay readable.
    const hiddenReason = await Q('C', 'select reason from public.position_assignments');
    const hiddenAuth = await Q('C', 'select authorised_by from public.position_assignments');
    const visibleCols = await Q('C', 'select staff_id, kind, effective_start, effective_end from public.position_assignments');
    check('V1', denied(hiddenReason) && denied(hiddenAuth) && visibleCols.ok,
      `reason=${hiddenReason.ok ? 'READABLE' : 'DENIED'} authorisedBy=${hiddenAuth.ok ? 'READABLE' : 'DENIED'} generalColumns=${visibleCols.ok ? 'OK' : visibleCols.e}`);

    // V2: a legacy management-request row for a position request is not visible to a role without request visibility.
    const legacyRowAdm = await Q('ADM', 'select id from public.management_requests where id=$1', [mrId]);
    const reqVisPrep = await Q('PREP', 'select id from public.position_requests where id=$1', [reqInd]);
    const adminRows = legacyRowAdm.ok ? legacyRowAdm.r.rows.length : -1;
    const prepRows = reqVisPrep.ok ? reqVisPrep.r.rows.length : -1;
    check('V2', adminRows === 0 && prepRows === 1, `adminRoleSeesLegacyRow=${adminRows} preparerSeesOwnRequest=${prepRows}`);

    // V4: anon cannot read position assignments at all, including the restricted columns.
    const anonReason = await as(c, null, () => c.query('select reason from public.position_assignments'));
    const anonGeneral = await as(c, null, () => c.query('select staff_id from public.position_assignments'));
    check('V4', denied(anonReason) && denied(anonGeneral),
      `anonReason=${anonReason.ok ? 'READABLE' : 'DENIED'} anonStaffId=${anonGeneral.ok ? 'READABLE' : 'DENIED'}`);

    // R1: a grant reason is not readable by ordinary staff through the division grant view.
    await c.query(`insert into public.staff_permissions (staff_id, permission_code, granted_by, reason, effective_start, effective_end)
      values ($1, 'org.manage_divisions', $2, 'R1-CONFIDENTIAL-GRANT-REASON', current_date, null)`, [S.DR, S.MA]);
    const viewRead = await as(c, U.MGR, () => c.query('select * from public.v_division_manage_grants'));
    const leaked = viewRead.ok && JSON.stringify(viewRead.r.rows).includes('R1-CONFIDENTIAL-GRANT-REASON');
    const tableRead = await as(c, U.MGR, () => c.query('select reason from public.staff_permissions where permission_code=$1', ['org.manage_divisions']));
    check('R1', viewRead.ok && !leaked && (tableRead.ok ? tableRead.r.rows.every(r => r.reason !== 'R1-CONFIDENTIAL-GRANT-REASON') : true),
      `viewOk=${viewRead.ok} viewLeaksReason=${leaked} tableReadRows=${tableRead.ok ? tableRead.r.rows.length : 'ERR ' + tableRead.e}`);

    // HR1: organisation-wide HR review is inactive until independently confirmed.
    const hrGrant = await ga('HR2', 'org.review_appointments', null, true);
    const scopeBefore = (await c.query(`select private.approval_permission_in_scope($1,'org.review_appointments','technologies') s`, [S.HR2])).rows[0].s;
    const selfConfirm = await Q('MA', 'select public.confirm_org_wide_review_grant($1,$2)', [hrGrant.r.rows[0].id, 'Attempted self-confirmation of own grant']);
    const granteeConfirm = await Q('HR2', 'select public.confirm_org_wide_review_grant($1,$2)', [hrGrant.r.rows[0].id, 'Attempted confirmation by grantee']);
    const indepConfirm = await Q('MA2', 'select public.confirm_org_wide_review_grant($1,$2)', [hrGrant.r.rows[0].id, 'Independent confirmation of org-wide HR review for testing']);
    const scopeAfter = (await c.query(`select private.approval_permission_in_scope($1,'org.review_appointments','technologies') s`, [S.HR2])).rows[0].s;
    check('HR1', hrGrant.ok && scopeBefore === false && !selfConfirm.ok && !granteeConfirm.ok && indepConfirm.ok && scopeAfter === true,
      `pendingInScope=${scopeBefore} selfConfirm=${selfConfirm.ok ? 'ACCEPTED' : 'REFUSED'} granteeConfirm=${granteeConfirm.ok ? 'ACCEPTED' : 'REFUSED'} independentConfirm=${indepConfirm.ok ? 'ACCEPTED' : 'REFUSED:' + indepConfirm.e} afterConfirm=${scopeAfter}`);

    // SS1-SS5: staff status. Administrator role alone is refused; the dedicated permission, a reason and an audit row are required.
    const ssAdmin = await Q('ADM', 'select public.set_staff_status($1,$2,$3)', [U.T, 'suspended', 'Administrator role alone must not change status']);
    const ssShort = await Q('SS', 'select public.set_staff_status($1,$2,$3)', [U.T, 'suspended', 'short']);
    check('SS1', denied(ssAdmin), `adminWithoutPermission=${ssAdmin.ok ? 'ACCEPTED' : 'REFUSED'}`);
    check('SS2', !ssShort.ok && /written reason/.test(ssShort.e || ''), `shortReason=${ssShort.ok ? 'ACCEPTED' : 'REFUSED:' + ssShort.e}`);

    const ssDirectSS = await Q('SS', 'update public.staff set is_active=false where user_id=$1', [U.T5]);
    const ssDirectAdm = await Q('ADM', 'update public.staff set is_active=false where user_id=$1', [U.T5]);
    const t5Active = (await c.query('select is_active from public.staff where user_id=$1', [U.T5])).rows[0].is_active;
    const directRefused = (r) => !r.ok || r.r.rowCount === 0;
    check('SS3', directRefused(ssDirectSS) && directRefused(ssDirectAdm) && t5Active === true,
      `directWriteSS=${ssDirectSS.ok ? 'rows=' + ssDirectSS.r.rowCount : 'REFUSED'} directWriteAdmin=${ssDirectAdm.ok ? 'rows=' + ssDirectAdm.r.rowCount : 'REFUSED'} targetStillActive=${t5Active}`);

    const ssSuspend = await Q('SS', 'select status, is_active from public.set_staff_status($1,$2,$3)', [U.T5, 'suspended', 'Suspended pending review in testing']);
    const t5Row = (await c.query('select status, is_active from public.staff where user_id=$1', [U.T5])).rows[0];
    const suspendAudit = (await c.query(`select count(*)::int n from public.audit_log
      where table_name='staff' and record_id=$1 and action='SUSPEND'`, [U.T5])).rows[0].n;
    check('SS4', ssSuspend.ok && t5Row.status === 'suspended' && t5Row.is_active === false && suspendAudit >= 1,
      `rpcSuspend=${ssSuspend.ok ? 'OK' : 'REFUSED:' + ssSuspend.e} status=${t5Row.status} isActive=${t5Row.is_active} suspendAuditRows=${suspendAudit}`);

    const ssReinstate = await Q('SS', 'select status from public.set_staff_status($1,$2,$3)', [U.T5, 'active', 'Reinstated after pending review in testing']);
    const t5Re = (await c.query('select status, is_active from public.staff where user_id=$1', [U.T5])).rows[0];
    const reinstateAudit = (await c.query(`select count(*)::int n from public.audit_log
      where table_name='staff' and record_id=$1 and action='REACTIVATE'`, [U.T5])).rows[0].n;
    check('SS5', ssReinstate.ok && t5Re.status === 'active' && t5Re.is_active === true && reinstateAudit >= 1,
      `reinstate=${ssReinstate.ok ? 'OK' : 'REFUSED:' + ssReinstate.e} status=${t5Re.status} reactivateAuditRows=${reinstateAudit}`);

    // T8: division read models run as the caller. Active staff see structure and current head; anon and non-staff see nothing;
    // confidential assignment fields and the raw staff table stay unreadable.
    const divId = (await c.query(`insert into public.divisions(id, name, manager_name) values (gen_random_uuid(), 'T8 Division','T8 Manager') returning id`)).rows[0].id;
    await c.query(`update public.divisions set head_position_id=$1 where id=$2`, [preIds[1], divId]);
    await c.query(`insert into public.position_assignments(position_id,staff_id,kind,effective_start,reason)
      values ($1,$2,'substantive','2024-01-01','T8 head-of-division fixture')`, [preIds[1], S.C]);
    const structC = await Q('C', 'select division_name, manager_name, active_position_count from public.v_division_structure');
    const histC = await Q('C', 'select * from public.v_division_head_history where division_id=$1', [divId]);
    const structAnon = await as(c, null, () => c.query('select division_name from public.v_division_structure'));
    const histAnon = await as(c, null, () => c.query('select full_name from public.v_division_head_history'));
    const outStruct = await as(c, uid(40), () => c.query('select division_name from public.v_division_structure'));
    const outHist = await as(c, uid(40), () => c.query('select full_name from public.v_division_head_history'));
    const publicOk = structC.ok && structC.r.rows.some(r => r.division_name === 'T8 Division')
      && histC.ok && histC.r.rows.length === 1 && histC.r.rows[0].full_name === 'Test C' && histC.r.rows[0].is_current === true;
    check('T8a', publicOk, `structureRows=${structC.ok ? structC.r.rows.length : 'ERR ' + structC.e} headRows=${histC.ok ? histC.r.rows.length : 'ERR ' + histC.e}`);

    const outsiderEmpty = outStruct.ok && outStruct.r.rows.length === 0 && outHist.ok && outHist.r.rows.length === 0;
    const anonDenied = denied(structAnon) && denied(histAnon);
    check('T8b', outsiderEmpty && anonDenied,
      `nonStaffStructure=${outStruct.ok ? outStruct.r.rows.length + ' rows' : 'ERR ' + outStruct.e} nonStaffHead=${outHist.ok ? outHist.r.rows.length + ' rows' : 'ERR ' + outHist.e} anonStructure=${structAnon.ok ? 'READABLE' : 'DENIED'} anonHead=${histAnon.ok ? 'READABLE' : 'DENIED'}`);

    const headCols = histC.ok && histC.r.rows.length ? Object.keys(histC.r.rows[0]) : [];
    const reasonInView = await Q('C', 'select reason from public.v_division_head_history');
    const staffRead = await Q('C', 'select phone from public.staff');
    const staffNameRead = await Q('C', 'select full_name from public.staff');
    check('T8c', headCols.length > 0 && !headCols.includes('reason') && !headCols.includes('authorised_by') && !reasonInView.ok && denied(staffRead) && staffNameRead.ok,
      `headColumns=${headCols.join(',')} viewReason=${reasonInView.ok ? 'READABLE' : 'DENIED'} staffPhone=${staffRead.ok ? 'READABLE' : 'DENIED'} staffFullName=${staffNameRead.ok ? 'READABLE' : 'DENIED'}`);

    // T9: the Positions read path returns only current holders, honours immediate stops, and never exposes reason.
    const holdersBefore = await Q('C', 'select position_id, holder_name from public.position_current_holders()');
    const holderCols = holdersBefore.ok && holdersBefore.r.rows.length ? Object.keys(holdersBefore.r.rows[0]) : [];
    const heldBefore = holdersBefore.ok && holdersBefore.r.rows.some(r => r.position_id === preIds[1] && r.holder_name === 'Test C');
    await c.query(`update public.position_assignments set authority_ended_at = now() where position_id=$1 and staff_id=$2 and authority_ended_at is null`, [preIds[1], S.C]);
    const holdersAfter = await Q('C', 'select position_id from public.position_current_holders()');
    const stillHeld = holdersAfter.ok && holdersAfter.r.rows.some(r => r.position_id === preIds[1]);
    const holdersAnon = await as(c, null, () => c.query('select position_id from public.position_current_holders()'));
    check('T9', heldBefore && !stillHeld && !holderCols.includes('reason') && !holderCols.includes('authorised_by') && denied(holdersAnon),
      `heldBefore=${heldBefore} afterImmediateStop=${stillHeld ? 'STILL HELD' : 'cleared'} columns=${holderCols.join(',')} anon=${holdersAnon.ok ? 'READABLE' : 'DENIED'}`);

    // G11: the browser's p_requires_dual flag is ignored. An executive create submitted with false still needs two approvals;
    // an ordinary create submitted with true is still single-approval.
    const exoCreate = idOf(await sub('PREP', 'position_create', null, null, { title: 'QA Exec Post', supervisory_org_id: exoId }, false));
    const ordCreate = idOf(await sub('PREP', 'position_create', null, null, { title: 'QA Ord Post', supervisory_org_id: orgOrd }, true));
    const reqDual = async (id) => (await c.query('select requires_dual from public.position_requests where id=$1', [id])).rows[0];
    const exoDual = exoCreate ? (await reqDual(exoCreate)).requires_dual : null;
    const ordDual = ordCreate ? (await reqDual(ordCreate)).requires_dual : null;
    check('G11', exoDual === true && ordDual === false,
      `executiveCreateWithBrowserFalse=${exoDual} ordinaryCreateWithBrowserTrue=${ordDual}`);

    // P1: definer helpers are not callable by anon, so they cannot be used as a permission or position oracle.
    const anonHelpers = [
      'select public.staff_holds_permission($1, $2)',
      'select private.position_request_requires_dual($1, $2, $3::jsonb)',
      'select private.can_prepare($1)',
    ];
    const anonParams = [[S.C, 'org.manage_positions'], ['position_create', null, '{}'], ['position_create']];
    const anonCalls = [];
    for (let i = 0; i < anonHelpers.length; i++) {
      anonCalls.push(await as(c, null, () => c.query(anonHelpers[i], anonParams[i])));
    }
    check('P1', anonCalls.every(denied), `anonCalls=${anonCalls.map(r => r.ok ? 'READABLE' : 'DENIED').join(',')}`);

    // P2: catalogue-wide definer review. Every non-trigger SECURITY DEFINER function in public/private must pin
    // search_path and must not be executable by anon (PUBLIC grants are revoked by 059 and 037).
    const definerIssues = (await c.query(`
      select p.oid::regprocedure::text as fn,
             has_function_privilege('anon', p.oid, 'EXECUTE') as anon_exec,
             not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%') as no_search_path
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('public','private') and p.prosecdef and p.prorettype <> 'trigger'::regtype
        and (has_function_privilege('anon', p.oid, 'EXECUTE') or not exists (
          select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%'))`)).rows;
    check('P2', definerIssues.length === 0,
      `definerIssues=${definerIssues.map(r => `${r.fn}${r.anon_exec ? '[anon]' : ''}${r.no_search_path ? '[no-search-path]' : ''}`).join(';') || 'none'}`);


    // A1: audit rows for submit, approve, return, apply, resubmit, grant and revoke.
    const acts = (await c.query(`select table_name, action from public.audit_log where table_name in ('position_requests','staff_permissions')`)).rows;
    const has = (t, a) => acts.some(r => r.table_name === t && r.action === a);
    const needed = [['position_requests', 'SUBMIT'], ['position_requests', 'APPROVE'], ['position_requests', 'RETURN'],
      ['position_requests', 'APPLY'], ['position_requests', 'RESUBMIT'], ['staff_permissions', 'GRANT'], ['staff_permissions', 'REVOKE']];
    const missing = needed.filter(([t, a]) => !has(t, a)).map(([t, a]) => `${t}:${a}`);
    check('A1', missing.length === 0, missing.length ? `missing=${missing.join(',')}` : `audit actions present=${needed.length}`);
  } catch (e) {
    failures++;
    console.log(`FAIL unexpected ${e.message}`);
  } finally {
    await c.end();
    await pg.stop();
    // Windows can hold files briefly after pg.stop(); retry, and report rather than mask the check result.
    try { fs.rmSync(dataDir, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 }); }
    catch (err) { console.log(`WARN temp data dir not removed (${err.code}); safe to delete manually`); }
  }
  console.log(failures ? `${failures} failure(s)` : 'all position checks passed');
  process.exit(failures ? 1 : 0);
})();
