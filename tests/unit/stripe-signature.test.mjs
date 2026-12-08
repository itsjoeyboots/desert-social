// node --test tests/unit/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { verifyStripeSignature, signStripePayload } from '../../supabase/functions/stripe-webhook/verify.js';

const secret = 'whsec_test_secret';
const body = JSON.stringify({ id: 'evt_1', type: 'checkout.session.completed' });
const t = 1765000000;

test('accepts a correctly signed event', async () => {
  const header = await signStripePayload(body, secret, t);
  assert.deepEqual(await verifyStripeSignature(body, header, secret, { now: t + 10 }), { valid: true, timestamp: t });
});

test('accepts when one of several v1 signatures matches (secret rotation)', async () => {
  const good = (await signStripePayload(body, secret, t)).split('v1=')[1];
  const header = `t=${t},v1=${'0'.repeat(64)},v1=${good},v0=abc`;
  assert.equal((await verifyStripeSignature(body, header, secret, { now: t })).valid, true);
});

test('matches Stripe’s documented scheme: HMAC-SHA256 of "t.body"', async () => {
  const { createHmac } = await import('node:crypto');
  const expected = createHmac('sha256', secret).update(`${t}.${body}`).digest('hex');
  assert.equal(await signStripePayload(body, secret, t), `t=${t},v1=${expected}`);
});

test('refuses a changed body', async () => {
  const header = await signStripePayload(body, secret, t);
  const r = await verifyStripeSignature(body.replace('evt_1', 'evt_2'), header, secret, { now: t });
  assert.deepEqual(r, { valid: false, reason: 'signature mismatch' });
});

test('refuses the wrong secret', async () => {
  const header = await signStripePayload(body, 'whsec_other', t);
  assert.equal((await verifyStripeSignature(body, header, secret, { now: t })).reason, 'signature mismatch');
});

test('refuses an old (replayed) signature', async () => {
  const header = await signStripePayload(body, secret, t);
  assert.equal((await verifyStripeSignature(body, header, secret, { now: t + 301 })).reason, 'timestamp outside tolerance');
});

test('refuses missing or malformed headers and a missing secret', async () => {
  assert.equal((await verifyStripeSignature(body, null, secret)).reason, 'missing Stripe-Signature header');
  assert.equal((await verifyStripeSignature(body, 't=abc,v1=zz', secret)).reason, 'malformed signature header');
  assert.equal((await verifyStripeSignature(body, `t=${t}`, secret, { now: t })).reason, 'malformed signature header');
  assert.equal((await verifyStripeSignature(body, `t=${t},v1=${'a'.repeat(64)}`, '')).reason, 'no signing secret configured');
});
