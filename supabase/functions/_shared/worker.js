// The sending loop behind the send-email Edge Function. Plain JS with its
// I/O passed in, so the Node tests run it against a fake Resend.
//
//   rpc(fn, args)          → parsed JSON from a public.email_* function
//   sendEmail(message, id) → { status, body } from Resend POST /emails
//   sleep(ms)              → pause between sends (Resend allows 2 a second)
//
// Outcomes reported to email_result(): sent · failed (Resend refused the
// message itself) · retry (server or network trouble: again in 5 minutes)
// · deferred (the plan's daily or monthly limit: again in an hour).
import { render } from './email.js';
import { makeToken } from './token.js';

const QUOTA = new Set(['daily_quota_exceeded', 'monthly_quota_exceeded']);

export async function buildMessage(job, settings, { unsubscribeSecret, functionsUrl }) {
  const site = String(settings.site_url).replace(/\/$/, '');
  let links = { preferences: `${site}/preferences/`, oneClick: null };
  if (job.contact_id) {
    const t = await makeToken(job.contact_id, unsubscribeSecret);
    links = { preferences: `${site}/preferences/?t=${t}`, oneClick: `${functionsUrl}/unsubscribe?t=${t}` };
  }
  const m = render(job, settings, links);
  return {
    from: settings.from,
    to: [job.to],
    reply_to: settings.reply_to,
    subject: m.subject,
    html: m.html,
    text: m.text,
    headers: m.headers,
    tags: [{ name: 'template', value: job.template }],
  };
}

export async function runWorker({ rpc, sendEmail, sleep = (ms) => new Promise((r) => setTimeout(r, ms)), unsubscribeSecret, functionsUrl, batch = 25, rounds = 4, gapMs = 600 }) {
  const totals = { sent: 0, failed: 0, retry: 0, deferred: 0 };
  const report = async (id, outcome, extra = {}) => {
    totals[outcome] += 1;
    await rpc('email_result', { id, outcome, ...extra });
  };

  for (let round = 0; round < rounds; round++) {
    const { settings, jobs } = await rpc('email_claim', { lim: batch });
    if (!jobs?.length) break;

    for (let i = 0; i < jobs.length; i++) {
      const job = jobs[i];
      let message;
      try {
        message = await buildMessage(job, settings, { unsubscribeSecret, functionsUrl });
      } catch (err) {
        await report(job.id, 'failed', { error: `Could not write the email: ${String(err?.message ?? err)}` });
        continue;
      }

      let res;
      try {
        res = await sendEmail(message, job.id);
        if (res.status === 429 && !QUOTA.has(res.body?.name)) {
          await sleep(1500);   // too fast: wait and try once more
          res = await sendEmail(message, job.id);
        }
      } catch (err) {
        res = { status: 0, body: { message: String(err?.message ?? err) } };
      }

      const why = `${res.status} ${res.body?.name ?? ''} ${res.body?.message ?? ''}`.trim();
      if (res.status >= 200 && res.status < 300 && res.body?.id) {
        await report(job.id, 'sent', { provider_id: res.body.id, subject: message.subject });
      } else if (res.status === 429) {
        // Out of sending allowance: this one and the rest of the batch wait.
        for (const rest of jobs.slice(i)) await report(rest.id, 'deferred', { error: `Resend limit: ${why}` });
        return totals;
      } else if (res.status === 0 || res.status >= 500 || res.status === 409) {
        await report(job.id, 'retry', { error: `Resend: ${why}` });
      } else {
        await report(job.id, 'failed', { error: `Resend refused it: ${why}` });
      }
      await sleep(gapMs);
    }
    if (jobs.length < batch) break;
  }
  return totals;
}

/** Resend POST /emails, with the email's id as the idempotency key so a retry never sends twice. */
export function resendSender(apiKey, fetchFn = fetch) {
  return async (message, id) => {
    const res = await fetchFn('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json', 'Idempotency-Key': `comm-${id}` },
      body: JSON.stringify(message),
    });
    let body = {};
    try {
      body = await res.json();
    } catch {
      /* not JSON */
    }
    return { status: res.status, body };
  };
}

/** Calls public.<fn> with the service key; returns the parsed JSON or throws. */
export function serviceRpc(supabaseUrl, serviceKey, fetchFn = fetch) {
  return async (fn, args) => {
    const headers = { 'Content-Type': 'application/json', apikey: serviceKey };
    // Older keys are JWTs and also go in Authorization; newer sb_secret_ keys don't.
    if (!serviceKey.startsWith('sb_')) headers.Authorization = `Bearer ${serviceKey}`;
    const res = await fetchFn(`${supabaseUrl}/rest/v1/rpc/${fn}`, { method: 'POST', headers, body: JSON.stringify(args) });
    const text = await res.text();
    if (!res.ok) throw new Error(`${fn}: ${res.status} ${text.slice(0, 300)}`);
    return text ? JSON.parse(text) : null;
  };
}
