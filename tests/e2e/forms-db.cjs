// Fills every form on a preview build (PUBLIC_SHOW_ALL=1, served at $BASE),
// sends the real request body to a migrated local database ($DB, see
// tests/db/run.sh for the setup) as the public role, and checks the page shows
// the success message. Needs Playwright and psql. Not part of CI yet.
const { chromium } = require('playwright');
const { execFileSync } = require('child_process');
const DB = process.env.DB || 'dsc_e2e';
const BASE = process.env.BASE || 'http://localhost:4329';
const call = (body) => execFileSync('psql', ['-X', '-At', '-d', DB, '-v', `body=${body}`, '-f', '-'], {
  input: `select set_config('request.headers', '{"x-forwarded-for":"10.20.0.${Math.floor(Math.random() * 250)}"}', false);
set role anon;
select public.submit_form_v2(b->>'form_name', b->'payload', b->>'nickname', (b->>'elapsed_ms')::int, b->>'page', b->>'source', b->'utm', b->>'consent_version', b->>'idempotency_key') from (select :'body'::jsonb b) x;`,
}).toString().trim().split('\n').pop();
const sample = { first_name: 'Test', last_name: 'Person', city: 'Gilbert', company: 'Test Co', occupation: 'Engineer', instagram: '@test', website: 'https://example.com' };
const pages = [
  ['/?utm_source=ig&utm_campaign=launch', 'waitlist'],
  ['/membership/', 'membership'],
  ['/partners/', 'sponsor'],
  ['/contact/', 'contact'],
  ['/events/sunset-social/', 'rsvp'],
];
(async () => {
  const b = await chromium.launch();
  let fail = 0;
  for (const [path, kind] of pages) {
    const p = await b.newPage();
    let sent = null;
    let answer = null;
    await p.route('**/rest/v1/rpc/submit_form_v2', async (route) => {
      sent = JSON.parse(route.request().postData());
      answer = call(route.request().postData());
      await route.fulfill({ status: 200, contentType: 'application/json', body: answer });
    });
    await p.goto(BASE + path, { waitUntil: 'networkidle' });
    const form = p.locator(`form[data-form="${kind}"]`).first();
    const email = `${kind}-${Date.now()}@example.com`;
    for (const el of await form.locator('[data-field] input, [data-field] select, [data-field] textarea, input[type=checkbox]').all()) {
      const type = (await el.getAttribute('type')) || (await el.evaluate((e) => e.tagName.toLowerCase()));
      const name = await el.getAttribute('name');
      if (type === 'hidden' || name === 'nickname') continue;
      if (type === 'checkbox') { await el.check({ force: true }); continue; }
      if (type === 'select') { const v = await el.locator('option').nth(1).getAttribute('value'); await el.selectOption(v); continue; }
      if (type === 'email') { await el.fill(email); continue; }
      if (type === 'tel') { await el.fill('480 555 0199'); continue; }
      if (type === 'textarea') { await el.fill('A couple of sentences about why this matters to me, written by a test.'); continue; }
      await el.fill(sample[name] ?? 'Something');
    }
    await p.waitForTimeout(3100);
    await form.locator('[data-submit]').click();
    const done = form.locator('xpath=ancestor::*[@data-form-shell]').locator('[data-done]');
    let ok = true;
    try { await done.waitFor({ state: 'visible', timeout: 8000 }); } catch { ok = false; }
    console.log(`${ok ? 'ok  ' : 'FAIL'} ${path} → ${kind}: source=${sent?.source} answer=${answer} payload keys=${sent && Object.keys(sent.payload).join(',')} utm=${JSON.stringify(sent?.utm)}`);
    if (!ok) fail++;
    await p.close();
  }
  await b.close();
  process.exit(fail ? 1 : 0);
})();
