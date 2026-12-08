-- 007: the team admin (/admin/).
--
-- Every admin read and write goes through the admin_* functions below. Each
-- one checks inside the database that the caller:
--   1. is signed in (Supabase Auth),
--   2. has passed the second sign-in step (authenticator code, aal2), and
--   3. holds a role in staff_roles that allows this action.
-- The tables themselves stay closed to the public and to signed-in users.
-- Changes and exports are written to the append-only audit_logs.
--
-- Roles: owner (everything, plus the team), admin (everything but the team),
-- crm_manager (people, applications, events, partners, messages; no exports
-- or audit log), event_staff (the door list and check-in only).
--
-- Safe to re-run. Undo: supabase/rollbacks/20261208140000_admin.down.sql

-- ── Helpers ─────────────────────────────────────────────────────────────

create or replace function app_private.require_staff(
  allowed text[] default array['owner', 'admin', 'crm_manager', 'event_staff']
) returns text language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r text := app_private.staff_role();   -- null without a second factor
begin
  if r is null or not (r = any (allowed)) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  return r;
end;
$$;

-- One audit row. Metadata holds ids, counts and field names, never personal data.
create or replace function app_private.audit(
  p_action text, p_entity_type text, p_entity_id text, p_metadata jsonb default '{}'::jsonb
) returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.audit_logs (actor_id, actor_role, action, entity_type, entity_id, metadata)
  values (auth.uid(), app_private.staff_role(), p_action, p_entity_type, p_entity_id, coalesce(p_metadata, '{}'::jsonb));
$$;

create or replace function app_private.full_name(c public.contacts) returns text
language sql immutable as $$
  select nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), '')
$$;

-- First owner, run once by hand in the SQL Editor after the owner creates
-- their login: select app_private.bootstrap_owner('them@example.com');
create or replace function app_private.bootstrap_owner(p_email text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  uid uuid;
begin
  if exists (select 1 from public.staff_roles where role = 'owner') then
    raise exception 'There is already an owner. Add people from /admin/team/ instead.';
  end if;
  select id into uid from auth.users where lower(email) = app_private.normalize_email(p_email);
  if uid is null then
    raise exception 'No login with that email yet. Create it under Authentication → Users first.';
  end if;
  insert into public.staff_roles (user_id, role) values (uid, 'owner')
    on conflict (user_id) do update set role = 'owner';
  insert into public.audit_logs (actor_id, actor_role, action, entity_type, entity_id, metadata)
  values (null, null, 'staff.bootstrap', 'staff_roles', uid::text, '{"role":"owner"}');
  return uid;
end;
$$;

-- ── Who am I ────────────────────────────────────────────────────────────

create or replace function public.admin_me() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r text := app_private.require_staff();
begin
  return jsonb_build_object('role', r, 'email', (select email from auth.users where id = auth.uid()));
end;
$$;

-- ── Overview ────────────────────────────────────────────────────────────

create or replace function public.admin_overview() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r text := app_private.require_staff();
  ev jsonb;
begin
  select coalesce(jsonb_agg(x order by x.sort_at nulls last, x.created_at), '[]'::jsonb) into ev from (
    select e.id, e.slug, e.title, e.status, e.starts_at, e.timezone, e.capacity, e.starts_at as sort_at, e.created_at,
           (select count(*) from public.registrations g where g.event_id = e.id and g.kind = 'request' and g.status = 'requested') as requests_new,
           (select count(*) from public.registrations g where g.event_id = e.id and g.kind = 'request' and g.status = 'invited') as invited,
           (select coalesce(sum(g.party_size), 0) from public.registrations g where g.event_id = e.id and g.kind in ('ticket', 'comp') and g.status = 'paid') as tickets,
           (select count(*) from public.registrations g where g.event_id = e.id and g.checked_in_at is not null) as checked_in
      from public.events e
     where e.status not in ('completed', 'cancelled')
  ) x;
  if r = 'event_staff' then
    return jsonb_build_object('role', r, 'events', ev);
  end if;
  return jsonb_build_object(
    'role', r,
    'events', ev,
    'contacts', (select jsonb_build_object(
        'total', count(*) filter (where status = 'active'),
        'new_7d', count(*) filter (where created_at > now() - interval '7 days'),
        'email_opt_in', count(*) filter (where status = 'active' and email_opt_in))
      from public.contacts),
    'waitlist', (select count(*) from public.contact_tags ct join public.tags t on t.id = ct.tag_id where t.slug = 'waitlist'),
    'applications', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb)
                       from (select status, count(*) n from public.applications group by status) a),
    'members_active', (select count(*) from public.memberships where status = 'active'),
    'sponsor_leads', (select coalesce(jsonb_object_agg(stage, n), '{}'::jsonb)
                        from (select stage, count(*) n from public.sponsor_leads group by stage) s),
    'inquiries_new', (select count(*) from public.inquiries where status = 'new'),
    'paid_cents', (select coalesce(sum(amount_cents), 0) from public.payments where status in ('paid', 'partially_refunded')),
    'payments_to_review', (select count(*) from public.stripe_events
                            where outcome in ('needs_review', 'error') and received_at > now() - interval '30 days')
  );
end;
$$;

-- ── People ──────────────────────────────────────────────────────────────

-- Tags, interests and sources for the filters.
create or replace function public.admin_lookups() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  return jsonb_build_object(
    'tags', (select coalesce(jsonb_agg(jsonb_build_object('slug', t.slug, 'name', t.name, 'system', t.system,
                       'count', (select count(*) from public.contact_tags ct where ct.tag_id = t.id)) order by t.system desc, t.name), '[]'::jsonb)
               from public.tags t),
    'interests', (select coalesce(jsonb_agg(jsonb_build_object('slug', slug, 'name', name) order by sort), '[]'::jsonb)
                    from public.interests where active),
    'sources', (select coalesce(jsonb_agg(source order by source), '[]'::jsonb)
                  from (select distinct source from public.contacts where source is not null) s)
  );
end;
$$;

create or replace function public.admin_contacts(
  q text default null, tag text default null, interest text default null, source text default null,
  consent text default null, status text default 'active', lim integer default 50, off integer default 0
) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  pat text;
  digits text;
  total bigint;
  found_rows jsonb;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  lim := least(greatest(coalesce(lim, 50), 1), 200);
  off := greatest(coalesce(off, 0), 0);
  q := app_private.clean(q);
  -- Search is plain text: % and _ typed by staff are matched literally.
  pat := case when q is null then null
              else '%' || replace(replace(replace(lower(q), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;
  digits := regexp_replace(coalesce(q, ''), '\D', '', 'g');   -- phone search uses the digits only

  with m as (
    select c.* from public.contacts c
     where (admin_contacts.status is null or c.status = admin_contacts.status)
       and (pat is null or lower(c.email) like pat or lower(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')) like pat
            or lower(coalesce(c.company_name, '')) like pat or lower(coalesce(c.instagram, '')) like pat
            or (length(digits) >= 3 and regexp_replace(coalesce(c.phone, ''), '\D', '', 'g') like '%' || digits || '%'))
       and (admin_contacts.tag is null or exists (select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id
                                                   where ct.contact_id = c.id and t.slug = admin_contacts.tag))
       and (admin_contacts.interest is null or exists (select 1 from public.contact_interests ci join public.interests i on i.id = ci.interest_id
                                                        where ci.contact_id = c.id and i.slug = admin_contacts.interest))
       and (admin_contacts.source is null or c.source = admin_contacts.source)
       and (admin_contacts.consent is null
            or (admin_contacts.consent = 'email' and c.email_opt_in and not exists (select 1 from public.suppressions s where s.email = c.email))
            or (admin_contacts.consent = 'none' and not c.email_opt_in))
  )
  select (select count(*) from m),
         (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', p.id, 'email', p.email, 'name', app_private.full_name(p), 'city', p.city, 'source', p.source,
                    'email_opt_in', p.email_opt_in,
                    'suppressed', exists (select 1 from public.suppressions s where s.email = p.email),
                    'tags', (select coalesce(jsonb_agg(t.slug order by t.slug), '[]'::jsonb)
                               from public.contact_tags ct join public.tags t on t.id = ct.tag_id where ct.contact_id = p.id),
                    'last_activity_at', p.last_activity_at, 'created_at', p.created_at)
                  order by p.last_activity_at desc), '[]'::jsonb)
            from (select * from m order by last_activity_at desc, id limit lim offset off) p)
    into total, found_rows;
  return jsonb_build_object('total', total, 'rows', found_rows);
end;
$$;

-- One person: profile, tags, consent and everything that happened, newest first.
-- Opening a record is logged.
create or replace function public.admin_contact(contact_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  c public.contacts;
  timeline jsonb;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  select * into c from public.contacts where id = admin_contact.contact_id;
  if c.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  perform app_private.audit('contact.view', 'contacts', c.id::text);

  select coalesce(jsonb_agg(t order by t.at desc), '[]'::jsonb) into timeline from (
    select f.created_at as at, 'form' as kind, f.form_name as title,
           jsonb_build_object('source', f.source, 'page', f.page, 'utm', f.utm) as detail
      from public.form_submissions f where f.contact_id = c.id
    union all
    select a.created_at, 'application', 'Membership application', jsonb_build_object('id', a.id, 'status', a.status)
      from public.applications a where a.contact_id = c.id
    union all
    select g.created_at, 'registration', e.title,
           jsonb_build_object('id', g.id, 'kind', g.kind, 'status', g.status, 'party_size', g.party_size,
                              'tier', tt.code, 'checked_in_at', g.checked_in_at)
      from public.registrations g join public.events e on e.id = g.event_id
      left join public.ticket_types tt on tt.id = g.ticket_type_id
     where g.contact_id = c.id
    union all
    select p.created_at, 'payment', p.kind, jsonb_build_object('status', p.status, 'amount_cents', p.amount_cents, 'currency', p.currency)
      from public.payments p where p.contact_id = c.id
    union all
    select m.created_at, 'membership', m.plan,
           jsonb_build_object('status', m.status, 'current_period_end', m.current_period_end)
      from public.memberships m where m.contact_id = c.id
    union all
    select s.created_at, 'sponsor_lead', s.organization, jsonb_build_object('id', s.id, 'stage', s.stage)
      from public.sponsor_leads s where s.contact_id = c.id
    union all
    select i.created_at, 'inquiry', i.topic, jsonb_build_object('id', i.id, 'status', i.status, 'message', i.message)
      from public.inquiries i where i.contact_id = c.id
    union all
    select k.created_at, 'consent', k.kind, jsonb_build_object('granted', k.granted, 'version', k.text_version, 'source', k.source)
      from public.consents k where k.contact_id = c.id
    union all
    select m.created_at, 'email', m.template, jsonb_build_object('status', m.status, 'subject', m.subject)
      from public.communications m where m.contact_id = c.id
    union all
    select l.created_at, 'staff', l.action, l.metadata || jsonb_build_object('by', u.email)
      from public.audit_logs l left join auth.users u on u.id = l.actor_id
     where l.entity_type = 'contacts' and l.entity_id = c.id::text and l.action <> 'contact.view'
  ) t;

  return jsonb_build_object(
    'contact', to_jsonb(c) || jsonb_build_object('name', app_private.full_name(c)),
    'suppressed', (select reason from public.suppressions where email = c.email),
    'tags', (select coalesce(jsonb_agg(jsonb_build_object('slug', t.slug, 'name', t.name, 'assigned_at', ct.assigned_at) order by t.name), '[]'::jsonb)
               from public.contact_tags ct join public.tags t on t.id = ct.tag_id where ct.contact_id = c.id),
    'interests', (select coalesce(jsonb_agg(i.name order by i.sort), '[]'::jsonb)
                    from public.contact_interests ci join public.interests i on i.id = ci.interest_id where ci.contact_id = c.id),
    'timeline', timeline
  );
end;
$$;

-- Add or remove one tag on up to 1,000 people. Returns how many changed.
create or replace function public.admin_tag(contact_ids uuid[], tag text, assign boolean default true) returns integer
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  t public.tags;
  changed uuid[];
  cid uuid;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  if coalesce(cardinality(contact_ids), 0) = 0 or cardinality(contact_ids) > 1000 then
    raise exception 'Choose between 1 and 1,000 people.' using errcode = '22023';
  end if;
  select * into t from public.tags where slug = admin_tag.tag;
  if t.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if assign then
    with ins as (
      insert into public.contact_tags (contact_id, tag_id, assigned_by)
      select c.id, t.id, auth.uid() from public.contacts c where c.id = any (contact_ids)
      on conflict do nothing
      returning contact_id)
    select coalesce(array_agg(contact_id), '{}') into changed from ins;
  else
    with del as (
      delete from public.contact_tags ct where ct.tag_id = t.id and ct.contact_id = any (contact_ids)
      returning contact_id)
    select coalesce(array_agg(contact_id), '{}') into changed from del;
  end if;
  foreach cid in array changed loop
    perform app_private.audit(case when assign then 'tag.add' else 'tag.remove' end, 'contacts', cid::text,
                              jsonb_build_object('tag', t.slug));
  end loop;
  return cardinality(changed);
end;
$$;

create or replace function public.admin_create_tag(slug text, name text) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  s text := lower(app_private.clean(slug));
  n text := app_private.clean(name);
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  if s is null or s !~ '^[a-z0-9-]{2,40}$' then
    raise exception 'Use 2 to 40 lower-case letters, numbers or dashes.' using errcode = '22023';
  end if;
  if n is null or length(n) > 60 then
    raise exception 'Give the tag a name under 60 characters.' using errcode = '22023';
  end if;
  if exists (select 1 from public.tags t where t.slug = s) then
    raise exception 'That tag already exists.' using errcode = '23505';
  end if;
  insert into public.tags (slug, name, system) values (s, n, false);
  perform app_private.audit('tag.create', 'tags', s, jsonb_build_object('name', n));
  return jsonb_build_object('slug', s, 'name', n);
end;
$$;

-- Only tags staff made. The site's own tags (waitlist, member, ...) stay.
create or replace function public.admin_delete_tag(slug text) returns integer
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  t public.tags;
  n integer;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  select * into t from public.tags where tags.slug = admin_delete_tag.slug;
  if t.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if t.system then
    raise exception 'The site uses this tag, so it can''t be deleted.' using errcode = '42501';
  end if;
  select count(*) into n from public.contact_tags where tag_id = t.id;
  delete from public.tags where id = t.id;
  perform app_private.audit('tag.delete', 'tags', t.slug, jsonb_build_object('people', n));
  return n;
end;
$$;

-- ── Membership applications ─────────────────────────────────────────────

create or replace function public.admin_applications(status text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', a.id, 'status', a.status, 'answers', a.answers, 'source', a.source,
             'decision_reason', a.decision_reason, 'internal_notes', a.internal_notes,
             'reviewed_at', a.reviewed_at, 'reviewed_by', u.email, 'created_at', a.created_at,
             'contact', jsonb_build_object('id', c.id, 'email', c.email, 'name', app_private.full_name(c), 'phone', c.phone,
                                           'city', c.city, 'occupation', c.occupation, 'company_name', c.company_name,
                                           'instagram', c.instagram))
           order by array_position(array['submitted', 'reviewing', 'more_info', 'approved', 'declined', 'withdrawn'], a.status), a.created_at), '[]'::jsonb)
      from public.applications a
      join public.contacts c on c.id = a.contact_id
      left join auth.users u on u.id = a.reviewed_by
     where admin_applications.status is null or a.status = admin_applications.status
  );
end;
$$;

-- Move an application along, and/or save the reason and notes (staff only;
-- never shown to the applicant). Approving returns the membership link.
create or replace function public.admin_review_application(
  application_id uuid, status text default null, reason text default null, notes text default null
) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  a public.applications;
  allowed text[];
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  select * into a from public.applications where id = application_id for update;
  if a.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if status is not null and status <> a.status then
    allowed := case a.status
      when 'submitted' then array['reviewing', 'more_info', 'approved', 'declined']
      when 'reviewing' then array['more_info', 'approved', 'declined']
      when 'more_info' then array['reviewing', 'approved', 'declined']
      when 'approved'  then array['reviewing']
      when 'declined'  then array['reviewing']
      else array[]::text[] end;
    if not (status = any (allowed)) then
      raise exception 'An application that is % can''t be moved to %.', a.status, status using errcode = '22023';
    end if;
    update public.applications
       set status = admin_review_application.status,
           reviewed_by = auth.uid(),
           reviewed_at = now()
     where id = a.id;
    perform app_private.audit('application.' || status, 'applications', a.id::text,
                              jsonb_build_object('from', a.status, 'to', status, 'contact_id', a.contact_id));
  end if;
  if reason is not null or notes is not null then
    update public.applications
       set decision_reason = case when reason is null then decision_reason else app_private.clean(reason) end,
           internal_notes  = case when notes  is null then internal_notes  else app_private.clean(notes)  end
     where id = a.id;
    perform app_private.audit('application.notes', 'applications', a.id::text,
                              jsonb_build_object('fields', to_jsonb(array_remove(array[
                                case when reason is not null then 'decision_reason' end,
                                case when notes  is not null then 'internal_notes' end], null))));
  end if;
  select * into a from public.applications where id = a.id;
  return jsonb_build_object(
    'id', a.id, 'status', a.status, 'reviewed_at', a.reviewed_at,
    'membership_link', case when a.status = 'approved'
                            then (select url from public.payment_links where kind = 'membership' order by created_at limit 1) end);
end;
$$;

-- ── Experiences: events, requests, tickets, check-in ────────────────────

create or replace function public.admin_events() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff();
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', e.id, 'slug', e.slug, 'title', e.title, 'status', e.status, 'access_type', e.access_type,
             'starts_at', e.starts_at, 'timezone', e.timezone, 'venue_name', e.venue_name, 'capacity', e.capacity,
             'tickets', (select coalesce(jsonb_agg(jsonb_build_object(
                                 'code', tt.code, 'name', tt.name, 'price_cents', tt.price_cents, 'capacity', tt.capacity,
                                 'link', tt.payment_link_url,
                                 'sold', (select coalesce(sum(g.party_size), 0) from public.registrations g
                                           where g.ticket_type_id = tt.id and g.status = 'paid'))
                               order by tt.price_cents), '[]'::jsonb)
                           from public.ticket_types tt where tt.event_id = e.id))
           order by e.starts_at nulls last, e.created_at), '[]'::jsonb)
      from public.events e
  );
end;
$$;

-- The list for one event. Door staff get names, party size, tier and
-- check-in only: no email or phone, and only people who are coming.
create or replace function public.admin_registrations(event_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r text := app_private.require_staff();
  door boolean := (r = 'event_staff');
begin
  return (
    select coalesce(jsonb_agg(
             jsonb_build_object(
               'id', g.id, 'name', coalesce(app_private.full_name(c), '(no name)'), 'kind', g.kind, 'status', g.status,
               'party_size', g.party_size, 'tier', tt.code, 'vip', coalesce(tt.code = 'vip', false),
               'checked_in_at', g.checked_in_at)
             || case when door then '{}'::jsonb else jsonb_build_object(
               'contact_id', c.id, 'email', c.email, 'phone', c.phone, 'vip_interest', g.vip_interest,
               'source', g.source, 'created_at', g.created_at) end
           order by c.last_name nulls last, c.first_name, g.created_at), '[]'::jsonb)
      from public.registrations g
      join public.contacts c on c.id = g.contact_id
      left join public.ticket_types tt on tt.id = g.ticket_type_id
     where g.event_id = admin_registrations.event_id
       and (not door or g.status in ('paid', 'invited'))
  );
end;
$$;

-- Answer a request for an invitation. Inviting returns the ticket links to send.
create or replace function public.admin_set_request(registration_id uuid, status text) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  g public.registrations;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  select * into g from public.registrations where id = registration_id for update;
  if g.id is null or g.kind <> 'request' then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not (status = any (array['requested', 'invited', 'declined', 'cancelled'])) then
    raise exception 'Choose invited, declined, cancelled or requested.' using errcode = '22023';
  end if;
  if g.status = 'converted' then
    raise exception 'They already bought a ticket.' using errcode = '22023';
  end if;
  if g.status <> status then
    update public.registrations set status = admin_set_request.status where id = g.id;
    perform app_private.audit('registration.' || status, 'contacts', g.contact_id::text,
                              jsonb_build_object('registration_id', g.id, 'event_id', g.event_id, 'from', g.status));
  end if;
  return jsonb_build_object(
    'id', g.id, 'status', status,
    'links', case when status = 'invited' then (
      select coalesce(jsonb_agg(jsonb_build_object('code', tt.code, 'name', tt.name, 'price_cents', tt.price_cents, 'url', tt.payment_link_url)
                                order by tt.price_cents), '[]'::jsonb)
        from public.ticket_types tt where tt.event_id = g.event_id and tt.payment_link_url is not null) end);
end;
$$;

-- Check someone in (or undo it). Checking in tags them past-attendee, and
-- vip-attendee for a VIP ticket.
create or replace function public.admin_check_in(registration_id uuid, checked_in boolean default true) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  g public.registrations;
  tier text;
begin
  perform app_private.require_staff();
  select * into g from public.registrations where id = registration_id for update;
  if g.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if checked_in and g.status not in ('paid', 'invited') then
    raise exception 'Only people with a ticket or an invitation can be checked in (this one is %).', g.status using errcode = '22023';
  end if;
  if checked_in and g.checked_in_at is null then
    update public.registrations set checked_in_at = now() where id = g.id returning * into g;
    select code into tier from public.ticket_types where id = g.ticket_type_id;
    perform app_private.tag_contact(g.contact_id, 'past-attendee', auth.uid());
    if tier = 'vip' then
      perform app_private.tag_contact(g.contact_id, 'vip-attendee', auth.uid());
    end if;
    perform app_private.audit('registration.check_in', 'contacts', g.contact_id::text,
                              jsonb_build_object('registration_id', g.id, 'event_id', g.event_id));
  elsif not checked_in and g.checked_in_at is not null then
    update public.registrations set checked_in_at = null where id = g.id returning * into g;
    perform app_private.audit('registration.undo_check_in', 'contacts', g.contact_id::text,
                              jsonb_build_object('registration_id', g.id, 'event_id', g.event_id));
  end if;
  return jsonb_build_object('id', g.id, 'checked_in_at', g.checked_in_at);
end;
$$;

-- ── Partners (sponsor pipeline) ─────────────────────────────────────────

create or replace function public.admin_sponsor_leads(stage text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  return (
    select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object(
             'contact', jsonb_build_object('id', c.id, 'email', c.email, 'name', app_private.full_name(c), 'phone', c.phone))
           order by array_position(array['new', 'contacted', 'meeting', 'proposal', 'won', 'lost', 'closed'], s.stage),
                    s.next_action_at nulls last, s.created_at desc), '[]'::jsonb)
      from public.sponsor_leads s join public.contacts c on c.id = s.contact_id
     where admin_sponsor_leads.stage is null or s.stage = admin_sponsor_leads.stage
  );
end;
$$;

-- Patch: any of stage, next_action, next_action_at, notes. A key set to null clears it.
create or replace function public.admin_update_sponsor_lead(lead_id uuid, patch jsonb) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  s public.sponsor_leads;
  keys text[];
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  select * into s from public.sponsor_leads where id = lead_id for update;
  if s.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  select array_agg(k order by k) into keys from jsonb_object_keys(coalesce(patch, '{}'::jsonb)) k;
  if keys is null or not keys <@ array['next_action', 'next_action_at', 'notes', 'stage'] then
    raise exception 'Only stage, next action, its date and notes can be changed here.' using errcode = '22023';
  end if;
  update public.sponsor_leads set
    stage          = case when patch ? 'stage' then patch ->> 'stage' else stage end,
    next_action    = case when patch ? 'next_action' then app_private.clean(patch ->> 'next_action') else next_action end,
    next_action_at = case when patch ? 'next_action_at' then (patch ->> 'next_action_at')::timestamptz else next_action_at end,
    notes          = case when patch ? 'notes' then app_private.clean(patch ->> 'notes') else notes end,
    owner_id       = coalesce(owner_id, auth.uid())
  where id = s.id
  returning * into s;
  if patch ->> 'stage' = 'won' then
    perform app_private.tag_contact(s.contact_id, 'sponsor', auth.uid());
  end if;
  perform app_private.audit('sponsor_lead.update', 'contacts', s.contact_id::text,
                            jsonb_build_object('sponsor_lead_id', s.id, 'fields', to_jsonb(keys), 'stage', s.stage));
  return to_jsonb(s);
end;
$$;

-- ── Messages from the contact page ──────────────────────────────────────

create or replace function public.admin_inquiries(status text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', i.id, 'topic', i.topic, 'message', i.message, 'status', i.status, 'source', i.source, 'created_at', i.created_at,
             'contact', jsonb_build_object('id', c.id, 'email', c.email, 'name', app_private.full_name(c), 'phone', c.phone))
           order by array_position(array['new', 'replied', 'closed'], i.status), i.created_at desc), '[]'::jsonb)
      from public.inquiries i join public.contacts c on c.id = i.contact_id
     where admin_inquiries.status is null or i.status = admin_inquiries.status
  );
end;
$$;

create or replace function public.admin_update_inquiry(inquiry_id uuid, status text) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  i public.inquiries;
begin
  perform app_private.require_staff(array['owner', 'admin', 'crm_manager']);
  if not (status = any (array['new', 'replied', 'closed'])) then
    raise exception 'Choose new, replied or closed.' using errcode = '22023';
  end if;
  select * into i from public.inquiries where id = inquiry_id for update;
  if i.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if i.status <> status then
    update public.inquiries set status = admin_update_inquiry.status where id = i.id;
    perform app_private.audit('inquiry.' || status, 'contacts', i.contact_id::text,
                              jsonb_build_object('inquiry_id', i.id, 'from', i.status));
  end if;
  return jsonb_build_object('id', i.id, 'status', status);
end;
$$;

-- ── Exports (owner and admin; logged; consent respected) ────────────────
--
-- Returns {columns, rows}; the browser turns it into a CSV.
--   contacts       everyone active, with their consent and suppression status
--   marketing      only people who opted in to email and aren't suppressed
--   registrations  one event's list (event_id required)
--   applications   all applications; reason and notes only with include_notes
--   sponsors       the partner pipeline; notes only with include_notes

create or replace function public.admin_export(kind text, event_id uuid default null, include_notes boolean default false) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  cols text[];
  data jsonb;
  tags_of constant text := 'select coalesce(string_agg(t.slug, ''; '' order by t.slug), '''') from public.contact_tags ct join public.tags t on t.id = ct.tag_id where ct.contact_id = c.id';
  interests_of constant text := 'select coalesce(string_agg(i.name, ''; '' order by i.sort), '''') from public.contact_interests ci join public.interests i on i.id = ci.interest_id where ci.contact_id = c.id';
begin
  perform app_private.require_staff(array['owner', 'admin']);
  include_notes := coalesce(include_notes, false);

  if kind = 'contacts' then
    cols := array['email', 'first_name', 'last_name', 'phone', 'city', 'occupation', 'company', 'instagram', 'source',
                  'email_opt_in', 'email_opt_in_at', 'suppressed', 'tags', 'interests', 'first_seen_at', 'last_activity_at'];
    execute format($q$
      select coalesce(jsonb_agg(jsonb_build_array(c.email, c.first_name, c.last_name, c.phone, c.city, c.occupation, c.company_name,
               c.instagram, c.source, c.email_opt_in, c.email_opt_in_at, (select reason from public.suppressions s where s.email = c.email),
               (%s), (%s), c.first_seen_at, c.last_activity_at) order by c.created_at), '[]'::jsonb)
        from public.contacts c where c.status = 'active'$q$, tags_of, interests_of) into data;

  elsif kind = 'marketing' then
    cols := array['email', 'first_name', 'last_name', 'city', 'tags', 'interests', 'email_opt_in_at'];
    execute format($q$
      select coalesce(jsonb_agg(jsonb_build_array(c.email, c.first_name, c.last_name, c.city, (%s), (%s), c.email_opt_in_at)
                                order by c.created_at), '[]'::jsonb)
        from public.contacts c
       where c.status = 'active' and c.email_opt_in
         and not exists (select 1 from public.suppressions s where s.email = c.email)$q$, tags_of, interests_of) into data;

  elsif kind = 'registrations' then
    if event_id is null then
      raise exception 'Choose an event.' using errcode = '22023';
    end if;
    cols := array['first_name', 'last_name', 'email', 'phone', 'kind', 'tier', 'status', 'party_size', 'vip_interest', 'checked_in_at', 'created_at'];
    select coalesce(jsonb_agg(jsonb_build_array(c.first_name, c.last_name, c.email, c.phone, g.kind, tt.code, g.status, g.party_size,
                                                g.vip_interest, g.checked_in_at, g.created_at) order by c.last_name, c.first_name), '[]'::jsonb)
      into data
      from public.registrations g join public.contacts c on c.id = g.contact_id
      left join public.ticket_types tt on tt.id = g.ticket_type_id
     where g.event_id = admin_export.event_id;

  elsif kind = 'applications' then
    cols := array['first_name', 'last_name', 'email', 'phone', 'city', 'occupation', 'status', 'submitted_at', 'reviewed_at', 'answers']
            || case when include_notes then array['decision_reason', 'internal_notes'] else array[]::text[] end;
    select coalesce(jsonb_agg(jsonb_build_array(c.first_name, c.last_name, c.email, c.phone, c.city, c.occupation, a.status,
                                                a.created_at, a.reviewed_at, a.answers::text)
                              || case when include_notes then jsonb_build_array(a.decision_reason, a.internal_notes) else '[]'::jsonb end
                              order by a.created_at), '[]'::jsonb)
      into data
      from public.applications a join public.contacts c on c.id = a.contact_id;

  elsif kind = 'sponsors' then
    cols := array['organization', 'contact_name', 'email', 'phone', 'industry', 'website', 'tier_interest', 'budget', 'stage',
                  'next_action', 'next_action_at', 'created_at']
            || case when include_notes then array['notes'] else array[]::text[] end;
    select coalesce(jsonb_agg(jsonb_build_array(s.organization, app_private.full_name(c), c.email, c.phone, s.industry, s.website,
                                                s.tier_interest, s.budget, s.stage, s.next_action, s.next_action_at, s.created_at)
                              || case when include_notes then jsonb_build_array(s.notes) else '[]'::jsonb end
                              order by s.created_at), '[]'::jsonb)
      into data
      from public.sponsor_leads s join public.contacts c on c.id = s.contact_id;

  else
    raise exception 'Unknown export.' using errcode = '22023';
  end if;

  perform app_private.audit('export.' || kind, 'exports', coalesce(event_id::text, kind),
                            jsonb_build_object('rows', jsonb_array_length(data), 'include_notes', include_notes));
  return jsonb_build_object('kind', kind, 'columns', to_jsonb(cols), 'rows', data, 'exported_at', now());
end;
$$;

-- ── Audit log (owner and admin) ─────────────────────────────────────────

create or replace function public.admin_audit(before_id bigint default null, lim integer default 100) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner', 'admin']);
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', l.id, 'at', l.created_at, 'by', coalesce(u.email, 'system'), 'role', l.actor_role, 'action', l.action,
             'entity_type', l.entity_type, 'entity_id', l.entity_id, 'metadata', l.metadata)
           order by l.id desc), '[]'::jsonb)
      from (select * from public.audit_logs
             where before_id is null or id < before_id
             order by id desc limit least(greatest(coalesce(lim, 100), 1), 500)) l
      left join auth.users u on u.id = l.actor_id
  );
end;
$$;

-- ── The team (owner only) ───────────────────────────────────────────────

create or replace function public.admin_staff() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform app_private.require_staff(array['owner']);
  return (
    select coalesce(jsonb_agg(jsonb_build_object('user_id', r.user_id, 'email', u.email, 'role', r.role, 'since', r.created_at)
                              order by array_position(array['owner', 'admin', 'crm_manager', 'event_staff'], r.role), u.email), '[]'::jsonb)
      from public.staff_roles r join auth.users u on u.id = r.user_id
  );
end;
$$;

-- Give a login a role, change it, or remove it (role null). The login must
-- exist first (Supabase → Authentication → Users → Add user). The last owner
-- can't be removed or demoted.
create or replace function public.admin_set_staff(email text, role text) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  uid uuid;
  old text;
begin
  perform app_private.require_staff(array['owner']);
  if role is not null and not (role = any (array['owner', 'admin', 'crm_manager', 'event_staff'])) then
    raise exception 'Unknown role.' using errcode = '22023';
  end if;
  select id into uid from auth.users u where lower(u.email) = app_private.normalize_email(admin_set_staff.email);
  if uid is null then
    raise exception 'No login with that email. Create it in Supabase first.' using errcode = 'P0002';
  end if;
  select r.role into old from public.staff_roles r where r.user_id = uid for update;
  if old is not distinct from role then
    return jsonb_build_object('user_id', uid, 'role', role);
  end if;
  if old = 'owner' and (select count(*) from public.staff_roles where staff_roles.role = 'owner') = 1 then
    raise exception 'This is the only owner. Make someone else owner first.' using errcode = '22023';
  end if;
  if role is null then
    delete from public.staff_roles where user_id = uid;
  else
    insert into public.staff_roles (user_id, role, created_by) values (uid, role, auth.uid())
      on conflict (user_id) do update set role = excluded.role;
  end if;
  perform app_private.audit('staff.set', 'staff_roles', uid::text, jsonb_build_object('from', old, 'to', role));
  return jsonb_build_object('user_id', uid, 'role', role);
end;
$$;

-- ── Who can call what ───────────────────────────────────────────────────
-- Signed-in users may call admin_*; each function then checks the role and
-- the second factor itself. The public key may not call them at all.

do $$
declare
  f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'admin\_%'
  loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke all on all functions in schema app_private from public, anon, authenticated;

notify pgrst, 'reload schema';
