-- Undo 002 · drops applications, memberships, events, ticket types,
-- registrations, payments, sponsor leads and inquiries.
--
-- ⚠ This deletes everything stored in those tables, including anything the
-- new site collected that isn't also in the original tables. Export first
-- (Table Editor → each table → Export to CSV) or restore from a backup.
-- Roll back 004 and 003 first.
drop table if exists public.inquiries;
drop table if exists public.sponsor_leads;
drop table if exists public.registrations;
drop table if exists public.payments;
drop table if exists public.ticket_types;
drop table if exists public.events;
drop table if exists public.memberships;
drop table if exists public.applications;
