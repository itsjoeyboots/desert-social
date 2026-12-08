-- 003 · Copy the original form tables into the CRM, and keep copying.
--
-- The live site still posts to submit_form(), which writes to the four
-- original tables. This migration:
--   1. copies every existing row into contacts / applications / sponsor_leads /
--      inquiries / registrations (the backfill), and
--   2. adds triggers so every new or updated original row is copied too, until
--      the new site goes live and submit_form() is retired.
--
-- The original tables are only read, never changed. Re-running is harmless:
-- each copied row remembers its original (legacy_id) and is copied once.
-- Duplicates are merged cautiously: one contact per normalised email; nothing
-- else is merged. Old forms didn't ask for marketing consent, so none is
-- recorded and no one is opted in to email.
--
-- Works on both shapes of the original schema: the live database (main) has
-- no event_rsvps table and no partner_inquiries.package column; the v2
-- branch's schema has both.
-- Rollback: supabase/rollbacks/20261208120200_legacy_sync.down.sql

-- Original RSVPs, or none if this database never had the table.
create or replace function app_private.legacy_rsvps()
returns table (id uuid, created_at timestamptz, status text, event text, full_name text, email text,
               phone text, party_size integer, vip boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if to_regclass('public.event_rsvps') is not null then
    return query execute
      'select id, created_at, status, event, full_name, email, phone, party_size, vip from public.event_rsvps';
  end if;
end;
$$;

create or replace function app_private.sync_legacy()
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  -- 1. Contacts: one per normalised email. Name from the latest submission,
  --    other details from the latest submission that had them.
  with legacy as (
    select app_private.normalize_email(email) as email, full_name, phone, profession as occupation,
           instagram, null::text as company, created_at, 'legacy_membership' as src
      from public.membership_applications
    union all
    select app_private.normalize_email(email), full_name, phone, null, null, business, created_at, 'legacy_partner'
      from public.partner_inquiries
    union all
    select app_private.normalize_email(email), full_name, null, null, null, null, created_at, 'legacy_contact'
      from public.contact_messages
    union all
    select app_private.normalize_email(email), full_name, phone, null, null, null, created_at, 'legacy_rsvp'
      from app_private.legacy_rsvps()
  ),
  valid as (
    select * from legacy where email ~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$'
  ),
  merged as (
    select email,
           min(created_at) as first_seen,
           max(created_at) as last_seen,
           (array_agg(src order by created_at))[1] as source,
           (array_agg(btrim(full_name) order by created_at desc) filter (where btrim(coalesce(full_name, '')) <> ''))[1] as full_name,
           (array_agg(app_private.clean(phone) order by created_at desc) filter (where app_private.clean(phone) is not null))[1] as phone,
           (array_agg(app_private.clean(occupation) order by created_at desc) filter (where app_private.clean(occupation) is not null))[1] as occupation,
           (array_agg(app_private.clean(instagram) order by created_at desc) filter (where app_private.clean(instagram) is not null))[1] as instagram,
           (array_agg(app_private.clean(company) order by created_at desc) filter (where app_private.clean(company) is not null))[1] as company
      from valid
     group by email
  )
  insert into public.contacts as c
    (email, first_name, last_name, phone, occupation, instagram, company_name, source,
     first_seen_at, last_activity_at, created_at)
  select m.email,
         nullif(split_part(m.full_name, ' ', 1), ''),
         nullif(btrim(regexp_replace(m.full_name, '^\S+', '')), ''),
         m.phone, m.occupation, m.instagram, m.company, m.source,
         m.first_seen, m.last_seen, m.first_seen
    from merged m
  on conflict (email) do update set
    -- Fill gaps only: never overwrite what a newer form or a person entered.
    first_name       = coalesce(c.first_name, excluded.first_name),
    last_name        = coalesce(c.last_name, excluded.last_name),
    phone            = coalesce(c.phone, excluded.phone),
    occupation       = coalesce(c.occupation, excluded.occupation),
    instagram        = coalesce(c.instagram, excluded.instagram),
    company_name     = coalesce(c.company_name, excluded.company_name),
    first_seen_at    = least(c.first_seen_at, excluded.first_seen_at),
    last_activity_at = greatest(c.last_activity_at, excluded.last_activity_at)
  where (c.first_name is null and excluded.first_name is not null)
     or (c.last_name is null and excluded.last_name is not null)
     or (c.phone is null and excluded.phone is not null)
     or (c.occupation is null and excluded.occupation is not null)
     or (c.instagram is null and excluded.instagram is not null)
     or (c.company_name is null and excluded.company_name is not null)
     or c.first_seen_at > excluded.first_seen_at
     or c.last_activity_at < excluded.last_activity_at;

  -- 2. Membership applications. Status follows the original until someone
  --    reviews it in the new admin.
  insert into public.applications as a (contact_id, answers, status, source, legacy_id, created_at, updated_at)
  select c.id,
         jsonb_strip_nulls(jsonb_build_object(
           'occupation', m.profession,
           'instagram', m.instagram,
           'reason', m.reason,
           'interests_original', to_jsonb(m.interests),
           'phone', m.phone)),
         case m.status when 'new' then 'submitted' when 'reviewing' then 'reviewing'
                       when 'accepted' then 'approved' else 'declined' end,
         'legacy_membership', m.id, m.created_at, m.created_at
    from public.membership_applications m
    join public.contacts c on c.email = app_private.normalize_email(m.email)
  on conflict (legacy_id) do update set status = excluded.status
  where a.reviewed_at is null and a.status is distinct from excluded.status;

  -- Original interest labels → today's interest slugs ("Collaborations" has no match).
  insert into public.contact_interests (contact_id, interest_id)
  select distinct c.id, i.id
    from public.membership_applications m
    join public.contacts c on c.email = app_private.normalize_email(m.email)
    cross join lateral unnest(m.interests) as u (label)
    join (values ('Automotive gatherings', 'cars-drives'),
                 ('Social events', 'rooftop-socials'),
                 ('Business networking', 'entrepreneurship'),
                 ('Private gatherings', 'private-dinners')) as map (label, slug) on map.label = u.label
    join public.interests i on i.slug = map.slug
  on conflict do nothing;

  -- 3. Partner inquiries → sponsor leads.
  insert into public.sponsor_leads as s
    (contact_id, organization, website, tier_interest, goals, notes, stage, source, legacy_id, created_at, updated_at)
  select c.id, p.business, p.link,
         case to_jsonb(p) ->> 'package'   -- column only exists on the v2 schema
           when 'Community Sponsor – $250'    then 'community'
           when 'Event Sponsor – $500'        then 'event'
           when 'Presenting Sponsor – $1,000' then 'presenting'
           when 'Founding Sponsor – $2,500'   then 'founding'
           else case when p.partner_type = 'Venue' then 'venue' else 'custom' end
         end,
         p.message,
         'Original form. Type: ' || p.partner_type || coalesce('. Package: ' || (to_jsonb(p) ->> 'package'), '') || '.',
         case p.status when 'replied' then 'contacted' when 'closed' then 'closed' else 'new' end,
         'legacy_partner', p.id, p.created_at, p.created_at
    from public.partner_inquiries p
    join public.contacts c on c.email = app_private.normalize_email(p.email)
  on conflict (legacy_id) do update set stage = excluded.stage
  where s.stage is distinct from excluded.stage
    and s.stage in ('new', 'contacted', 'closed') and s.owner_id is null;

  -- 4. Contact messages → inquiries.
  insert into public.inquiries as q (contact_id, topic, message, status, source, legacy_id, created_at, updated_at)
  select c.id,
         case cm.topic when 'General question' then 'general' when 'Membership' then 'membership'
                       when 'Press' then 'press' else 'other' end,
         cm.message, cm.status, 'legacy_contact', cm.id, cm.created_at, cm.created_at
    from public.contact_messages cm
    join public.contacts c on c.email = app_private.normalize_email(cm.email)
  on conflict (legacy_id) do update set status = excluded.status
  where q.status is distinct from excluded.status;

  -- 5. Event RSVPs → requests for access. One request per person per event:
  --    the latest original RSVP wins. Requests made on the new site are left alone.
  insert into public.registrations as r
    (event_id, contact_id, kind, status, party_size, vip_interest, source, legacy_id, created_at, updated_at)
  select distinct on (e.id, c.id)
         e.id, c.id, 'request',
         case v.status when 'invited' then 'invited' when 'bought' then 'converted'
                       when 'not_coming' then 'cancelled' else 'requested' end,
         v.party_size, v.vip, 'legacy_rsvp', v.id, v.created_at, v.created_at
    from app_private.legacy_rsvps() v
    join public.contacts c on c.email = app_private.normalize_email(v.email)
    join public.events e on e.slug = v.event
   order by e.id, c.id, v.created_at desc
  on conflict (event_id, contact_id) where kind = 'request' do update set
    status = excluded.status, party_size = excluded.party_size,
    vip_interest = excluded.vip_interest, legacy_id = excluded.legacy_id
  where r.source = 'legacy_rsvp'
    and (r.legacy_id, r.status, r.party_size, r.vip_interest)
        is distinct from (excluded.legacy_id, excluded.status, excluded.party_size, excluded.vip_interest);

  -- 6. Tags.
  insert into public.contact_tags (contact_id, tag_id)
  select distinct x.contact_id, t.id
    from (select contact_id, 'applicant' as tag from public.applications where legacy_id is not null
          union all
          select contact_id, 'sponsor-lead' from public.sponsor_leads where legacy_id is not null
          union all
          select contact_id, 'waitlist' from public.registrations where legacy_id is not null) x
    join public.tags t on t.slug = x.tag
  on conflict do nothing;
end;
$$;

revoke all on function app_private.sync_legacy() from public, anon, authenticated;
revoke all on function app_private.legacy_rsvps() from public, anon, authenticated;

-- Runs inside the live site's form submission, so it must never make that
-- submission fail: on any problem it logs a warning and the copy is retried
-- on the next submission (or run `select app_private.sync_legacy();`).
create or replace function app_private.sync_legacy_trigger()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  begin
    perform app_private.sync_legacy();
  exception when others then
    raise warning 'CRM copy of % skipped: %', tg_table_name, sqlerrm;
  end;
  return null;
end;
$$;

revoke all on function app_private.sync_legacy_trigger() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['membership_applications', 'partner_inquiries', 'contact_messages', 'event_rsvps'] loop
    continue when to_regclass('public.' || t) is null;
    execute format('drop trigger if exists %1$s_to_crm on public.%1$I', t);
    execute format('create trigger %1$s_to_crm after insert or update on public.%1$I
                      for each statement execute function app_private.sync_legacy_trigger()', t);
  end loop;
end;
$$;

-- The backfill.
select app_private.sync_legacy();
