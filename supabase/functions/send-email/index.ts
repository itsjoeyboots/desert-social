// Sends the queued club emails (public.communications, migration 008).
//
// Woken by the database (pg_net, right after an email is queued) and by a
// 10-minute pg_cron sweep. Each wake-up claims a batch with email_claim(),
// which has already applied every rule (test mode, consent, suppression),
// writes each email, sends it through Resend and reports with email_result().
//
// Secrets (set on the function): EMAIL_WORKER_SECRET (also in Vault as
// email_worker_secret: only the database knows it), RESEND_API_KEY,
// UNSUBSCRIBE_SECRET. SUPABASE_URL and the service key come from Supabase.
// Deployed with JWT checks off; the worker secret is the check.
import { runWorker, resendSender, serviceRpc } from '../_shared/worker.js';
import { sameText } from '../_shared/token.js';

const env = (k: string) => Deno.env.get(k) ?? '';
const workerSecret = env('EMAIL_WORKER_SECRET');
const supabaseUrl = env('SUPABASE_URL');
const serviceKey = env('SUPABASE_SERVICE_ROLE_KEY') || env('SUPABASE_SECRET_KEY');

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  if (!workerSecret || !sameText(req.headers.get('x-worker-secret') ?? '', workerSecret)) {
    return json({ error: 'not allowed' }, 401);
  }
  if (!env('RESEND_API_KEY') || !env('UNSUBSCRIBE_SECRET')) {
    console.error('send-email: RESEND_API_KEY or UNSUBSCRIBE_SECRET is not set; emails stay queued');
    return json({ error: 'not configured' }, 503);
  }
  try {
    const totals = await runWorker({
      rpc: serviceRpc(supabaseUrl, serviceKey),
      sendEmail: resendSender(env('RESEND_API_KEY')),
      unsubscribeSecret: env('UNSUBSCRIBE_SECRET'),
      functionsUrl: `${supabaseUrl}/functions/v1`,
    });
    return json(totals);
  } catch (err) {
    console.error('send-email failed', String(err));
    return json({ error: 'failed; the sweep will try again' }, 500);
  }
});
