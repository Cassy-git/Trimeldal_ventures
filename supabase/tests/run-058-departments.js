const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration (including 058) to an empty embedded Postgres and tests departments management.
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-058-departments.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-departments');
const PORT = 54358;
fs.rmSync(dataDir, { recursive: true, force: true });

const E = '00000000-0000-0000-0000-0000000000e8'; // ordinary employee, no grants
const A = '00000000-0000-0000-0000-0000000000d8'; // administrator role, no grants
const H = '00000000-0000-0000-0000-0000000000b8'; // explicit org.manage_departments grant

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

const denied = (r) => !r.ok && /required|row-level security|permission denied|42501/.test(r.e);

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

    await c.query(`insert into auth.users(id,email) values ('${E}','e@t'),('${A}','a@t'),('${H}','h@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role,email,phone,work_email,branch) values
      ('${E}','Ordinary Staff','staff','staff@t','0970000013','staff@t','Lusaka'),
      ('${A}','System Admin','admin','admin@t','0970000015','admin@t','Head Office'),
      ('${H}','Department Manager','staff','dep@t','0970000014','dep@t','Head Office')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sA = await sid(A), sH = await sid(H);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values
      ($1,'org.manage_departments',$2,'Department management (test fixture)')`, [sH, sA]);

    // Fixtures (postgres role). Divisions corporate and technologies come from the migrations.
    const before = (await c.query('select id, name, status, created_at from public.departments order by name')).rows;
    const org = (await c.query(`insert into public.supervisory_orgs(name,is_executive) values ('Test Executive Office',true) returning id`)).rows[0].id;
    const posA = (await c.query(`insert into public.positions(title,supervisory_org_id,is_approver,approval_status)
      values ('Test Officer',$1,false,'approved') returning id`, [org])).rows[0].id;
    const preExisting = before.length;

    // D1: create needs org.manage_departments. Admin role and ordinary staff are denied.
    const createA = await as(c, A, async () => c.query(`select public.create_department('QA-TEST Department', 'technologies', null)`));
    const createE = await as(c, E, async () => c.query(`select public.create_department('QA-TEST Department', 'technologies', null)`));
    check('D1', denied(createA) && denied(createE), `admin=${createA.ok ? 'CREATED' : 'DENIED'} staff=${createE.ok ? 'CREATED' : 'DENIED'}`);

    // D2: a permitted holder creates a department. Division is required and must be active.
    const noDiv = await as(c, H, async () => c.query(`select public.create_department('QA-TEST Department', '', null)`));
    const badDiv = await as(c, H, async () => c.query(`select public.create_department('QA-TEST Department', 'no-such-division', null)`));
    const made = await as(c, H, async () => (await c.query(`select public.create_department('QA-TEST Department', 'technologies', '  Test description  ') as id`)).rows[0].id);
    const row = made.ok ? (await c.query('select name, division_id, description, status, head_position_id from public.departments where id=$1', [made.r])).rows[0] : null;
    check('D2', !noDiv.ok && /division is required/.test(noDiv.e) && !badDiv.ok && made.ok && row.division_id === 'technologies' && row.description === 'Test description' && row.status === 'active',
      `noDivision=${noDiv.ok ? 'ACCEPTED' : 'REJECTED'} unknownDivision=${badDiv.ok ? 'ACCEPTED' : 'REJECTED'} created=${made.ok} desc=${row && row.description}`);
    const deptId = made.r;

    // D3: direct table writes are not allowed for admin role. Holder can write only through the RPC path.
    const directA = await as(c, A, async () => c.query(`insert into public.departments(name) values ('QA-TEST Direct')`));
    const delH = await as(c, H, async () => c.query(`delete from public.departments where id=$1`, [deptId]));
    check('D3', denied(directA) && denied(delH), `adminDirectInsert=${directA.ok ? 'WROTE' : 'DENIED'} holderDelete=${delH.ok ? 'DELETED' : 'DENIED'}`);

    // D4: update changes name, division and description. Non-holders are denied. Changes persist.
    const updA = await as(c, A, async () => c.query(`select public.update_department($1, '{"name":"QA-TEST Renamed"}'::jsonb)`, [deptId]));
    const updH = await as(c, H, async () => c.query(`select public.update_department($1, '{"description":"Updated QA text"}'::jsonb)`, [deptId]));
    const after = (await c.query('select name, description, division_id from public.departments where id=$1', [deptId])).rows[0];
    check('D4', denied(updA) && updH.ok && after.description === 'Updated QA text' && after.name === 'QA-TEST Department' && after.division_id === 'technologies',
      `admin=${updA.ok ? 'UPDATED' : 'DENIED'} holder=${updH.ok ? 'UPDATED' : 'FAILED'} descriptionSaved=${after.description === 'Updated QA text'}`);

    // D5: head must be an active position inside the same department.
    const headOther = await as(c, H, async () => c.query(`select public.set_department_head_position($1, $2)`, [deptId, posA]));
    const pos = (await c.query(`insert into public.positions(title,supervisory_org_id,department_id,is_approver,approval_status,workflow_state)
      values ('QA-TEST Head',$1,$2,false,'approved','approved_open') returning id`, [org, deptId])).rows[0].id;
    const headOk = await as(c, H, async () => c.query(`select public.set_department_head_position($1, $2)`, [deptId, pos]));
    const headNow = (await c.query('select head_position_id from public.departments where id=$1', [deptId])).rows[0].head_position_id;
    const headDenied = await as(c, E, async () => c.query(`select public.set_department_head_position($1, $2)`, [deptId, pos]));
    check('D5', !headOther.ok && headOk.ok && headNow === pos && denied(headDenied),
      `otherDepartment=${headOther.ok ? 'ACCEPTED' : 'REJECTED'} sameDepartment=${headOk.ok ? 'SET' : 'REJECTED'} staff=${headDenied.ok ? 'SET' : 'DENIED'}`);

    // D6: division consistency. A position in another division blocks a department division change.
    const posFixedFirst = await c.query(`update positions set division_id='technologies' where id=$1`, [pos]).then(() => 'OK', e => e.message);
    const posDivBad = await c.query(`update positions set division_id='corporate' where id=$1`, [pos]).then(() => 'ACCEPTED', e => e.message);
    const deptMoveBad = await as(c, H, async () => c.query(`select public.update_department($1, '{"division_id":"agro"}'::jsonb)`, [deptId]));
    check('D6', /must match its department division/.test(posDivBad) && !deptMoveBad.ok && posFixedFirst === 'OK',
      `positionOtherDivision=${posDivBad === 'ACCEPTED' ? 'ACCEPTED' : 'REJECTED'} departmentMove=${deptMoveBad.ok ? 'ACCEPTED' : 'REJECTED'} alignedPosition=${posFixedFirst}`);

    // D7: head protection. The head cannot be deactivated or deleted directly.
    const headDeact = await c.query(`update positions set lifecycle_status='retired' where id=$1`, [pos]).then(() => 'ACCEPTED', e => e.message);
    const headDel = await c.query(`delete from positions where id=$1`, [pos]).then(() => 'ACCEPTED', e => e.message);
    check('D7', /head of a department/.test(headDeact) && /head of a department/.test(headDel),
      `deactivateHead=${headDeact === 'ACCEPTED' ? 'ACCEPTED' : 'REJECTED'} deleteHead=${headDel === 'ACCEPTED' ? 'ACCEPTED' : 'REJECTED'}`);

    // D8: deactivation is blocked while active positions or supervisory orgs depend on the department.
    const deactBlocked = await as(c, H, async () => c.query(`select public.set_department_active($1, false)`, [deptId]));
    await c.query(`update departments set head_position_id = null where id=$1`, [deptId]);
    await c.query(`update positions set lifecycle_status='retired' where department_id=$1`, [deptId]);
    const deactOk = await as(c, H, async () => c.query(`select public.set_department_active($1, false)`, [deptId]));
    const deactStatus = (await c.query('select status from public.departments where id=$1', [deptId])).rows[0].status;
    check('D8', !deactBlocked.ok && /active positions/.test(deactBlocked.e) && deactOk.ok && deactStatus === 'inactive',
      `withActivePositions=${deactBlocked.ok ? 'DEACTIVATED' : 'BLOCKED'} afterClearing=${deactOk.ok ? 'DEACTIVATED' : 'FAILED'}`);

    // D9: audit rows exist for department writes.
    const audit = (await c.query(`select count(*)::int as n from public.audit_log where table_name = 'departments'`)).rows[0].n;
    check('D9', audit >= 3, `departments audit rows=${audit}`);

    // D10: existing departments are intact. Only the QA rows are added.
    const existing = (await c.query('select id, name, status, created_at from public.departments where id = any($1::uuid[]) order by name',
      [before.map(r => r.id)])).rows;
    const unchanged = existing.length === preExisting && existing.every((r, i) => r.name === before[i].name && r.status === before[i].status);
    check('D10', unchanged, `existingRows=${existing.length}/${preExisting}`);
  } catch (e) {
    failures++;
    console.log(`FAIL unexpected ${e.message}`);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures ? `${failures} failure(s)` : 'all departments checks passed');
  process.exit(failures ? 1 : 0);
})();
