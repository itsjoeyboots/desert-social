// Supabase Auth → team sign-in emails (password reset, invitations, sign-in
// links, security notices), sent through Resend from the club's address.
// Supabase calls this as its "Send Email" hook instead of its own mailer.
// See ../_shared/handlers.js (authEmailHandler) and ../_shared/email.js.
//
// Secrets: AUTH_EMAIL_HOOK_SECRET ("v1,whsec_…", the same value as the
// hook's secret in Supabase Auth), RESEND_API_KEY.
// Deployed with JWT checks off; the hook signature is the check.
import { authEmailHandler } from '../_shared/handlers.js';
import { resendSender } from '../_shared/worker.js';

const env = (k: string) => Deno.env.get(k) ?? '';

Deno.serve(authEmailHandler({
  secret: env('AUTH_EMAIL_HOOK_SECRET'),
  send: resendSender(env('RESEND_API_KEY')),
  supabaseUrl: env('SUPABASE_URL'),
  settings: {
    from: env('EMAIL_FROM') || 'Desert Social Club <info@desertsocialaz.com>',
    reply_to: 'info@desertsocialaz.com',
    site_url: 'https://desertsocialaz.com',
  },
}));
