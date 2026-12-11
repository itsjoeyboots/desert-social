// End-to-end test of the team admin (/admin/) in a real browser.
//
// - Builds nothing: run `npm run build` first. Serves dist/ with `astro preview`.
// - Sets up a throwaway local database ($DB) with the migrations and the
//   made-up data from tests/db/test.sql (owner, admin, CRM manager, door staff).
// - Stands in for Supabase Auth (password, authenticator setup, codes) and
//   sends every admin_* call to that database with the signed-in person's
//   claims, so the real SQL decides what is allowed.
//
// Needs Playwright, psql and a local Postgres superuser (like tests/db/run.sh).
// Run: node tests/e2e/admin.cjs
const { chromium } = require('playwright');
const { execFileSync, spawn } = require('child_process');
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '../..');
const DB = process.env.DB || `dsc_e2e_admin_${process.pid}`;
const PORT = Number(process.env.PORT || 4331);
const BASE = `http://127.0.0.1:${PORT}`;
const SUPA = 'https://morrbqpugsjgqrvqijqv.supabase.co';
const PASSWORD = 'correct horse battery staple';
const CODE = '123456';
const users = {
  'boss@example.com': '00000000-0000-0000-0000-0000000000a1',
  'crm@example.com': '00000000-0000-0000-0000-0000000000a3',
  'door@example.com': '00000000-0000-0000-0000-0000000000a4',
};

// ── database ────────────────────────────────────────────────────────────
const psql = (args, input) =>
  execFileSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '-d', DB, ...args], { input, cwd: ROOT, env: { ...process.env, PGOPTIONS: '-c client_min_messages=warning' } }).toString();
const sql = (q) => psql(['-At', '-c', q]).trim();

function setupDb() {
  execFileSync('createdb', [DB]);
  psql(['-f', 'tests/db/shim.sql']);
  psql(['-f', 'supabase/setup.sql']);
  psql(['-f', 'tests/db/seed_legacy.sql']);
  for (const f of fs.readdirSync(path.join(ROOT, 'supabase/migrations')).sort()) psql(['-f', `supabase/migrations/${f}`]);
  psql(['-f', 'tests/db/test.sql']);
  // Call a public function by name with PostgREST-style named JSON arguments.
  psql(['-f', '-'], `
create or replace function test.call_rpc(fn text, args jsonb) returns jsonb language plpgsql as $$
declare
  names text[];
  types text[];
  parts text[] := '{}';
  v jsonb;
  res jsonb;
begin
  select p.proargnames, array(select format_type(t, null) from unnest(p.proargtypes) with ordinality u(t, n) order by n)
    into names, types from pg_proc p where p.proname = fn and p.pronamespace = 'public'::regnamespace;
  if not found then
    return jsonb_build_object('__err', 'function not found', '__code', 'PGRST202');
  end if;
  for i in 1 .. coalesce(array_length(names, 1), 0) loop
    if args ? names[i] then
      v := args -> names[i];
      parts := parts || format('%I => %L::%s', names[i],
        case when jsonb_typeof(v) = 'null' then null
             when types[i] like '%[]' then (select '{' || string_agg(x, ',') || '}' from jsonb_array_elements_text(v) x)
             when types[i] = 'jsonb' then v::text
             else v #>> '{}' end, types[i]);
    end if;
  end loop;
  begin
    execute format('select to_jsonb(public.%I(%s))', fn, array_to_string(parts, ', ')) into res;
  exception when others then
    return jsonb_build_object('__err', sqlerrm, '__code', sqlstate);
  end;
  return jsonb_build_object('__ok', res);
end;
$$;
grant usage on schema test to authenticated;
grant execute on function test.call_rpc(text, jsonb) to authenticated;
-- A name that would run code if it were ever put into the page as HTML.
insert into public.contacts (email, first_name, last_name) values ('xss@example.com', '<img src=x onerror="window.__xss=1">', 'Probe');
-- Someone on the club news list, for the preferences page.
insert into public.contacts (email, first_name, email_opt_in, email_opt_in_at) values ('pref@example.com', 'Pat', true, now()), ('ask@example.com', 'Asa', true, now());
`);
}

function callRpc(fn, body, claims) {
  const out = psql(['-At', '-v', `fn=${fn}`, '-v', `args=${body || '{}'}`, '-v', `claims=${JSON.stringify(claims)}`, '-f', '-'],
    `select set_config('request.jwt.claims', :'claims', false);
set role authenticated;
select test.call_rpc(:'fn', :'args'::jsonb);`).trim().split('\n').pop();
  return JSON.parse(out);
}

// The unsubscribe Edge Function's own handler, with the database behind it
// (as the service role would call it).
const UNSUB_SECRET = 'e2e-unsubscribe-secret';
function serviceRpc(fn, args) {
  const out = JSON.parse(psql(['-At', '-v', `fn=${fn}`, '-v', `args=${JSON.stringify(args)}`, '-f', '-'], `select test.call_rpc(:'fn', :'args'::jsonb);`).trim().split('\n').pop());
  if ('__err' in out) throw new Error(out.__err);
  return out.__ok;
}
async function fakeFunctions(page) {
  const { unsubscribeHandler } = await import('../../supabase/functions/_shared/handlers.js');
  const handle = unsubscribeHandler({ secret: UNSUB_SECRET, rpc: async (fn, args) => serviceRpc(fn, args), siteUrl: BASE, origins: [BASE] });
  await page.route(`${SUPA}/functions/v1/unsubscribe*`, async (route) => {
    const req = route.request();
    const res = await handle(new Request(req.url(), { method: req.method(), headers: req.headers(), body: ['GET', 'OPTIONS'].includes(req.method()) ? undefined : req.postData() }));
    await route.fulfill({ status: res.status, headers: Object.fromEntries(res.headers), body: await res.text() });
  });
}

// ── stand-in for Supabase Auth ──────────────────────────────────────────
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const jwt = (claims) => `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64(claims)}.c2lnbmF0dXJl`;
const decode = (token) => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString());
const factors = {}; // user id → [{id, status}]

function userObject(id, email) {
  return {
    id, email, aud: 'authenticated', role: 'authenticated', app_metadata: {}, user_metadata: {}, created_at: '2026-12-08T00:00:00Z',
    factors: (factors[id] ?? []).map((f) => ({ id: f.id, factor_type: 'totp', status: f.status, friendly_name: f.id, created_at: '2026-12-08T00:00:00Z', updated_at: '2026-12-08T00:00:00Z' })),
  };
}
function session(id, email, aal) {
  const now = Math.floor(Date.now() / 1000);
  const access_token = jwt({ sub: id, email, aud: 'authenticated', role: 'authenticated', aal, amr: [{ method: 'password', timestamp: now }], exp: now + 3600, iat: now, session_id: 's-' + id });
  return { access_token, token_type: 'bearer', expires_in: 3600, expires_at: now + 3600, refresh_token: 'r-' + id, user: userObject(id, email) };
}
const json = (route, status, body) => route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

async function fakeSupabase(page, log) {
  await page.route(`${SUPA}/auth/v1/**`, async (route) => {
    const req = route.request();
    const url = new URL(req.url());
    const bearer = (req.headers()['authorization'] || '').replace(/^Bearer /, '');
    const me = bearer.split('.').length === 3 ? decode(bearer) : null;
    const body = req.postData() ? JSON.parse(req.postData()) : {};
    const p = url.pathname.replace('/auth/v1', '');
    if (req.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' } });
    if (p === '/token' && url.searchParams.get('grant_type') === 'password') {
      const id = users[body.email];
      if (!id || body.password !== PASSWORD) return json(route, 400, { code: 'invalid_credentials', error_code: 'invalid_credentials', msg: 'Invalid login credentials' });
      return json(route, 200, session(id, body.email, 'aal1'));
    }
    if (p === '/user' && me) return json(route, 200, userObject(me.sub, me.email));
    if (p === '/factors' && req.method() === 'POST' && me) {
      const f = { id: `f-${me.sub.slice(-2)}-${Date.now()}`, status: 'unverified' };
      (factors[me.sub] ??= []).push(f);
      return json(route, 200, { id: f.id, type: 'totp', friendly_name: body.friendly_name, totp: { qr_code: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>', secret: 'JBSWY3DPEHPK3PXP', uri: 'otpauth://totp/test' } });
    }
    let m;
    if ((m = p.match(/^\/factors\/([^/]+)$/)) && req.method() === 'DELETE' && me) {
      factors[me.sub] = (factors[me.sub] ?? []).filter((f) => f.id !== m[1]);
      return json(route, 200, { id: m[1] });
    }
    if ((m = p.match(/^\/factors\/([^/]+)\/challenge$/)) && me) return json(route, 200, { id: 'c-' + Date.now(), type: 'totp', expires_at: Math.floor(Date.now() / 1000) + 300 });
    if ((m = p.match(/^\/factors\/([^/]+)\/verify$/)) && me) {
      if (body.code !== CODE) return json(route, 422, { code: 'mfa_verification_failed', error_code: 'mfa_verification_failed', msg: 'Invalid TOTP code entered' });
      const f = (factors[me.sub] ?? []).find((x) => x.id === m[1]);
      if (f) f.status = 'verified';
      return json(route, 200, session(me.sub, me.email, 'aal2'));
    }
    if (p === '/verify' && req.method() === 'POST') {
      if (body.type === 'recovery' && body.token_hash === 'good-reset') return json(route, 200, session(users['boss@example.com'], 'boss@example.com', 'aal1'));
      return json(route, 403, { code: 'otp_expired', error_code: 'otp_expired', msg: 'Email link is invalid or has expired' });
    }
    if (p === '/logout') return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    log.push(`unhandled auth call ${req.method()} ${p}`);
    return json(route, 404, { msg: 'not handled by the test' });
  });
  await page.route(`${SUPA}/rest/v1/rpc/*`, async (route) => {
    const req = route.request();
    if (req.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' } });
    const fn = new URL(req.url()).pathname.split('/').pop();
    const bearer = (req.headers()['authorization'] || '').replace(/^Bearer /, '');
    if (bearer.split('.').length !== 3) return json(route, 401, { code: '42501', message: 'permission denied' });
    const c = decode(bearer);
    const out = callRpc(fn, req.postData(), { sub: c.sub, aal: c.aal, role: 'authenticated' });
    if ('__err' in out) return json(route, 400, { code: out.__code, message: out.__err, details: null, hint: null });
    return json(route, 200, out.__ok);
  });
}

// ── the checks ──────────────────────────────────────────────────────────
let failures = 0;
// SHOTS=dir saves screenshots of the main screens there.
const shot = (page, name) => (process.env.SHOTS ? page.screenshot({ path: path.join(process.env.SHOTS, `${name}.png`), fullPage: true }) : null);
function check(ok, text) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${text}`);
  if (!ok) failures++;
}

async function signIn(page, email, { firstTime = true } = {}) {
  await page.goto(`${BASE}/admin/sign-in/`);
  await page.fill('input[name=email]', email);
  await page.fill('input[name=password]', PASSWORD);
  await page.click('[data-form=password] button[type=submit]');
  await page.locator('[data-step=code]').waitFor({ state: 'visible' });
  if (firstTime) check(await page.locator('[data-enroll]').isVisible(), `${email}: first sign-in shows the authenticator setup`);
  await page.fill('input[name=code]', CODE);
  await page.click('[data-form=code] button[type=submit]');
  await page.waitForURL(`${BASE}/admin/`);
  await page.locator('[data-adm-content]').waitFor({ state: 'visible' });
}

(async () => {
  setupDb();
  const server = spawn('npx', ['astro', 'preview', '--port', String(PORT), '--host', '127.0.0.1'], { cwd: ROOT, stdio: 'ignore' });
  const browser = await chromium.launch();
  const log = [];
  let page;
  const errors = [];
  try {
    for (let i = 0; i < 60; i++) {
      try { await fetch(`${BASE}/admin/sign-in/`); break; } catch { await new Promise((r) => setTimeout(r, 500)); }
    }
    const ctx = await browser.newContext({ acceptDownloads: true });
    page = await ctx.newPage();
    page.on('pageerror', (e) => errors.push(e.message));
    page.on('console', (m) => m.type() === 'error' && !/Failed to load resource/.test(m.text()) && errors.push(m.text()));
    await fakeSupabase(page, log);

    // Signed out → sign-in.
    await page.goto(`${BASE}/admin/contacts/`);
    await page.waitForURL(/\/admin\/sign-in\/\?next=/);
    check(true, 'signed out: an admin page sends you to team sign-in');

    // Wrong password, then the first sign-in with authenticator setup.
    await page.fill('input[name=email]', 'boss@example.com');
    await page.fill('input[name=password]', 'nope');
    await page.click('[data-form=password] button[type=submit]');
    await page.locator('[data-form=password] [data-status][data-tone=error]').waitFor();
    check((await page.textContent('[data-form=password] [data-status]')).includes('don’t match'), 'a wrong password is refused');
    await page.fill('input[name=password]', PASSWORD);
    await page.click('[data-form=password] button[type=submit]');
    await page.locator('[data-enroll]').waitFor({ state: 'visible' });
    check((await page.getAttribute('[data-qr]', 'src')).startsWith('data:image/svg+xml'), 'first sign-in shows a QR code to scan');
    check((await page.textContent('[data-secret]')) === 'JBSWY3DPEHPK3PXP', 'and the key to type instead');
    await page.fill('input[name=code]', '000000');
    await page.click('[data-form=code] button[type=submit]');
    await page.locator('[data-form=code] [data-status][data-tone=error]').waitFor();
    check(true, 'a wrong code is refused');
    await page.fill('input[name=code]', CODE);
    await page.click('[data-form=code] button[type=submit]');
    await page.waitForURL(`${BASE}/admin/contacts/`);
    await page.locator('[data-adm-content]').waitFor({ state: 'visible' });
    check((await page.textContent('[data-adm-who]')).includes('boss@example.com · owner'), 'owner signed in and sent back to the page they wanted');
    check(await page.locator('.adm-nav a', { hasText: 'Team' }).isVisible(), 'the owner sees Team');
    await page.locator('[data-rows] tr[data-id]').first().waitFor();
    await shot(page, 'people');

    // People: search, the XSS probe, a timeline, bulk tag.
    await page.fill('input[name=q]', 'probe');
    await page.click('[data-filters] button[type=submit]');
    await page.locator('[data-rows] tr[data-id]').first().waitFor();
    check((await page.textContent('[data-rows]')).includes('<img src=x'), 'a name with HTML in it shows as plain text');
    check((await page.evaluate(() => window.__xss)) === undefined, 'and runs nothing');
    await page.fill('input[name=q]', 'gia');
    await page.click('[data-filters] button[type=submit]');
    await page.waitForFunction(() => document.querySelector('[data-count]')?.textContent?.startsWith('1 person'));
    await page.click('[data-rows] a[data-open]');
    await page.locator('[data-detail] .adm-timeline').waitFor();
    check((await page.textContent('[data-detail]')).includes('gia@example.com'), 'open a person and see their timeline');
    check((await page.textContent('[data-detail] .adm-timeline')).includes('Email: welcome to the list'), 'the timeline lists the emails we queued');
    await shot(page, 'person');
    await page.goto(`${BASE}/admin/contacts/?id=${sql("select id from contacts where email = 'ask@example.com'")}`);
    await page.locator('[data-detail] .adm-timeline, [data-detail] .adm-muted').first().waitFor();
    page.once('dialog', (d) => d.accept());
    await page.click('[data-detail] button:has-text("Unsubscribe them")');
    await page.waitForFunction(() => document.querySelector('[data-detail]')?.textContent?.includes('No: unsubscribed'));
    check(sql("select source from suppressions where email = 'ask@example.com'") === 'staff', 'the team can unsubscribe someone who asked');
    await page.click('[data-back]');
    await page.fill('input[name=q]', '');
    await page.click('[data-filters] button[type=submit]');
    await page.waitForFunction(() => document.querySelectorAll('[data-rows] tr[data-id]').length > 2);
    const boxes = page.locator('[data-rows] tr[data-id] input[type=checkbox]');
    await boxes.nth(0).check();
    await boxes.nth(1).check();
    page.once('dialog', (d) => d.accept('Rooftop regulars'));
    await page.click('[data-new-tag]');
    await page.waitForFunction(() => document.querySelector('[data-bulk-status]')?.textContent?.includes('created'));
    await page.click('[data-bulk-add]');
    await page.waitForFunction(() => /2 people tagged/.test(document.querySelector('[data-bulk-status]')?.textContent ?? ''));
    check(sql("select count(*) from contact_tags ct join tags t on t.id = ct.tag_id where t.slug = 'rooftop-regulars'") === '2', 'bulk tag two people with a new tag');

    // Export.
    const [dl] = await Promise.all([page.waitForEvent('download'), page.click('.adm-export button >> text=Export everyone (CSV)')]);
    const csv = fs.readFileSync(await dl.path(), 'utf8');
    check(dl.suggestedFilename().startsWith('dsc-contacts-') && csv.startsWith('﻿email,first_name'), 'export everyone downloads a CSV');
    check(csv.includes("\"'=") || !csv.includes('\n='), 'no cell starts a formula');
    check(sql("select count(*) from audit_logs where action = 'export.contacts'") === '1', 'the export is in the audit log');

    // Applications: approve one and get the membership link.
    await page.goto(`${BASE}/admin/applications/`);
    await page.locator('[data-items] .adm-item, [data-items] .adm-empty').first().waitFor();
    const approve = page.locator('[data-items] .adm-item button', { hasText: /^Approve$/ }).first();
    await shot(page, 'applications');
    if (await approve.count()) {
      await approve.click();
      const mail = page.locator('a.adm-btn', { hasText: 'Write to them yourself' }).first();
      await mail.waitFor();
      check((await page.textContent('[data-items]')).includes('We’ve emailed them the membership link'), 'approving emails the membership link automatically');
      check(decodeURIComponent(await mail.getAttribute('href')).includes('https://buy.stripe.com/fZu9AVafng7K5QL5Wj8og02'), 'and offers a written-by-you version too');
      check(Number(sql("select count(*) from communications where template = 'application_approved'")) >= 1, 'the approval email is queued');
    } else {
      check(false, 'there was an application to approve');
    }
    const [dl2] = await Promise.all([page.waitForEvent('download'), page.click('.adm-export button >> text=Export applications (CSV)')]);
    check(!fs.readFileSync(await dl2.path(), 'utf8').split('\r\n')[0].includes('internal_notes'), 'applications export leaves notes out by default');

    // Audit log.
    await page.goto(`${BASE}/admin/audit/`);
    await page.locator('[data-rows] tr').first().waitFor();
    check((await page.textContent('[data-rows]')).includes('export.applications'), 'the audit log shows the latest actions');
    // Club news: a test to yourself; the real send waits for launch.
    await page.goto(`${BASE}/admin/news/`);
    await page.locator('[data-groups] option').first().waitFor({ state: 'attached' });
    check((await page.locator('[data-groups] option').count()) === 11, 'club news: eleven groups to choose from');
    check((await page.textContent('[data-warn]')).includes('test mode'), 'club news says email is in test mode');
    await page.fill('input[name=subject]', 'Spring plans');
    await page.fill('textarea[name=body]', 'Hello,\n\nNews soon.');
    await shot(page, 'news');
    const tests = Number(sql("select count(*) from communications where template = 'broadcast' and to_email = 'boss@example.com'"));
    await page.click('[data-test]');
    await page.waitForFunction(() => document.querySelector('[data-status]')?.textContent?.includes('Test queued'));
    check(Number(sql("select count(*) from communications where template = 'broadcast' and to_email = 'boss@example.com'")) === tests + 1, 'a test goes to your own email');
    page.once('dialog', (d) => d.accept());
    await page.click('[data-send]');
    await page.waitForFunction(() => document.querySelector('[data-status]')?.dataset.tone === 'error');
    check((await page.textContent('[data-status]')).includes('once the site is live'), 'the real send waits for launch');

    await page.click('[data-adm-signout]');
    await page.waitForURL(`${BASE}/admin/sign-in/`);
    check(true, 'sign out');

    // CRM manager: no exports, audit log or team.
    await signIn(page, 'crm@example.com');
    await shot(page, 'overview-crm');
    const nav = await page.textContent('.adm-nav');
    check(!nav.includes('Audit') && !nav.includes('Team') && !nav.includes('Club news') && nav.includes('People'), 'CRM manager: no Audit log, Club news or Team in the menu');
    await page.goto(`${BASE}/admin/contacts/`);
    await page.locator('[data-rows] tr').first().waitFor();
    check((await page.locator('.adm-export').count()) === 0, 'CRM manager: no export buttons');
    await page.goto(`${BASE}/admin/audit/`);
    await page.locator('[data-adm-loading]').waitFor();
    await page.waitForFunction(() => document.querySelector('[data-adm-loading]')?.textContent?.includes('isn’t part of your role'));
    check(true, 'CRM manager: the audit page says it is not part of their role');
    await page.click('[data-adm-signout]');
    await page.waitForURL(`${BASE}/admin/sign-in/`);

    // Door staff on a phone: the door list and check-in only.
    await page.setViewportSize({ width: 320, height: 640 });
    await signIn(page, 'door@example.com');
    check(!(await page.textContent('.adm-nav')).includes('People'), 'door staff: no People in the menu');
    await shot(page, 'door-overview-320');
    await page.goto(`${BASE}/admin/events/`);
    const pia = page.locator('[data-door] li', { hasText: 'Pia' });
    await pia.waitFor();
    check((await pia.textContent()).includes('VIP'), 'door list shows the VIP guest');
    await shot(page, 'door-list-320');
    check(!(await page.textContent('[data-door]')).includes('@'), 'door list shows no email addresses');
    await pia.locator('button', { hasText: 'Check in' }).click();
    await pia.locator('button', { hasText: 'Undo' }).waitFor();
    check(sql("select count(*) from registrations g join contacts c on c.id = g.contact_id where c.email = 'pia@example.com' and g.checked_in_at is not null") === '1', 'check-in is saved');
    check((await page.evaluate(() => document.documentElement.scrollWidth)) <= 320, 'no sideways scrolling at 320px');
    check((await page.locator('[data-requests]').count()) === 0, 'door staff do not see requests');

    // Email preferences, from the link in an email (on a phone).
    await fakeFunctions(page);
    const { makeToken } = await import('../../supabase/functions/_shared/token.js');
    const t = await makeToken(sql("select id from contacts where email = 'pref@example.com'"), UNSUB_SECRET);
    await page.goto(`${BASE}/preferences/?t=${t}`);
    await page.waitForFunction(() => document.querySelector('[data-prefs-status]')?.textContent?.includes('gets Desert Social Club news'));
    check((await page.textContent('[data-prefs-status]')).includes('p•••@example.com'), 'preferences: shows a masked address');
    check(!page.url().includes('t='), 'preferences: the link’s token leaves the address bar');
    check(await page.locator('[data-prefs-unsubscribe]').isVisible() && !(await page.locator('[data-prefs-resubscribe]').isVisible()), 'preferences: only the button that applies is shown');
    await shot(page, 'preferences-320');
    await page.click('[data-prefs-unsubscribe]');
    await page.waitForFunction(() => document.querySelector('[data-prefs-status]')?.textContent?.startsWith('Done.'));
    check(sql("select reason || '/' || source from suppressions where email = 'pref@example.com'") === 'unsubscribed/link', 'preferences: unsubscribe works');
    check(await page.locator('[data-prefs-consent]').isVisible(), 'preferences: subscribing again shows what they agree to');
    await page.click('[data-prefs-resubscribe]');
    await page.waitForFunction(() => document.querySelector('[data-prefs-status]')?.textContent?.startsWith('Welcome back.'));
    check(sql("select count(*) from suppressions where email = 'pref@example.com'") === '0' && sql("select text_version from consents k join contacts c on c.id = k.contact_id where c.email = 'pref@example.com' and k.granted order by k.created_at desc limit 1") === '2026-12-08', 'preferences: subscribe again, with the wording version');
    check((await page.evaluate(() => document.documentElement.scrollWidth)) <= 320, 'preferences: no sideways scrolling at 320px');
    await page.goto(`${BASE}/preferences/?t=${t.slice(0, -2)}xx`);
    await page.waitForFunction(() => document.querySelector('[data-prefs-status]')?.textContent?.includes('doesn’t work'));
    check(true, 'preferences: a damaged link is refused');

    // Password reset, from the link in the email (on the club's own domain).
    await page.goto(`${BASE}/admin/reset/?token_hash=good-reset&type=recovery`);
    await page.locator('[data-form=code]').waitFor({ state: 'visible' });
    check(!page.url().includes('token_hash'), 'reset: the link’s token leaves the address bar');
    await page.fill('[data-form=code] input[name=code]', CODE);
    await page.click('[data-form=code] button[type=submit]');
    await page.locator('[data-form=password]').waitFor({ state: 'visible' });
    check(true, 'reset: someone with an authenticator enters its code first');
    await page.fill('[data-form=password] input[name=password]', 'a brand new long password');
    await page.fill('[data-form=password] input[name=again]', 'a brand new long password');
    await page.click('[data-form=password] button[type=submit]');
    await page.waitForURL(`${BASE}/admin/`);
    check(true, 'reset: the new password is saved and the admin opens');
    await page.goto(`${BASE}/admin/reset/?token_hash=used-already&type=recovery`);
    await page.locator('[data-reset-expired]').waitFor({ state: 'visible' });
    check(true, 'reset: a used or expired link says so, even when someone is already signed in');

    // A11Y=1: accessibility of the signed-in admin pages (phase 8), as the owner.
    if (process.env.A11Y) {
      const { axe } = require('./axe.cjs');
      for (const p of ['/admin/', '/admin/contacts/', '/admin/applications/', '/admin/events/', '/admin/partners/',
                       '/admin/messages/', '/admin/news/', '/admin/team/', '/admin/audit/']) {
        for (const width of [320, 1280]) {
          await page.setViewportSize({ width, height: 900 });
          await page.goto(`${BASE}${p}`);
          await page.locator('[data-adm-content]').waitFor({ state: 'visible' });
          await page.waitForLoadState('networkidle');
          const problems = await axe(page);
          check(problems.length === 0, `a11y ${p} at ${width}px${problems.length ? ': ' + problems.join(' | ') : ''}`);
        }
      }
      await page.setViewportSize({ width: 1280, height: 900 });
    }

    check(errors.length === 0, `no script errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
    check(log.length === 0, `no unexpected auth calls${log.length ? ': ' + log.join(' | ') : ''}`);
  } catch (e) {
    console.error(e.message.split('\n')[0]);
    if (page) console.error('page:', page.url(), '|', await page.textContent('[data-adm-loading]').catch(() => ''), '| errors:', errors.join(' | '), '| auth:', log.join(' | '));
    failures++;
  } finally {
    await browser.close();
    server.kill();
    if (!process.env.KEEP_DB) execFileSync('dropdb', ['--if-exists', DB]);
  }
  console.log(failures ? `${failures} admin check(s) failed.` : 'All admin end-to-end checks passed.');
  process.exit(failures ? 1 : 0);
})();
