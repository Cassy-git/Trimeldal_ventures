const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Tests supabase/integrity/validate-integrity.sql against an empty embedded Postgres with every migration applied.
// Phase A: clean and valid data produce no ERROR rows.
// Phase B: each check is triggered by one injected violation, inside a transaction that is rolled back.
// Injection uses session_replication_role = replica so that FK triggers are skipped (CHECK and NOT NULL still apply).
// Isolated data directory and port; no production access.
// Run: node supabase/tests/run-integrity.js   (NODE_PATH must point at the embedded-postgres harness)
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-integrity');
const PORT = 54342;
fs.rmSync(dataDir, { recursive: true, force: true });

const U1 = '00000000-0000-0000-0000-0000000000a1';
const U2 = '00000000-0000-0000-0000-0000000000a2';
const U3 = '00000000-0000-0000-0000-0000000000a3';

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

(async () => {
  const pg = new EmbeddedPostgres({ databaseDir: dataDir, user: 'postgres', password: 'postgres', port: PORT, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: PORT, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  const q1 = async (sql) => (await c.query(sql)).rows[0];
  const validate = async () => (await c.query(
    'select severity, check_name, object_key, detail from pg_temp.validate_integrity()')).rows;
  const errorsOf = (rows) => rows.filter(r => r.severity === 'ERROR');
  const reviewNamesOf = (rows) => [...new Set(rows.filter(r => r.severity === 'REVIEW').map(r => r.check_name))].sort();

  try {
    await c.query(shim);
    const files = fs.readdirSync(path.join(repo, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
    for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));
    console.log(`applied ${files.length} migrations`);
    await c.query(fs.readFileSync(path.join(repo, 'supabase', 'integrity', 'validate-integrity.sql'), 'utf8'));

    // Phase A1: empty database.
    const empty = await validate();
    check('A1', errorsOf(empty).length === 0 && empty.length === 0,
      `empty database: ${empty.length} row(s) reported`);

    // Valid fixture (session-level replica only while seeding; fixtures are valid by construction).
    await c.query(`set session_replication_role = replica;
      insert into auth.users(id,email) values ('${U1}','u1@t'),('${U2}','u2@t'),('${U3}','u3@t');
      insert into public.staff(user_id,full_name,role) values ('${U1}','Staff One','staff'),('${U2}','Staff Two','staff'),('${U3}','Staff Three','staff');
      insert into public.supervisory_orgs(name,is_executive) values ('Test Org A',true),('Test Org B',true);
      insert into public.positions(title,supervisory_org_id,approval_status) select 'Test Seat 1', id, 'approved' from public.supervisory_orgs where name='Test Org A';
      insert into public.positions(title,supervisory_org_id,approval_status) select 'Test Seat 2', id, 'approved' from public.supervisory_orgs where name='Test Org A';
      insert into public.clients(name,phone) values ('Test Client','0970000000');
      insert into public.projects(id,name,division_id,owner_name,due_date) values ('PRJ-TEST-1','Test Project','financial','Owner',current_date + 30);
      insert into public.loans(id,client_id,principal,weeks,status,created_by,approved_by_user_id)
        select 'TL-VALID-1', id, 1000, 4, 'approved', '${U1}', '${U2}' from public.clients where name='Test Client';
      insert into public.project_expenses(project_id,description,amount,status,requested_by,requested_by_user_id,decided_by_user_id,decided_at,paid_at)
        values ('PRJ-TEST-1','Valid paid expense',50,'paid','Staff One','${U1}','${U2}',now(),now());
      set session_replication_role = origin;`);

    const S = {};
    S.s1 = (await q1(`select staff_id from public.staff where user_id='${U1}'`)).staff_id;
    S.s2 = (await q1(`select staff_id from public.staff where user_id='${U2}'`)).staff_id;
    S.s3 = (await q1(`select staff_id from public.staff where user_id='${U3}'`)).staff_id;
    S.p1 = (await q1(`select id from public.positions where title='Test Seat 1'`)).id;
    S.p2 = (await q1(`select id from public.positions where title='Test Seat 2'`)).id;
    S.clientId = (await q1(`select id from public.clients where name='Test Client'`)).id;

    // Phase A2: valid records only. Positions have no division (D-11), which is the one expected REVIEW.
    const valid = await validate();
    check('A2', errorsOf(valid).length === 0, `valid fixture: ${errorsOf(valid).length} ERROR row(s)`);
    check('A3', JSON.stringify(reviewNamesOf(valid)) === JSON.stringify(['position_division_unassigned']),
      `valid fixture REVIEW checks: ${reviewNamesOf(valid).join(', ')}`);

    // Phase B: one injected violation per check. Each runs in a transaction that is rolled back.
    const scenario = async (id, label, steps, [severity, checkName]) => {
      await c.query('begin');
      try {
        await c.query('set local session_replication_role = replica');
        for (const s of steps) await c.query(s);
        const rows = await validate();
        const hit = rows.some(r => r.severity === severity && r.check_name === checkName);
        check(id, hit, `${label}: ${severity} ${checkName} ${hit ? 'detected' : 'NOT detected'}`);
      } catch (e) {
        check(id, false, `${label}: ${e.message}`);
      } finally {
        await c.query('rollback');
      }
    };

    await scenario('B1', 'broken foreign key (loan to missing client)',
      [`insert into public.loans(id,client_id,principal,weeks) values ('TL-BAD-1','CL-MISSING',1000,4)`],
      ['ERROR', 'broken_foreign_key']);
    await scenario('B4', 'same staff, same seat, overlapping dates',      [`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end) values
          ('${S.p1}','${S.s1}','substantive',current_date-10,current_date+10),
          ('${S.p1}','${S.s1}','substantive',current_date,null)`],
      ['ERROR', 'overlapping_staff_position_assignment']);
    await scenario('B5', 'two substantive holders of one seat at once',
      [`insert into public.position_assignments(position_id,staff_id,kind,effective_start,effective_end) values
          ('${S.p1}','${S.s1}','substantive',current_date-10,current_date+10),
          ('${S.p1}','${S.s2}','substantive',current_date,current_date+5)`],
      ['ERROR', 'overlapping_substantive_holders']);
    await scenario('B6', 'supervisory organisation cycle',
      [`update public.supervisory_orgs set parent_org_id = (select id from public.supervisory_orgs where name='Test Org B') where name='Test Org A'`,
       `update public.supervisory_orgs set parent_org_id = (select id from public.supervisory_orgs where name='Test Org A') where name='Test Org B'`],
      ['ERROR', 'supervisory_org_cycle']);
    await scenario('B7', 'reporting line cycle',
      [`update public.positions set reports_to_position_id='${S.p2}' where id='${S.p1}'`,
       `update public.positions set reports_to_position_id='${S.p1}' where id='${S.p2}'`],
      ['ERROR', 'reporting_line_cycle']);
    await scenario('B8', 'approved expense without requester',
      [`insert into public.project_expenses(project_id,description,amount,status) values ('PRJ-TEST-1','No requester',10,'approved')`],
      ['ERROR', 'expense_without_requester']);
    await scenario('B9', 'expense approved by its requester',
      [`insert into public.project_expenses(project_id,description,amount,status,requested_by_user_id,decided_by_user_id)
          values ('PRJ-TEST-1','Self approved',10,'approved','${U1}','${U1}')`],
      ['ERROR', 'expense_self_approved']);
    await scenario('B10', 'paid expense without paid_at',
      [`insert into public.project_expenses(project_id,description,amount,status,requested_by,requested_by_user_id,decided_by_user_id)
          values ('PRJ-TEST-1','No timestamp',10,'paid','Staff One','${U1}','${U2}')`],
      ['ERROR', 'expense_paid_without_timestamp']);
    await scenario('B11', 'paid expense without approver id (legacy)',
      [`insert into public.project_expenses(project_id,description,amount,status,requested_by,paid_at)
          values ('PRJ-TEST-1','Legacy paid',10,'paid','Legacy Requester',now())`],
      ['REVIEW', 'expense_paid_without_approver_id']);
    await scenario('B12', 'loan approved by its originator',
      [`insert into public.loans(id,client_id,principal,weeks,status,created_by,approved_by_user_id)
          values ('TL-SELF-1','${S.clientId}',1000,4,'approved','${U1}','${U1}')`],
      ['ERROR', 'loan_self_approved']);
    await scenario('B13', 'approved loan without approver id (legacy)',
      [`insert into public.loans(id,client_id,principal,weeks,status,created_by)
          values ('TL-LEGACY-1','${S.clientId}',1000,4,'approved','${U1}')`],
      ['REVIEW', 'loan_approval_unverified']);
    await scenario('B14', 'loan without originator',
      [`insert into public.loans(id,client_id,principal,weeks,status) values ('TL-ORPHAN-1','${S.clientId}',1000,4,'submitted')`],
      ['REVIEW', 'loan_without_originator']);
    await scenario('B15', 'delegation longer than 30 days (CHECK constraint removed for this test only)',
      [`do $$ declare n text; begin
           select conname into n from pg_constraint where conrelid = 'public.delegations'::regclass
             and contype = 'c' and pg_get_constraintdef(oid) like '%30%';
           execute format('alter table public.delegations drop constraint %I', n);
         end $$`,
       `insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
          values ('${S.s1}','${S.s2}','loans.read','Long cover period for test',current_date,current_date+45,'${S.s3}')`],
      ['ERROR', 'delegation_terms_invalid']);
    await scenario('B16', 'live delegation whose delegator no longer holds the authority',
      [`insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
          values ('${S.s3}','${S.s2}','loans.read','Unbacked cover period for test',current_date-1,current_date+5,'${S.s3}')`],
      ['REVIEW', 'delegation_not_backed_by_delegator']);
    await scenario('B17', 'live delegation to a deactivated delegate',
      [`insert into public.delegations(delegator_staff_id,delegate_staff_id,permission_code,reason,effective_start,effective_end,granted_by)
          values ('${S.s1}','${S.s2}','loans.read','Cover period for deactivated test',current_date-1,current_date+5,'${S.s3}')`,
       `update public.staff set is_active = false where staff_id = '${S.s2}'`],
      ['REVIEW', 'delegation_to_inactive_delegate']);

    // Rollback residue: after all scenarios the database must match the valid fixture again.
    const after = await validate();
    check('B18', errorsOf(after).length === 0 && JSON.stringify(reviewNamesOf(after)) === JSON.stringify(['position_division_unassigned']),
      'scenario transactions left no residue in the fixture');
    console.log(`ALL ${failures === 0 ? 'PASS' : 'FAIL'} (${failures} failure(s))`);
  } catch (e) {
    failures++;
    console.log('HARNESS ERROR', e.message);
  } finally {
    await c.end();
    await pg.stop();
    process.exitCode = failures === 0 ? 0 : 1;
  }
})();
