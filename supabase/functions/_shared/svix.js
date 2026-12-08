// Resend signs its delivery reports the Svix way: HMAC-SHA256 of
// `${svix-id}.${svix-timestamp}.${raw body}` with the webhook's signing
// secret (whsec_ + base64 key), sent as "v1,<base64>" (several, space
// separated, while a secret is being rotated).
// https://resend.com/docs/dashboard/webhooks/verify-webhooks-requests
import { sameText } from './token.js';

const enc = new TextEncoder();

function keyBytes(secret) {
  const raw = atob(String(secret).replace(/^whsec_/, ''));
  return Uint8Array.from(raw, (c) => c.charCodeAt(0));
}

async function sign(id, timestamp, payload, secret) {
  const key = await crypto.subtle.importKey('raw', keyBytes(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(`${id}.${timestamp}.${payload}`)));
  let s = '';
  for (const b of mac) s += String.fromCharCode(b);
  return btoa(s);
}

/** For tests: the signature header Resend would send. */
export async function signSvix(payload, id, timestamp, secret) {
  return `v1,${await sign(id, timestamp, payload, secret)}`;
}

/**
 * @param {string} payload  raw body
 * @param {{id: string|null, timestamp: string|null, signature: string|null}} h  svix-* headers
 * @param {string} secret  whsec_…
 * @returns {Promise<{valid: boolean, reason?: string}>}
 */
export async function verifySvix(payload, h, secret, { now = Math.floor(Date.now() / 1000), tolerance = 300 } = {}) {
  if (!secret) return { valid: false, reason: 'no signing secret configured' };
  if (!h.id || !h.timestamp || !h.signature) return { valid: false, reason: 'missing signature headers' };
  const t = Number(h.timestamp);
  if (!Number.isInteger(t) || Math.abs(now - t) > tolerance) return { valid: false, reason: 'timestamp outside tolerance' };
  let expected;
  try {
    expected = await sign(h.id, h.timestamp, payload, secret);
  } catch {
    return { valid: false, reason: 'bad signing secret' };
  }
  const ok = h.signature.split(' ').some((part) => {
    const [version, sig] = part.split(',');
    return version === 'v1' && sameText(sig ?? '', expected);
  });
  return ok ? { valid: true } : { valid: false, reason: 'signature mismatch' };
}
