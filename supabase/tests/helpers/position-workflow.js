// Shared fixtures for suites that need positions. Positions are created only through the Migration 059
// workflow (submit -> approve -> HR review -> apply), never by writing status or workflow columns directly.
// Each suite supplies its own connected pg client and an admin staff_id that grants the fixture permissions.

const REASON = 'Creating a position for automated fixture testing purposes';
const APPROVAL_REASON = 'Approval authority granted for automated fixture testing';

const actorUid = (n) => `00000000-0000-0000-0000-${String(900000 + n).padStart(12, '0')}`;
const ACTORS = { REQ: 1, GRANTOR: 2, CONFIRMER: 3, APPR: 4, HR: 5, OTHER: 6 };
const U = Object.fromEntries(Object.entries(ACTORS).map(([k, n]) => [k, actorUid(n)]));

// Runs fn as the given user inside a transaction, mirroring the Supabase JWT context.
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

// Creates six fixture actors and their grants. Approval grants go through the RPCs, so the
// org-wide HR review grant is only active after an independent confirmation.
async function provisionWorkflowActors(c, adminStaffId) {
  const today = '2099-12-31';
  const names = Object.keys(ACTORS);
  for (const k of names) {
    await c.query(`insert into auth.users(id,email) values ($1,$2) on conflict (id) do nothing`,
      [U[k], `wf-${k.toLowerCase()}@t`]);
    await c.query(`insert into public.staff(user_id,full_name,role,email,phone,work_email,branch)
      select $1,$2,'staff',$3,$4,$3,'Head Office'
      where not exists (select 1 from public.staff where user_id = $1)`,
      [U[k], `Workflow ${k}`, `wf-${k.toLowerCase()}@t`, `0978${String(ACTORS[k]).padStart(6, '0')}`]);
  }
  const sid = {};
  for (const k of names) sid[k] = (await c.query('select staff_id from public.staff where user_id=$1', [U[k]])).rows[0].staff_id;

  const direct = (k, code) => c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason,effective_start)
    values ($1,$2,$3,'Test fixture grant (non-approval)',current_date - 30)`, [sid[k], code, adminStaffId]);
  await direct('REQ', 'org.manage_positions');
  await direct('REQ', 'org.manage_appointments');
  await direct('GRANTOR', 'org.manage_approval_authority');
  await direct('CONFIRMER', 'org.manage_approval_authority');

  const grant = (k, code, orgWide) => as(c, U.GRANTOR, () => c.query(
    'select public.grant_approval_permission($1,$2,$3,$4,$5,$6) as id',
    [sid[k], code, today, APPROVAL_REASON, null, orgWide]));
  const g1 = await grant('APPR', 'org.approve_positions', true);
  const g2 = await grant('APPR', 'org.approve_appointments', true);
  const g3 = await grant('HR', 'org.review_appointments', true);
  const g4 = await grant('OTHER', 'org.approve_appointments', true);
  const g5 = await grant('OTHER', 'org.approve_positions', true);
  if (!g1.ok || !g2.ok || !g3.ok || !g4.ok || !g5.ok) throw new Error(`actor grant failed: ${g1.e || g2.e || g3.e || g4.e || g5.e || ''}`);
  const conf = await as(c, U.CONFIRMER, () => c.query('select public.confirm_org_wide_review_grant($1,$2)',
    [g3.r.rows[0].id, 'Independent confirmation of org-wide HR review for testing']));
  if (!conf.ok) throw new Error(`HR confirmation failed: ${conf.e}`);
  return { sid };
}

// Creates a position through the full workflow and returns its id. Throws if any step is refused,
// so a suite cannot silently continue with a missing position.
async function createApprovedPosition(c, spec) {
  const payload = { title: spec.title, supervisory_org_id: spec.supervisory_org_id };
  if (spec.department_id) payload.department_id = spec.department_id;
  if (spec.reports_to_position_id) payload.reports_to_position_id = spec.reports_to_position_id;
  if (spec.is_approver) payload.is_approver = true;
  if (spec.grants_approval_authority) payload.grants_approval_authority = true;

  const sub = await as(c, U.REQ, () => c.query(
    'select public.submit_position_request($1,$2,$3,$4,$5::jsonb,$6,$7) as id',
    ['position_create', null, null, null, JSON.stringify(payload), REASON, false]));
  if (!sub.ok) throw new Error(`submit failed: ${sub.e}`);
  const req = sub.r.rows[0].id;
  // The backend derives dual approval (executive or dual-flagged positions); the fixture follows the stored value.
  const needed = (await c.query('select requires_dual from public.position_requests where id=$1', [req])).rows[0].requires_dual ? 2 : 1;
  const approvers = needed === 2 ? ['APPR', 'OTHER'] : ['APPR'];
  for (const k of approvers) {
    const dec = await as(c, U[k], () => c.query('select public.decide_position_request($1,$2,$3)', [req, 'approve', null]));
    if (!dec.ok) throw new Error(`decide (${k}) failed: ${dec.e}`);
  }
  const rev = await as(c, U.HR, () => c.query('select public.review_position_request($1,$2,$3)', [req, 'approve', null]));
  if (!rev.ok) throw new Error(`review failed: ${rev.e}`);
  const app = await as(c, U.REQ, () => c.query('select public.apply_position_request($1) as res', [req]));
  if (!app.ok) throw new Error(`apply failed: ${app.e}`);
  return app.r.rows[0].res.position_id;
}

// Places a staff member in a position through the appointment workflow (submit -> approve -> HR review -> apply).
// The requester is the REQ actor, so the target must not be REQ. payload may set kind, effective_start, effective_end.
async function appointStaff(c, positionId, staffId, payload = {}) {
  const reason = 'Appointing staff to a position for automated fixture testing purposes';
  const sub = await as(c, U.REQ, () => c.query(
    'select public.submit_position_request($1,$2,$3,$4,$5::jsonb,$6,$7) as id',
    ['appointment', positionId, staffId, null, JSON.stringify(payload), reason, false]));
  if (!sub.ok) throw new Error(`appointment submit failed: ${sub.e}`);
  const req = sub.r.rows[0].id;
  const needed = (await c.query('select requires_dual from public.position_requests where id=$1', [req])).rows[0].requires_dual ? 2 : 1;
  // Executive and dual-flagged requests need two independent approvers; OTHER is independent of APPR (no reporting line).
  const approvers = needed === 2 ? ['APPR', 'OTHER'] : ['APPR'];
  for (const k of approvers) {
    const dec = await as(c, U[k], () => c.query('select public.decide_position_request($1,$2,$3)', [req, 'approve', null]));
    if (!dec.ok) throw new Error(`appointment decide (${k}) failed: ${dec.e}`);
  }
  const rev = await as(c, U.HR, () => c.query('select public.review_position_request($1,$2,$3)', [req, 'approve', null]));
  if (!rev.ok) throw new Error(`appointment review failed: ${rev.e}`);
  const app = await as(c, U.REQ, () => c.query('select public.apply_position_request($1) as res', [req]));
  if (!app.ok) throw new Error(`appointment apply failed: ${app.e}`);
  return req;
}

module.exports = { as, U, ACTORS, provisionWorkflowActors, createApprovedPosition, appointStaff };
