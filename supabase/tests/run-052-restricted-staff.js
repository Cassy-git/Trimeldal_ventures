const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and tests 052 (restricted staff fields, D-01).
// Isolated data directory and port; no dev or production access.
// Setup (outside the repo): npm i embedded-postgres pg in a temp folder, set NODE_PATH to its node_modules,
// then run: node supabase/tests/run-052-restricted-staff.js
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-restricted-staff');
const PORT = 54352;
fs.rmSync(dataDir, { recursive: true, force: true });

const E = '00000000-0000-0000-0000-0000000000e2'; // ordinary employee (self-access only)
const M = '00000000-0000-0000-0000-0000000000a2'; // manager role, no grants
const A = '00000000-0000-0000-0000-0000000000d2'; // administrator role, no grants
const H = '00000000-0000-0000-0000-0000000000b2'; // HR: read_confidential + edit_profile grants
const R = '00000000-0000-0000-0000-0000000000f2'; // read-only confidential holder (no edit)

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

    await c.query(`insert into auth.users(id,email) values ('${E}','e@t'),('${M}','m@t'),('${A}','a@t'),('${H}','h@t'),('${R}','r@t')`);
    await c.query(`insert into public.staff(user_id,full_name,role,email,phone,dob,em_name,work_email,branch,salary,pay_frequency,nrc,passport_no,tax_tpin,marital_status,place_of_birth) values
      ('${E}','Ordinary Staff','staff','staff@t','0970000003','1990-03-03','Kin E','staff@t','Lusaka',9000,'Monthly','111111/11/1','P1','T1','Single','Ndola'),
      ('${M}','Ops Manager','manager','mgr@t','0970000002','1980-02-02','Kin M','mgr@t','Head Office',15000,'Monthly','222222/22/2','P2','T2','Married','Kitwe'),
      ('${A}','System Admin','admin','admin@t','0970000005','1975-05-05','Kin A','admin@t','Head Office',20000,'Monthly','333333/33/3','P3','T3','Married','Lusaka'),
      ('${H}','HR Officer','staff','hr@t','0970000004','1985-04-04','Kin H','hr@t','Head Office',12000,'Monthly','444444/44/4','P4','T4','Single','Mufulira'),
      ('${R}','Read Only','staff','ro@t','0970000008','1988-08-08','Kin R','ro@t','Head Office',11000,'Monthly','555555/55/5','P5','T5','Single','Chingola')`);
    const sid = async (uid) => (await c.query('select staff_id from public.staff where user_id=$1', [uid])).rows[0].staff_id;
    const sE = await sid(E), sM = await sid(M), sA = await sid(A), sH = await sid(H), sR = await sid(R);
    // HR duties are explicit grants, not a job title.
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values
      ($1,'people.read_confidential',$2,'HR duties (test fixture)'),($1,'people.edit_profile',$2,'HR duties (test fixture)')`, [sH, sA]);
    await c.query(`insert into public.staff_permissions(staff_id,permission_code,granted_by,reason) values
      ($1,'people.read_confidential',$2,'Read-only confidential (test fixture)')`, [sR, sA]);

    // R1: restricted columns are not selectable by the authenticated role.
    const priv = (await c.query(`select bool_or(has_column_privilege('authenticated','public.staff',col,'SELECT')) as any_granted
      from unnest(array['salary','pay_frequency','nrc','passport_no','tax_tpin','marital_status','place_of_birth']) col`)).rows[0].any_granted;
    const direct = await as(c, H, async () => (await c.query('select salary from public.staff')).rows);
    check('R1', priv === false && !direct.ok, `anyRestrictedColumnGranted=${priv} hrDirectSalaryRead=${direct.ok ? 'READ' : 'DENIED'}`);

    // R2: direct writes to restricted columns are rejected for every role, even with a table-level UPDATE grant.
    const directWrite = await as(c, A, async () => c.query(`update public.staff set salary = 1 where staff_id = '${sE}'`));
    const mgrWrite = await as(c, M, async () => c.query(`update public.staff set nrc = 'x' where staff_id = '${sE}'`));
    const nrcAfter = (await c.query('select nrc from public.staff where staff_id=$1', [sE])).rows[0].nrc;
    const mgrChanged = mgrWrite.ok && mgrWrite.r.rowCount > 0;
    check('R2', !directWrite.ok && !mgrChanged && nrcAfter === '111111/11/1',
      `adminDirectSalary=${directWrite.ok ? 'WROTE' : 'BLOCKED'} managerRows=${mgrWrite.ok ? mgrWrite.r.rowCount : 'error'} nrcUnchanged=${nrcAfter === '111111/11/1'}`);

    const selfRead = (await as(c, E, async () => (await c.query('select public.get_staff_confidential($1) as v', [sE])).rows[0].v)).r;
    // R3: self reads contact, marital, birthplace, pay and IDs read-only (approved 2026-12-14).
    check('R3', selfRead && selfRead.phone === '0970000003' && selfRead.email === 'staff@t' && selfRead.marital === 'Single' &&
      selfRead.pob === 'Ndola' && selfRead.salary === 9000 && selfRead.freq === 'Monthly' &&
      selfRead.nrc === '111111/11/1' && selfRead.passport === 'P1' && selfRead.tpin === 'T1',
      `keys=${selfRead ? Object.keys(selfRead).sort().join(',') : 'none'}`);

    // R4: manager and administrator, with no grant, get no confidential data (titles grant nothing).
    const mgrRead = (await as(c, M, async () => (await c.query('select public.get_staff_confidential($1) as v', [sE])).rows[0].v)).r;
    const admRead = (await as(c, A, async () => (await c.query('select public.get_staff_confidential($1) as v', [sE])).rows[0].v)).r;
    check('R4', mgrRead.denied === true && admRead.denied === true && !('salary' in mgrRead) && !('salary' in admRead),
      `managerDenied=${mgrRead.denied} adminDenied=${admRead.denied}`);

    // R5: read-only confidential holder sees pay and IDs of another employee.
    const roRead = (await as(c, R, async () => (await c.query('select public.get_staff_confidential($1) as v', [sE])).rows[0].v)).r;
    check('R5', roRead.salary === 9000 && roRead.nrc === '111111/11/1' && roRead.marital === 'Single', `salary=${roRead.salary} nrc=${roRead.nrc}`);

    // W1: pay and IDs can only be written by people.read_confidential AND people.edit_profile.
    const hrWrite = (await as(c, H, async () => (await c.query(`select public.update_staff_profile($1,$2::jsonb) as v`,
      [sE, JSON.stringify({ salary: '9500', nrc: '111111/11/9' })])).rows[0].v)).r;
    const roWrite = (await as(c, R, async () => (await c.query(`select public.update_staff_profile($1,$2::jsonb) as v`,
      [sE, JSON.stringify({ salary: '1' })])).rows[0].v)).r;
    const selfPay = (await as(c, E, async () => (await c.query(`select public.update_staff_profile($1,$2::jsonb) as v`,
      [sE, JSON.stringify({ salary: '1' })])).rows[0].v)).r;
    const salaryNow = (await c.query('select salary, nrc from public.staff where staff_id=$1', [sE])).rows[0];
    check('W1', hrWrite.denied === false && roWrite.denied === true && selfPay.denied === true &&
      Number(salaryNow.salary) === 9500 && salaryNow.nrc === '111111/11/9',
      `hr=${hrWrite.denied} readOnly=${roWrite.denied} self=${selfPay.denied} salary=${salaryNow.salary}`);

    // W2: a denied pay write changes nothing and is audited.
    const denied = await c.query(`select count(*)::int as n from public.audit_log where table_name='staff_profile' and new_data->>'outcome'='DENIED' and new_data->>'restricted_pay_or_ids'='true'`);
    check('W2', denied.rows[0].n >= 2, `deniedPayAuditRows=${denied.rows[0].n}`);

    // W3: contact and personal writes follow the existing rule. Self may change marital status and birthplace.
    const selfPersonal = (await as(c, E, async () => (await c.query(`select public.update_staff_profile($1,$2::jsonb) as v`,
      [sE, JSON.stringify({ marital_status: 'Married', place_of_birth: 'Kitwe' })])).rows[0].v)).r;
    const mgrPersonal = (await as(c, M, async () => (await c.query(`select public.update_staff_profile($1,$2::jsonb) as v`,
      [sE, JSON.stringify({ marital_status: 'Divorced' })])).rows[0].v)).r;
    const personalNow = (await c.query('select marital_status, place_of_birth from public.staff where staff_id=$1', [sE])).rows[0];
    check('W3', selfPersonal.denied === false && mgrPersonal.denied === true && personalNow.marital_status === 'Married' &&
      personalNow.place_of_birth === 'Kitwe', `self=${selfPersonal.denied} manager=${mgrPersonal.denied} marital=${personalNow.marital_status}`);

    // W4: holding both confidential permissions does not allow editing your own pay or IDs.
    const hBefore = (await c.query('select salary, nrc from public.staff where staff_id=$1', [sH])).rows[0];
    const hSelf = (await as(c, H, async () => (await c.query(`select public.update_staff_profile($1,$2::jsonb) as v`,
      [sH, JSON.stringify({ salary: '99999', nrc: '000000/00/0' })])).rows[0].v)).r;
    const hAfter = (await c.query('select salary, nrc from public.staff where staff_id=$1', [sH])).rows[0];
    check('W4', hSelf.denied === true && String(hAfter.salary) === String(hBefore.salary) && hAfter.nrc === hBefore.nrc,
      `selfBothPerms=${hSelf.denied} salaryUnchanged=${String(hAfter.salary) === String(hBefore.salary)}`);
  } catch (e) {
    failures++;
    console.log('FAIL unexpected', e.message);
  } finally {
    await c.end();
    await pg.stop();
  }
  console.log(failures ? `${failures} FAILED` : 'ALL 052 CHECKS PASSED');
  process.exit(failures ? 1 : 0);
})();
