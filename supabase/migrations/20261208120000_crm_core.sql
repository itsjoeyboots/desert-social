-- 001 · CRM core: contacts, interests, tags, consent, submissions, email
-- suppression and delivery log, audit log, staff roles, analytics.
--
-- Additive only: no existing table, column or function is changed. The four
-- original form tables stay exactly as they are and keep working.
-- Safe to run twice. Rollback: supabase/rollbacks/20261208120000_crm_core.down.sql
--
-- Rules this schema follows (spec 11.1):
--   • Email is stored normalised (trimmed, lower case) and is unique per contact.
--   • A contact needs no login. Staff log in through Supabase Auth.
--   • UUID keys, money in integer cents, timestamps in UTC (timestamptz).
--   • Nothing here is readable with the public key: row-level security is on
--     and there are no public policies. Staff reach data only through
--     functions that check their role (added with the admin, phase 6).

create extension if not exists pgcrypto with schema extensions;
create schema if not exists app_private;
revoke all on schema app_private from public;

-- ── Helpers ─────────────────────────────────────────────────────────────

create or replace function app_private.normalize_email(email text)
returns text language sql immutable as $$
  select nullif(lower(btrim(email)), '')
$$;

-- Trim, drop control characters (keeps tabs and new lines), empty → null.
create or replace function app_private.clean(val text)
returns text language sql immutable as $$
  select nullif(btrim(regexp_replace(coalesce(val, ''), '[\u0001-\u0008\u000B\u000C\u000E-\u001F\u007F]', '', 'g')), '')
$$;

create or replace function app_private.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- ── Contacts ────────────────────────────────────────────────────────────

create table if not exists public.contacts (
  id               uuid primary key default gen_random_uuid(),
  email            text not null unique check (email = lower(btrim(email)) and email <> ''),
  first_name       text,
  last_name        text,
  phone            text,
  city             text,
  occupation       text,
  company_name     text,
  instagram        text,
  status           text not null default 'active' check (status in ('active', 'archived')),
  source           text,                       -- where we first met them, e.g. homepage_waitlist
  email_opt_in     boolean not null default false,
  email_opt_in_at  timestamptz,
  sms_opt_in       boolean not null default false,  -- not offered yet (spec 22)
  sms_opt_in_at    timestamptz,
  first_seen_at    timestamptz not null default now(),
  last_activity_at timestamptz not null default now(),
  archived_at      timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index if not exists contacts_status_idx on public.contacts (status);
create index if not exists contacts_last_activity_idx on public.contacts (last_activity_at desc);

drop trigger if exists contacts_touch on public.contacts;
create trigger contacts_touch before update on public.contacts
  for each row execute function app_private.touch_updated_at();

-- ── Interests (controlled vocabulary, matches src/data/forms.ts) ─────────

create table if not exists public.interests (
  id         uuid primary key default gen_random_uuid(),
  slug       text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name       text not null,
  active     boolean not null default true,
  sort       integer not null default 0,
  created_at timestamptz not null default now()
);

insert into public.interests (slug, name, sort) values
  ('rooftop-socials',  'Rooftop socials',  10),
  ('food-drink',       'Food and drink',   20),
  ('cars-drives',      'Cars and drives',  30),
  ('outdoors',         'Outdoors',         40),
  ('golf',             'Golf',             50),
  ('private-dinners',  'Private dinners',  60),
  ('entrepreneurship', 'Entrepreneurship', 70)
on conflict (slug) do nothing;

create table if not exists public.contact_interests (
  contact_id  uuid not null references public.contacts (id) on delete cascade,
  interest_id uuid not null references public.interests (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (contact_id, interest_id)
);
create index if not exists contact_interests_interest_idx on public.contact_interests (interest_id);

-- ── Tags ────────────────────────────────────────────────────────────────

create table if not exists public.tags (
  id         uuid primary key default gen_random_uuid(),
  slug       text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name       text not null,
  system     boolean not null default false,  -- set by the site; staff can't delete
  created_at timestamptz not null default now()
);

insert into public.tags (slug, name, system) values
  ('waitlist',      'Waitlist',      true),
  ('applicant',     'Applicant',     true),
  ('member',        'Member',        true),
  ('past-attendee', 'Past attendee', true),
  ('vip-attendee',  'VIP attendee',  true),
  ('sponsor-lead',  'Sponsor lead',  true),
  ('sponsor',       'Sponsor',       true)
on conflict (slug) do nothing;

create table if not exists public.contact_tags (
  contact_id  uuid not null references public.contacts (id) on delete cascade,
  tag_id      uuid not null references public.tags (id) on delete cascade,
  assigned_by uuid,                            -- staff user id; null = the site
  assigned_at timestamptz not null default now(),
  primary key (contact_id, tag_id)
);
create index if not exists contact_tags_tag_idx on public.contact_tags (tag_id);

create or replace function app_private.tag_contact(p_contact uuid, p_tag text, p_actor uuid default null)
returns void language sql as $$
  insert into public.contact_tags (contact_id, tag_id, assigned_by)
  select p_contact, t.id, p_actor from public.tags t where t.slug = p_tag
  on conflict do nothing
$$;

-- ── Consent (one row per consent given, with the wording version) ───────

create table if not exists public.consents (
  id           uuid primary key default gen_random_uuid(),
  contact_id   uuid not null references public.contacts (id) on delete cascade,
  kind         text not null check (kind in ('email_marketing', 'sms_marketing', 'privacy', 'community_standards')),
  granted      boolean not null,
  text_version text not null,                  -- consentText.version in src/data/forms.ts
  source       text,
  page         text,
  created_at   timestamptz not null default now()
);
create index if not exists consents_contact_idx on public.consents (contact_id, kind, created_at desc);

-- ── Every form submission, as received (idempotency + a raw record) ─────

create table if not exists public.form_submissions (
  id              uuid primary key default gen_random_uuid(),
  idempotency_key uuid unique,
  form_name       text not null,
  source          text,
  page            text,
  utm             jsonb not null default '{}'::jsonb,
  payload         jsonb not null,
  consent_version text,
  contact_id      uuid references public.contacts (id) on delete set null,
  record_type     text,                         -- applications, sponsor_leads, ...
  record_id       uuid,
  ip_hash         text,
  created_at      timestamptz not null default now()
);
create index if not exists form_submissions_contact_idx on public.form_submissions (contact_id);
create index if not exists form_submissions_created_idx on public.form_submissions (created_at desc);

-- ── Email: suppression list and delivery log ────────────────────────────

create table if not exists public.suppressions (
  email      text primary key check (email = lower(btrim(email))),
  reason     text not null check (reason in ('unsubscribed', 'bounced', 'complained', 'manual')),
  source     text,
  created_at timestamptz not null default now()
);

create table if not exists public.communications (
  id          uuid primary key default gen_random_uuid(),
  contact_id  uuid references public.contacts (id) on delete set null,
  channel     text not null default 'email' check (channel in ('email', 'sms')),
  kind        text not null default 'transactional' check (kind in ('transactional', 'marketing', 'internal')),
  template    text not null,
  subject     text,
  provider    text not null default 'resend',
  provider_id text,
  status      text not null default 'queued'
              check (status in ('queued', 'sent', 'delivered', 'bounced', 'complained', 'failed', 'suppressed')),
  error       text,
  sent_at     timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists communications_contact_idx on public.communications (contact_id, created_at desc);
create unique index if not exists communications_provider_id_idx on public.communications (provider, provider_id)
  where provider_id is not null;

drop trigger if exists communications_touch on public.communications;
create trigger communications_touch before update on public.communications
  for each row execute function app_private.touch_updated_at();

-- ── Staff roles (spec 13.1). Staff sign in with Supabase Auth. ──────────

create table if not exists public.staff_roles (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  role       text not null check (role in ('owner', 'admin', 'crm_manager', 'event_staff')),
  created_by uuid,
  created_at timestamptz not null default now()
);

-- The caller's role, only if they are staff AND signed in with a second
-- factor (aal2). Everything in the admin checks this, inside the database.
create or replace function app_private.staff_role()
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select r.role
    from public.staff_roles r
   where r.user_id = auth.uid()
     and coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
$$;

-- ── Audit log (append-only) ─────────────────────────────────────────────

create table if not exists public.audit_logs (
  id          bigint generated always as identity primary key,
  actor_id    uuid,                            -- staff user id; null = system
  actor_role  text,
  action      text not null,                   -- e.g. application.approve, contacts.export
  entity_type text,
  entity_id   text,
  metadata    jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);
create index if not exists audit_logs_entity_idx on public.audit_logs (entity_type, entity_id);
create index if not exists audit_logs_created_idx on public.audit_logs (created_at desc);

-- Rows can't be edited, and only the retention purge may delete them.
create or replace function app_private.audit_logs_guard()
returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' and current_setting('app.audit_purge', true) = 'on' then
    return old;
  end if;
  raise exception 'audit_logs is append-only';
end;
$$;

drop trigger if exists audit_logs_guard on public.audit_logs;
create trigger audit_logs_guard before update or delete on public.audit_logs
  for each row execute function app_private.audit_logs_guard();

-- ── Analytics (spec 18.2): event names and page only, nothing personal ──

create table if not exists public.analytics_events (
  id         bigint generated always as identity primary key,
  name       text not null check (name in (
               'waitlist_started', 'waitlist_submitted',
               'membership_application_started', 'membership_application_submitted',
               'event_viewed', 'checkout_started', 'registration_confirmed',
               'sponsor_inquiry_submitted', 'email_preference_updated')),
  page       text,
  source     text,
  props      jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists analytics_events_name_time_idx on public.analytics_events (name, created_at desc);

-- ── Private backup of every table (run by the owner in the SQL Editor) ───
--   select jsonb_pretty(app_private.export_all());
-- Returns every row of every table in public (except the rate-limit log) as
-- one JSON document, with counts. Read-only. Keep the result private.

create or replace function app_private.export_all()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t      text;
  rows   jsonb;
  out    jsonb := jsonb_build_object('exported_at', now());
  counts jsonb := '{}'::jsonb;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename <> 'form_rate_limits' order by 1 loop
    execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]'') from public.%I x', t) into rows;
    out := out || jsonb_build_object(t, rows);
    counts := counts || jsonb_build_object(t, jsonb_array_length(rows));
  end loop;
  return out || jsonb_build_object('counts', counts);
end;
$$;

-- ── Lock everything down ────────────────────────────────────────────────

alter table public.contacts          enable row level security;
alter table public.interests         enable row level security;
alter table public.contact_interests enable row level security;
alter table public.tags              enable row level security;
alter table public.contact_tags      enable row level security;
alter table public.consents          enable row level security;
alter table public.form_submissions  enable row level security;
alter table public.suppressions      enable row level security;
alter table public.communications    enable row level security;
alter table public.staff_roles       enable row level security;
alter table public.audit_logs        enable row level security;
alter table public.analytics_events  enable row level security;

revoke all on public.contacts, public.interests, public.contact_interests, public.tags,
              public.contact_tags, public.consents, public.form_submissions, public.suppressions,
              public.communications, public.staff_roles, public.audit_logs, public.analytics_events
  from anon, authenticated;

revoke all on all functions in schema app_private from public, anon, authenticated;
