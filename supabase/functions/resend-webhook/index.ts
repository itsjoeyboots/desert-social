// Resend → delivery status in public.communications (migration 008):
// delivered, bounced (the address is then blocked) and complained (marked
// as spam: blocked, and club news stops). See ../_shared/handlers.js.
//
// Secrets: RESEND_WEBHOOK_SECRET (whsec_…, from the webhook in Resend).
// Deployed with JWT checks off; the Svix signature is the check.
import { deliveryHandler } from '../_shared/handlers.js';
import { serviceRpc } from '../_shared/worker.js';

const env = (k: string) => Deno.env.get(k) ?? '';

Deno.serve(deliveryHandler({
  secret: env('RESEND_WEBHOOK_SECRET'),
  rpc: serviceRpc(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY') || env('SUPABASE_SECRET_KEY')),
}));
