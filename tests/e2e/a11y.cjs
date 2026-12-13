// Accessibility and keyboard checks in a real browser (phase 8).
//
// - Serves a preview build (PUBLIC_SHOW_ALL=1, so the event page exists) from
//   $DIST (default dist/) on a local port. Build it first:
//     PUBLIC_SHOW_ALL=1 npm run build
// - Runs axe-core on every public page and the team sign-in and reset pages
//   at 320px and 1280px wide: no serious or critical problems allowed.
// - Keyboard pass on the home page: the skip link comes first, every stop
//   shows a visible focus ring, the menu opens and closes with the keyboard.
// - No sideways scrolling at 320px.
// The signed-in admin pages are checked by `A11Y=1 node tests/e2e/admin.cjs`.
//
// Needs Playwright with Chromium. Run: node tests/e2e/a11y.cjs
// SHOTS=dir saves a screenshot of each page at 320, 390 and 1280 wide.
const { chromium } = require('playwright');
const http = require('http');
const fs = require('fs');
const path = require('path');
const { axe } = require('./axe.cjs');

const ROOT = path.resolve(__dirname, '../..');
const DIST = path.resolve(ROOT, process.env.DIST || 'dist');
const PORT = Number(process.env.PORT || 4341);
const BASE = `http://127.0.0.1:${PORT}`;

const PAGES = [
  '/', '/experiences/', '/events/sunset-social/', '/membership/', '/partners/', '/about/', '/contact/',
  '/privacy/', '/terms/', '/refunds/', '/standards/', '/accessibility/', '/preferences/', '/sign-in/',
  '/thanks/', '/404.html', '/admin/sign-in/', '/admin/reset/',
];
const WIDTHS = [320, 1280];

const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.svg': 'image/svg+xml',
  '.png': 'image/png', '.webp': 'image/webp', '.woff2': 'font/woff2', '.xml': 'application/xml', '.txt': 'text/plain', '.webmanifest': 'application/manifest+json' };
function serve() {
  return http.createServer((req, res) => {
    let p = decodeURIComponent(new URL(req.url, BASE).pathname);
    if (p.endsWith('/')) p += 'index.html';
    const file = path.join(DIST, path.normalize(p));
    if (!file.startsWith(DIST) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) {
      res.writeHead(404, { 'content-type': 'text/html' });
      return res.end(fs.readFileSync(path.join(DIST, '404.html')));
    }
    res.writeHead(200, { 'content-type': types[path.extname(file)] || 'application/octet-stream' });
    fs.createReadStream(file).pipe(res);
  }).listen(PORT, '127.0.0.1');
}

let failures = 0;
function check(ok, text) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${text}`);
  if (!ok) failures++;
}

(async () => {
  if (!fs.existsSync(path.join(DIST, 'events/sunset-social/index.html'))) {
    console.error(`${DIST} has no event page. Build the preview first: PUBLIC_SHOW_ALL=1 npm run build`);
    process.exit(1);
  }
  const server = serve();
  const browser = await chromium.launch();
  try {
    const ctx = await browser.newContext({ reducedMotion: 'reduce' });
    // Nothing leaves the machine: forms and counting are not part of this test.
    await ctx.route(/^https:\/\/(?!127\.0\.0\.1)/, (route) => route.abort());
    const page = await ctx.newPage();
    if (process.env.SHOTS) fs.mkdirSync(process.env.SHOTS, { recursive: true });

    for (const p of PAGES) {
      for (const width of WIDTHS) {
        await page.setViewportSize({ width, height: 900 });
        await page.goto(BASE + p, { waitUntil: 'load' });
        // Show everything that animates in on scroll before checking it.
        await page.evaluate(() => document.querySelectorAll('[data-reveal]').forEach((el) => el.classList.add('is-in')));
        const problems = await axe(page);
        check(problems.length === 0, `${p} at ${width}px: no serious or critical problems${problems.length ? ': ' + problems.join(' | ') : ''}`);
        if (width === 320) {
          const wide = await page.evaluate(() => document.documentElement.scrollWidth);
          check(wide <= 320, `${p} at 320px: no sideways scrolling (${wide}px)`);
          // Clipped overflow doesn't scroll, so also check the header's controls are fully on screen.
          const off = await page.evaluate(() =>
            [...document.querySelectorAll('header a, header button')]
              .filter((el) => el.getClientRects().length && el.getBoundingClientRect().right > document.documentElement.clientWidth + 0.5)
              .map((el) => el.textContent.trim() || el.className),
          );
          check(off.length === 0, `${p} at 320px: header controls fully on screen${off.length ? ': ' + off.join(', ') : ''}`);
        }
      }
      if (process.env.SHOTS) {
        for (const width of [320, 390, 1280]) {
          await page.setViewportSize({ width, height: 900 });
          await page.goto(BASE + p, { waitUntil: 'load' });
          await page.evaluate(() => document.querySelectorAll('[data-reveal]').forEach((el) => el.classList.add('is-in')));
          const name = (p.replace(/\/|\.html/g, '-').replace(/^-|-$/g, '') || 'home') + `-${width}.png`;
          await page.screenshot({ path: path.join(process.env.SHOTS, name), fullPage: true });
        }
      }
    }

    // ── Keyboard pass on the home page ──
    await page.setViewportSize({ width: 1280, height: 900 });
    await page.goto(BASE + '/', { waitUntil: 'load' });
    await page.keyboard.press('Tab');
    check(await page.evaluate(() => document.activeElement?.classList.contains('skip')), 'keyboard: the skip link is the first stop');
    await page.keyboard.press('Enter');
    check(await page.evaluate(() => document.activeElement?.id === 'main'), 'keyboard: the skip link moves focus to the content');
    const invisible = [];
    for (let i = 0; i < 60; i++) {
      await page.keyboard.press('Tab');
      const info = await page.evaluate(() => {
        const el = document.activeElement;
        if (!el || el === document.body) return null;
        const s = getComputedStyle(el);
        const ring = (s.outlineStyle !== 'none' && parseFloat(s.outlineWidth) > 0) || s.boxShadow !== 'none';
        return { ring, what: el.tagName.toLowerCase() + (el.textContent ? ` "${el.textContent.trim().slice(0, 30)}"` : '') };
      });
      if (info && !info.ring) invisible.push(info.what);
    }
    check(invisible.length === 0, `keyboard: every stop shows a focus ring${invisible.length ? ': missing on ' + invisible.join(', ') : ''}`);

    await page.setViewportSize({ width: 390, height: 800 });
    await page.goto(BASE + '/', { waitUntil: 'load' });
    const toggle = page.locator('[data-menu-toggle]');
    await toggle.focus();
    await page.keyboard.press('Enter');
    check((await toggle.getAttribute('aria-expanded')) === 'true', 'keyboard: Enter opens the phone menu');
    check(await page.evaluate(() => Boolean(document.activeElement?.closest('[data-menu]'))), 'keyboard: focus moves into the menu');
    await page.keyboard.press('Escape');
    check((await toggle.getAttribute('aria-expanded')) === 'false', 'keyboard: Escape closes it');
    check(await page.evaluate(() => document.activeElement?.hasAttribute('data-menu-toggle')), 'keyboard: and focus returns to the menu button');
  } catch (e) {
    console.error(e.message.split('\n')[0]);
    failures++;
  } finally {
    await browser.close();
    server.close();
  }
  console.log(failures ? `${failures} accessibility check(s) failed.` : 'All accessibility checks passed.');
  process.exit(failures ? 1 : 0);
})();
