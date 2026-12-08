// Stripe webhook signature check using Web Crypto only, so the same file
// runs in the Supabase Edge Function (Deno) and in the Node tests.
// Stripe signs `${timestamp}.${raw body}` with HMAC-SHA256 using the
// endpoint's signing secret (whsec_…), and sends `t=…,v1=…` in the
// Stripe-Signature header. https://docs.stripe.com/webhooks#verify-manually

const enc = new TextEncoder();

async function hmacHex(secret, message) {
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(message)));
  return Array.from(mac, (b) => b.toString(16).padStart(2, '0')).join('');
}

// Compares every character, so the time taken doesn't reveal where a guess went wrong.
function sameText(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/**
 * @param {string} payload  the raw request body, exactly as received
 * @param {string|null} header  the Stripe-Signature header
 * @param {string} secret  the endpoint's signing secret
 * @param {{tolerance?: number, now?: number}} [opts]  seconds
 * @returns {Promise<{valid: true, timestamp: number} | {valid: false, reason: string}>}
 */
export async function verifyStripeSignature(payload, header, secret, opts = {}) {
  const tolerance = opts.tolerance ?? 300;
  const now = opts.now ?? Math.floor(Date.now() / 1000);
  if (!secret) return { valid: false, reason: 'no signing secret configured' };
  if (!header) return { valid: false, reason: 'missing Stripe-Signature header' };
  let t = NaN;
  const signatures = [];
  for (const part of header.split(',')) {
    const i = part.indexOf('=');
    const k = part.slice(0, i).trim();
    const v = part.slice(i + 1).trim();
    if (k === 't') t = Number(v);
    else if (k === 'v1' && /^[0-9a-f]{64}$/.test(v)) signatures.push(v);
  }
  if (!Number.isInteger(t) || signatures.length === 0) return { valid: false, reason: 'malformed signature header' };
  if (Math.abs(now - t) > tolerance) return { valid: false, reason: 'timestamp outside tolerance' };
  const expected = await hmacHex(secret, `${t}.${payload}`);
  return signatures.some((s) => sameText(s, expected))
    ? { valid: true, timestamp: t }
    : { valid: false, reason: 'signature mismatch' };
}

/** Builds a Stripe-Signature header (tests and the post-deploy self-check). */
export async function signStripePayload(payload, secret, t = Math.floor(Date.now() / 1000)) {
  return `t=${t},v1=${await hmacHex(secret, `${t}.${payload}`)}`;
}
