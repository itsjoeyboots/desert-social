-- 002 · Applications, memberships, events, ticket types, registrations,
-- payments, sponsor leads and general inquiries.
--
-- Additive only. Safe to run twice.
-- Rollback: supabase/rollbacks/20261208120100_programme.down.sql
--
-- `legacy_id` columns point at the row in the original form tables
-- (membership_applications, partner_inquiries, contact_messages, event_rsvps)
-- that a record was copied from. See 003.

-- ── Membership applications (spec 12.3), reviewed by hand ───────────────

create table if not exists public.applications (
  id              uuid primary key default gen_random_uuid(),
  contact_id      uuid not null references public.contacts (id) on delete cascade,
  answers         jsonb not null default '{}'::jsonb,
  status          text not null default 'submitted'
                  check (status in ('submitted', 'reviewing', 'more_info', 'approved', 'declined', 'withdrawn')),
  reviewed_by     uuid,
  reviewed_at     timestamptz,
  decision_reason text,                         -- internal; never shown to the applicant
  internal_notes  text,                         -- internal; excluded from exports by default
  source          text,
  legacy_id       uuid unique,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index if not exists applications_status_idx on public.applications (status, created_at desc);
create index if not exists applications_contact_idx on public.applications (contact_id);

-- ── Memberships (created by the Stripe webhook, phase 5) ────────────────

create table if not exists public.memberships (
  id                       uuid primary key default gen_random_uuid(),
  contact_id               uuid not null references public.contacts (id) on delete cascade,
  plan                     text not null default 'founding',
  status                   text not null default 'pending'
                           check (status in ('pending', 'active', 'past_due', 'cancelled', 'expired')),
  started_at               timestamptz,
  current_period_end       timestamptz,
  cancel_at                timestamptz,
  provider                 text not null default 'stripe',
  provider_customer_id     text,
  provider_subscription_id text unique,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now()
);
create index if not exists memberships_status_idx on public.memberships (status);
create index if not exists memberships_contact_idx on public.memberships (contact_id);

-- ── Events and ticket types (mirror src/data/events.ts) ─────────────────

create table if not exists public.events (
  id                uuid primary key default gen_random_uuid(),
  slug              text not null unique check (slug ~ '^[a-z0-9-]+$'),
  title             text not null,
  format            text,
  starts_at         timestamptz,                -- null until the date is set
  ends_at           timestamptz,
  timezone          text not null default 'America/Phoenix',
  venue_name        text,
  area              text,
  venue_visibility  text not null default 'after_reservation'
                    check (venue_visibility in ('public', 'after_reservation', 'after_approval')),
  access_type       text not null default 'request' check (access_type in ('public', 'request', 'members')),
  capacity          integer check (capacity is null or capacity > 0),
  status            text not null default 'draft'
                    check (status in ('draft', 'announced', 'on_sale', 'sold_out', 'completed', 'cancelled')),
  age_requirement   text,                       -- venue-approved
  accessibility     text,                       -- venue-approved
  safety_notes      text,                       -- venue-approved, word for word
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);
create index if not exists events_starts_idx on public.events (starts_at);

create table if not exists public.ticket_types (
  id               uuid primary key default gen_random_uuid(),
  event_id         uuid not null references public.events (id) on delete cascade,
  code             text not null check (code ~ '^[a-z0-9-]+$'),
  name             text not null,
  price_cents      integer not null check (price_cents >= 0),
  currency         text not null default 'usd',
  capacity         integer check (capacity is null or capacity > 0),
  sales_start      timestamptz,
  sales_end        timestamptz,
  benefits         text[] not null default '{}',
  payment_link_url text,                        -- Stripe Payment Link (public)
  payment_price_id text,                        -- Stripe price id, filled by the webhook phase
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  unique (event_id, code)
);

insert into public.events (slug, title, format, area, venue_visibility, access_type, capacity, status)
values ('sunset-social', 'Sunset Social', 'Rooftop social', 'Gilbert · East Valley',
        'after_reservation', 'request', 75, 'draft')
on conflict (slug) do nothing;

insert into public.ticket_types (event_id, code, name, price_cents, capacity, payment_link_url)
select e.id, t.code, t.name, t.price_cents, t.capacity, t.link
  from public.events e
  cross join (values
    ('ga',  'General admission',     3900, 60, 'https://buy.stripe.com/5kQ7sN1IRbRugvpacz8og00'),
    ('vip', 'VIP Sunset Experience', 7900, 15, 'https://buy.stripe.com/5kQdRb3QZ8Fi1AvbgD8og01')
  ) as t (code, name, price_cents, capacity, link)
 where e.slug = 'sunset-social'
on conflict (event_id, code) do nothing;

-- ── Payments (written only by the verified Stripe webhook) ──────────────

create table if not exists public.payments (
  id                 uuid primary key default gen_random_uuid(),
  provider           text not null default 'stripe',
  provider_event_id  text not null unique,      -- Stripe event id: replays are ignored
  kind               text not null check (kind in ('ticket', 'membership', 'sponsorship', 'other')),
  status             text not null check (status in ('paid', 'pending', 'failed', 'refunded', 'partially_refunded')),
  amount_cents       integer not null,
  currency           text not null default 'usd',
  contact_id         uuid references public.contacts (id) on delete set null,
  customer_id        text,
  checkout_id        text,
  payment_intent_id  text,
  livemode           boolean not null default true,
  created_at         timestamptz not null default now()
);
create index if not exists payments_contact_idx on public.payments (contact_id);
create unique index if not exists payments_checkout_idx on public.payments (provider, checkout_id)
  where checkout_id is not null and kind <> 'other';

-- ── Registrations: requests for access and tickets ──────────────────────

create table if not exists public.registrations (
  id              uuid primary key default gen_random_uuid(),
  event_id        uuid not null references public.events (id) on delete cascade,
  contact_id      uuid not null references public.contacts (id) on delete cascade,
  ticket_type_id  uuid references public.ticket_types (id) on delete set null,
  kind            text not null default 'request' check (kind in ('request', 'ticket', 'comp')),
  -- request:  requested → invited / declined / cancelled, or converted (they bought a ticket)
  -- ticket:   pending → paid → refunded / cancelled
  status          text not null default 'requested'
                  check (status in ('requested', 'invited', 'declined', 'converted',
                                    'pending', 'paid', 'refunded', 'cancelled')),
  party_size      integer not null default 1 check (party_size between 1 and 10),
  vip_interest    boolean not null default false,
  payment_id      uuid references public.payments (id) on delete set null,
  checked_in_at   timestamptz,
  source          text,
  legacy_id       uuid unique,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index if not exists registrations_event_idx on public.registrations (event_id, status);
create index if not exists registrations_contact_idx on public.registrations (contact_id);
-- One open request per person per event; a second request updates the first.
create unique index if not exists registrations_one_request_idx on public.registrations (event_id, contact_id)
  where kind = 'request';

-- ── Sponsor leads (spec 9.3) ────────────────────────────────────────────

create table if not exists public.sponsor_leads (
  id             uuid primary key default gen_random_uuid(),
  contact_id     uuid not null references public.contacts (id) on delete cascade,
  organization   text not null,
  industry       text,
  website        text,
  instagram      text,
  tier_interest  text,
  scope          text,
  budget         text,
  contact_method text,
  goals          text,
  notes          text,
  -- closed = an older inquiry that was closed before outcomes were recorded
  stage          text not null default 'new'
                 check (stage in ('new', 'contacted', 'meeting', 'proposal', 'won', 'lost', 'closed')),
  next_action    text,
  next_action_at timestamptz,
  owner_id       uuid,
  source         text,
  legacy_id      uuid unique,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index if not exists sponsor_leads_stage_idx on public.sponsor_leads (stage, created_at desc);
create index if not exists sponsor_leads_contact_idx on public.sponsor_leads (contact_id);

-- ── General inquiries (the contact page) ────────────────────────────────

create table if not exists public.inquiries (
  id         uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts (id) on delete cascade,
  topic      text not null,
  message    text not null,
  status     text not null default 'new' check (status in ('new', 'replied', 'closed')),
  source     text,
  legacy_id  uuid unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists inquiries_status_idx on public.inquiries (status, created_at desc);
create index if not exists inquiries_contact_idx on public.inquiries (contact_id);

-- ── updated_at, row-level security ──────────────────────────────────────

do $$
declare t text;
begin
  foreach t in array array['applications', 'memberships', 'events', 'ticket_types',
                           'registrations', 'sponsor_leads', 'inquiries'] loop
    execute format('drop trigger if exists %1$s_touch on public.%1$I', t);
    execute format('create trigger %1$s_touch before update on public.%1$I
                      for each row execute function app_private.touch_updated_at()', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end;
$$;

alter table public.payments enable row level security;
revoke all on public.payments from anon, authenticated;
