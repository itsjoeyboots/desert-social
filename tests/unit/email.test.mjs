// Email code shared by the Edge Functions (supabase/functions/_shared).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { makeToken, readToken } from '../../supabase/functions/_shared/token.js';
import { signSvix, verifySvix } from '../../supabase/functions/_shared/svix.js';
import { render, renderAuth, TEMPLATE_NAMES, AUTH_ACTIONS } from '../../supabase/functions/_shared/email.js';
import { runWorker, buildMessage } from '../../supabase/functions/_shared/worker.js';
import { unsubscribeHandler, deliveryHandler, authEmailHandler } from '../../supabase/functions/_shared/handlers.js';

const SECRET = 'unsub-test-secret';
const ID = '3f2c8a8e-1b2c-4d5e-8f90-123456789abc';
const settings = { from: 'Desert Social Club <info@desertsocialaz.com>', reply_to: 'info@desertsocialaz.com', site_url: 'https://desertsocialaz.com', postal_address: 'PO Box 1, Gilbert, AZ 85234' };
const links = { preferences: 'https://desertsocialaz.com/preferences/?t=abc', oneClick: 'https://x.supabase.co/functions/v1/unsubscribe?t=abc' };
const event = { title: 'Sunset Social', when: 'Saturday, March 14 at 6:00 PM–9:00 PM', area: 'Gilbert', venue: 'Rooftop 9', path: '/events/sunset-social/' };
const samples = {
  waitlist_welcome: {},
  application_received: {},
  application_approved: { membership_link: 'https://buy.stripe.com/test' },
  application_declined: {},
  sponsor_received: { organization: 'Mesa Motors' },
  request_invited: { event: { ...event, venue: undefined }, party_size: 2, links: [{ name: 'General admission', price_cents: 3900, url: 'https://buy.stripe.com/ga' }] },
  ticket_confirmed: { event: { ...event, safety: 'Closed-toe shoes, please.' }, ticket: 'General admission' },
  membership_welcome: { plan: 'founding' },
  event_reminder: { event, ticket: 'VIP' },
  event_thanks: { event },
  broadcast: { subject: 'Spring plans', body: 'Hello,\n\nNews soon.' },
};

// ── tokens ────────────────────────────────────────────────────────────────
test('an unsubscribe token reads back as its contact', async () => {
  const t = await makeToken(ID, SECRET);
  assert.equal(await readToken(t, SECRET), ID);
});

test('a forged, altered or foreign token is refused', async () => {
  const t = await makeToken(ID, SECRET);
  const other = '3f2c8a8e-1b2c-4d5e-8f90-123456789abd';
  assert.equal(await readToken(`${other}.${t.split('.')[1]}`, SECRET), null, 'signature for someone else');
  assert.equal(await readToken(t.slice(0, -1) + (t.endsWith('A') ? 'B' : 'A'), SECRET), null, 'altered signature');
  assert.equal(await readToken(t, 'another-secret'), null, 'other secret');
  for (const bad of [null, '', ID, `${ID}.`, `${t}.x`, 'x'.repeat(300)]) assert.equal(await readToken(bad, SECRET), null, String(bad).slice(0, 20));
});

// ── Resend webhook signatures ────────────────────────────────────────────
const WHSEC = 'whsec_' + Buffer.from('a-test-webhook-signing-key-32byt').toString('base64');
test('a signed Resend report is accepted', async () => {
  const body = '{"type":"email.delivered","data":{"email_id":"re_1"}}';
  const signature = await signSvix(body, 'msg_1', '1765000000', WHSEC);
  assert.deepEqual(await verifySvix(body, { id: 'msg_1', timestamp: '1765000000', signature: `v1,old ${signature}` }, WHSEC, { now: 1765000010 }), { valid: true });
});

test('a changed, stale or unsigned report is refused', async () => {
  const body = '{"type":"email.bounced"}';
  const signature = await signSvix(body, 'msg_1', '1765000000', WHSEC);
  const h = { id: 'msg_1', timestamp: '1765000000', signature };
  assert.equal((await verifySvix(body + ' ', h, WHSEC, { now: 1765000000 })).valid, false);
  assert.equal((await verifySvix(body, h, WHSEC, { now: 1765000400 })).reason, 'timestamp outside tolerance');
  assert.equal((await verifySvix(body, { ...h, signature: null }, WHSEC, { now: 1765000000 })).reason, 'missing signature headers');
  assert.equal((await verifySvix(body, h, '', { now: 1765000000 })).reason, 'no signing secret configured');
});

// ── templates ────────────────────────────────────────────────────────────
test('every template renders, with a subject, HTML and plain text', () => {
  assert.deepEqual(TEMPLATE_NAMES.sort(), Object.keys(samples).sort());
  for (const [template, data] of Object.entries(samples)) {
    const m = render({ template, data: { first_name: 'Mo', ...data } }, settings, links);
    assert.ok(m.subject.length > 3 && m.subject.length <= 200, template);
    assert.match(m.html, /^<!doctype html>/, template);
    assert.ok(m.text.includes('Hi Mo,') || template === 'broadcast', template);
    assert.ok(!/undefined|null|\[object/.test(m.text + m.html), `${template} leaks a missing value`);
  }
});

test('names and details are escaped in HTML', () => {
  const m = render({ template: 'sponsor_received', data: { first_name: '<b>Mo</b>', organization: '"><script>alert(1)</script>' } }, settings, links);
  assert.ok(!m.html.includes('<script>') && !m.html.includes('<b>Mo'), 'no raw markup');
  assert.ok(m.html.includes('&lt;script&gt;') && m.text.includes('<script>'), 'escaped in HTML, as typed in text');
});

test('confirmations link to preferences but carry no unsubscribe headers', () => {
  const m = render({ template: 'ticket_confirmed', data: samples.ticket_confirmed }, settings, links);
  assert.deepEqual(m.headers, {});
  assert.ok(m.text.includes('Email preferences: https://desertsocialaz.com/preferences/?t=abc'));
  assert.ok(m.text.includes('Where: Rooftop 9 · Gilbert') && m.text.includes('Closed-toe shoes'), 'venue and safety text');
  assert.ok(m.text.includes('https://desertsocialaz.com/refunds/'), 'refund rules link');
});

test('an invitation without the venue says it comes later, and shows prices', () => {
  const m = render({ template: 'request_invited', data: samples.request_invited }, settings, links);
  assert.ok(m.text.includes('Gilbert (we’ll email the exact address before the night)'));
  assert.ok(m.text.includes('General admission · $39: https://buy.stripe.com/ga'));
  assert.ok(m.text.includes('You asked for: 2 places'));
});

test('club news has one-click unsubscribe headers, the link and the mailing address', () => {
  const m = render({ template: 'broadcast', data: samples.broadcast }, settings, links);
  assert.deepEqual(m.headers, { 'List-Unsubscribe': `<${links.oneClick}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' });
  assert.ok(m.text.includes('Unsubscribe: https://desertsocialaz.com/preferences/?t=abc'));
  assert.ok(m.text.includes('PO Box 1, Gilbert, AZ 85234'));
  assert.equal((m.html.match(/<p style/g) ?? []).length >= 2, true, 'paragraphs kept');
  assert.equal(render({ template: 'broadcast', data: { ...samples.broadcast, test: true } }, settings, links).subject, '[Test] Spring plans');
});

test('an unknown template is refused', () => {
  assert.throws(() => render({ template: 'nope', data: {} }, settings, links), /unknown template/);
});

// ── the sending loop ─────────────────────────────────────────────────────
function fakeDb(jobs) {
  const results = [];
  let handed = false;
  const rpc = async (fn, args) => {
    if (fn === 'email_claim') {
      const out = handed ? [] : jobs;
      handed = true;
      return { settings, jobs: out };
    }
    if (fn === 'email_result') return results.push(args), true;
    throw new Error(fn);
  };
  return { rpc, results };
}
const job = (n, extra = {}) => ({ id: `c${n}`, template: 'waitlist_welcome', kind: 'transactional', to: `p${n}@example.com`, contact_id: ID, data: { first_name: 'P' }, ...extra });

test('sends each email once, with its id as the idempotency key', async () => {
  const { rpc, results } = fakeDb([job(1), job(2)]);
  const sent = [];
  const totals = await runWorker({ rpc, sleep: async () => {}, unsubscribeSecret: SECRET, functionsUrl: 'https://f',
    sendEmail: async (m, id) => (sent.push([id, m]), { status: 200, body: { id: `re_${id}` } }) });
  assert.deepEqual(totals, { sent: 2, failed: 0, retry: 0, deferred: 0 });
  assert.deepEqual(results.map((r) => [r.id, r.outcome, r.provider_id]), [['c1', 'sent', 're_c1'], ['c2', 'sent', 're_c2']]);
  const [, m] = sent[0];
  assert.deepEqual([m.from, m.to, m.reply_to], [settings.from, ['p1@example.com'], settings.reply_to]);
  assert.match(m.text, /preferences\/\?t=3f2c8a8e-/);
});

test('server trouble is retried, a refusal fails, the sending limit defers the rest', async () => {
  const { rpc, results } = fakeDb([job(1), job(2), job(3), job(4)]);
  const replies = { c1: { status: 500, body: { message: 'oops' } }, c2: { status: 422, body: { name: 'validation_error', message: 'bad to' } },
                    c3: { status: 429, body: { name: 'daily_quota_exceeded' } } };
  const totals = await runWorker({ rpc, sleep: async () => {}, unsubscribeSecret: SECRET, functionsUrl: 'https://f',
    sendEmail: async (m, id) => replies[id] ?? { status: 200, body: { id: 'x' } } });
  assert.deepEqual(totals, { sent: 0, failed: 1, retry: 1, deferred: 2 });
  assert.deepEqual(results.map((r) => `${r.id}:${r.outcome}`), ['c1:retry', 'c2:failed', 'c3:deferred', 'c4:deferred']);
  assert.match(results[1].error, /validation_error/);
});

test('too fast: waits and tries once more', async () => {
  const { rpc, results } = fakeDb([job(1)]);
  let calls = 0;
  const waits = [];
  await runWorker({ rpc, sleep: async (ms) => waits.push(ms), unsubscribeSecret: SECRET, functionsUrl: 'https://f',
    sendEmail: async () => (++calls === 1 ? { status: 429, body: { name: 'rate_limit_exceeded' } } : { status: 200, body: { id: 're_9' } }) });
  assert.equal(calls, 2);
  assert.equal(waits[0], 1500);
  assert.equal(results[0].outcome, 'sent');
});

test('a test to the team has no personal unsubscribe link', async () => {
  const m = await buildMessage(job(1, { contact_id: null, template: 'broadcast', data: { subject: 'Hi', body: 'Hello', test: true } }), settings, { unsubscribeSecret: SECRET, functionsUrl: 'https://f' });
  assert.deepEqual(m.headers, {});
  assert.ok(m.text.includes('Unsubscribe: https://desertsocialaz.com/preferences/'));
});

// ── unsubscribe and delivery handlers ────────────────────────────────────
function prefsDb() {
  const calls = [];
  let subscribed = true;
  const rpc = async (fn, args) => {
    calls.push([fn, args]);
    if (fn === 'email_unsubscribe') return (subscribed = false), { ok: true };
    if (fn === 'email_resubscribe') return args.text_version === '2026-12-09' ? ((subscribed = true), { ok: true }) : { ok: false, error: 'bad_request' };
    if (fn === 'email_preferences') return { found: args.contact_id === ID, email: 'm•••@example.com', subscribed, blocked: false };
    if (fn === 'email_event') return args.provider_id === 're_1';
  };
  return { rpc, calls };
}
const handler = (rpc) => unsubscribeHandler({ secret: SECRET, rpc, siteUrl: 'https://desertsocialaz.com', origins: ['https://desertsocialaz.com'] });

test('one-click unsubscribe from the mail app', async () => {
  const { rpc, calls } = prefsDb();
  const t = await makeToken(ID, SECRET);
  const res = await handler(rpc)(new Request(`https://f/unsubscribe?t=${t}`, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: 'List-Unsubscribe=One-Click' }));
  assert.equal(res.status, 200);
  assert.deepEqual(calls, [['email_unsubscribe', { contact_id: ID, how: 'one_click' }]]);
  const bad = await handler(rpc)(new Request(`https://f/unsubscribe?t=${ID}.forged`, { method: 'POST', body: 'List-Unsubscribe=One-Click' }));
  assert.equal(bad.status, 400);
});

test('the preferences page: status, unsubscribe, resubscribe', async () => {
  const { rpc } = prefsDb();
  const t = await makeToken(ID, SECRET);
  const call = (body) => handler(rpc)(new Request('https://f/unsubscribe', { method: 'POST', headers: { 'content-type': 'application/json', origin: 'https://desertsocialaz.com' }, body: JSON.stringify(body) }));
  let res = await call({ t, action: 'status' });
  assert.equal(res.headers.get('access-control-allow-origin'), 'https://desertsocialaz.com');
  assert.equal((await res.json()).prefs.subscribed, true);
  res = await call({ t, action: 'unsubscribe' });
  assert.equal((await res.json()).prefs.subscribed, false);
  res = await call({ t, action: 'resubscribe', version: 'x' });
  assert.equal(res.status, 409);
  res = await call({ t, action: 'resubscribe', version: '2026-12-09' });
  assert.equal((await res.json()).prefs.subscribed, true);
  res = await call({ t: 'nope', action: 'status' });
  assert.deepEqual([res.status, (await res.json()).error], [400, 'bad_link']);
});

test('other sites get no CORS access; a browser visit goes to the page', async () => {
  const { rpc } = prefsDb();
  const pre = await handler(rpc)(new Request('https://f/unsubscribe', { method: 'OPTIONS', headers: { origin: 'https://evil.example' } }));
  assert.equal(pre.headers.get('access-control-allow-origin'), null);
  const get = await handler(rpc)(new Request('https://f/unsubscribe?t=abc', { method: 'GET' }));
  assert.deepEqual([get.status, get.headers.get('location')], [303, 'https://desertsocialaz.com/preferences/?t=abc']);
});

test('delivery reports: signed ones are recorded, others change nothing', async () => {
  const { rpc, calls } = prefsDb();
  const h = deliveryHandler({ secret: WHSEC, rpc });
  const body = JSON.stringify({ type: 'email.bounced', data: { email_id: 're_1' } });
  const ts = String(Math.floor(Date.now() / 1000));
  const sig = await signSvix(body, 'msg_9', ts, WHSEC);
  const ok = await h(new Request('https://f', { method: 'POST', headers: { 'svix-id': 'msg_9', 'svix-timestamp': ts, 'svix-signature': sig }, body }));
  assert.deepEqual(await ok.json(), { recorded: true });
  assert.deepEqual(calls.at(-1), ['email_event', { provider_id: 're_1', event: 'bounced' }]);
  const forged = await h(new Request('https://f', { method: 'POST', headers: { 'svix-id': 'msg_9', 'svix-timestamp': ts, 'svix-signature': 'v1,AAAA' }, body }));
  assert.equal(forged.status, 400);
  const other = JSON.stringify({ type: 'email.opened', data: { email_id: 're_1' } });
  const ignored = await h(new Request('https://f', { method: 'POST', headers: { 'svix-id': 'm', 'svix-timestamp': ts, 'svix-signature': await signSvix(other, 'm', ts, WHSEC) }, body: other }));
  assert.deepEqual(await ignored.json(), { ignored: true });
});

// ── team sign-in emails (Supabase "Send Email" hook) ─────────────────────
const HOOK = 'v1,whsec_' + Buffer.from('auth-hook-test-secret-32-bytes!!').toString('base64');
const authSettings = { from: 'Desert Social Club <info@desertsocialaz.com>', reply_to: 'info@desertsocialaz.com', site_url: 'https://desertsocialaz.com' };

test('every team sign-in email renders; a code-only email shows the code', () => {
  for (const action of AUTH_ACTIONS) {
    const m = renderAuth(action, { email: 'jo@example.com', link: 'https://x.supabase.co/auth/v1/verify?token=t&type=' + action, code: '123456' }, authSettings);
    assert.ok(m.subject.length > 3, action);
    assert.match(m.html, /^<!doctype html>/, action);
    assert.ok(!/undefined|null|\[object/.test(m.text + m.html), `${action} leaks a missing value`);
  }
  assert.ok(renderAuth('reauthentication', { email: 'jo@example.com', code: '654321' }, authSettings).text.includes('654321'));
  assert.throws(() => renderAuth('email_change', { email: 'jo@example.com', link: 'https://x' }, authSettings), /unsupported/);
  assert.throws(() => renderAuth('recovery', { email: 'jo@example.com' }, authSettings), /missing link/);
  const evil = renderAuth('recovery', { email: '<b>jo</b>@example.com', link: 'https://x/?a="><script>' }, authSettings);
  assert.ok(!evil.html.includes('<script>') && !evil.html.includes('<b>jo'), 'escaped');
});

async function hookCall(handler, payload, { secret = HOOK, id = 'msg_a1', ts = String(Math.floor(Date.now() / 1000)), signature } = {}) {
  const body = JSON.stringify(payload);
  const sig = signature ?? (await signSvix(body, id, ts, secret.replace(/^v1,/, '')));
  return handler(new Request('https://f/auth-email', { method: 'POST', headers: { 'webhook-id': id, 'webhook-timestamp': ts, 'webhook-signature': sig }, body }));
}

test('password reset: a signed request sends one email with the right link', async () => {
  const sent = [];
  const h = authEmailHandler({ secret: HOOK, settings: authSettings, supabaseUrl: 'https://ref.supabase.co/', send: async (m, id) => (sent.push([m, id]), { status: 200, body: { id: 're_1' } }) });
  const payload = { user: { email: 'owner@example.com' }, email_data: { email_action_type: 'recovery', token: '111222', token_hash: 'pkce_abc+/=', redirect_to: 'https://desertsocialaz.com/admin/reset/', site_url: 'https://desertsocialaz.com' } };
  const res = await hookCall(h, payload);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {});
  assert.equal(sent.length, 1);
  const [m, id] = sent[0];
  assert.deepEqual([m.from, m.to, m.reply_to, id], ['Desert Social Club <info@desertsocialaz.com>', ['owner@example.com'], 'info@desertsocialaz.com', 'auth-msg_a1']);
  assert.ok(m.text.includes('https://desertsocialaz.com/admin/reset/?token_hash=pkce_abc%2B%2F%3D&type=recovery'), m.text);
  assert.ok(!/supabase\.co/.test(m.text + m.html), 'every link is on the club’s domain');
  const magic = await hookCall(h, { user: { email: 'owner@example.com' }, email_data: { email_action_type: 'magiclink', token_hash: 'mh', redirect_to: 'https://desertsocialaz.com/admin/' } }, { id: 'msg_a2' });
  assert.equal(magic.status, 200);
  assert.ok(sent[1][0].text.includes('https://ref.supabase.co/auth/v1/verify?token=mh&type=magiclink&redirect_to=https%3A%2F%2Fdesertsocialaz.com%2Fadmin%2F'), 'other links go through Supabase');
});

test('the hook refuses forged, stale and unsupported requests, and reports a failed send', async () => {
  let sends = 0;
  const ok = async () => (sends++, { status: 200, body: {} });
  const h = authEmailHandler({ secret: HOOK, settings: authSettings, supabaseUrl: 'https://ref.supabase.co', send: ok });
  const payload = { user: { email: 'owner@example.com' }, email_data: { email_action_type: 'recovery', token_hash: 'h', redirect_to: 'https://desertsocialaz.com/admin/reset/' } };
  assert.equal((await hookCall(h, payload, { signature: 'v1,AAAA' })).status, 401, 'forged');
  assert.equal((await hookCall(h, payload, { secret: 'v1,whsec_' + Buffer.from('another-secret').toString('base64') })).status, 401, 'other secret');
  assert.equal((await hookCall(h, payload, { ts: String(Math.floor(Date.now() / 1000) - 3600) })).status, 401, 'stale');
  const change = await hookCall(h, { user: { email: 'owner@example.com' }, email_data: { email_action_type: 'email_change', token_hash: 'h' } });
  assert.equal(change.status, 400);
  assert.match((await change.json()).error.message, /unsupported/);
  assert.equal(sends, 0, 'nothing sent');
  const down = authEmailHandler({ secret: HOOK, settings: authSettings, supabaseUrl: 'https://ref.supabase.co', send: async () => ({ status: 500, body: {} }) });
  const res = await hookCall(down, payload);
  assert.equal(res.status, 502);
  assert.equal((await res.json()).error.http_code, 502);
});
