const fs = require('fs');
const path = require('path');
const os = require('os');
const EmbeddedPostgres = require('embedded-postgres').default;
const { Client } = require('pg');

// Applies every migration to an empty embedded Postgres and writes the ERD (Mermaid) from the catalog.
// Output: docs/phase3-erd.md. Local only; no production access.
// Run: node supabase/tests/generate-erd.js  (NODE_PATH must point at embedded-postgres and pg)
const repo = path.resolve(__dirname, '..', '..');
const dataDir = path.join(os.tmpdir(), 'tvl-pg-erd');
const PORT = 54341;
fs.rmSync(dataDir, { recursive: true, force: true });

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

const mermaidName = (s) => s.replace(/[^A-Za-z0-9_]/g, '_');

(async () => {
  const pg = new EmbeddedPostgres({ databaseDir: dataDir, user: 'postgres', password: 'postgres', port: PORT, persistent: false });
  await pg.initialise();
  await pg.start();
  const c = new Client({ host: 'localhost', port: PORT, user: 'postgres', password: 'postgres', database: 'postgres' });
  await c.connect();
  try {
    await c.query(shim);
    const files = fs.readdirSync(path.join(repo, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
    for (const f of files) await c.query(fs.readFileSync(path.join(repo, 'supabase', 'migrations', f), 'utf8'));

    const tables = (await c.query(`select c.oid, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind = 'r' order by c.relname`)).rows;
    const cols = (await c.query(`select c.relname t, a.attname col, format_type(a.atttypid, a.atttypmod) typ, a.attnotnull nn
      from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind = 'r' and a.attnum > 0 and not a.attisdropped order by c.relname, a.attnum`)).rows;
    const cons = (await c.query(`select cl.relname t, co.contype, co.conname, fc.relname ft,
        (select string_agg(a.attname, ',' order by k.ord) from unnest(co.conkey) with ordinality k(attnum, ord)
           join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum) lcols,
        (select string_agg(a.attname, ',' order by k.ord) from unnest(co.confkey) with ordinality k(attnum, ord)
           join pg_attribute a on a.attrelid = co.confrelid and a.attnum = k.attnum) rcols
      from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_namespace n on n.oid = cl.relnamespace
      left join pg_class fc on fc.oid = co.confrelid
      where n.nspname = 'public' and co.contype in ('p','f') order by cl.relname, co.conname`)).rows;

    const pkCols = {}; const fkCols = {}; const rels = [];
    for (const k of cons) {
      if (k.contype === 'p') pkCols[k.t] = new Set(k.lcols.split(','));
      if (k.contype === 'f') {
        k.lcols.split(',').forEach(l => { (fkCols[k.t] = fkCols[k.t] || new Set()).add(l); });
        rels.push({ from: k.t, to: k.ft, label: `${k.lcols} -> ${k.rcols}`, name: k.conname });
      }
    }

    const lines = [];
    lines.push('erDiagram');
    for (const t of tables) {
      lines.push(`  ${mermaidName(t.relname)} {`);
      for (const col of cols.filter(x => x.t === t.relname)) {
        const type = col.typ.replace(/[^A-Za-z0-9_]/g, '_');
        const keys = [];
        if (pkCols[t.relname] && pkCols[t.relname].has(col.col)) keys.push('PK');
        if (fkCols[t.relname] && fkCols[t.relname].has(col.col)) keys.push('FK');
        lines.push(`    ${type} ${mermaidName(col.col)}${keys.length ? ' ' + keys.join(',') : ''}`);
      }
      lines.push('  }');
    }
    for (const r of rels) {
      lines.push(`  ${mermaidName(r.to)} ||--o{ ${mermaidName(r.from)} : "${r.label}"`);
    }

    const md = [
      '# Enterprise database ERD (Phase 3)',
      '',
      `Generated from the catalog after applying all ${files.length} migrations in \`supabase/migrations\` (000–037) on an empty embedded PostgreSQL.`,
      'Regenerate with `node supabase/tests/generate-erd.js`. Do not edit by hand.',
      '',
      `Tables: ${tables.length}. Foreign keys: ${rels.length}.`,
      '',
      '```mermaid',
      ...lines,
      '```',
      '',
      '## Foreign key list',
      '',
      '| From (child) | To (parent) | Columns |',
      '|---|---|---|',
      ...rels.map(r => `| ${r.from} | ${r.to} | ${r.label} |`),
      '',
    ].join('\n');
    fs.writeFileSync(path.join(repo, 'docs', 'phase3-erd.md'), md);
    console.log(`wrote docs/phase3-erd.md: ${tables.length} tables, ${rels.length} foreign keys`);
  } finally {
    await c.end();
    await pg.stop();
  }
})().catch(e => { console.error('ERD FAIL', e.message); process.exit(1); });
