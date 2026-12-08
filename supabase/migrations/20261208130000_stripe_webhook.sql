-- 006 · Stripe webhook: record verified Stripe events as payments,
-- ticket registrations and memberships.
--
-- The Edge Function supabase/functions/stripe-webhook checks Stripe's
-- signature, then calls public.stripe_record_event() with the service key.
-- Nothing here is callable with the public key.
--
--   • Each Stripe event is handled once (stripe_events, keyed by event id).
--     A replay answers "duplicate" and changes nothing.
--   • Which link was bought is read from the session's payment_link, mapped
--     in payment_links below. Products, prices and links in Stripe are not
--     touched.
--   • Buyers become contacts by email. Buying is not consent to marketing
--     email: no consent is recorded and no one is opted in.
--   • Subscription events that arrive before their checkout are kept as
--     "deferred" and applied once the checkout arrives.
--   • Works with Stripe API versions before and after 2025-03-31 (fields
--     that moved are read from both places).
--
-- Safe to run twice. Rollback: supabase/rollbacks/20261208130000_stripe_webhook.down.sql

create table if not exists public.stripe_events (
  id           text primary key,              -- evt_…
  type         text not null,
  livemode     boolean not null default true,
  created_at   timestamptz,                   -- when Stripe created it
  outcome      text not null check (outcome in ('processed', 'ignored', 'deferred', 'needs_review', 'error')),
  detail       text,
  payload      jsonb not null,
  received_at  timestamptz not null default now(),
  processed_at timestamptz
);
create index if not exists stripe_events_outcome_idx on public.stripe_events (outcome, received_at desc);

-- Our Stripe Payment Links (backups/2026-12-08/stripe-catalog.json).
create table if not exists public.payment_links (
  stripe_payment_link_id text primary key,
  kind                   text not null check (kind in ('ticket', 'membership', 'sponsorship')),
  ticket_type_id         uuid references public.ticket_types (id) on delete set null,
  plan                   text,
  url                    text not null,
  created_at             timestamptz not null default now(),
  check ((kind = 'ticket') = (ticket_type_id is not null))
);

insert into public.payment_links (stripe_payment_link_id, kind, ticket_type_id, plan, url)
select 'plink_1UjAwTR4idcbE6dgeSgQUMxP', 'ticket', tt.id, null, 'https://buy.stripe.com/5kQ7sN1IRbRugvpacz8og00'
  from public.ticket_types tt join public.events e on e.id = tt.event_id
 where e.slug = 'sunset-social' and tt.code = 'ga'
on conflict (stripe_payment_link_id) do nothing;
insert into public.payment_links (stripe_payment_link_id, kind, ticket_type_id, plan, url)
select 'plink_1UjAwVR4idcbE6dg617dH6Rh', 'ticket', tt.id, null, 'https://buy.stripe.com/5kQdRb3QZ8Fi1AvbgD8og01'
  from public.ticket_types tt join public.events e on e.id = tt.event_id
 where e.slug = 'sunset-social' and tt.code = 'vip'
on conflict (stripe_payment_link_id) do nothing;
insert into public.payment_links (stripe_payment_link_id, kind, ticket_type_id, plan, url)
values ('plink_1UjAwWR4idcbE6dgWzqiAHdq', 'membership', null, 'founding', 'https://buy.stripe.com/fZu9AVafng7K5QL5Wj8og02')
on conflict (stripe_payment_link_id) do nothing;

-- Newest Stripe event applied to a membership: older ones arriving late are skipped.
alter table public.memberships add column if not exists last_event_at timestamptz;

alter table public.stripe_events enable row level security;
alter table public.payment_links enable row level security;
revoke all on public.stripe_events, public.payment_links from anon, authenticated;

-- ── Email the club about something that needs a person ───────────────────
-- Same mechanism as the form alerts (Resend via pg_net, key in Vault).
-- IDs and amounts only; never secrets. Silent if email isn't set up.
create or replace function app_private.alert_admin(subject text, body text)
returns void
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare v_key text;
begin
  if to_regclass('vault.decrypted_secrets') is null or to_regproc('net.http_post') is null then
    return;
  end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v_key using 'resend_api_key';
  if coalesce(v_key, '') = '' then
    return;
  end if;
  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
    using 'https://api.resend.com/emails',
          jsonb_build_object('Authorization', 'Bearer ' || v_key, 'Content-Type', 'application/json'),
          jsonb_build_object('from', 'Desert Social Club <onboarding@resend.dev>',
                             'to', jsonb_build_array('info@desertsocialaz.com'),
                             'subject', left(subject, 150), 'text', body);
exception when others then
  return;
end;
$$;

create or replace function app_private.unix_ts(v text)
returns timestamptz language sql immutable as $$
  select case when v ~ '^\d+$' then to_timestamp(v::bigint) end
$$;

-- ── Membership status from a subscription object ─────────────────────────
create or replace function app_private.apply_subscription(sub jsonb, event_at timestamptz)
returns text  -- 'processed', 'deferred' or 'ignored'
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  m public.memberships;
  v_status text := case sub->>'status'
    when 'active' then 'active' when 'trialing' then 'active'
    when 'past_due' then 'past_due' when 'unpaid' then 'past_due' when 'paused' then 'past_due'
    when 'canceled' then 'cancelled'
    when 'incomplete' then 'pending' when 'incomplete_expired' then 'expired'
    else null end;
begin
  select * into m from public.memberships where provider_subscription_id = sub->>'id';
  if m.id is null then
    return 'deferred';
  end if;
  if m.last_event_at is not null and event_at < m.last_event_at then
    return 'ignored';  -- an older event arriving late
  end if;
  update public.memberships set
    status             = coalesce(v_status, status),
    current_period_end = coalesce(app_private.unix_ts(sub->>'current_period_end'),
                                  app_private.unix_ts(sub->'items'->'data'->0->>'current_period_end'),
                                  current_period_end),
    cancel_at          = app_private.unix_ts(sub->>'cancel_at'),
    started_at         = coalesce(started_at, app_private.unix_ts(sub->>'start_date')),
    last_event_at      = event_at
  where id = m.id;
  return 'processed';
end;
$$;

-- ── The entry point ──────────────────────────────────────────────────────
create or replace function public.stripe_record_event(event jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id      text := event->>'id';
  v_type    text := event->>'type';
  v_at      timestamptz := coalesce(app_private.unix_ts(event->>'created'), now());
  obj       jsonb := event->'data'->'object';
  prev      text;
  outcome   text := 'ignored';
  detail    text;
  link      public.payment_links;
  tt        public.ticket_types;
  v_email   text;
  v_name    text;
  v_contact uuid;
  v_payment uuid;
  v_sub     text;
  v_pi      text;
  d         record;
begin
  if v_id is null or v_type is null or jsonb_typeof(obj) is distinct from 'object' then
    raise exception 'not a Stripe event';
  end if;

  -- Once only. Deferred events and earlier failures are tried again.
  select s.outcome into prev from public.stripe_events s where s.id = v_id for update;
  if prev in ('processed', 'ignored', 'needs_review') then
    return jsonb_build_object('ok', true, 'duplicate', true, 'outcome', prev);
  end if;

  if v_type in ('checkout.session.completed', 'checkout.session.async_payment_succeeded') then
    select * into link from public.payment_links where stripe_payment_link_id = obj->>'payment_link';
    if link.stripe_payment_link_id is null then
      detail := 'Not one of our payment links: ' || coalesce(obj->>'payment_link', 'none');
    elsif obj->>'payment_status' not in ('paid', 'no_payment_required') then
      outcome := 'deferred';
      detail := 'Payment not complete yet (' || coalesce(obj->>'payment_status', '?') || ')';
    else
      v_email := app_private.normalize_email(obj->'customer_details'->>'email');
      v_name  := app_private.clean(obj->'customer_details'->>'name');
      if v_email is null or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' then
        outcome := 'needs_review';
        detail := 'Paid checkout without a usable email: session ' || (obj->>'id');
      else
        -- The buyer: fill gaps only; buying is not consent to marketing email.
        insert into public.contacts as c (email, first_name, last_name, phone, source)
        values (v_email, nullif(split_part(coalesce(v_name, ''), ' ', 1), ''),
                nullif(btrim(regexp_replace(coalesce(v_name, ''), '^\S+', '')), ''),
                app_private.clean(obj->'customer_details'->>'phone'), 'stripe_checkout')
        on conflict (email) do update set
          first_name = coalesce(c.first_name, excluded.first_name),
          last_name  = coalesce(c.last_name, excluded.last_name),
          phone      = coalesce(c.phone, excluded.phone),
          status     = 'active', archived_at = null,
          last_activity_at = now()
        returning c.id into v_contact;

        insert into public.payments
          (provider_event_id, kind, status, amount_cents, currency, contact_id, customer_id,
           checkout_id, payment_intent_id, livemode)
        values
          (v_id, link.kind, 'paid', coalesce((obj->>'amount_total')::integer, 0), coalesce(obj->>'currency', 'usd'),
           v_contact, obj->>'customer', obj->>'id', obj->>'payment_intent', coalesce((event->>'livemode')::boolean, true))
        on conflict (provider, checkout_id) where checkout_id is not null and kind <> 'other' do nothing
        returning id into v_payment;

        if v_payment is null then
          detail := 'Checkout already recorded: ' || (obj->>'id');
        elsif link.kind = 'ticket' then
          select * into tt from public.ticket_types where id = link.ticket_type_id;
          insert into public.registrations
            (event_id, contact_id, ticket_type_id, kind, status, party_size, vip_interest, payment_id, source)
          values (tt.event_id, v_contact, tt.id, 'ticket', 'paid', 1, tt.code = 'vip', v_payment, 'stripe_checkout');
          update public.registrations set status = 'converted'
           where event_id = tt.event_id and contact_id = v_contact and kind = 'request'
             and status in ('requested', 'invited');
          outcome := 'processed';
          detail := tt.code || ' ticket for ' || v_email;
        elsif link.kind = 'membership' then
          v_sub := obj->>'subscription';
          insert into public.memberships as m
            (contact_id, plan, status, started_at, provider_customer_id, provider_subscription_id, last_event_at)
          values (v_contact, coalesce(link.plan, 'founding'), 'active', v_at, obj->>'customer', v_sub, null)
          on conflict (provider_subscription_id) do update set
            contact_id = excluded.contact_id,
            provider_customer_id = excluded.provider_customer_id;
          perform app_private.tag_contact(v_contact, 'member');
          outcome := 'processed';
          detail := 'membership for ' || v_email;
          -- Apply subscription events that arrived before this checkout, oldest first.
          for d in
            select s.id, s.payload, s.created_at from public.stripe_events s
             where s.outcome = 'deferred' and s.type like 'customer.subscription.%'
               and s.payload->'data'->'object'->>'id' = v_sub
             order by s.created_at
          loop
            update public.stripe_events
               set outcome = app_private.apply_subscription(d.payload->'data'->'object', d.created_at),
                   processed_at = now()
             where id = d.id;
          end loop;
        else
          outcome := 'processed';
          detail := 'sponsorship payment from ' || v_email;
        end if;
      end if;
    end if;

  elsif v_type = 'checkout.session.async_payment_failed' then
    outcome := 'needs_review';
    detail := 'A delayed payment failed: session ' || (obj->>'id');

  elsif v_type in ('customer.subscription.created', 'customer.subscription.updated', 'customer.subscription.deleted') then
    outcome := app_private.apply_subscription(obj, v_at);
    detail := 'subscription ' || (obj->>'id') || ' is ' || coalesce(obj->>'status', '?');

  elsif v_type = 'invoice.paid' then
    v_sub := coalesce(obj->>'subscription', obj->'parent'->'subscription_details'->>'subscription');
    if v_sub is null then
      detail := 'Invoice without a subscription';
    elsif not exists (select 1 from public.memberships where provider_subscription_id = v_sub) then
      outcome := 'deferred';
      detail := 'Membership not on record yet: ' || v_sub;
    else
      update public.memberships set
        current_period_end = greatest(current_period_end,
                                      app_private.unix_ts(obj->'lines'->'data'->0->'period'->>'end'))
       where provider_subscription_id = v_sub;
      -- The first invoice is the checkout itself, already recorded.
      if obj->>'billing_reason' is distinct from 'subscription_create' then
        insert into public.payments (provider_event_id, kind, status, amount_cents, currency, contact_id, customer_id, livemode)
        select v_id, 'membership', 'paid', coalesce((obj->>'amount_paid')::integer, 0), coalesce(obj->>'currency', 'usd'),
               m.contact_id, obj->>'customer', coalesce((event->>'livemode')::boolean, true)
          from public.memberships m where m.provider_subscription_id = v_sub;
      end if;
      outcome := 'processed';
      detail := 'renewal recorded for ' || v_sub;
    end if;

  elsif v_type = 'invoice.payment_failed' then
    outcome := 'needs_review';
    detail := 'A membership payment failed: invoice ' || (obj->>'id') || ', customer ' || coalesce(obj->>'customer', '?');

  elsif v_type = 'charge.refunded' then
    v_pi := obj->>'payment_intent';
    select id into v_payment from public.payments where payment_intent_id = v_pi;
    if v_payment is null then
      detail := 'Refund for a payment not on record: ' || coalesce(v_pi, obj->>'id');
    else
      update public.payments
         set status = case when (obj->>'amount_refunded')::bigint >= (obj->>'amount')::bigint
                           then 'refunded' else 'partially_refunded' end
       where id = v_payment;
      if (obj->>'amount_refunded')::bigint >= (obj->>'amount')::bigint then
        update public.registrations set status = 'refunded' where payment_id = v_payment;
      end if;
      outcome := 'processed';
      detail := 'refund recorded for ' || v_pi;
    end if;

  else
    detail := 'Not an event we act on';
  end if;

  insert into public.stripe_events (id, type, livemode, created_at, outcome, detail, payload, processed_at)
  values (v_id, v_type, coalesce((event->>'livemode')::boolean, true), v_at, outcome, detail, event, now())
  on conflict (id) do update set outcome = excluded.outcome, detail = excluded.detail,
    payload = excluded.payload, processed_at = now();

  if outcome = 'needs_review' then
    perform app_private.alert_admin('Stripe: needs a look (' || v_type || ')',
      detail || E'\n\nStripe event: ' || v_id || E'\nOpen it in Stripe: https://dashboard.stripe.com/events/' || v_id);
  end if;

  return jsonb_build_object('ok', true, 'outcome', outcome, 'detail', detail);
end;
$$;

-- Called by the Edge Function when stripe_record_event itself failed, so a
-- person hears about it once (Stripe keeps retrying on its own).
create or replace function public.stripe_report_failure(event_id text, event_type text, message text)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.stripe_events (id, type, outcome, detail, payload)
  values (left(event_id, 255), coalesce(left(event_type, 100), 'unknown'), 'error', left(message, 500), '{}'::jsonb)
  on conflict (id) do nothing;
  if found then
    perform app_private.alert_admin('Stripe webhook failed (' || coalesce(event_type, '?') || ')',
      'The payment webhook could not record a Stripe event. Stripe will retry it automatically.'
      || E'\n\nEvent: ' || coalesce(event_id, '?') || E'\nError: ' || left(coalesce(message, ''), 500)
      || E'\nOpen it in Stripe: https://dashboard.stripe.com/events/' || coalesce(event_id, ''));
  end if;
end;
$$;

revoke all on function public.stripe_record_event(jsonb) from public, anon, authenticated;
revoke all on function public.stripe_report_failure(text, text, text) from public, anon, authenticated;
grant execute on function public.stripe_record_event(jsonb) to service_role;
grant execute on function public.stripe_report_failure(text, text, text) to service_role;
revoke all on function app_private.alert_admin(text, text), app_private.unix_ts(text),
                       app_private.apply_subscription(jsonb, timestamptz)
  from public, anon, authenticated;

notify pgrst, 'reload schema';
