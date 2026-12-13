// Writes config.js (Supabase URL + publishable key) for the current environment.
// Production (VERCEL_ENV=production) falls back to the existing production values, so
// production behaviour is unchanged. Every other environment must supply TVL_SUPABASE_URL
// and TVL_SUPABASE_ANON_KEY, and the build fails if it points at the production project.
const fs = require('fs');
const path = require('path');

const PROD_URL = 'https://ajcayoluzoythuguhifk.supabase.co';
const PROD_ANON_KEY = 'sb_publishable_zE2hlz9n_kgZu_OFN4XIRg_mn4THEjL';

const env = process.env.VERCEL_ENV || 'local';
let url = process.env.TVL_SUPABASE_URL || '';
let key = process.env.TVL_SUPABASE_ANON_KEY || '';

if (env === 'production' && !url && !key) {
  url = PROD_URL;
  key = PROD_ANON_KEY;
}

if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(url)) {
  throw new Error(`TVL_SUPABASE_URL must be https://<ref>.supabase.co (environment: ${env}).`);
}
if (!key.startsWith('sb_publishable_')) {
  throw new Error(`TVL_SUPABASE_ANON_KEY must be a publishable key (environment: ${env}).`);
}
if (env !== 'production' && (url === PROD_URL || key === PROD_ANON_KEY)) {
  throw new Error(`Refusing to build ${env} against the production Supabase project.`);
}

const out = `window.TVL_CONFIG = ${JSON.stringify({ supabaseUrl: url, supabaseAnonKey: key })};\n`;
const root = path.join(__dirname, '..');
fs.writeFileSync(path.join(root, 'config.js'), out);
console.log(`config.js written for ${env} -> ${new URL(url).host}`);

// Assemble the static site into public/ (Vercel's default output). Only public files are copied,
// so supabase/, docs/ and notes stay off the web.
const publicDir = path.join(root, 'public');
fs.rmSync(publicDir, { recursive: true, force: true });
fs.mkdirSync(publicDir);
for (const file of ['index.html', 'sw.js', 'manifest.webmanifest', 'config.js']) {
  fs.copyFileSync(path.join(root, file), path.join(publicDir, file));
}
for (const dir of ['js', 'icons']) {
  fs.cpSync(path.join(root, dir), path.join(publicDir, dir), { recursive: true });
}
console.log('public/ assembled');
