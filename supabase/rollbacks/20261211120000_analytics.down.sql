-- Undo 20261211120000_analytics.sql.
--
-- Removes track_event, admin_analytics, the two counting triggers and the
-- rate-limit table, and puts back the core list of event names. Counts made
-- under the three names this migration added (page_viewed, contact_submitted,
-- access_request_submitted) are deleted, because the core list doesn't allow
-- them. They are anonymous counts; nothing personal is lost. Every other
-- analytics row stays.

drop trigger if exists analytics_on_submission on public.form_submissions;
drop trigger if exists analytics_on_registration on public.registrations;
drop function if exists app_private.analytics_on_submission();
drop function if exists app_private.analytics_on_registration();
drop function if exists public.track_event(text, text, text, jsonb);
drop function if exists public.admin_analytics(integer);
drop table if exists app_private.analytics_rate;
drop index if exists public.analytics_events_time_idx;

delete from public.analytics_events
 where name in ('page_viewed', 'contact_submitted', 'access_request_submitted');
alter table public.analytics_events drop constraint if exists analytics_events_name_check;
alter table public.analytics_events add constraint analytics_events_name_check check (name in (
  'waitlist_started', 'waitlist_submitted',
  'membership_application_started', 'membership_application_submitted',
  'event_viewed', 'checkout_started', 'registration_confirmed',
  'sponsor_inquiry_submitted', 'email_preference_updated'));

notify pgrst, 'reload schema';
