// Visit counting in a real browser (migration 009, src/scripts/track.ts).
//
// Opens the production build (`npm run build`, dist/) as if it were on
// desertsocialaz.com, without touching the internet: Playwright answers every
// request to the domain from dist/, and catches the calls to track_event.
// Checks what is sent, and that nothing is stored in the browser.
//
// Needs Playwright with Chromium. Run: node tests/e2e/track.cjs
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '../..');
const DIST = path.join(ROOT, 'dist');
const SITE = 'https://desertsocialaz.com';
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.svg': 'image/svg+xml',
  '.png': 'image/png', '.webp': 'image/webp', '.woff2': 'font/woff2' };

let failures = 0;
function check(ok, text) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${text}`);
  if (!ok) failures++;
}

async function open(browser, opts = {}) {
  const ctx = await browser.newContext(opts);
  const sent = [];
  await ctx.route(`${SITE}/**`, (route) => {
    let p = new URL(route.request().url()).pathname;
    if (p.endsWith('/')) p += 'index.html';
    const file = path.join(DIST, path.normalize(p));
    if (!file.startsWith(DIST) || !fs.existsSync(file)) return route.fulfill({ status: 404, body: '' });
    return route.fulfill({ status: 200, contentType: types[path.extname(file)] || 'application/octet-stream', body: fs.readFileSync(file) });
  });
  await ctx.route('**/rest/v1/rpc/track_event', (route) => {
    sent.push({ body: JSON.parse(route.request().postData() || '{}'), headers: route.request().headers() });
    return route.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: '{"ok":true}' });
  });
  await ctx.route(/supabase\.co\/(?!rest\/v1\/rpc\/track_event)/, (route) => route.abort());
  return { ctx, sent, page: await ctx.newPage() };
}

(async () => {
  const browser = await chromium.launch();
  try {
    const { ctx, sent, page } = await open(browser);
    await page.goto(`${SITE}/membership/?utm_source=Instagram&utm_campaign=launch&email=jo@example.com#apply`, { waitUntil: 'load', referer: 'https://l.instagram.com/' });
    await page.waitForTimeout(500);
    const view = sent.find((s) => s.body.name === 'page_viewed');
    check(Boolean(view), 'a page view is sent');
    check(view?.body.page === '/membership/', 'with the path only, no query string');
    check(view?.body.source === 'instagram', 'and the campaign tag');
    check(view?.body.props?.ref === 'l.instagram.com', 'and the referring site');
    check(!JSON.stringify(sent).includes('jo@example.com'), 'never anything from the address bar beyond that');

    const before = sent.length;
    const form = page.locator('form[data-form="membership"]');
    await form.locator('[data-field] input[type=email]').first().fill('someone@example.com');
    await form.locator('[data-field] input[type=text]').first().fill('Someone');
    await page.waitForTimeout(300);
    const started = sent.slice(before).filter((s) => s.body.name === 'membership_application_started');
    check(started.length === 1, 'starting the application is counted once');
    check(!JSON.stringify(sent).includes('someone@example.com'), 'without anything typed into the form');

    check((await ctx.cookies()).length === 0, 'no cookies');
    const storage = await page.evaluate(() => ({ local: Object.keys(localStorage), session: Object.keys(sessionStorage) }));
    check(storage.local.length === 0, 'nothing in localStorage');
    check(storage.session.every((k) => k === 'dsc-utm'), 'nothing in sessionStorage but the existing campaign tag for form attribution');
    await ctx.close();

    const gpc = await open(browser, { extraHTTPHeaders: { 'Sec-GPC': '1' } });
    await gpc.page.addInitScript(() => Object.defineProperty(navigator, 'globalPrivacyControl', { get: () => true }));
    await gpc.page.goto(`${SITE}/`, { waitUntil: 'load' });
    await gpc.page.waitForTimeout(500);
    check(gpc.sent.length === 0, 'nothing is counted when the browser sends Global Privacy Control');
    await gpc.ctx.close();
  } catch (e) {
    console.error(e.message.split('\n')[0]);
    failures++;
  } finally {
    await browser.close();
  }
  console.log(failures ? `${failures} tracking check(s) failed.` : 'All tracking checks passed.');
  process.exit(failures ? 1 : 0);
})();
