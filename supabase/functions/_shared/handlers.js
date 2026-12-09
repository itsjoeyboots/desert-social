// Request handlers for the unsubscribe, resend-webhook and auth-email Edge Functions.
// Standard Request/Response only, so the Node tests and the admin/e2e
// preview call exactly this code.
import { readToken } from './token.js';
import { verifySvix } from './svix.js';
import { renderAuth } from './email.js';

const json = (body, status = 200, headers = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json', ...headers } });

/**
 * unsubscribe:
 *   POST ?t=…  (any body; RFC 8058 sends "List-Unsubscribe=One-Click")
 *        the mail app's one-click button → unsubscribed, 200
 *   POST JSON { t, action: 'status' | 'unsubscribe' | 'resubscribe', version }
 *        from /preferences/ → { ok, prefs }
 *   GET  ?t=…  someone opened the one-click address in a browser → the page
 */
export function unsubscribeHandler({ secret, rpc, siteUrl, origins }) {
  const site = String(siteUrl).replace(/\/$/, '');
  return async (req) => {
    const url = new URL(req.url);
    const origin = req.headers.get('origin');
    const cors = origin && origins.includes(origin)
      ? { 'Access-Control-Allow-Origin': origin, 'Access-Control-Allow-Methods': 'POST, OPTIONS',
          'Access-Control-Allow-Headers': 'content-type', 'Access-Control-Max-Age': '600', Vary: 'Origin' }
      : { Vary: 'Origin' };

    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
    if (req.method === 'GET') {
      const t = url.searchParams.get('t') ?? '';
      return new Response(null, { status: 303, headers: { Location: `${site}/preferences/${t ? `?t=${encodeURIComponent(t)}` : ''}` } });
    }
    if (req.method !== 'POST') return json({ ok: false, error: 'method_not_allowed' }, 405, cors);

    try {
      if ((req.headers.get('content-type') ?? '').includes('application/json')) {
        let body;
        try {
          body = await req.json();
        } catch {
          return json({ ok: false, error: 'bad_request' }, 400, cors);
        }
        const id = await readToken(body?.t, secret);
        if (!id) return json({ ok: false, error: 'bad_link' }, 400, cors);
        let result = { ok: true };
        if (body.action === 'unsubscribe') result = await rpc('email_unsubscribe', { contact_id: id, how: 'link' });
        else if (body.action === 'resubscribe')
          result = await rpc('email_resubscribe', { contact_id: id, text_version: String(body.version ?? '') });
        else if (body.action !== 'status') return json({ ok: false, error: 'bad_request' }, 400, cors);
        const prefs = await rpc('email_preferences', { contact_id: id });
        if (!prefs?.found) return json({ ok: false, error: 'bad_link' }, 400, cors);
        return json({ ok: result?.ok !== false, error: result?.error, prefs }, result?.ok === false ? 409 : 200, cors);
      }

      // One-click from the mail app: the token is in the address.
      const id = await readToken(url.searchParams.get('t'), secret);
      if (!id) return new Response('This unsubscribe link isn’t valid.', { status: 400 });
      const r = await rpc('email_unsubscribe', { contact_id: id, how: 'one_click' });
      if (r?.ok === false) return new Response('This unsubscribe link isn’t valid.', { status: 400 });
      return new Response('You’re unsubscribed from Desert Social Club news.', { status: 200 });
    } catch (err) {
      console.error('unsubscribe failed', String(err?.message ?? err));
      return json({ ok: false, error: 'server' }, 500, cors);
    }
  };
}

const EVENTS = { 'email.delivered': 'delivered', 'email.bounced': 'bounced', 'email.complained': 'complained' };

/** resend-webhook: delivery reports → email_event(). Unsigned requests change nothing. */
export function deliveryHandler({ secret, rpc }) {
  return async (req) => {
    if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
    const raw = await req.text();
    const check = await verifySvix(
      raw,
      { id: req.headers.get('svix-id'), timestamp: req.headers.get('svix-timestamp'), signature: req.headers.get('svix-signature') },
      secret,
    );
    if (!check.valid) return json({ error: check.reason }, 400);
    let event;
    try {
      event = JSON.parse(raw);
    } catch {
      return json({ error: 'invalid JSON' }, 400);
    }
    const kind = EVENTS[event?.type];
    const id = event?.data?.email_id;
    if (!kind || !id) return json({ ignored: true });
    try {
      const found = await rpc('email_event', { provider_id: id, event: kind });
      return json({ recorded: found === true });
    } catch (err) {
      console.error('email_event failed', id, String(err?.message ?? err));
      return json({ error: 'could not record; Resend will retry' }, 500);
    }
  };
}

/**
 * auth-email: Supabase Auth's "Send Email" hook. Supabase signs each call
 * (Standard Webhooks: webhook-id, webhook-timestamp, webhook-signature;
 * secret "v1,whsec_…") and waits for the answer: {} when sent, or
 * { error: { http_code, message } }, which Supabase shows as the failure.
 *   send(message, id) → { status, body } from Resend POST /emails
 */
export function authEmailHandler({ secret, send, settings, supabaseUrl }) {
  const fail = (http_code, message) => json({ error: { http_code, message } }, http_code);
  return async (req) => {
    if (req.method !== 'POST') return fail(405, 'method not allowed');
    const raw = await req.text();
    const id = req.headers.get('webhook-id');
    const check = await verifySvix(
      raw,
      { id, timestamp: req.headers.get('webhook-timestamp'), signature: req.headers.get('webhook-signature') },
      String(secret ?? '').replace(/^v1,/, ''),
    );
    if (!check.valid) return fail(401, check.reason);
    let body;
    try {
      body = JSON.parse(raw);
    } catch {
      return fail(400, 'invalid JSON');
    }
    const to = body?.user?.email;
    const d = body?.email_data ?? {};
    const action = d.email_action_type;
    if (!to || !action) return fail(400, 'missing user email or email type');
    // A password reset links straight to the club's own reset page, which
    // checks the token itself: every link in the email is on the club's
    // domain (a link to another, random-looking address is a spam signal).
    const site = String(settings.site_url).replace(/\/$/, '');
    const link = !d.token_hash
      ? undefined
      : action === 'recovery'
        ? `${site}/admin/reset/?token_hash=${encodeURIComponent(d.token_hash)}&type=recovery`
        : `${String(supabaseUrl).replace(/\/$/, '')}/auth/v1/verify?token=${encodeURIComponent(d.token_hash)}&type=${encodeURIComponent(action)}&redirect_to=${encodeURIComponent(d.redirect_to || d.site_url || settings.site_url)}`;
    let m;
    try {
      m = renderAuth(action, { email: to, link, code: d.token }, settings);
    } catch (err) {
      console.error('auth-email: not sent', action, String(err?.message ?? err));
      return fail(400, String(err?.message ?? err));
    }
    const res = await send(
      { from: settings.from, to: [to], reply_to: settings.reply_to, subject: m.subject, html: m.html, text: m.text, tags: [{ name: 'template', value: `auth_${action}` }] },
      `auth-${id}`,
    );
    if (res.status >= 300) {
      console.error('auth-email: Resend refused', res.status, res.body?.name ?? '', res.body?.message ?? '');
      return fail(502, 'The email could not be sent. Try again in a minute.');
    }
    return json({});
  };
}
