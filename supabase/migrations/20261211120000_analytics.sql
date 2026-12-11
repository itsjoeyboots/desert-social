-- 009 · Analytics without trackers (phase 8, spec 18.2).
--
-- Counts what happens on the site without knowing who did it:
--   • public.track_event(name, page, source, props): the website reports a
--     page view, an experience view, a form started or a checkout started.
--     Only allow-listed names, a clean path, a campaign tag and a few known
--     properties are kept. No cookies, no storage in the browser, no names,
--     emails, addresses or visitor ids. Rate-limited per visitor with a
--     one-way hash that is kept for a day and never stored with an event.
--   • "Submitted" and "confirmed" events are written by the database itself
--     (triggers on form_submissions and registrations), so they can't be
--     faked from a browser and are counted even with scripts blocked.
--   • public.admin_analytics(): the last 30 days for the team overview.
--
-- Additive: widens the allowed names on analytics_events and adds functions,
-- triggers and one private rate-limit table. Nothing existing is changed.
-- Safe to run twice. Rollback: supabase/rollbacks/20261211120000_analytics.down.sql

-- ── Allowed event names ─────────────────────────────────────────────────
-- The core list (001) plus page_viewed, contact_submitted and
-- access_request_submitted.

alter table public.analytics_events drop constraint if exists analytics_events_name_check;
alter table public.analytics_events add constraint analytics_events_name_check check (name in (
  'page_viewed', 'event_viewed',
  'waitlist_started', 'waitlist_submitted',
  'membership_application_started', 'membership_application_submitted',
  'checkout_started', 'registration_confirmed',
  'sponsor_inquiry_submitted', 'contact_submitted', 'access_request_submitted',
  'email_preference_updated'));

create index if not exists analytics_events_time_idx on public.analytics_events (created_at desc);

-- ── Rate limit: counts per visitor per 10 minutes, kept for a day ────────

create table if not exists app_private.analytics_rate (
  ip_hash      text not null,
  window_start timestamptz not null,
  hits         integer not null default 1,
  primary key (ip_hash, window_start)
);
revoke all on app_private.analytics_rate from public, anon, authenticated;

-- ── The website's door in ───────────────────────────────────────────────
-- Answers {ok:true} · {ok:false, error:'bad_request'|'rate_limited'}.
-- The page never waits for it and ignores the answer.

create or replace function public.track_event(
  name   text,
  page   text default null,
  source text default null,
  props  jsonb default '{}'::jsonb
) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  allowed constant text[] := array['page_viewed', 'event_viewed', 'waitlist_started',
                                   'membership_application_started', 'checkout_started'];
  keys    constant text[] := array['event', 'tier', 'ref'];
  headers jsonb := coalesce(nullif(current_setting('request.headers', true), '')::jsonb, '{}'::jsonb);
  v_name   text := lower(btrim(coalesce(track_event.name, '')));
  v_page   text := split_part(split_part(coalesce(track_event.page, ''), '?', 1), '#', 1);
  v_source text := lower(btrim(coalesce(track_event.source, '')));
  v_props  jsonb := '{}'::jsonb;
  v_ip     text;
  v_hash   text;
  v_window timestamptz := date_bin('10 minutes', now(), timestamptz '2000-01-01');
  v_hits   integer;
begin
  if not (v_name = any (allowed)) then
    return '{"ok": false, "error": "bad_request"}'::jsonb;
  end if;

  -- A path on this site only, like /events/sunset-social/.
  if v_page !~ '^/[A-Za-z0-9/_.-]{0,150}$' then
    v_page := null;
  end if;
  -- A campaign tag (utm_source), never anything free-form.
  if v_source !~ '^[a-z0-9._-]{1,60}$' then
    v_source := null;
  end if;
  -- Known keys only, short lower-case values: an experience slug, a ticket
  -- tier, the referring website's host name.
  if jsonb_typeof(track_event.props) = 'object' then
    select coalesce(jsonb_object_agg(k, lower(v)), '{}'::jsonb) into v_props
      from jsonb_each_text(track_event.props) as p (k, v)
     where k = any (keys) and lower(v) ~ '^[a-z0-9._-]{1,80}$';
  end if;

  -- 60 events per visitor per 10 minutes is far more than a person makes.
  v_ip := btrim(split_part(coalesce(headers->>'cf-connecting-ip', headers->>'x-forwarded-for',
                                    headers->>'x-real-ip', 'unknown'), ',', 1));
  v_hash := encode(extensions.digest(v_ip || ':desert-social:analytics', 'sha256'), 'hex');
  delete from app_private.analytics_rate where window_start < now() - interval '1 day';
  insert into app_private.analytics_rate as r (ip_hash, window_start) values (v_hash, v_window)
  on conflict (ip_hash, window_start) do update set hits = r.hits + 1
  returning r.hits into v_hits;
  if v_hits > 60 then
    return '{"ok": false, "error": "rate_limited"}'::jsonb;
  end if;

  insert into public.analytics_events (name, page, source, props)
  values (v_name, v_page, nullif(v_source, ''), v_props);
  return '{"ok": true}'::jsonb;
end;
$$;

revoke all on function public.track_event(text, text, text, jsonb) from public;
grant execute on function public.track_event(text, text, text, jsonb) to anon, authenticated;

-- ── Submitted: written by the database when a form is stored ────────────

create or replace function app_private.analytics_on_submission()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_name text := case new.form_name
    when 'waitlist'   then 'waitlist_submitted'
    when 'membership' then 'membership_application_submitted'
    when 'sponsor'    then 'sponsor_inquiry_submitted'
    when 'contact'    then 'contact_submitted'
    when 'rsvp'       then 'access_request_submitted'
  end;
  v_page text := split_part(coalesce(new.page, ''), '?', 1);
begin
  if v_name is not null then
    insert into public.analytics_events (name, page, source, props)
    values (v_name,
            case when v_page ~ '^/[A-Za-z0-9/_.-]{0,150}$' then v_page end,
            nullif(lower(coalesce(new.utm->>'source', '')), ''),
            case when new.form_name = 'rsvp' and coalesce(new.payload->>'event', '') ~ '^[a-z0-9-]{1,80}$'
                 then jsonb_build_object('event', new.payload->>'event') else '{}'::jsonb end);
  end if;
  return null;
end;
$$;

drop trigger if exists analytics_on_submission on public.form_submissions;
create trigger analytics_on_submission after insert on public.form_submissions
  for each row execute function app_private.analytics_on_submission();

-- ── Confirmed: a ticket is paid or a complimentary place is given ───────

create or replace function app_private.analytics_on_registration()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_event text;
  v_tier  text;
begin
  if new.kind in ('ticket', 'comp') and new.status = 'paid'
     and (tg_op = 'INSERT' or old.status is distinct from 'paid') then
    select e.slug into v_event from public.events e where e.id = new.event_id;
    select lower(t.code) into v_tier from public.ticket_types t where t.id = new.ticket_type_id;
    insert into public.analytics_events (name, source, props)
    values ('registration_confirmed', new.kind,
            jsonb_strip_nulls(jsonb_build_object('event', v_event, 'tier', v_tier)));
  end if;
  return null;
end;
$$;

drop trigger if exists analytics_on_registration on public.registrations;
create trigger analytics_on_registration after insert or update of status on public.registrations
  for each row execute function app_private.analytics_on_registration();

-- ── The team overview: the last 30 days ─────────────────────────────────

create or replace function public.admin_analytics(days integer default 30) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_days integer := least(greatest(coalesce(admin_analytics.days, 30), 1), 365);
  v_from timestamptz := now() - make_interval(days => v_days);
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  return jsonb_build_object(
    'days', v_days,
    'counts', (select coalesce(jsonb_object_agg(name, n), '{}'::jsonb)
                 from (select name, count(*) n from public.analytics_events
                        where created_at >= v_from group by name) c),
    'top_pages', (select coalesce(jsonb_agg(jsonb_build_object('page', page, 'views', n) order by n desc, page), '[]'::jsonb)
                    from (select page, count(*) n from public.analytics_events
                           where created_at >= v_from and name = 'page_viewed' and page is not null
                           group by page order by count(*) desc, page limit 5) p),
    'top_sources', (select coalesce(jsonb_agg(jsonb_build_object('source', source, 'views', n) order by n desc, source), '[]'::jsonb)
                      from (select source, count(*) n from public.analytics_events
                             where created_at >= v_from and name = 'page_viewed' and source is not null
                             group by source order by count(*) desc, source limit 5) s)
  );
end;
$$;

revoke all on function public.admin_analytics(integer) from public, anon;
grant execute on function public.admin_analytics(integer) to authenticated;

revoke all on function app_private.analytics_on_submission(), app_private.analytics_on_registration()
  from public, anon, authenticated;

notify pgrst, 'reload schema';
