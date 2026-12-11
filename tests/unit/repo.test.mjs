// Release hygiene (phase 8): every migration can be undone, no secrets are
// committed, and the payment links point only at Stripe's own pages.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';

const ROOT = new URL('../../', import.meta.url);
const read = (p) => readFileSync(new URL(p, ROOT), 'utf8');

test('every migration has a rollback, and nothing else is in rollbacks/', () => {
  const ups = readdirSync(new URL('supabase/migrations/', ROOT)).filter((f) => f.endsWith('.sql')).map((f) => f.replace(/\.sql$/, ''));
  const downs = readdirSync(new URL('supabase/rollbacks/', ROOT)).filter((f) => f.endsWith('.down.sql')).map((f) => f.replace(/\.down\.sql$/, ''));
  assert.ok(ups.length >= 9, `migrations 001 to 009 are all there (${ups.length})`);
  assert.deepEqual(downs.sort(), ups.sort());
  for (const up of ups) {
    assert.match(read(`supabase/migrations/${up}.sql`), new RegExp(`(Rollback|Undo): supabase/rollbacks/${up}\\.down\\.sql`), `${up} names its rollback`);
  }
});

test('no secrets in tracked files', () => {
  const files = execFileSync('git', ['ls-files'], { cwd: ROOT }).toString().trim().split('\n')
    .filter((f) => !/\.(png|webp|woff2|gz|ico|jpg)$/.test(f) && f !== 'package-lock.json');
  const patterns = [
    [/\b(sk|rk)_(live|test)_[A-Za-z0-9]{16,}/, 'Stripe secret or restricted key'],
    [/\bwhsec_[A-Za-z0-9+/=]{24,}/, 'webhook signing secret'],
    [/\bsb_secret_[A-Za-z0-9_-]{16,}/, 'Supabase secret key'],
    [/\bsbp_[a-f0-9]{30,}/, 'Supabase access token'],
    [/\beyJhbGciOi[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}/, 'JWT (service role or anon key)'],
    [/\bre_[A-Za-z0-9]{8}_[A-Za-z0-9]{16,}/, 'Resend API key'],
    [/-----BEGIN [A-Z ]*PRIVATE KEY-----/, 'private key'],
  ];
  const found = [];
  for (const f of files) {
    const text = read(f);
    for (const [re, what] of patterns) if (re.test(text)) found.push(`${f}: ${what}`);
  }
  assert.deepEqual(found, []);
});

test('.env.example lists names only', () => {
  for (const line of read('.env.example').split('\n')) {
    const m = line.replace(/^#\s*/, '').match(/^([A-Z0-9_]+)=(.*)$/);
    if (!m) continue;
    assert.ok(!/(KEY|SECRET|TOKEN|PASSWORD)/.test(m[1]) || m[2] === '', `${m[1]} has no value`);
  }
});

test('payment links go only to Stripe', () => {
  const links = [...read('src/data/payments.ts').matchAll(/'(https?:\/\/[^']+)'/g)].map((m) => m[1]);
  assert.ok(links.length >= 4, 'tickets, membership and the member portal');
  for (const l of links) assert.match(l, /^https:\/\/(buy|billing)\.stripe\.com\//, l);
});

test('the site stays on Astro 5', () => {
  const pkg = JSON.parse(read('package.json'));
  assert.match(pkg.dependencies.astro, /^\^?5\./);
});
