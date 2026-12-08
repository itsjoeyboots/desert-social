-- Desert Social: read-only backup of every form submission.
-- Returns one JSON document with all rows from all form tables.
-- Changes nothing. Safe to run at any time.
--
-- Run it: Supabase → SQL Editor → New query, paste this, click Run,
-- then download the result (Export → CSV, or copy the cell).
-- Keep the file private (it holds names, emails and phone numbers).
-- Never commit it to this repository.

select jsonb_pretty(jsonb_build_object(
  'exported_at', now(),
  'counts', jsonb_build_object(
    'membership_applications', (select count(*) from public.membership_applications),
    'partner_inquiries',       (select count(*) from public.partner_inquiries),
    'contact_messages',        (select count(*) from public.contact_messages),
    'event_rsvps',             (select count(*) from public.event_rsvps)
  ),
  'membership_applications', (select coalesce(jsonb_agg(t order by t.created_at), '[]') from public.membership_applications t),
  'partner_inquiries',       (select coalesce(jsonb_agg(t order by t.created_at), '[]') from public.partner_inquiries t),
  'contact_messages',        (select coalesce(jsonb_agg(t order by t.created_at), '[]') from public.contact_messages t),
  'event_rsvps',             (select coalesce(jsonb_agg(t order by t.created_at), '[]') from public.event_rsvps t)
)) as backup;
