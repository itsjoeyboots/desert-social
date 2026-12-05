// Desert Social: create (or find) everything we sell in Stripe, then write
// the Payment Link URLs into src/data/payments.ts.
//
//   STRIPE_API_KEY=rk_test_... node stripe/setup.mjs
//
// The key decides the mode: a test key builds test links, a live key builds
// live links. Safe to run again: anything that already exists is reused
// (matched by metadata.ds_key), so nothing is duplicated.
// Plain Node 18+, no packages.

import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

// ── Settings ────────────────────────────────────────────────────────────────

const SITE = 'https://desertsocialaz.com';

// Leave false until Desert Social is registered for Arizona TPT and the
// registration is added in Stripe (Tax → Registrations). Prices already
// include tax, so turning this on never changes what people pay.
const COLLECT_TAX = false;

// Provisional tax codes from Stripe's list (docs.stripe.com/tax/tax-codes).
// Confirm them with your accountant before turning tax on.
// Stripe's admission codes (txcd_5001…) can't be set on products yet, so
// tickets use General services for now.
const TAX = {
  admission: 'txcd_20030000', // General services (admission codes not allowed on products yet)
  membership: 'txcd_20030000', // General services
  advertising: 'txcd_20060002', // Advertising services
};

// Everything for sale. `key` is how the script finds it again next time.
export const catalog = [
  { key: 'ticket-ga', name: 'Sunset Social: General admission', amount: 39, tax: TAX.admission,
    link: { cap: 60, thanks: 'ga' } },
  { key: 'ticket-vip', name: 'Sunset Social: VIP Sunset Experience', amount: 79, tax: TAX.admission,
    link: { cap: 15, thanks: 'vip' } },
  { key: 'membership-founding', name: 'Desert Social Founding Membership', amount: 199, yearly: true,
    tax: TAX.membership, link: { cap: 50, thanks: 'membership' } },
  { key: 'sponsor-community', name: 'Community Sponsor', amount: 250, tax: TAX.advertising },
  { key: 'sponsor-event', name: 'Event Sponsor', amount: 500, tax: TAX.advertising },
  { key: 'sponsor-presenting', name: 'Presenting Sponsor', amount: 1000, tax: TAX.advertising },
  { key: 'sponsor-founding', name: 'Founding Partner', amount: 2500, tax: TAX.advertising },
];

// ── Stripe API (form-encoded, like Stripe's own SDKs) ──────────────────────

const API_VERSION = '2026-11-18.endive';

function encode(obj, prefix = '', out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(obj)) {
    if (v === undefined || v === null) continue;
    const key = prefix ? `${prefix}[${k}]` : k;
    if (typeof v === 'object') encode(v, key, out);
    else out.append(key, String(v));
  }
  return out;
}

export async function stripe(method, path, params) {
  const key = process.env.STRIPE_API_KEY;
  if (!key) throw new Error('Set STRIPE_API_KEY (a restricted key, rk_test_… or rk_live_…).');
  let url = `https://api.stripe.com/v1/${path}`;
  const init = {
    method,
    headers: { Authorization: `Bearer ${key}`, 'Stripe-Version': API_VERSION },
  };
  if (params && method === 'GET') url += `?${encode(params)}`;
  else if (params) {
    init.headers['Content-Type'] = 'application/x-www-form-urlencoded';
    init.body = encode(params);
  }
  const res = await fetch(url, init);
  const body = await res.json();
  if (!res.ok) throw new Error(`${method} ${path}: ${body.error?.message ?? res.status}`);
  return body;
}

export async function listAll(path, params = {}) {
  const items = [];
  let starting_after;
  for (;;) {
    const page = await stripe('GET', path, { limit: 100, ...params, starting_after });
    items.push(...page.data);
    if (!page.has_more) return items;
    starting_after = page.data.at(-1).id;
  }
}

// ── Build ───────────────────────────────────────────────────────────────────

async function ensureProduct(item, existing) {
  const found = existing.find((p) => p.metadata?.ds_key === item.key);
  if (found) {
    if (found.tax_code !== item.tax || found.name !== item.name || !found.active) {
      return stripe('POST', `products/${found.id}`, { name: item.name, tax_code: item.tax, active: true });
    }
    return found;
  }
  return stripe('POST', 'products', { name: item.name, tax_code: item.tax, metadata: { ds_key: item.key } });
}

async function ensurePrice(item, product) {
  const cents = Math.round(item.amount * 100);
  const prices = await listAll('prices', { product: product.id, active: true });
  const match = prices.find(
    (p) =>
      p.unit_amount === cents &&
      p.currency === 'usd' &&
      p.tax_behavior === 'inclusive' &&
      (item.yearly ? p.recurring?.interval === 'year' : !p.recurring),
  );
  if (match) return match;
  // A changed amount gets a new price; the old one is archived so it can't be reused.
  for (const old of prices) await stripe('POST', `prices/${old.id}`, { active: false });
  return stripe('POST', 'prices', {
    product: product.id,
    currency: 'usd',
    unit_amount: cents,
    tax_behavior: 'inclusive',
    recurring: item.yearly ? { interval: 'year' } : undefined,
    metadata: { ds_key: item.key },
  });
}

async function ensureLink(item, price, existing) {
  const found = existing.find((l) => l.metadata?.ds_key === item.key && l.active);
  const priceOf = (l) => l.line_items?.data?.[0]?.price?.id;
  if (found && priceOf(found) === price.id) return found;
  if (found) await stripe('POST', `payment_links/${found.id}`, { active: false });
  return stripe('POST', 'payment_links', {
    line_items: { 0: { price: price.id, quantity: 1 } },
    // One ticket or membership per checkout keeps the caps exact.
    restrictions: { completed_sessions: { limit: item.link.cap } },
    phone_number_collection: { enabled: true },
    name_collection: { individual: { enabled: true } },
    customer_creation: item.yearly ? undefined : 'always',
    automatic_tax: { enabled: COLLECT_TAX },
    after_completion: { type: 'redirect', redirect: { url: `${SITE}/thanks/?for=${item.link.thanks}` } },
    metadata: { ds_key: item.key },
  });
}

// Lets members cancel themselves: a sign-in page where they enter their email.
async function ensurePortal() {
  const configs = await listAll('billing_portal/configurations');
  const found = configs.find((c) => c.metadata?.ds_key === 'members' && c.active);
  if (found) return found;
  return stripe('POST', 'billing_portal/configurations', {
    business_profile: { headline: 'Desert Social membership' },
    features: {
      subscription_cancel: { enabled: true, mode: 'at_period_end' },
      payment_method_update: { enabled: true },
      invoice_history: { enabled: true },
    },
    login_page: { enabled: true },
    metadata: { ds_key: 'members' },
  });
}

function writePayments(links, portal, livemode) {
  const file = fileURLToPath(new URL('../src/data/payments.ts', import.meta.url));
  const q = (v) => (v ? `'${v}'` : 'null');
  const out = `// Written by stripe/setup.mjs. Re-run it instead of editing by hand.
// ${livemode ? 'LIVE' : 'TEST'} mode links. The site only shows live links;
// preview builds (PUBLIC_SHOW_ALL=1) also show test links.
// Payments, receipts and the attendee list live in the Stripe dashboard.

export const payments = {
  livemode: ${livemode},
  tickets: {
    ga: ${q(links['ticket-ga'])} as string | null, // General admission $39, capped at 60
    vip: ${q(links['ticket-vip'])} as string | null, // VIP Sunset Experience $79, capped at 15
  },
  // Emailed to accepted applicants only; never shown on the site.
  membership: ${q(links['membership-founding'])} as string | null, // Founding membership $199/year, capped at 50
  // Members manage or cancel their membership here (they sign in with their email).
  portal: ${q(portal)} as string | null,
};
`;
  writeFileSync(file, out);
  return file;
}

async function main() {
  const balance = await stripe('GET', 'balance');
  const livemode = balance.livemode;
  console.log(`Stripe ${livemode ? 'LIVE' : 'TEST'} mode. Tax collection: ${COLLECT_TAX ? 'on' : 'off'}.\n`);

  const products = await listAll('products');
  const paymentLinks = await listAll('payment_links', { expand: ['data.line_items'] });
  const links = {};
  for (const item of catalog) {
    const product = await ensureProduct(item, products);
    const price = await ensurePrice(item, product);
    let line = `${item.name.padEnd(40)} $${String(item.amount).padStart(5)}  ${price.id}`;
    if (item.link) {
      const link = await ensureLink(item, price, paymentLinks);
      links[item.key] = link.url;
      line += `\n${''.padEnd(40)}        ${link.url}`;
    }
    console.log(line);
  }

  let portal = null;
  try {
    portal = (await ensurePortal()).login_page.url;
    console.log(`\nMember self-service (cancel, update card): ${portal}`);
  } catch (e) {
    console.log(`\nMember portal not set up: ${e.message}`);
  }

  const file = writePayments(links, portal, livemode);
  console.log(`\nWrote ${file}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main().catch((e) => {
    console.error(e.message);
    process.exit(1);
  });
}
