// Unsubscribe links and the /preferences/ page (migration 008).
// The link carries a signed token (../_shared/token.js), so nobody can
// change someone else's preferences. See ../_shared/handlers.js.
//
// Secrets: UNSUBSCRIBE_SECRET (same as send-email). Deployed with JWT
// checks off: mail apps and the public page can't send a Supabase token.
import { unsubscribeHandler } from '../_shared/handlers.js';
import { serviceRpc } from '../_shared/worker.js';

const env = (k: string) => Deno.env.get(k) ?? '';

Deno.serve(unsubscribeHandler({
  secret: env('UNSUBSCRIBE_SECRET'),
  rpc: serviceRpc(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY') || env('SUPABASE_SECRET_KEY')),
  siteUrl: 'https://desertsocialaz.com',
  // The live site, and the GitHub Pages address that serves it.
  origins: ['https://desertsocialaz.com', 'https://www.desertsocialaz.com', 'https://itsjoeyboots.github.io'],
}));
