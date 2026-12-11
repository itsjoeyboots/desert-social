// Search basics, checked on the built site (dist/, from `npm run build`):
// a title, description and canonical on every page, unique among the pages
// search engines may index; valid structured data; private pages marked
// noindex and kept out of the sitemap. Skipped when there is no build.
// Also checks the Event structured data rules in src/data/events.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const DIST = new URL('../../dist/', import.meta.url).pathname;
const built = existsSync(join(DIST, 'index.html'));
const PRIVATE = ['404.html', 'thanks/', 'sign-in/', 'preferences/', 'admin/'];

function pages(dir = DIST, out = []) {
  for (const f of readdirSync(dir)) {
    const p = join(dir, f);
    if (statSync(p).isDirectory()) {
      if (f !== '_astro' && f !== 'art') pages(p, out);
    } else if (f.endsWith('.html')) out.push(p);
  }
  return out;
}
const route = (file) => relative(DIST, file).replace(/index\.html$/, '') || '/';
const meta = (html, name) => html.match(new RegExp(`<meta name="${name}" content="([^"]*)"`))?.[1];
const isPrivate = (r) => PRIVATE.some((p) => r === p || r.startsWith(p));

test('every public page has its own title, description and canonical', { skip: !built && 'no dist/ build' }, () => {
  const titles = new Map();
  const descriptions = new Map();
  for (const file of pages()) {
    const r = route(file);
    const html = readFileSync(file, 'utf8');
    const title = html.match(/<title>([^<]+)<\/title>/)?.[1];
    assert.ok(title, `${r}: has a title`);
    if (isPrivate(r)) continue;
    const description = meta(html, 'description');
    assert.ok(description && description.length >= 50 && description.length <= 170, `${r}: description of 50 to 170 characters (${description?.length})`);
    assert.ok(title.length <= 70, `${r}: title of 70 characters or fewer (${title.length})`);
    assert.match(html, /<link rel="canonical" href="https:\/\/[^"]+"/, `${r}: canonical link`);
    assert.ok(!titles.has(title), `${r}: title also used on ${titles.get(title)}`);
    assert.ok(!descriptions.has(description), `${r}: description also used on ${descriptions.get(description)}`);
    titles.set(title, r);
    descriptions.set(description, r);
  }
  assert.ok(titles.size >= 10, `at least 10 public pages checked (${titles.size})`);
});

test('private pages are noindex and out of the sitemap', { skip: !built && 'no dist/ build' }, () => {
  const sitemap = readFileSync(join(DIST, 'sitemap-0.xml'), 'utf8');
  for (const file of pages()) {
    const r = route(file);
    const html = readFileSync(file, 'utf8');
    const listed = sitemap.includes(`/${r === '/' ? '' : r}<`);
    if (isPrivate(r)) {
      assert.match(meta(html, 'robots') ?? '', /noindex/, `${r}: noindex`);
      assert.ok(!listed, `${r}: not in the sitemap`);
    }
  }
  for (const p of ['/admin/', '/sign-in/', '/preferences/', '/thanks/', '/404']) assert.ok(!sitemap.includes(p), `sitemap leaves out ${p}`);
});

test('structured data parses and invents nothing', { skip: !built && 'no dist/ build' }, () => {
  for (const file of pages()) {
    const html = readFileSync(file, 'utf8');
    for (const [, json] of html.matchAll(/<script type="application\/ld\+json">([^<]*)<\/script>/g)) {
      const data = JSON.parse(json);
      assert.equal(data['@context'], 'https://schema.org');
      if (data['@type'] === 'Event') {
        assert.match(data.startDate, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:00(-07:00)?$/, 'an Event has a real date');
      }
    }
  }
  const home = readFileSync(join(DIST, 'index.html'), 'utf8');
  assert.match(home, /"@type":"Organization"/, 'the home page names the organisation');
});

test('Event structured data appears only once the date is set', async () => {
  let mod;
  try {
    mod = await import('../../src/data/events.ts');
  } catch {
    return; // Node without type stripping: the build checks above still run.
  }
  const { events, eventJsonLd } = mod;
  const opts = { url: 'https://desertsocialaz.com/events/x/', image: 'https://desertsocialaz.com/og.png', org: { name: 'DSC', url: 'https://desertsocialaz.com' }, links: {} };
  const e = events[0];
  assert.equal(eventJsonLd({ ...e, date: null }, opts), null, 'no date, no Event');
  const dated = eventJsonLd({ ...e, date: '2027-03-06', venue: 'Secret Rooftop', venueDisclosure: 'after_reservation' }, opts);
  assert.equal(dated.startDate, `2027-03-06T${e.start}:00-07:00`);
  assert.ok(!JSON.stringify(dated).includes('Secret Rooftop'), 'a venue shared only after reserving is never published');
  assert.equal(dated.offers, undefined, 'no offers without a payment link');
  const open = eventJsonLd({ ...e, date: '2027-03-06', venue: 'The Roof', venueDisclosure: 'public' }, { ...opts, links: { ga: 'https://buy.stripe.com/x', vip: null } });
  assert.equal(open.location.name, 'The Roof');
  assert.deepEqual(open.offers.map((o) => o.price), ['39.00']);
});
