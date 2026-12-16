const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');
const { provisionWorkflowActors, createApprovedPosition } = require('./helpers/position-workflow');

// Applies every migration to an empty embedded Postgres and tests 054 (dynamic division management).
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-054-divisions.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-divisions');
const PORT = 54354;
fs.rmSync(dataDir, { recursive: true, force: true });

const E = '00000000-0000-0000-0000-0000000000e4'; // ordinary employee, no grant
const M = '00000000-0000-0000-0000-0000000000a4'; // manager role, no grant
const A = '00000000-0000-0000-0000-0000000000d4'; // administrator role, no grant
const H = '00000000-0000-0000-0000-0000000000b4'; // explicit org.manage_divisions grant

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
      [uid || '', JSON.stringify({ sub: uid, email: 'x@test' })]);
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

    await c.query(`insert into auth.users(id,email) values ('${E}','e@t'),('${M}','m@t'),('${A}','a@t'),('${H}','h@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role,email,phone,work_email,branch) values
      ('${E}','Ordinary Staff','staff','staff@t','0970000003','staff@t','Lusaka'),
      ('${M}','Ops Manager','manager','mgr@t','0970000002','mgr@t','Head Office'),
      ('${A}','System Admin','admin','admin@t','0970000005','admin@t','Head Office'),
      ('${H}','Division Manager','staff','div@t','0970000004','div@t','Head Office')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sA = await sid(A), sH = await sid(H);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason)
      values ($1,'org.manage_divisions',$2,'Division management (test fixture)')`, [sH, sA]);

    // Fixture: one approved seat in the Corporate division (through the Migration 059 workflow), so the structure view has data.
    // The department is superuser setup; the seat's division is derived from it.
    await provisionWorkflowActors(c, sA);
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Test Executive Office',true) returning id, name`)).rows[0];
    const corpBefore = (await c.query(`select count(*)::int as n from public.positions where division_id='corporate'`)).rows[0].n;
    const deptCorp = (await c.query(`insert into public.departments(name,division_id,status) values ('Corporate Test Dept','corporate','active') returning id`)).rows[0].id;
    await createApprovedPosition(c, { title: 'Test Seat (Corporate)', supervisory_org_id: org.id, department_id: deptCorp, is_approver: true });

    // D1: policy shape. No delete policy; old role-based write policies removed; permission-based write added.
    const pol = (await c.query(`select policyname, cmd from pg_policies where schemaname='public' and tablename='divisions' order by policyname`)).rows;
    const names = pol.map(p => p.policyname);
    const noDelete = !pol.some(p => p.cmd === 'DELETE' || p.cmd === 'ALL');
    const noOld = !names.includes('divisions_write_leadership') && !names.includes('divisions_read_staff');
    const hasNew = names.includes('divisions_insert_permission') && names.includes('divisions_update_permission');
    check('D1', noDelete && noOld && hasNew, `policies=${names.join(',')}`);

    // D2: no grant means no create, update, or direct write, whatever the job title or role.
    const cM = await as(c, M, async () => (await c.query(`select public.create_division('Manager Attempt')`)).rows);
    const cA = await as(c, A, async () => (await c.query(`select public.create_division('Admin Attempt')`)).rows);
    const cE = await as(c, E, async () => (await c.query(`select public.create_division('Staff Attempt')`)).rows);
    const dM = await as(c, M, async () => (await c.query(`insert into public.divisions(id,name) values ('x-m','Manager Direct')`)).rowCount);
    const uM = await as(c, M, async () => (await c.query(`update public.divisions set description='hack' where id='corporate'`)).rowCount);
    const corpDesc = (await c.query(`select description from public.divisions where id='corporate'`)).rows[0].description;
    const denied = (r) => !r.ok && /org\.manage_divisions required|row-level security|42501/.test(r.e);
    check('D2', denied(cM) && denied(cA) && denied(cE) && !dM.ok && (uM.ok ? uM.r === 0 : true) && corpDesc !== 'hack',
      `managerRpc=${cM.ok ? 'CREATED' : 'DENIED'} adminRpc=${cA.ok ? 'CREATED' : 'DENIED'} staffRpc=${cE.ok ? 'CREATED' : 'DENIED'} managerInsert=${dM.ok ? 'WROTE' : 'DENIED'} managerUpdateRows=${uM.ok ? uM.r : 'error'}`);

    // D3: permitted holder creates a division. Id is derived from the name. Duplicate and short names are rejected.
    const created = await as(c, H, async () => (await c.query(`select public.create_division('Trimeldal Retail', 'Retail Lead', 'Shops and distribution.') as id`)).rows[0].id);
    const newId = created.ok ? created.r : null;
    const dup = await as(c, H, async () => c.query(`select public.create_division('trimeldal  RETAIL')`));
    const short = await as(c, H, async () => c.query(`select public.create_division('A')`));
    const dupOk = !dup.ok && /already exists/.test(dup.e);
    const shortOk = !short.ok && /2 to 80/.test(short.e);
    check('D3', created.ok && newId === 'trimeldal-retail' && dupOk && shortOk,
      `id=${newId} duplicate=${dupOk ? 'REJECTED' : 'ACCEPTED'} short=${shortOk ? 'REJECTED' : 'ACCEPTED'}`);

    // D4: permitted holder edits name, manager and description. is_active cannot be changed through update_division.
    const upd = await as(c, H, async () => c.query(`select public.update_division('trimeldal-retail', $1::jsonb)`,
      [JSON.stringify({ name: 'Trimeldal Retail Group', description: 'Updated text', is_active: false })]));
    const row = (await c.query(`select name, description, is_active from public.divisions where id='trimeldal-retail'`)).rows[0];
    check('D4', upd.ok && row.name === 'Trimeldal Retail Group' && row.description === 'Updated text' && row.is_active === true,
      `updateOk=${upd.ok} name=${row.name} active=${row.is_active}`);
    const updM = await as(c, M, async () => c.query(`select public.update_division('trimeldal-retail', '{"name":"Hijack"}'::jsonb)`));
    check('D4b', !updM.ok && /org\.manage_divisions required/.test(updM.e), `managerUpdate=${updM.ok ? 'APPLIED' : 'DENIED'}`);

    // D5: deactivate. Existing links stay. New links to an inactive division are rejected. Reactivate restores linking.
    const off = await as(c, H, async () => c.query(`select public.set_division_active('corporate', false)`));
    const corpAfterOff = (await c.query(`select count(*)::int as n from public.positions where division_id='corporate'`)).rows[0].n;
    const corpActive = (await c.query(`select is_active from public.divisions where id='corporate'`)).rows[0].is_active;
    check('D5a', off.ok && corpActive === false && corpAfterOff === corpBefore + 1, `deactivated=${!corpActive} linksKept=${corpAfterOff === corpBefore + 1}`);
    const linkOff = await createApprovedPosition(c, { title: 'Blocked Seat', supervisory_org_id: org.id, department_id: deptCorp, is_approver: true })
      .then(() => ({ ok: true }), e => ({ ok: false, e: e.message }));
    const moveOff = await as(c, H, async () => c.query(`update public.positions set division_id='corporate' where title='Test Seat (Corporate)' and division_id is distinct from 'corporate'`));
    check('D5b', !linkOff.ok && /inactive or does not exist/.test(linkOff.e) && !moveOff.ok && /permission denied/.test(moveOff.e),
      `newLinkToInactive=${linkOff.ok ? 'ALLOWED' : 'REJECTED'} directMove=${moveOff.ok ? 'WROTE' : 'DENIED'}`);
    const on = await as(c, H, async () => c.query(`select public.set_division_active('corporate', true)`));
    // Reactivated division: a new workflow-created seat in it is accepted.
    const relink = await createApprovedPosition(c, { title: 'Relinked Seat', supervisory_org_id: org.id, department_id: deptCorp, is_approver: true })
      .then(() => ({ ok: true }), e => ({ ok: false, e: e.message }));
    check('D5c', on.ok && relink.ok, `reactivated=${on.ok} linkAfterReactivate=${relink.ok ? 'ALLOWED' : 'REJECTED'}`);
    const nullFlag = await as(c, H, async () => c.query(`select public.set_division_active('corporate', null)`));
    check('D5d', !nullFlag.ok && /p_active is required/.test(nullFlag.e), `nullFlag=${nullFlag.ok ? 'ACCEPTED' : 'REJECTED'}`);

    // D6: divisions are never deleted, even by a permitted holder.
    const del = await as(c, H, async () => (await c.query(`delete from public.divisions where id='trimeldal-retail'`)).rowCount);
    const still = (await c.query(`select count(*)::int as n from public.divisions where id='trimeldal-retail'`)).rows[0].n;
    check('D6', (!del.ok || del.r === 0) && still === 1, `delete=${del.ok ? del.r + ' rows' : 'denied'} stillExists=${still === 1}`);

    // D7: structure view. Active employees see departments and supervisory orgs through seats. Anonymous callers do not.
    const view = await as(c, E, async () => (await c.query(`select division_id, is_active, active_position_count, supervisory_org_names from public.v_division_structure where division_id in ('corporate','trimeldal-retail') order by division_id`)).rows);
    const corpRow = view.ok ? view.r.find(r => r.division_id === 'corporate') : null;
    const anonView = await as(c, null, async () => (await c.query(`select * from public.v_division_structure`)).rows);
    check('D7', view.ok && corpRow && corpRow.supervisory_org_names.includes(org.name) && corpRow.active_position_count > 0 && !anonView.ok,
      `corporateSeats=${corpRow ? corpRow.active_position_count : 'none'} orgs=${corpRow ? corpRow.supervisory_org_names.join('|') : '-'} anon=${anonView.ok ? 'READ' : 'DENIED'}`);

    // D8: every change is audited (divisions create, update, deactivate, reactivate).
    const audit = (await c.query(`select count(*)::int as n from public.audit_log where table_name='divisions'`)).rows[0].n;
    check('D8', audit >= 4, `auditRows=${audit}`);

    // D9: non-permitted users cannot read the division's raw table with the old privileges' shape change; staff read is allowed.
    const rawRead = await as(c, E, async () => (await c.query(`select count(*)::int as n from public.divisions`)).rows[0].n);
    const rawAnon = await as(c, null, async () => (await c.query(`select count(*)::int as n from public.divisions`)).rows[0].n);
    check('D9', rawRead.ok && rawRead.r >= 7 && !rawAnon.ok, `staffRead=${rawRead.ok ? rawRead.r : 'denied'} anonRead=${rawAnon.ok ? 'READ' : 'DENIED'}`);
  } catch (e) {
    failures++;
    console.log('FAIL unexpected error:', e.message);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures === 0 ? 'ALL PASSED' : `${failures} FAILED`);
  process.exit(failures === 0 ? 0 : 1);
})();
