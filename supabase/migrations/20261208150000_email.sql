-- 008 · Email: confirmations, reminders, club news and unsubscribe (spec 14).
--
-- How an email goes out:
--   1. Something happens in the database (a form, a decision, a payment) and a
--      trigger queues one row in communications. A dedupe key means each email
--      is queued once, however often the trigger fires.
--   2. The insert pings the send-email Edge Function (pg_net), and pg_cron
--      sweeps every 10 minutes in case a ping is lost.
--   3. send-email calls email_claim(): this decides, per row, whether it may
--      go (rules below), marks the rest 'suppressed' with the reason, and
--      returns fresh details to write the email from. Rows hold ids only.
--   4. send-email sends through Resend and reports back with email_result().
--      Resend's delivery reports come back through email_event().
--
-- Who gets what:
--   • Confirmations, decisions, tickets and reminders (transactional) go to
--     anyone, unless their address bounced, complained or was blocked by hand.
--   • Club news (marketing) needs a yes to email, no suppression of any kind,
--     an active contact and the club's mailing address in the footer.
--   • mode 'test' (the default until launch): only the team's own addresses
--     receive anything; everyone else's email is logged as suppressed.
--
-- Unsubscribing writes a consent row (granted = false), a suppression and an
-- analytics event. Resubscribing never lifts a bounce or a complaint.
--
-- Safe to run twice. Rollback: supabase/rollbacks/20261208150000_email.down.sql

-- ── Settings (one row; changed by hand in the SQL Editor) ───────────────

create table if not exists app_private.email_settings (
  id             boolean primary key default true check (id),
  mode           text not null default 'test' check (mode in ('off', 'test', 'live')),
  from_address   text not null default 'Desert Social Club <onboarding@resend.dev>',
  reply_to       text not null default 'info@desertsocialaz.com',
  site_url       text not null default 'https://desertsocialaz.com',
  functions_url  text default 'https://morrbqpugsjgqrvqijqv.supabase.co/functions/v1',
  postal_address text,                          -- required by law in club news; set by the owner
  updated_at     timestamptz not null default now()
);
insert into app_private.email_settings (id) values (true) on conflict (id) do nothing;
revoke all on app_private.email_settings from public, anon, authenticated;

create or replace function app_private.email_from() returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select from_address from app_private.email_settings limit 1),
                  'Desert Social Club <onboarding@resend.dev>')
$$;

-- ── Club news messages ──────────────────────────────────────────────────

create table if not exists public.broadcasts (
  id             uuid primary key default gen_random_uuid(),
  subject        text not null check (length(subject) between 1 and 150),
  body           text not null check (length(body) between 1 and 20000),
  segment        text not null,
  segment_status text,
  test           boolean not null default false,
  recipients     integer not null default 0,
  created_by     uuid,
  created_at     timestamptz not null default now()
);
create index if not exists broadcasts_created_idx on public.broadcasts (created_at desc);
alter table public.broadcasts enable row level security;
revoke all on public.broadcasts from anon, authenticated;

-- ── The email log gains what the sender needs ───────────────────────────

alter table public.communications
  add column if not exists payload      jsonb not null default '{}'::jsonb,  -- ids only
  add column if not exists dedupe_key   text,
  add column if not exists to_email     text,      -- only for a test sent to a team member
  add column if not exists attempts     integer not null default 0,
  add column if not exists claimed_at   timestamptz,
  add column if not exists broadcast_id uuid references public.broadcasts (id) on delete set null;
create unique index if not exists communications_dedupe_idx on public.communications (dedupe_key)
  where dedupe_key is not null;
create index if not exists communications_queued_idx on public.communications (created_at)
  where status = 'queued';
create index if not exists communications_broadcast_idx on public.communications (broadcast_id)
  where broadcast_id is not null;

-- ── Queueing ────────────────────────────────────────────────────────────

create or replace function app_private.queue_email(
  p_contact uuid, p_template text, p_kind text, p_payload jsonb, p_dedupe text
) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if p_contact is null then
    return null;
  end if;
  insert into public.communications (contact_id, kind, template, payload, dedupe_key)
  values (p_contact, p_kind, p_template, coalesce(p_payload, '{}'::jsonb), p_dedupe)
  on conflict (dedupe_key) where dedupe_key is not null do nothing
  returning id into v_id;
  return v_id;
end;
$$;

-- New-site forms (submit_form_v2). The original site's forms send nothing.
create or replace function app_private.email_on_submission() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.form_name = 'waitlist' then
    perform app_private.queue_email(new.contact_id, 'waitlist_welcome', 'transactional', '{}'::jsonb,
                                    'waitlist_welcome:' || new.contact_id);
  elsif new.form_name = 'membership' and new.record_type = 'applications' then
    perform app_private.queue_email(new.contact_id, 'application_received', 'transactional',
                                    jsonb_build_object('application_id', new.record_id),
                                    'application_received:' || new.record_id);
  elsif new.form_name = 'sponsor' and new.record_type = 'sponsor_leads' then
    perform app_private.queue_email(new.contact_id, 'sponsor_received', 'transactional',
                                    jsonb_build_object('sponsor_lead_id', new.record_id),
                                    'sponsor_received:' || new.record_id);
  end if;
  return new;
end;
$$;

drop trigger if exists email_on_submission on public.form_submissions;
create trigger email_on_submission after insert on public.form_submissions
  for each row execute function app_private.email_on_submission();

-- A decision on an application (the reason stays internal; never emailed).
create or replace function app_private.email_on_application() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.status in ('approved', 'declined') and new.status is distinct from old.status then
    perform app_private.queue_email(new.contact_id, 'application_' || new.status, 'transactional',
                                    jsonb_build_object('application_id', new.id),
                                    'application_' || new.status || ':' || new.id);
  end if;
  return new;
end;
$$;

drop trigger if exists email_on_application on public.applications;
create trigger email_on_application after update of status on public.applications
  for each row execute function app_private.email_on_application();

-- An invitation to buy, and a ticket bought.
create or replace function app_private.email_on_registration() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.kind = 'request' and new.status = 'invited'
     and (tg_op = 'INSERT' or old.status is distinct from 'invited') then
    perform app_private.queue_email(new.contact_id, 'request_invited', 'transactional',
                                    jsonb_build_object('registration_id', new.id), 'request_invited:' || new.id);
  elsif new.kind = 'ticket' and new.status = 'paid'
     and (tg_op = 'INSERT' or old.status is distinct from 'paid') then
    perform app_private.queue_email(new.contact_id, 'ticket_confirmed', 'transactional',
                                    jsonb_build_object('registration_id', new.id), 'ticket_confirmed:' || new.id);
  end if;
  return new;
end;
$$;

drop trigger if exists email_on_registration on public.registrations;
create trigger email_on_registration after insert or update of status on public.registrations
  for each row execute function app_private.email_on_registration();

create or replace function app_private.email_on_membership() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.status = 'active' then
    perform app_private.queue_email(new.contact_id, 'membership_welcome', 'transactional',
                                    jsonb_build_object('membership_id', new.id), 'membership_welcome:' || new.id);
  end if;
  return new;
end;
$$;

drop trigger if exists email_on_membership on public.memberships;
create trigger email_on_membership after insert on public.memberships
  for each row execute function app_private.email_on_membership();

-- Daily (9:00 Phoenix time): a reminder the day before, a thank-you the day after.
create or replace function app_private.queue_event_emails(
  p_today date default (now() at time zone 'America/Phoenix')::date
) returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n integer := 0;
  r record;
begin
  for r in
    select g.id, g.contact_id, 'event_reminder' as template
      from public.registrations g join public.events e on e.id = g.event_id
     where g.status = 'paid' and e.status not in ('draft', 'cancelled')
       and (e.starts_at at time zone e.timezone)::date = p_today + 1
    union all
    select g.id, g.contact_id, 'event_thanks'
      from public.registrations g join public.events e on e.id = g.event_id
     where g.checked_in_at is not null and e.status <> 'cancelled'
       and (e.starts_at at time zone e.timezone)::date = p_today - 1
  loop
    if app_private.queue_email(r.contact_id, r.template, 'transactional',
                               jsonb_build_object('registration_id', r.id), r.template || ':' || r.id) is not null then
      n := n + 1;
    end if;
  end loop;
  return n;
end;
$$;

-- ── Waking the sender ───────────────────────────────────────────────────
-- Needs pg_net, the Vault secret 'email_worker_secret' and functions_url.
-- Silent without them (as in local tests): the 10-minute sweep catches up.

create or replace function app_private.kick_email_worker() returns void
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  v_secret text;
  v_url    text;
begin
  if to_regclass('vault.decrypted_secrets') is null or to_regproc('net.http_post') is null then
    return;
  end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1'
     into v_secret using 'email_worker_secret';
  select functions_url into v_url from app_private.email_settings limit 1;
  if coalesce(v_secret, '') = '' or coalesce(v_url, '') = '' then
    return;
  end if;
  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
    using v_url || '/send-email',
          jsonb_build_object('Content-Type', 'application/json', 'x-worker-secret', v_secret),
          '{}'::jsonb;
exception when others then
  return;
end;
$$;

create or replace function app_private.email_sweep() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if exists (select 1 from public.communications where status = 'queued' and attempts < 5) then
    perform app_private.kick_email_worker();
  end if;
end;
$$;

create or replace function app_private.email_on_queue() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if exists (select 1 from inserted where status = 'queued') then
    perform app_private.kick_email_worker();
  end if;
  return null;
end;
$$;

drop trigger if exists email_on_queue on public.communications;
create trigger email_on_queue after insert on public.communications
  referencing new table as inserted
  for each statement execute function app_private.email_on_queue();

-- ── What an email says (read fresh when it is sent) ─────────────────────

create or replace function app_private.event_info(e public.events, p_venue boolean) returns jsonb
language sql stable as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'title', e.title,
    'format', e.format,
    'when', case when e.starts_at is not null then
              to_char(e.starts_at at time zone e.timezone, 'FMDay, FMMonth FMDD') || ' at ' ||
              to_char(e.starts_at at time zone e.timezone, 'FMHH12:MI AM') ||
              coalesce('–' || to_char(e.ends_at at time zone e.timezone, 'FMHH12:MI AM'), '') end,
    'area', e.area,
    'venue', case when p_venue then e.venue_name end,
    'age', e.age_requirement,
    'accessibility', e.accessibility,
    'safety', e.safety_notes,
    'path', '/events/' || e.slug || '/'))
$$;

create or replace function app_private.email_data(c public.communications) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  d  jsonb;
  g  public.registrations;
  e  public.events;
  b  public.broadcasts;
  v_name text;
begin
  d := jsonb_build_object('first_name', coalesce((select first_name from public.contacts where id = c.contact_id), ''));
  case c.template
    when 'waitlist_welcome', 'application_received', 'application_declined' then
      null;
    when 'application_approved' then
      d := d || jsonb_build_object('membership_link',
             (select url from public.payment_links where kind = 'membership' order by created_at limit 1));
    when 'sponsor_received' then
      select organization into v_name from public.sponsor_leads where id = (c.payload->>'sponsor_lead_id')::uuid;
      if not found then return null; end if;
      d := d || jsonb_build_object('organization', v_name);
    when 'membership_welcome' then
      select plan into v_name from public.memberships where id = (c.payload->>'membership_id')::uuid;
      if not found then return null; end if;
      d := d || jsonb_build_object('plan', v_name);
    when 'request_invited', 'ticket_confirmed', 'event_reminder', 'event_thanks' then
      select * into g from public.registrations where id = (c.payload->>'registration_id')::uuid;
      if not found then return null; end if;
      select * into e from public.events where id = g.event_id;
      d := d || jsonb_build_object(
        'event', app_private.event_info(e,
                   e.venue_visibility = 'public' or g.status = 'paid'
                   or (g.status = 'invited' and e.venue_visibility = 'after_approval')),
        'ticket', (select name from public.ticket_types where id = g.ticket_type_id),
        'party_size', g.party_size);
      if c.template = 'request_invited' then
        d := d || jsonb_build_object('links', (
          select coalesce(jsonb_agg(jsonb_build_object('name', t.name, 'price_cents', t.price_cents, 'url', t.payment_link_url)
                                    order by t.price_cents), '[]'::jsonb)
            from public.ticket_types t where t.event_id = e.id and t.payment_link_url is not null));
      end if;
    when 'broadcast' then
      select * into b from public.broadcasts where id = c.broadcast_id;
      if not found then return null; end if;
      d := d || jsonb_build_object('subject', b.subject, 'body', b.body, 'test', b.test);
    else
      return null;
  end case;
  return d;
end;
$$;

-- ── For the send-email function only (service role) ─────────────────────

create or replace function public.email_claim(lim integer default 25) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  s       app_private.email_settings;
  c       public.communications;
  ct      public.contacts;
  v_to    text;
  v_sup   text;
  v_block text;
  v_state text;
  v_data  jsonb;
  jobs    jsonb := '[]'::jsonb;
begin
  select * into s from app_private.email_settings limit 1;
  for c in
    select * from public.communications
     where status = 'queued' and attempts < 5
       and (claimed_at is null or claimed_at < now() - interval '5 minutes')
     order by created_at
     limit greatest(1, least(coalesce(lim, 25), 100))
     for update skip locked
  loop
    ct := null;
    v_data := null;
    select * into ct from public.contacts where id = c.contact_id;
    v_to := app_private.normalize_email(coalesce(c.to_email, ct.email));
    v_sup := (select reason from public.suppressions where email = v_to);
    v_state := 'suppressed';
    v_block := case
      when v_to is null then 'No email address'
      when s.mode = 'off' then 'Sending is switched off'
      when v_sup in ('bounced', 'complained', 'manual') then 'Address blocked (' || v_sup || ')'
      when c.kind = 'marketing' and (v_sup is not null or not ct.email_opt_in or ct.status <> 'active')
        then 'Not subscribed to club news'
      when c.kind = 'marketing' and s.postal_address is null then 'No mailing address set for club news'
      when s.mode = 'test' and not exists (
             select 1 from auth.users u join public.staff_roles r on r.user_id = u.id
              where lower(u.email) = v_to)
        then 'Not live yet: only the team gets email'
    end;
    if v_to is null then
      v_state := 'failed';
    end if;
    if v_block is null then
      v_data := app_private.email_data(c);
      if v_data is null then
        v_block := 'What this email was about no longer exists';
        v_state := 'failed';
      end if;
    end if;

    if v_block is not null then
      update public.communications set status = v_state, error = v_block, claimed_at = now() where id = c.id;
    else
      update public.communications set claimed_at = now(), attempts = attempts + 1 where id = c.id;
      jobs := jobs || jsonb_build_object('id', c.id, 'template', c.template, 'kind', c.kind,
                                         'to', v_to, 'contact_id', c.contact_id, 'data', v_data);
    end if;
  end loop;

  return jsonb_build_object(
    'settings', jsonb_build_object('from', s.from_address, 'reply_to', s.reply_to,
                                   'site_url', s.site_url, 'postal_address', s.postal_address),
    'jobs', jobs);
end;
$$;

-- outcome: sent · failed (give up) · retry (try again in 5 minutes, at most
-- 5 tries) · deferred (Resend's sending limit: try again in an hour, not counted).
create or replace function public.email_result(
  id uuid, outcome text, provider_id text default null, subject text default null, error text default null
) returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if outcome not in ('sent', 'failed', 'retry', 'deferred') then
    raise exception 'bad outcome %', outcome;
  end if;
  update public.communications m set
    status      = case outcome when 'sent' then 'sent' when 'failed' then 'failed'
                               else case when outcome = 'retry' and m.attempts >= 5 then 'failed' else 'queued' end end,
    provider_id = coalesce(email_result.provider_id, m.provider_id),
    subject     = coalesce(left(email_result.subject, 200), m.subject),
    sent_at     = case when outcome = 'sent' then now() else m.sent_at end,
    error       = case when outcome = 'sent' then null else left(email_result.error, 500) end,
    attempts    = case when outcome = 'deferred' then greatest(m.attempts - 1, 0) else m.attempts end,
    claimed_at  = case when outcome = 'deferred' then now() + interval '55 minutes' else m.claimed_at end
  where m.id = email_result.id and m.status = 'queued';
  return found;
end;
$$;

-- Resend's delivery reports: delivered · bounced · complained.
create or replace function public.email_event(provider_id text, event text) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c    public.communications;
  v_to text;
begin
  select * into c from public.communications m where m.provider = 'resend' and m.provider_id = email_event.provider_id;
  if not found then
    return false;
  end if;
  v_to := app_private.normalize_email(coalesce(c.to_email, (select email from public.contacts where id = c.contact_id)));
  if event = 'delivered' then
    update public.communications set status = 'delivered' where id = c.id and status = 'sent';
  elsif event = 'bounced' then
    update public.communications set status = 'bounced', error = 'Bounced' where id = c.id;
    if v_to is not null then
      insert into public.suppressions (email, reason, source) values (v_to, 'bounced', 'resend')
      on conflict (email) do update set reason = 'bounced', source = 'resend'
        where public.suppressions.reason = 'unsubscribed';
    end if;
  elsif event = 'complained' then
    update public.communications set status = 'complained', error = 'Marked as spam' where id = c.id;
    if v_to is not null then
      insert into public.suppressions (email, reason, source) values (v_to, 'complained', 'resend')
      on conflict (email) do update set reason = 'complained', source = 'resend'
        where public.suppressions.reason in ('unsubscribed', 'bounced');
    end if;
    if c.contact_id is not null then
      update public.contacts set email_opt_in = false where id = c.contact_id and email_opt_in;
      insert into public.consents (contact_id, kind, granted, text_version, source)
      values (c.contact_id, 'email_marketing', false, 'complaint', 'resend');
    end if;
  else
    return false;
  end if;
  return true;
end;
$$;

-- ── For the unsubscribe function only (service role) ────────────────────

create or replace function app_private.mask_email(email text) returns text
language sql immutable as $$
  select left(split_part(email, '@', 1), 1) || '•••@' || split_part(email, '@', 2)
$$;

create or replace function public.email_preferences(contact_id uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((
    select jsonb_build_object(
      'found', true,
      'email', app_private.mask_email(c.email),
      'subscribed', c.email_opt_in and s.email is null,
      'blocked', coalesce(s.reason in ('bounced', 'complained', 'manual'), false))
      from public.contacts c left join public.suppressions s on s.email = c.email
     where c.id = email_preferences.contact_id), '{"found": false}'::jsonb)
$$;

-- how: one_click (the mail app's button) · link (the page)
create or replace function public.email_unsubscribe(contact_id uuid, how text default 'link') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.contacts;
  v_changed boolean;
begin
  select * into c from public.contacts where id = email_unsubscribe.contact_id;
  if not found then
    return '{"ok": false, "error": "not_found"}'::jsonb;
  end if;
  v_changed := c.email_opt_in or not exists (select 1 from public.suppressions where email = c.email);
  if v_changed then
    update public.contacts set email_opt_in = false where id = c.id;
    insert into public.suppressions (email, reason, source) values (c.email, 'unsubscribed', how)
    on conflict (email) do nothing;
    insert into public.consents (contact_id, kind, granted, text_version, source)
    values (c.id, 'email_marketing', false, 'unsubscribe', how);
    insert into public.analytics_events (name, source, props)
    values ('email_preference_updated', how, '{"action": "unsubscribe"}'::jsonb);
  end if;
  return jsonb_build_object('ok', true, 'changed', v_changed);
end;
$$;

create or replace function public.email_resubscribe(contact_id uuid, text_version text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.contacts;
begin
  if coalesce(text_version, '') !~ '^\d{4}-\d{2}-\d{2}$' then
    return '{"ok": false, "error": "bad_request"}'::jsonb;
  end if;
  select * into c from public.contacts where id = email_resubscribe.contact_id;
  if not found then
    return '{"ok": false, "error": "not_found"}'::jsonb;
  end if;
  if exists (select 1 from public.suppressions where email = c.email and reason <> 'unsubscribed') then
    return '{"ok": false, "error": "blocked"}'::jsonb;
  end if;
  delete from public.suppressions where email = c.email and reason = 'unsubscribed';
  update public.contacts
     set email_opt_in = true, email_opt_in_at = case when email_opt_in then email_opt_in_at else now() end,
         status = 'active', archived_at = null
   where id = c.id;
  insert into public.consents (contact_id, kind, granted, text_version, source, page)
  values (c.id, 'email_marketing', true, email_resubscribe.text_version, 'preferences', '/preferences/');
  insert into public.analytics_events (name, page, source, props)
  values ('email_preference_updated', '/preferences/', 'preferences', '{"action": "resubscribe"}'::jsonb);
  return '{"ok": true}'::jsonb;
end;
$$;

-- ── Club news, for the team (owner and admin) ───────────────────────────
-- Groups (spec 14.2): everyone who said yes, members, the waitlist, past
-- attendees, VIP attendees, applicants (optionally by status).

create or replace function app_private.segment_ids(p_segment text, p_status text default null)
returns setof uuid language sql stable security definer set search_path = public, pg_temp as $$
  select c.id from public.contacts c
   where c.status = 'active'
     and case p_segment
       when 'subscribers'    then true
       when 'members'        then exists (select 1 from public.memberships m
                                           where m.contact_id = c.id and m.status in ('active', 'past_due'))
       when 'waitlist'       then exists (select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id
                                           where ct.contact_id = c.id and t.slug = 'waitlist')
       when 'past_attendees' then exists (select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id
                                           where ct.contact_id = c.id and t.slug = 'past-attendee')
       when 'vip'            then exists (select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id
                                           where ct.contact_id = c.id and t.slug = 'vip-attendee')
       when 'applicants'     then exists (select 1 from public.applications a
                                           where a.contact_id = c.id and (p_status is null or a.status = p_status))
       else false
     end
$$;

create or replace function app_private.news_eligible(c public.contacts) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select c.status = 'active' and c.email_opt_in
     and not exists (select 1 from public.suppressions s where s.email = c.email)
$$;

create or replace function public.admin_segments() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  s   app_private.email_settings;
  out jsonb := '[]'::jsonb;
  seg record;
begin
  perform app_private.require_staff(array['owner', 'admin']);
  select * into s from app_private.email_settings limit 1;
  for seg in
    select * from (values
      ('subscribers', null::text, 'Everyone who said yes to club news'),
      ('members', null, 'Members'),
      ('waitlist', null, 'Waitlist'),
      ('past_attendees', null, 'Past attendees'),
      ('vip', null, 'VIP attendees'),
      ('applicants', null, 'Applicants (any status)'),
      ('applicants', 'submitted', 'Applicants: new'),
      ('applicants', 'reviewing', 'Applicants: reviewing'),
      ('applicants', 'more_info', 'Applicants: more info asked'),
      ('applicants', 'approved', 'Applicants: approved'),
      ('applicants', 'declined', 'Applicants: declined')
    ) as v (segment, status, label)
  loop
    out := out || jsonb_build_object(
      'segment', seg.segment, 'status', seg.status, 'label', seg.label,
      'total', (select count(*) from app_private.segment_ids(seg.segment, seg.status)),
      'eligible', (select count(*) from public.contacts c
                    where c.id in (select app_private.segment_ids(seg.segment, seg.status))
                      and app_private.news_eligible(c)));
  end loop;
  return jsonb_build_object(
    'segments', out,
    'mode', s.mode,
    'postal_address', s.postal_address is not null,
    'sender_ready', s.from_address not like '%resend.dev%');
end;
$$;

create or replace function public.admin_broadcast(
  subject text, body text, segment text, status text default null, test boolean default true
) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  s         app_private.email_settings;
  v_seg     text := segment;
  v_st      text := status;
  v_subject text := app_private.clean(subject);
  v_body    text := app_private.clean(body);
  v_me      text;
  v_id      uuid;
  n         integer;
begin
  perform app_private.require_staff(array['owner', 'admin']);
  select * into s from app_private.email_settings limit 1;
  if v_subject is null or length(v_subject) > 150 then
    raise exception 'Add a subject (up to 150 characters).';
  end if;
  if v_body is null or length(v_body) > 20000 then
    raise exception 'Write the message (up to 20,000 characters).';
  end if;
  if v_seg is null or v_seg not in ('subscribers', 'members', 'waitlist', 'past_attendees', 'vip', 'applicants')
     or (v_st is not null and (v_seg <> 'applicants'
         or v_st not in ('submitted', 'reviewing', 'more_info', 'approved', 'declined'))) then
    raise exception 'Choose who gets it.';
  end if;

  if test then
    select app_private.normalize_email(email) into v_me from auth.users where id = auth.uid();
    insert into public.broadcasts (subject, body, segment, segment_status, test, recipients, created_by)
    values (v_subject, v_body, v_seg, v_st, true, 1, auth.uid())
    returning id into v_id;
    insert into public.communications (contact_id, to_email, kind, template, broadcast_id)
    values (null, v_me, 'internal', 'broadcast', v_id);
    perform app_private.audit('broadcast.test', 'broadcasts', v_id::text, '{}'::jsonb);
    return jsonb_build_object('id', v_id, 'test', true, 'recipients', 1);
  end if;

  if s.mode <> 'live' then
    raise exception 'Club news can go out once the site is live. Send yourself a test for now.';
  end if;
  if s.postal_address is null then
    raise exception 'Add the club’s mailing address first: the law requires it at the bottom of club news.';
  end if;
  select count(*) into n from public.contacts c
   where c.id in (select app_private.segment_ids(v_seg, v_st)) and app_private.news_eligible(c);
  if n = 0 then
    raise exception 'Nobody in that group has said yes to club news yet.';
  end if;

  insert into public.broadcasts (subject, body, segment, segment_status, recipients, created_by)
  values (v_subject, v_body, v_seg, v_st, n, auth.uid())
  returning id into v_id;
  insert into public.communications (contact_id, kind, template, broadcast_id, dedupe_key)
  select c.id, 'marketing', 'broadcast', v_id, 'broadcast:' || v_id || ':' || c.id
    from public.contacts c
   where c.id in (select app_private.segment_ids(v_seg, v_st)) and app_private.news_eligible(c);
  get diagnostics n = row_count;
  update public.broadcasts set recipients = n where id = v_id;
  perform app_private.audit('broadcast.send', 'broadcasts', v_id::text,
                            jsonb_build_object('segment', v_seg, 'status', v_st, 'recipients', n));
  return jsonb_build_object('id', v_id, 'test', false, 'recipients', n);
end;
$$;

create or replace function public.admin_broadcasts() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner', 'admin']);
  return (
    select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
      select b.id, b.subject, b.segment, b.segment_status, b.recipients, b.created_at,
             (select email from auth.users where id = b.created_by) as sent_by,
             (select coalesce(jsonb_object_agg(m.status, m.n), '{}'::jsonb)
                from (select status, count(*) as n from public.communications
                       where broadcast_id = b.id group by status) m) as statuses
        from public.broadcasts b
       where not b.test
       order by b.created_at desc
       limit 50) x);
end;
$$;

-- Someone asked us by email or in person: the team unsubscribes them.
create or replace function public.admin_unsubscribe(contact_id uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r jsonb;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  r := public.email_unsubscribe(admin_unsubscribe.contact_id, 'staff');
  if r->>'ok' = 'true' and r->>'changed' = 'true' then
    perform app_private.audit('contact.unsubscribe', 'contacts', admin_unsubscribe.contact_id::text, '{}'::jsonb);
  end if;
  if r->>'ok' <> 'true' then
    raise exception 'That person was not found.';
  end if;
  return r;
end;
$$;

-- Launch day (run by hand): emails queued before launch are marked as not
-- sent, so nobody gets an old confirmation late; then real sending starts.
--   select app_private.email_go_live();
create or replace function app_private.email_go_live() returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare n integer;
begin
  update public.communications set status = 'suppressed', error = 'Queued before launch; not sent'
   where status = 'queued';
  get diagnostics n = row_count;
  update app_private.email_settings set mode = 'live', updated_at = now();
  return n;
end;
$$;

-- ── Scheduled jobs (pg_cron, if this database has it) ───────────────────

do $$
begin
  begin
    create extension if not exists pg_cron;
  exception when others then
    raise notice 'pg_cron is not available here: reminders and the sweep need a manual run.';
    return;
  end;
  perform cron.schedule('dsc-email-sweep', '*/10 * * * *', 'select app_private.email_sweep()');
  perform cron.schedule('dsc-email-daily', '0 16 * * *', 'select app_private.queue_event_emails()');  -- 9:00 Phoenix
end;
$$;

-- ── The team alerts use the same sender setting ─────────────────────────
-- Unchanged from 005 and 006 except the From address, which now comes from
-- email_settings (so it switches to the club's own domain in one update).

create or replace function app_private.notify_form_submission()
returns trigger
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  alert_to  constant text := 'info@desertsocialaz.com';
  v_key     text;
  p         jsonb := new.payload;
  v_name    text := btrim(coalesce(p->>'first_name', '') || ' ' || coalesce(p->>'last_name', ''));
  v_subject text;
  v_lines   text[];
  v_field   record;
begin
  if to_regclass('vault.decrypted_secrets') is null or to_regproc('net.http_post') is null then
    return new;
  end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1'
     into v_key using 'resend_api_key';
  if coalesce(v_key, '') = '' then
    return new;
  end if;

  v_subject := case new.form_name
    when 'waitlist'   then 'Stay in the loop: '
    when 'membership' then 'Membership application: '
    when 'sponsor'    then 'Sponsor inquiry: ' || coalesce(p->>'company', '') || ' – '
    when 'contact'    then 'Message (' || coalesce(p->>'topic', '') || '): '
    else 'Access request: ' || initcap(replace(coalesce(p->>'event', ''), '-', ' ')) || ' – '
  end || v_name;

  v_lines := array['Source: ' || coalesce(new.source, '—') || coalesce('  ·  page ' || new.page, ''), ''];
  for v_field in
    select key, value from jsonb_each(p)
     where key not in ('first_name', 'last_name') and key not like 'consent_%'
  loop
    v_lines := v_lines || (initcap(replace(v_field.key, '_', ' ')) || ': ' ||
      case jsonb_typeof(v_field.value)
        when 'array'   then coalesce(nullif(array_to_string(array(select jsonb_array_elements_text(v_field.value)), ', '), ''), '—')
        when 'boolean' then case when v_field.value = 'true'::jsonb then 'yes' else 'no' end
        else coalesce(nullif(v_field.value #>> '{}', ''), '—')
      end);
  end loop;
  v_lines := v_lines || array['', 'Email updates: ' ||
    case when p->'consent_email' = 'true'::jsonb then 'yes' else 'no' end,
    '', 'Reply to this email to answer them directly.'];

  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
    using 'https://api.resend.com/emails',
          jsonb_build_object('Authorization', 'Bearer ' || v_key, 'Content-Type', 'application/json'),
          jsonb_build_object(
            'from',     app_private.email_from(),
            'to',       jsonb_build_array(alert_to),
            'reply_to', p->>'email',
            'subject',  left(v_subject, 150),
            'text',     array_to_string(v_lines, E'\n'));
  return new;
exception when others then
  return new;
end;
$$;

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
          jsonb_build_object('from', app_private.email_from(),
                             'to', jsonb_build_array('info@desertsocialaz.com'),
                             'subject', left(subject, 150), 'text', body);
exception when others then
  return;
end;
$$;

-- ── Who can call what ───────────────────────────────────────────────────
-- email_* belong to the Edge Functions (service role) only. admin_* are for
-- signed-in team members; each checks the role and second step itself.

do $$
declare
  f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('email_claim', 'email_result', 'email_event',
                  'email_preferences', 'email_unsubscribe', 'email_resubscribe')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('admin_segments', 'admin_broadcast', 'admin_broadcasts', 'admin_unsubscribe')
  loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke all on all functions in schema app_private from public, anon, authenticated;

notify pgrst, 'reload schema';
