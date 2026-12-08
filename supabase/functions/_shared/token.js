// Unsubscribe links: `<contact id>.<signature>`. The signature is an
// HMAC-SHA256 of the contact id with UNSUBSCRIBE_SECRET, so a link works
// for that one person only and can't be guessed for anyone else. Links
// don't expire (the law expects them to keep working).
// Web Crypto only: runs in the Edge Functions (Deno) and in the Node tests.

const enc = new TextEncoder();
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export function base64url(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function sign(contactId, secret) {
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return base64url(new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(`unsubscribe:${contactId}`))));
}

// Compares every character, so the time taken doesn't reveal where a guess went wrong.
export function sameText(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** @returns {Promise<string>} */
export async function makeToken(contactId, secret) {
  if (!secret) throw new Error('UNSUBSCRIBE_SECRET is not set');
  if (!UUID.test(contactId)) throw new Error('not a contact id');
  return `${contactId}.${await sign(contactId, secret)}`;
}

/** @returns {Promise<string|null>} the contact id, or null if the link isn't genuine */
export async function readToken(token, secret) {
  if (!secret || typeof token !== 'string' || token.length > 200) return null;
  const [id, sig, extra] = token.split('.');
  if (extra !== undefined || !UUID.test(id ?? '') || !sig) return null;
  return sameText(sig, await sign(id, secret)) ? id : null;
}
