-- Undo 006 · Stripe webhook records. Delete the webhook endpoint in Stripe
-- first (Developers → Webhooks), or Stripe will keep retrying into a 500.
--
-- ⚠ Drops the Stripe event log and the payment-link map. Payments,
-- registrations and memberships already recorded stay in their tables
-- (they belong to 002). Products, prices and links in Stripe are untouched.
drop function if exists public.stripe_record_event(jsonb);
drop function if exists public.stripe_report_failure(text, text, text);
drop function if exists app_private.apply_subscription(jsonb, timestamptz);
drop function if exists app_private.unix_ts(text);
drop function if exists app_private.alert_admin(text, text);
alter table if exists public.memberships drop column if exists last_event_at;
drop table if exists public.payment_links;
drop table if exists public.stripe_events;
notify pgrst, 'reload schema';
