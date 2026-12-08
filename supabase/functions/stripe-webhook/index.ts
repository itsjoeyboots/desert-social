// Stripe → Desert Social Club database.
//
// Stripe calls this for each event on our account (Developers → Webhooks).
// It checks Stripe's signature on the raw body, then hands the event to the
// database (public.stripe_record_event, migration 006), which records
// payments, ticket places and memberships exactly once.
//
//   200  recorded, ignored, or a duplicate
//   400  not signed by Stripe with our secret: nothing is stored
//   500  the database couldn't record it: Stripe retries, and the club is
//        emailed once (public.stripe_report_failure)
//
// Secrets: STRIPE_WEBHOOK_SECRET (set on the function). SUPABASE_URL and the
// service key are provided by Supabase. Deployed with JWT checks off, since
// Stripe can't send a Supabase token; the signature is the check.
import { verifyStripeSignature } from './verify.js';

const secret = Deno.env.get('STRIPE_WEBHOOK_SECRET') ?? '';
const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SUPABASE_SECRET_KEY') ?? '';

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

async function rpc(fn: string, args: Record<string, unknown>) {
  const headers: Record<string, string> = { 'Content-Type': 'application/json', apikey: serviceKey };
  // Older keys are JWTs and also go in Authorization; newer sb_secret_ keys don't.
  if (!serviceKey.startsWith('sb_')) headers.Authorization = `Bearer ${serviceKey}`;
  const res = await fetch(`${supabaseUrl}/rest/v1/rpc/${fn}`, { method: 'POST', headers, body: JSON.stringify(args) });
  return { ok: res.ok, status: res.status, text: await res.text() };
}

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);

  const raw = await req.text();
  const check = await verifyStripeSignature(raw, req.headers.get('stripe-signature'), secret);
  if (!check.valid) return json({ error: check.reason }, 400);

  let event: { id?: string; type?: string };
  try {
    event = JSON.parse(raw);
  } catch {
    return json({ error: 'invalid JSON' }, 400);
  }

  try {
    const result = await rpc('stripe_record_event', { event });
    if (result.ok) return new Response(result.text, { status: 200, headers: { 'Content-Type': 'application/json' } });
    console.error('stripe_record_event failed', event.id, result.status, result.text);
    await rpc('stripe_report_failure', {
      event_id: event.id ?? 'unknown',
      event_type: event.type ?? null,
      message: `${result.status} ${result.text}`.slice(0, 500),
    }).catch(() => undefined);
  } catch (err) {
    console.error('stripe webhook error', event.id, String(err));
  }
  return json({ error: 'could not record the event; Stripe will retry' }, 500);
});
