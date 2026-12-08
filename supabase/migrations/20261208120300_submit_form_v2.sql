-- 004 · submit_form_v2(): the one door in for the new site's forms.
--
-- Forms: waitlist (Stay in the Loop), membership (application), sponsor,
-- contact, rsvp (request access to an experience). Each submission:
--   • is checked again here (the browser check is only for speed),
--   • drops bots quietly (hidden field, or sent faster than a person types),
--   • is rate-limited per visitor (a one-way hash of the address, never the address),
--   • is stored once even if the browser retries (idempotency key),
--   • creates or updates one contact per email, adds interests and tags,
--     records each consent with its wording version, and creates the
--     application / sponsor lead / inquiry / request.
--
-- Answers: {ok:true} · {ok:false, error:'invalid', fields:{name: message}}
--          {ok:false, error:'rate_limited'} · {ok:false, error:'bad_request'}
--
-- The option lists below must match src/data/forms.ts (tests/db checks this).
-- The original submit_form() is untouched and keeps serving the live site.
-- Safe to run twice. Rollback: supabase/rollbacks/20261208120300_submit_form_v2.down.sql

-- ── Small validators: each returns the error object with any new error added ──

create or replace function app_private.check_text(
  errs jsonb, field text, val text, required boolean, max_len integer,
  min_len integer default 0, short_msg text default 'Add a little more.'
)
returns jsonb language sql immutable as $$
  select errs || case
    when val is null then
      case when required then jsonb_build_object(field, 'This one is required.') else '{}'::jsonb end
    when length(val) > max_len then
      jsonb_build_object(field, 'Keep this under ' || to_char(max_len, 'FM9,999') || ' characters.')
    when length(val) < min_len then jsonb_build_object(field, short_msg)
    else '{}'::jsonb
  end
$$;

create or replace function app_private.check_choice(errs jsonb, field text, val text, allowed text[], required boolean)
returns jsonb language sql immutable as $$
  select errs || case
    when val is null then
      case when required then jsonb_build_object(field, 'Choose an option.') else '{}'::jsonb end
    when not (val = any (allowed)) then jsonb_build_object(field, 'Choose an option.')
    else '{}'::jsonb
  end
$$;

create or replace function app_private.check_box(errs jsonb, field text, val jsonb)
returns jsonb language sql immutable as $$
  select errs || case when val = 'true'::jsonb then '{}'::jsonb
                      else jsonb_build_object(field, 'Please tick this box to continue.') end
$$;

create or replace function app_private.check_email(errs jsonb, val text)
returns jsonb language sql immutable as $$
  select errs || case
    when val is null then jsonb_build_object('email', 'This one is required.')
    when length(val) > 254 or val !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$'
      then jsonb_build_object('email', 'That email address doesn’t look right.')
    else '{}'::jsonb
  end
$$;

create or replace function app_private.check_phone(errs jsonb, field text, val text)
returns jsonb language sql immutable as $$
  select errs || case
    when val is null then '{}'::jsonb
    when length(val) > 30 or length(regexp_replace(val, '\D', '', 'g')) < 7
      then jsonb_build_object(field, 'Add a full phone number.')
    else '{}'::jsonb
  end
$$;

-- ── The function ─────────────────────────────────────────────────────────

create or replace function public.submit_form_v2(
  form_name       text,
  payload         jsonb,
  nickname        text default '',
  elapsed_ms      integer default 0,
  page            text default null,
  source          text default null,
  utm             jsonb default '{}'::jsonb,
  consent_version text default null,
  idempotency_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_form    text := submit_form_v2.form_name;
  p         jsonb := submit_form_v2.payload;
  v_page    text := left(app_private.clean(submit_form_v2.page), 200);
  v_source  text := lower(app_private.clean(submit_form_v2.source));
  v_version text := left(app_private.clean(submit_form_v2.consent_version), 20);
  v_utm     jsonb := '{}'::jsonb;
  v_key     uuid;
  headers   jsonb := coalesce(nullif(current_setting('request.headers', true), '')::jsonb, '{}'::jsonb);
  v_ip      text;
  v_ip_hash text;
  recent    integer;
  errs      jsonb := '{}'::jsonb;

  -- Fields shared by every form.
  v_first   text;
  v_last    text;
  v_email   text;
  v_phone   text;
  v_city    text;

  v_interests text[] := '{}';
  v_allowed_interests text[];
  v_event   uuid;
  v_contact uuid;
  v_record  uuid;
  v_type    text;
  v_constraint text;

  heard_from      constant text[] := array['instagram', 'friend', 'event', 'partner', 'search', 'other'];
  topics          constant text[] := array['general', 'membership', 'experiences', 'press', 'other'];
  tier_interests  constant text[] := array['community', 'event', 'presenting', 'founding', 'venue', 'in-kind', 'custom'];
  scopes          constant text[] := array['event', 'annual', 'unsure'];
  budgets         constant text[] := array['under-250', '250-500', '500-1000', '1000-2500', '2500-plus', 'unsure'];
  industries      constant text[] := array['venue-hospitality', 'food-drink', 'automotive', 'health-wellness',
                                           'retail-brand', 'real-estate', 'financial', 'professional', 'other'];
  contact_methods constant text[] := array['email', 'phone', 'text'];
  party_sizes     constant text[] := array['1', '2', '3', '4'];
begin
  if v_form is null or v_form not in ('waitlist', 'membership', 'sponsor', 'contact', 'rsvp')
     or jsonb_typeof(p) is distinct from 'object' or length(p::text) > 20000 then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;

  -- Bots fill the hidden field or submit faster than a person can. Tell them
  -- it worked and store nothing.
  if coalesce(submit_form_v2.nickname, '') <> '' or coalesce(submit_form_v2.elapsed_ms, 0) < 3000 then
    return jsonb_build_object('ok', true);
  end if;

  -- A retry of a submission we already stored: same answer, nothing new.
  if submit_form_v2.idempotency_key ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    v_key := submit_form_v2.idempotency_key::uuid;
    if exists (select 1 from public.form_submissions s where s.idempotency_key = v_key) then
      return jsonb_build_object('ok', true);
    end if;
  end if;

  -- Rate limit: 5 submissions per 10 minutes per visitor, shared with submit_form().
  v_ip := btrim(split_part(coalesce(headers->>'cf-connecting-ip', headers->>'x-forwarded-for',
                                    headers->>'x-real-ip', 'unknown'), ',', 1));
  v_ip_hash := encode(digest(v_ip || ':desert-social', 'sha256'), 'hex');
  delete from public.form_rate_limits where created_at < now() - interval '1 day';
  select count(*) into recent
    from public.form_rate_limits r
   where r.ip_hash = v_ip_hash and r.created_at > now() - interval '10 minutes';
  if recent >= 5 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  insert into public.form_rate_limits (ip_hash, form_name) values (v_ip_hash, 'v2:' || v_form);

  -- Where it came from.
  if v_source is null or v_source !~ '^[a-z0-9_-]{1,60}$' then
    v_source := case v_form when 'waitlist' then 'homepage_waitlist' when 'membership' then 'membership_application'
                            when 'sponsor' then 'partners_inquiry' when 'contact' then 'contact_page'
                            else 'event_' || coalesce(app_private.clean(p->>'event'), 'unknown') end;
  end if;
  if jsonb_typeof(submit_form_v2.utm) = 'object' then
    select coalesce(jsonb_object_agg(k, left(v, 120)), '{}'::jsonb) into v_utm
      from jsonb_each_text(submit_form_v2.utm) as u (k, v)
     where k in ('source', 'medium', 'campaign', 'term', 'content') and app_private.clean(v) is not null;
  end if;
  if v_version is null or v_version !~ '^[0-9A-Za-z._-]+$' then
    v_version := 'unknown';
  end if;

  -- ── Validate ──
  v_first := app_private.clean(p->>'first_name');
  v_last  := app_private.clean(p->>'last_name');
  v_email := app_private.normalize_email(app_private.clean(p->>'email'));
  v_phone := app_private.clean(p->>'phone');
  v_city  := app_private.clean(p->>'city');

  errs := app_private.check_text(errs, 'first_name', v_first, true, 80);
  errs := app_private.check_text(errs, 'last_name', v_last, true, 80);
  errs := app_private.check_email(errs, v_email);
  errs := app_private.check_phone(errs, 'phone', v_phone);

  if jsonb_typeof(p->'interests') = 'array' then
    select coalesce(array_agg(distinct x), '{}') into v_interests from jsonb_array_elements_text(p->'interests') x;
  elsif p ? 'interests' and jsonb_typeof(p->'interests') <> 'null' then
    errs := errs || jsonb_build_object('interests', 'Pick from the list.');
  end if;
  select coalesce(array_agg(slug), '{}') into v_allowed_interests from public.interests where active;
  if not (v_interests <@ v_allowed_interests) then
    errs := errs || jsonb_build_object('interests', 'Pick from the list.');
  end if;

  if v_form = 'waitlist' then
    errs := app_private.check_text(errs, 'city', v_city, true, 80);
    errs := app_private.check_box(errs, 'consent_email', p->'consent_email');

  elsif v_form = 'membership' then
    errs := app_private.check_text(errs, 'city', v_city, true, 80);
    errs := app_private.check_text(errs, 'instagram', app_private.clean(p->>'instagram'), false, 120);
    errs := app_private.check_text(errs, 'occupation', app_private.clean(p->>'occupation'), false, 120);
    errs := app_private.check_text(errs, 'company', app_private.clean(p->>'company'), false, 120);
    errs := app_private.check_text(errs, 'reason', app_private.clean(p->>'reason'), true, 2000, 20,
                                   'Tell us a little more: a sentence or two is plenty.');
    if cardinality(v_interests) = 0 and not errs ? 'interests' then
      errs := errs || jsonb_build_object('interests', 'Pick at least one.');
    end if;
    errs := app_private.check_choice(errs, 'heard_from', app_private.clean(p->>'heard_from'), heard_from, false);
    errs := app_private.check_box(errs, 'standards_ack', p->'standards_ack');
    errs := app_private.check_box(errs, 'consent_privacy', p->'consent_privacy');

  elsif v_form = 'sponsor' then
    errs := app_private.check_text(errs, 'company', app_private.clean(p->>'company'), true, 120);
    errs := app_private.check_choice(errs, 'industry', app_private.clean(p->>'industry'), industries, true);
    errs := app_private.check_text(errs, 'website', app_private.clean(p->>'website'), false, 200);
    errs := app_private.check_text(errs, 'instagram', app_private.clean(p->>'instagram'), false, 120);
    errs := app_private.check_choice(errs, 'tier_interest', app_private.clean(p->>'tier_interest'), tier_interests, true);
    errs := app_private.check_choice(errs, 'scope', app_private.clean(p->>'scope'), scopes, true);
    errs := app_private.check_choice(errs, 'budget', app_private.clean(p->>'budget'), budgets, false);
    errs := app_private.check_choice(errs, 'contact_method', app_private.clean(p->>'contact_method'), contact_methods, false);
    errs := app_private.check_text(errs, 'goals', app_private.clean(p->>'goals'), true, 2000, 10,
                                   'A sentence or two is plenty.');
    errs := app_private.check_text(errs, 'notes', app_private.clean(p->>'notes'), false, 2000);
    errs := app_private.check_box(errs, 'consent_privacy', p->'consent_privacy');

  elsif v_form = 'contact' then
    errs := app_private.check_choice(errs, 'topic', app_private.clean(p->>'topic'), topics, true);
    errs := app_private.check_text(errs, 'message', app_private.clean(p->>'message'), true, 2000, 10,
                                   'Add a few more words so we can help.');
    errs := app_private.check_box(errs, 'consent_privacy', p->'consent_privacy');

  else -- rsvp
    select e.id into v_event from public.events e
     where e.slug = app_private.clean(p->>'event') and e.status not in ('completed', 'cancelled');
    if v_event is null then
      return jsonb_build_object('ok', false, 'error', 'bad_request');
    end if;
    errs := app_private.check_choice(errs, 'party_size', app_private.clean(p->>'party_size'), party_sizes, true);
    errs := app_private.check_box(errs, 'consent_privacy', p->'consent_privacy');
  end if;

  if errs <> '{}'::jsonb then
    return jsonb_build_object('ok', false, 'error', 'invalid', 'fields', errs);
  end if;

  -- ── Store ──
  begin
    -- One contact per email. New details fill in or update; blanks never erase.
    insert into public.contacts as c
      (email, first_name, last_name, phone, city, occupation, company_name, instagram, source)
    values
      (v_email, v_first, v_last, v_phone, v_city,
       case when v_form = 'membership' then app_private.clean(p->>'occupation') end,
       case when v_form in ('membership', 'sponsor') then app_private.clean(p->>'company') end,
       case when v_form in ('membership', 'sponsor') then app_private.clean(p->>'instagram') end,
       v_source)
    on conflict (email) do update set
      first_name       = coalesce(excluded.first_name, c.first_name),
      last_name        = coalesce(excluded.last_name, c.last_name),
      phone            = coalesce(excluded.phone, c.phone),
      city             = coalesce(excluded.city, c.city),
      occupation       = coalesce(excluded.occupation, c.occupation),
      company_name     = coalesce(excluded.company_name, c.company_name),
      instagram        = coalesce(excluded.instagram, c.instagram),
      status           = 'active',
      archived_at      = null,
      last_activity_at = now()
    returning c.id into v_contact;

    insert into public.contact_interests (contact_id, interest_id)
    select v_contact, i.id from public.interests i where i.slug = any (v_interests)
    on conflict do nothing;

    -- Consent: record what was given, with the wording version. An unticked
    -- optional box never withdraws an earlier consent; unsubscribing does.
    if p->'consent_email' = 'true'::jsonb then
      insert into public.consents (contact_id, kind, granted, text_version, source, page)
      values (v_contact, 'email_marketing', true, v_version, v_source, v_page);
      update public.contacts
         set email_opt_in = true, email_opt_in_at = case when email_opt_in then email_opt_in_at else now() end
       where id = v_contact;
      -- Asking again after unsubscribing is a fresh opt-in. Bounces and
      -- complaints stay suppressed.
      delete from public.suppressions s where s.email = v_email and s.reason = 'unsubscribed';
    end if;
    if p->'consent_privacy' = 'true'::jsonb then
      insert into public.consents (contact_id, kind, granted, text_version, source, page)
      values (v_contact, 'privacy', true, v_version, v_source, v_page);
    end if;
    if v_form = 'membership' then
      insert into public.consents (contact_id, kind, granted, text_version, source, page)
      values (v_contact, 'community_standards', true, v_version, v_source, v_page);
    end if;

    if v_form = 'waitlist' then
      perform app_private.tag_contact(v_contact, 'waitlist');
      v_type := 'contacts';
      v_record := v_contact;

    elsif v_form = 'membership' then
      insert into public.applications (contact_id, answers, source)
      values (v_contact,
              jsonb_strip_nulls(jsonb_build_object(
                'city', v_city,
                'phone', v_phone,
                'instagram', app_private.clean(p->>'instagram'),
                'occupation', app_private.clean(p->>'occupation'),
                'company', app_private.clean(p->>'company'),
                'reason', app_private.clean(p->>'reason'),
                'interests', to_jsonb(v_interests),
                'heard_from', app_private.clean(p->>'heard_from'),
                'email_opt_in', p->'consent_email' = 'true'::jsonb)),
              v_source)
      returning id into v_record;
      perform app_private.tag_contact(v_contact, 'applicant');
      v_type := 'applications';

    elsif v_form = 'sponsor' then
      insert into public.sponsor_leads
        (contact_id, organization, industry, website, instagram, tier_interest, scope, budget,
         contact_method, goals, notes, source)
      values
        (v_contact, app_private.clean(p->>'company'), app_private.clean(p->>'industry'),
         app_private.clean(p->>'website'), app_private.clean(p->>'instagram'),
         app_private.clean(p->>'tier_interest'), app_private.clean(p->>'scope'),
         app_private.clean(p->>'budget'), app_private.clean(p->>'contact_method'),
         app_private.clean(p->>'goals'), app_private.clean(p->>'notes'), v_source)
      returning id into v_record;
      perform app_private.tag_contact(v_contact, 'sponsor-lead');
      v_type := 'sponsor_leads';

    elsif v_form = 'contact' then
      insert into public.inquiries (contact_id, topic, message, source)
      values (v_contact, app_private.clean(p->>'topic'), app_private.clean(p->>'message'), v_source)
      returning id into v_record;
      v_type := 'inquiries';

    else -- rsvp: one request per person per event; asking again updates it.
      insert into public.registrations as r (event_id, contact_id, kind, status, party_size, vip_interest, source)
      values (v_event, v_contact, 'request', 'requested', (p->>'party_size')::integer,
              coalesce(p->'vip' = 'true'::jsonb, false), v_source)
      on conflict (event_id, contact_id) where kind = 'request' do update set
        party_size   = excluded.party_size,
        vip_interest = excluded.vip_interest,
        source       = excluded.source,   -- now owned by the new site: the original-form copy stops updating it
        status       = case when r.status in ('cancelled', 'declined') then 'requested' else r.status end
      returning r.id into v_record;
      perform app_private.tag_contact(v_contact, 'waitlist');
      v_type := 'registrations';
    end if;

    insert into public.form_submissions
      (idempotency_key, form_name, source, page, utm, payload, consent_version, contact_id,
       record_type, record_id, ip_hash)
    values
      (v_key, v_form, v_source, v_page, v_utm, p, v_version, v_contact, v_type, v_record, v_ip_hash);

  exception when unique_violation then
    -- Two copies of the same submission arrived at once: the other one won.
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint = 'form_submissions_idempotency_key_key' then
      return jsonb_build_object('ok', true);
    end if;
    raise;
  end;

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.submit_form_v2(text, jsonb, text, integer, text, text, jsonb, text, text) from public;
grant execute on function public.submit_form_v2(text, jsonb, text, integer, text, text, jsonb, text, text)
  to anon, authenticated;

revoke all on function app_private.check_text(jsonb, text, text, boolean, integer, integer, text),
                       app_private.check_choice(jsonb, text, text, text[], boolean),
                       app_private.check_box(jsonb, text, jsonb),
                       app_private.check_email(jsonb, text),
                       app_private.check_phone(jsonb, text, text)
  from public, anon, authenticated;

-- Make the new function visible to the API straight away.
notify pgrst, 'reload schema';
