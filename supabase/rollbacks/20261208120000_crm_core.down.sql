-- Undo 001 · drops the CRM core tables and helpers.
--
-- ⚠ This deletes every contact, tag, consent record, submission, suppression,
-- email log, staff role, audit entry and analytics event. Export first or
-- restore from a backup. Roll back 005 → 002 first.
-- The original form tables, submit_form() and form_rate_limits are untouched.
drop table if exists public.analytics_events;
drop table if exists public.audit_logs;
drop table if exists public.staff_roles;
drop table if exists public.communications;
drop table if exists public.suppressions;
drop table if exists public.form_submissions;
drop table if exists public.consents;
drop table if exists public.contact_tags;
drop table if exists public.tags;
drop table if exists public.contact_interests;
drop table if exists public.interests;
drop table if exists public.contacts;
drop function if exists app_private.export_all();
drop function if exists app_private.tag_contact(uuid, text, uuid);
drop function if exists app_private.staff_role();
drop function if exists app_private.audit_logs_guard();
drop function if exists app_private.touch_updated_at();
drop function if exists app_private.clean(text);
drop function if exists app_private.normalize_email(text);
drop schema if exists app_private;  -- only if empty
