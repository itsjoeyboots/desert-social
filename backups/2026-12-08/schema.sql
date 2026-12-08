-- Desert Social: structure of the live Supabase database (project morrbqpugsjgqrvqijqv),
-- captured 2026-12-08 before the CRM migrations. Structure only: no rows, no secrets.
-- Read-only record for restore and comparison; supabase/setup.sql and alerts.sql
-- are the files that created it.


-- ── Tables ──────────────────────────────────────────────────────

create table public.contact_messages (
  id uuid default gen_random_uuid() not null,
  created_at timestamp with time zone default now() not null,
  status text default 'new'::text not null,
  full_name text not null,
  email text not null,
  topic text not null,
  message text not null,
  page text,
  ip_hash text,
  constraint contact_messages_status_check CHECK ((status = ANY (ARRAY['new'::text, 'replied'::text, 'closed'::text]))),
  constraint contact_messages_pkey PRIMARY KEY (id)
);
create table public.form_rate_limits (
  id bigint generated always as identity not null,
  created_at timestamp with time zone default now() not null,
  ip_hash text not null,
  form_name text not null,
  constraint form_rate_limits_pkey PRIMARY KEY (id)
);
create table public.membership_applications (
  id uuid default gen_random_uuid() not null,
  created_at timestamp with time zone default now() not null,
  status text default 'new'::text not null,
  full_name text not null,
  email text not null,
  phone text not null,
  profession text not null,
  instagram text,
  interests text[] not null,
  reason text not null,
  page text,
  ip_hash text,
  constraint membership_applications_status_check CHECK ((status = ANY (ARRAY['new'::text, 'reviewing'::text, 'accepted'::text, 'declined'::text]))),
  constraint membership_applications_pkey PRIMARY KEY (id)
);
create table public.partner_inquiries (
  id uuid default gen_random_uuid() not null,
  created_at timestamp with time zone default now() not null,
  status text default 'new'::text not null,
  full_name text not null,
  business text not null,
  email text not null,
  phone text,
  partner_type text not null,
  link text,
  message text not null,
  page text,
  ip_hash text,
  constraint partner_inquiries_status_check CHECK ((status = ANY (ARRAY['new'::text, 'replied'::text, 'closed'::text]))),
  constraint partner_inquiries_pkey PRIMARY KEY (id)
);

-- ── Indexes ─────────────────────────────────────────────────────

CREATE INDEX form_rate_limits_ip_time ON public.form_rate_limits USING btree (ip_hash, created_at);

-- ── Row-level security ──────────────────────────────────────────

alter table public.contact_messages enable row level security;
alter table public.form_rate_limits enable row level security;
alter table public.membership_applications enable row level security;
alter table public.partner_inquiries enable row level security;

-- ── Functions ───────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.notify_new_submission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  alert_to  constant text := 'info@desertsocialaz.com';
  v_key     text;
  r         jsonb := to_jsonb(new);
  v_subject text;
  v_lines   text[];
begin
  select decrypted_secret into v_key
    from vault.decrypted_secrets
   where name = 'resend_api_key'
   limit 1;
  if v_key is null or v_key = '' then
    return new;
  end if;

  if tg_table_name = 'membership_applications' then
    v_subject := 'New Founders application: ' || (r->>'full_name');
    v_lines := array[
      'Name: '       || (r->>'full_name'),
      'Email: '      || (r->>'email'),
      'Phone: '      || (r->>'phone'),
      'Work: '       || (r->>'profession'),
      'Instagram: '  || coalesce(r->>'instagram', '—'),
      'Interests: '  || array_to_string(array(select jsonb_array_elements_text(r->'interests')), ', '),
      '',
      'Why Desert Social:',
      r->>'reason'
    ];
  elsif tg_table_name = 'partner_inquiries' then
    v_subject := 'New partner inquiry: ' || (r->>'business');
    v_lines := array[
      'Name: '     || (r->>'full_name'),
      'Business: ' || (r->>'business'),
      'Type: '     || (r->>'partner_type'),
      'Email: '    || (r->>'email'),
      'Phone: '    || coalesce(r->>'phone', '—'),
      'Link: '     || coalesce(r->>'link', '—'),
      '',
      r->>'message'
    ];
  else
    v_subject := 'New message (' || (r->>'topic') || '): ' || (r->>'full_name');
    v_lines := array[
      'Name: '  || (r->>'full_name'),
      'Email: ' || (r->>'email'),
      'Topic: ' || (r->>'topic'),
      '',
      r->>'message'
    ];
  end if;

  v_lines := v_lines || array[
    '',
    '—',
    'Reply to this email to answer them directly.',
    'All submissions: Supabase → Table Editor → ' || tg_table_name
  ];

  perform net.http_post(
    url     := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || v_key,
                                  'Content-Type', 'application/json'),
    body    := jsonb_build_object(
                 'from',     'Desert Social <onboarding@resend.dev>',
                 'to',       jsonb_build_array(alert_to),
                 'reply_to', r->>'email',
                 'subject',  left(v_subject, 150),
                 'text',     array_to_string(v_lines, E'\n'))
  );
  return new;
exception when others then
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.submit_form(form_name text, payload jsonb, nickname text DEFAULT ''::text, elapsed_ms integer DEFAULT 0, page text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  errors      jsonb := '{}'::jsonb;
  headers     jsonb := coalesce(nullif(current_setting('request.headers', true), '')::jsonb, '{}'::jsonb);
  ip          text;
  v_ip_hash   text;
  recent      integer;
  v_name      text := btrim(coalesce(payload->>'full_name', ''));
  v_email     text := lower(btrim(coalesce(payload->>'email', '')));
  v_phone     text := btrim(coalesce(payload->>'phone', ''));
  v_message   text;
  v_interests text[];
  allowed_interests text[] := array['Automotive gatherings', 'Social events', 'Business networking',
                                    'Private gatherings', 'Collaborations'];
  allowed_types     text[] := array['Venue', 'Automotive business', 'Local business', 'Brand',
                                    'Sponsor', 'Individual', 'Something else'];
  allowed_topics    text[] := array['General question', 'Membership', 'Press', 'Something else'];
begin
  if form_name not in ('membership', 'partner', 'contact') or jsonb_typeof(payload) is distinct from 'object' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;

  -- Bots fill the hidden field or submit faster than a person can type.
  -- Tell them it worked and store nothing.
  if coalesce(nickname, '') <> '' or coalesce(elapsed_ms, 0) < 3000 then
    return jsonb_build_object('ok', true);
  end if;

  -- Rate limit by a one-way hash of the visitor's address.
  ip := split_part(coalesce(headers->>'cf-connecting-ip', headers->>'x-forwarded-for', headers->>'x-real-ip', 'unknown'), ',', 1);
  v_ip_hash := encode(digest(btrim(ip) || ':desert-social', 'sha256'), 'hex');

  delete from public.form_rate_limits where created_at < now() - interval '1 day';
  select count(*) into recent
    from public.form_rate_limits
   where form_rate_limits.ip_hash = v_ip_hash
     and created_at > now() - interval '10 minutes';
  if recent >= 5 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  insert into public.form_rate_limits (ip_hash, form_name) values (v_ip_hash, submit_form.form_name);

  -- Fields every form has.
  if v_name = '' then
    errors := errors || jsonb_build_object('full_name', 'This one is required.');
  elsif length(v_name) > 120 then
    errors := errors || jsonb_build_object('full_name', 'Keep this under 120 characters.');
  end if;

  if v_email = '' then
    errors := errors || jsonb_build_object('email', 'This one is required.');
  elsif length(v_email) > 200 or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' then
    errors := errors || jsonb_build_object('email', 'That email address doesn’t look right.');
  end if;

  if form_name = 'membership' then
    if v_phone = '' then
      errors := errors || jsonb_build_object('phone', 'This one is required.');
    elsif length(v_phone) > 30 or length(regexp_replace(v_phone, '\D', '', 'g')) < 7 then
      errors := errors || jsonb_build_object('phone', 'Add a full phone number.');
    end if;

    if btrim(coalesce(payload->>'profession', '')) = '' then
      errors := errors || jsonb_build_object('profession', 'This one is required.');
    elsif length(payload->>'profession') > 160 then
      errors := errors || jsonb_build_object('profession', 'Keep this under 160 characters.');
    end if;

    if length(coalesce(payload->>'instagram', '')) > 120 then
      errors := errors || jsonb_build_object('instagram', 'Keep this under 120 characters.');
    end if;

    if jsonb_typeof(payload->'interests') = 'array' then
      select array_agg(value) into v_interests from jsonb_array_elements_text(payload->'interests');
    end if;
    if v_interests is null or cardinality(v_interests) = 0 or not (v_interests <@ allowed_interests) then
      errors := errors || jsonb_build_object('interests', 'Pick at least one.');
    end if;

    v_message := btrim(coalesce(payload->>'reason', ''));
    if length(v_message) < 20 then
      errors := errors || jsonb_build_object('reason', 'Tell us a little more: a sentence or two is plenty.');
    elsif length(v_message) > 2000 then
      errors := errors || jsonb_build_object('reason', 'Keep this under 2,000 characters.');
    end if;

    if errors <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'invalid', 'fields', errors);
    end if;

    insert into public.membership_applications
      (full_name, email, phone, profession, instagram, interests, reason, page, ip_hash)
    values
      (v_name, v_email, v_phone, btrim(payload->>'profession'),
       nullif(btrim(coalesce(payload->>'instagram', '')), ''), v_interests, v_message,
       left(submit_form.page, 200), v_ip_hash);

  elsif form_name = 'partner' then
    if btrim(coalesce(payload->>'business', '')) = '' then
      errors := errors || jsonb_build_object('business', 'This one is required.');
    elsif length(payload->>'business') > 160 then
      errors := errors || jsonb_build_object('business', 'Keep this under 160 characters.');
    end if;

    if v_phone <> '' and (length(v_phone) > 30 or length(regexp_replace(v_phone, '\D', '', 'g')) < 7) then
      errors := errors || jsonb_build_object('phone', 'Add a full phone number.');
    end if;

    if not (coalesce(payload->>'partner_type', '') = any (allowed_types)) then
      errors := errors || jsonb_build_object('partner_type', 'Choose an option.');
    end if;

    if length(coalesce(payload->>'link', '')) > 200 then
      errors := errors || jsonb_build_object('link', 'Keep this under 200 characters.');
    end if;

    v_message := btrim(coalesce(payload->>'message', ''));
    if length(v_message) < 10 then
      errors := errors || jsonb_build_object('message', 'Add a few more words so we can help.');
    elsif length(v_message) > 2000 then
      errors := errors || jsonb_build_object('message', 'Keep this under 2,000 characters.');
    end if;

    if errors <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'invalid', 'fields', errors);
    end if;

    insert into public.partner_inquiries
      (full_name, business, email, phone, partner_type, link, message, page, ip_hash)
    values
      (v_name, btrim(payload->>'business'), v_email, nullif(v_phone, ''), payload->>'partner_type',
       nullif(btrim(coalesce(payload->>'link', '')), ''), v_message,
       left(submit_form.page, 200), v_ip_hash);

  else -- contact
    if not (coalesce(payload->>'topic', '') = any (allowed_topics)) then
      errors := errors || jsonb_build_object('topic', 'Choose an option.');
    end if;

    v_message := btrim(coalesce(payload->>'message', ''));
    if length(v_message) < 10 then
      errors := errors || jsonb_build_object('message', 'Add a few more words so we can help.');
    elsif length(v_message) > 2000 then
      errors := errors || jsonb_build_object('message', 'Keep this under 2,000 characters.');
    end if;

    if errors <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'invalid', 'fields', errors);
    end if;

    insert into public.contact_messages (full_name, email, topic, message, page, ip_hash)
    values (v_name, v_email, payload->>'topic', v_message, left(submit_form.page, 200), v_ip_hash);
  end if;

  return jsonb_build_object('ok', true);
end;
$function$
;

-- ── Triggers ────────────────────────────────────────────────────

CREATE TRIGGER notify_new_submission AFTER INSERT ON public.contact_messages FOR EACH ROW EXECUTE FUNCTION notify_new_submission();
CREATE TRIGGER notify_new_submission AFTER INSERT ON public.membership_applications FOR EACH ROW EXECUTE FUNCTION notify_new_submission();
CREATE TRIGGER notify_new_submission AFTER INSERT ON public.partner_inquiries FOR EACH ROW EXECUTE FUNCTION notify_new_submission();

-- ── Table grants to API roles ───────────────────────────────────

-- grants on contact_messages to service_role: DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
-- grants on form_rate_limits to service_role: DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
-- grants on membership_applications to service_role: DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
-- grants on partner_inquiries to service_role: DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE

-- ── Function grants ─────────────────────────────────────────────

-- execute on notify_new_submission(): {postgres=X/postgres,service_role=X/postgres}
-- execute on submit_form(form_name text, payload jsonb, nickname text, elapsed_ms integer, page text): {postgres=X/postgres,anon=X/postgres,authenticated=X/postgres,service_role=X/postgres}

-- ── Extensions ──────────────────────────────────────────────────

-- extension pg_net 0.20.4 in schema extensions
-- extension pg_stat_statements 1.11 in schema extensions
-- extension pgcrypto 1.3 in schema extensions
-- extension plpgsql 1.0 in schema pg_catalog
-- extension supabase_vault 0.3.1 in schema vault
-- extension uuid-ossp 1.1 in schema extensions

-- ── Vault secrets (names only, never values) ────────────────────

-- vault secret (name only): resend_api_key
