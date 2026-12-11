-- Checks for migration 009 (analytics without trackers). Run by
-- tests/db/run.sh after test.sql, on the same throwaway database, so the
-- helpers (test.eq, test.n, test.submit, test.as_anon, test.as_user) and the
-- made-up staff from test.sql are already there.

-- Call track_event the way the website does: as the public role, from an address.
create or replace function test.track(name text, page text default '/', source text default null,
                                      props jsonb default '{}'::jsonb, ip text default '10.30.0.1')
returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.headers', jsonb_build_object('x-forwarded-for', ip)::text, true);
  execute 'set local role anon';
  r := public.track_event(name, page, source, props);
  reset role;
  return r;
end;
$$;

do $$
declare
  boss constant text := '00000000-0000-0000-0000-0000000000a1';
  crm  constant text := '00000000-0000-0000-0000-0000000000a3';
  door constant text := '00000000-0000-0000-0000-0000000000a4';
  before bigint;
  r jsonb;
  i integer;
  e public.analytics_events;
  ev uuid;
  c uuid;
  reg uuid;
begin
  raise notice '── analytics: what the website may report';
  perform test.eq(has_function_privilege('anon', 'public.track_event(text, text, text, jsonb)', 'execute'), true, 'the public key can report an event');
  perform test.eq(test.as_anon('select count(*) from public.analytics_events') like 'permission denied%', true, 'the public key cannot read events');
  perform test.eq(test.as_anon($q$insert into public.analytics_events (name) values ('page_viewed')$q$) like 'permission denied%', true, 'or write them directly');
  perform test.eq(test.as_anon('select count(*) from app_private.analytics_rate') like 'permission denied%', true, 'or see the rate-limit table');

  before := test.n('select 1 from public.analytics_events');
  perform test.eq(test.track('page_viewed', '/membership/?email=jo@example.com#top', 'Instagram', '{"ref":"l.instagram.com"}')->>'ok', 'true', 'a page view is counted');
  select * into e from public.analytics_events order by id desc limit 1;
  perform test.eq(e.page, '/membership/', 'the query string never reaches the database');
  perform test.eq(e.source, 'instagram', 'the campaign tag is kept, lower case');
  perform test.eq(e.props, '{"ref":"l.instagram.com"}'::jsonb, 'the referring site is kept');

  perform test.track('event_viewed', 'https://evil.example/x', 'not a tag!', '{"event":"sunset-social","email":"jo@example.com","name":"Jo","tier":"jo@example.com"}');
  select * into e from public.analytics_events order by id desc limit 1;
  perform test.eq(e.page, null::text, 'a page that is not a path on this site is dropped');
  perform test.eq(e.source, null::text, 'a free-form source is dropped');
  perform test.eq(e.props, '{"event":"sunset-social"}'::jsonb, 'unknown keys and anything with an @ are dropped');

  perform test.eq(test.track('waitlist_submitted')->>'error', 'bad_request', 'the browser cannot claim a submission');
  perform test.eq(test.track('registration_confirmed')->>'error', 'bad_request', 'or a confirmed ticket');
  perform test.eq(test.track('hello')->>'error', 'bad_request', 'or make up a name');
  perform test.eq(test.track(null)->>'error', 'bad_request', 'or send none');
  perform test.eq(test.track('checkout_started', '/events/sunset-social/', null, '{"tier":"VIP","event":"sunset-social"}')->>'ok', 'true', 'a checkout start is counted');
  perform test.eq((select props from public.analytics_events order by id desc limit 1), '{"tier":"vip","event":"sunset-social"}'::jsonb, 'with its tier and experience');
  perform test.eq(test.n('select 1 from public.analytics_events') - before, 3::bigint, 'three events stored, the refused ones not');

  perform test.eq(test.n($q$select 1 from information_schema.columns where table_schema = 'public' and table_name = 'analytics_events'
                           and column_name not in ('id', 'name', 'page', 'source', 'props', 'created_at')$q$), 0::bigint,
                  'events hold no address, hash, visitor id or contact');
  perform test.eq(test.n($q$select 1 from public.analytics_events where props::text ~ '@|10\.30\.' or coalesce(page, '') ~ '@'$q$), 0::bigint,
                  'no email or address in any stored event');

  raise notice '── analytics: rate limit';
  for i in 1 .. 60 loop
    r := test.track('page_viewed', '/', null, '{}', '10.30.0.99');
  end loop;
  perform test.eq(r->>'ok', 'true', 'sixty events from one visitor are fine');
  perform test.eq(test.track('page_viewed', '/', null, '{}', '10.30.0.99')->>'error', 'rate_limited', 'the sixty-first in ten minutes is refused');
  perform test.eq(test.track('page_viewed', '/', null, '{}', '10.30.0.98')->>'ok', 'true', 'another visitor is not affected');
  perform test.eq(test.n($q$select 1 from app_private.analytics_rate where ip_hash ~ '10\.30'$q$), 0::bigint, 'the limit keeps a one-way hash, not the address');
  r := test.submit('contact', '{"first_name":"Rae","last_name":"Lim","email":"rae@example.com","topic":"general","message":"Tracking does not block forms.","consent_privacy":true}', '10.30.0.99');
  perform test.eq(r->>'ok', 'true', 'a busy visitor can still send a form');

  raise notice '── analytics: submitted events come from the database';
  before := test.n($q$select 1 from public.analytics_events where name = 'contact_submitted'$q$);
  perform test.eq(before >= 1, true, 'the contact form above was counted');
  r := test.submit('waitlist', '{"first_name":"Ana","last_name":"Ito","email":"ana.ito@example.com","city":"Mesa","consent_email":true}', '10.30.1.1', null, '', 6000, null, '{"source":"Instagram","campaign":"launch"}');
  perform test.eq(r->>'ok', 'true', 'waitlist sign-up stored');
  select * into e from public.analytics_events where name = 'waitlist_submitted' order by id desc limit 1;
  perform test.eq(e.source || '|' || e.page, 'instagram|/test/', 'counted with its campaign and page');
  perform test.eq(e.props, '{}'::jsonb, 'and nothing about the person');
  r := test.submit('rsvp', '{"event":"sunset-social","first_name":"Ana","last_name":"Ito","email":"ana.ito@example.com","party_size":"2","consent_privacy":true}', '10.30.1.2');
  perform test.eq((select props from public.analytics_events where name = 'access_request_submitted' order by id desc limit 1), '{"event":"sunset-social"}'::jsonb, 'an access request names the experience only');
  before := test.n('select 1 from public.analytics_events');
  perform test.submit('waitlist', '{"first_name":"Bot","last_name":"Bot","email":"bot@example.com","city":"Mesa","consent_email":true}', '10.30.1.3', null, 'filled', 6000);
  perform test.eq(test.n('select 1 from public.analytics_events') - before, 0::bigint, 'a bot that is dropped is not counted');

  raise notice '── analytics: confirmed places';
  select id into ev from public.events where slug = 'sunset-social';
  select id into c from public.contacts where email = 'ana.ito@example.com';
  before := test.n($q$select 1 from public.analytics_events where name = 'registration_confirmed'$q$);
  insert into public.registrations (event_id, contact_id, kind, status) values (ev, c, 'ticket', 'pending') returning id into reg;
  perform test.eq(test.n($q$select 1 from public.analytics_events where name = 'registration_confirmed'$q$) - before, 0::bigint, 'a pending ticket is not a confirmed place');
  update public.registrations set status = 'paid' where id = reg;
  update public.registrations set status = 'paid', checked_in_at = now() where id = reg;
  perform test.eq(test.n($q$select 1 from public.analytics_events where name = 'registration_confirmed'$q$) - before, 1::bigint, 'paying counts once, however often the row changes');
  perform test.eq((select source || '|' || (props->>'event') from public.analytics_events where name = 'registration_confirmed' order by id desc limit 1), 'ticket|sunset-social', 'with the kind and the experience');
  insert into public.registrations (event_id, contact_id, kind, status) values (ev, c, 'comp', 'paid');
  perform test.eq(test.n($q$select 1 from public.analytics_events where name = 'registration_confirmed'$q$) - before, 2::bigint, 'a complimentary place counts too');

  raise notice '── analytics: the team overview';
  perform test.eq(test.as_anon('select public.admin_analytics()') like 'permission denied%', true, 'the public key cannot read the numbers');
  perform test.eq(test.as_user(boss, 'aal1', 'public.admin_analytics()'), 'ERR: not_authorized', 'the owner without the second step is refused');
  perform test.eq(test.as_user(door, 'aal2', 'public.admin_analytics()'), 'ERR: not_authorized', 'door staff do not see analytics');
  r := test.as_user(crm, 'aal2', 'public.admin_analytics()')::jsonb;
  perform test.eq(r->>'days', '30', 'the CRM manager sees the last 30 days');
  perform test.eq((r->'counts'->>'page_viewed')::bigint, test.n($q$select 1 from public.analytics_events where name = 'page_viewed'$q$), 'page views add up');
  perform test.eq(r->'top_pages'->0->>'page', '/', 'the home page is the most viewed');
  perform test.eq(r->'top_sources'->0->>'source', 'instagram', 'and Instagram is the top campaign');
  update public.analytics_events set created_at = now() - interval '40 days' where name = 'checkout_started';
  r := test.as_user(boss, 'aal2', 'public.admin_analytics()')::jsonb;
  perform test.eq(r->'counts' ? 'checkout_started', false, 'older events drop out of the 30 days');
  perform test.eq(test.as_user(boss, 'aal2', 'public.admin_analytics(90)')::jsonb->'counts' ? 'checkout_started', true, 'and come back over 90 days');
end;
$$;
