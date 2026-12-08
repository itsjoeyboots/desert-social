-- Checks for supabase/migrations, run by tests/db/run.sh on a throwaway
-- local database after seed_legacy.sql and the migrations. Any failed check
-- stops the run with a message.

create schema if not exists test;

create or replace function test.eq(actual anyelement, expected anyelement, label text) returns void
language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception 'FAIL %: expected %, got %', label, expected, actual;
  end if;
  raise notice 'ok  %', label;
end;
$$;

create or replace function test.n(sql text) returns bigint language plpgsql as $$
declare c bigint;
begin
  execute 'select count(*) from (' || sql || ') x' into c;
  return c;
end;
$$;

-- Call submit_form_v2 the way the website does: as the public (anon) role,
-- from a given address.
create or replace function test.submit(
  form text, body jsonb, ip text default '10.9.0.1', key text default null,
  nickname text default '', elapsed integer default 6000, src text default null,
  utm jsonb default '{}'::jsonb
) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.headers', jsonb_build_object('x-forwarded-for', ip)::text, true);
  execute 'set local role anon';
  r := public.submit_form_v2(form, body, nickname, elapsed, '/test/', src, utm, '2026-12-08', key);
  reset role;
  return r;
end;
$$;

-- Run SQL as anon and return the error message, or 'allowed'.
create or replace function test.as_anon(sql text) returns text language plpgsql as $$
begin
  execute 'set local role anon';
  begin
    execute sql;
  exception when others then
    reset role;
    return sqlerrm;
  end;
  reset role;
  return 'allowed';
end;
$$;

do $$
declare
  r jsonb;
  k text := gen_random_uuid()::text;
  ana uuid;
  eve uuid;
  before bigint;
  i integer;
  base jsonb := '{"first_name":"Gia","last_name":"Moss","email":"gia@example.com","city":"Mesa","interests":["golf","outdoors"],"consent_email":true}';
begin
  raise notice '── backfill from the original tables';
  perform test.eq(test.n('select 1 from public.contacts'), 5::bigint, 'one contact per email (5 people, 8 submissions)');
  select id into ana from public.contacts where email = 'ana@example.com';
  select id into eve from public.contacts where email = 'eve@example.com';
  perform test.eq((select first_name || '|' || last_name from public.contacts where id = ana), 'Ana|L', 'name from the latest submission');
  perform test.eq((select instagram from public.contacts where id = ana), '@ana', 'details kept from earlier submissions');
  perform test.eq((select source from public.contacts where id = ana), 'legacy_membership', 'source = first form used');
  perform test.eq(test.n('select 1 from public.contacts where email_opt_in'), 0::bigint, 'nobody opted in to email by the copy');
  perform test.eq(test.n('select 1 from public.consents'), 0::bigint, 'no consent invented for old forms');
  perform test.eq(test.n('select 1 from public.applications'), 2::bigint, 'both applications copied');
  perform test.eq(test.n($q$select 1 from public.applications where status = 'approved'$q$), 1::bigint, 'accepted → approved');
  perform test.eq(test.n('select 1 from public.sponsor_leads'), 2::bigint, 'partner inquiries → sponsor leads');
  perform test.eq((select tier_interest || '|' || stage from public.sponsor_leads where organization = 'Ortiz Motors'), 'event|contacted', 'package and status mapped');
  perform test.eq((select tier_interest from public.sponsor_leads where organization = 'Rooftop 9'), 'venue', 'venue with no package');
  perform test.eq((select topic from public.inquiries), 'press', 'contact topic mapped');
  perform test.eq(test.n('select 1 from public.registrations'), 2::bigint, 'one request per person per event');
  perform test.eq((select party_size from public.registrations where contact_id = eve), 3, 'latest RSVP wins');
  perform test.eq((select vip_interest from public.registrations where contact_id = ana), true, 'VIP interest copied');
  perform test.eq(test.n($q$select 1 from public.contact_interests ci join public.interests i on i.id = ci.interest_id where i.slug in ('cars-drives','rooftop-socials')$q$), 2::bigint, 'old interest labels mapped');
  perform test.eq(test.n($q$select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id where t.slug = 'applicant'$q$), 1::bigint, 'applicant tag');
  perform test.eq(test.n($q$select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id where t.slug = 'sponsor-lead'$q$), 2::bigint, 'sponsor-lead tags');

  raise notice '── the copy is repeatable and keeps up with the live site';
  perform app_private.sync_legacy();
  perform test.eq(test.n('select 1 from public.contacts') + test.n('select 1 from public.applications') + test.n('select 1 from public.registrations'), 9::bigint, 're-running adds nothing');
  update public.event_rsvps set status = 'not_coming' where email = 'eve@example.com' and party_size = 3;
  perform test.eq((select status from public.registrations where contact_id = eve), 'cancelled', 'a status change on the original is copied');
  perform set_config('request.headers', '{"x-forwarded-for":"10.1.0.9"}', true);
  perform test.eq(public.submit_form('contact', '{"full_name":"Finn Ray","email":"finn@example.com","topic":"Membership","message":"How do I join the club?"}', '', 5000, '/contact/') ->> 'ok', 'true', 'live site form still works');
  perform test.eq(test.n($q$select 1 from public.contacts where email = 'finn@example.com'$q$), 1::bigint, 'and its submission reaches the CRM');

  raise notice '── waitlist (Stay in the loop)';
  r := test.submit('waitlist', base, '10.2.0.1', k, utm => '{"source":"ig","campaign":"launch","evil":"x"}');
  perform test.eq(r, '{"ok": true}'::jsonb, 'valid waitlist accepted');
  perform test.eq((select email_opt_in from public.contacts where email = 'gia@example.com'), true, 'opted in to email');
  perform test.eq(test.n($q$select 1 from public.consents c join public.contacts p on p.id = c.contact_id where p.email = 'gia@example.com' and c.kind = 'email_marketing' and c.text_version = '2026-12-08'$q$), 1::bigint, 'consent stored with its wording version');
  perform test.eq(test.n($q$select 1 from public.contact_interests ci join public.contacts p on p.id = ci.contact_id where p.email = 'gia@example.com'$q$), 2::bigint, 'interests stored');
  perform test.eq((select utm from public.form_submissions where form_name = 'waitlist'), '{"source":"ig","campaign":"launch"}'::jsonb, 'only known campaign tags kept');
  perform test.eq((select source from public.form_submissions where form_name = 'waitlist'), 'homepage_waitlist', 'default source');
  before := test.n('select 1 from public.form_submissions');
  perform test.eq(test.submit('waitlist', base, '10.2.0.1', k), '{"ok": true}'::jsonb, 'retry with the same key answers ok');
  perform test.eq(test.n('select 1 from public.form_submissions'), before, 'and stores nothing twice');

  r := test.submit('waitlist', base - 'city' || '{"consent_email":false}', '10.2.0.2');
  perform test.eq(r->'fields'->>'city', 'This one is required.', 'city required');
  perform test.eq(r->'fields'->>'consent_email', 'Please tick this box to continue.', 'email consent required');
  r := test.submit('waitlist', base || '{"interests":["golf","yachts"]}', '10.2.0.3');
  perform test.eq(r->'fields'->>'interests', 'Pick from the list.', 'unknown interest refused');
  r := test.submit('waitlist', base || '{"email":"not-an-email"}', '10.2.0.4');
  perform test.eq(r->'fields'->>'email', 'That email address doesn’t look right.', 'bad email refused');
  r := test.submit('waitlist', base || jsonb_build_object('first_name', repeat('x', 81)), '10.2.0.4');
  perform test.eq(r->'fields'->>'first_name', 'Keep this under 80 characters.', 'length limit');

  before := test.n('select 1 from public.contacts');
  perform test.eq(test.submit('waitlist', base || '{"email":"bot@example.com"}', '10.2.0.5', nickname => 'x'), '{"ok": true}'::jsonb, 'honeypot answers ok');
  perform test.eq(test.submit('waitlist', base || '{"email":"bot@example.com"}', '10.2.0.5', elapsed => 500), '{"ok": true}'::jsonb, 'too-fast answers ok');
  perform test.eq(test.n('select 1 from public.contacts'), before, 'but bots store nothing');

  for i in 1..5 loop
    perform test.submit('waitlist', '{}'::jsonb, '10.2.0.9');
  end loop;
  perform test.eq(test.submit('waitlist', base, '10.2.0.9') ->> 'error', 'rate_limited', 'sixth try in 10 minutes is rate-limited');

  insert into public.suppressions (email, reason) values ('gia@example.com', 'unsubscribed');
  perform test.submit('waitlist', base, '10.2.0.10');
  perform test.eq(test.n($q$select 1 from public.suppressions where email = 'gia@example.com'$q$), 0::bigint, 'opting in again lifts an unsubscribe');
  insert into public.suppressions (email, reason) values ('gia@example.com', 'bounced');
  perform test.submit('waitlist', base, '10.2.0.11');
  perform test.eq(test.n($q$select 1 from public.suppressions where email = 'gia@example.com'$q$), 1::bigint, 'but never a bounce');

  raise notice '── membership application';
  before := test.n('select 1 from public.contacts');
  r := test.submit('membership', '{"first_name":"Ana","last_name":"Lopez","email":"  ANA@EXAMPLE.COM ","city":"Gilbert","occupation":"Architect","company":"Studio A","reason":"I want a small group to do things with on weekends.","interests":["cars-drives","food-drink"],"heard_from":"friend","standards_ack":true,"consent_privacy":true,"consent_email":false}', '10.3.0.1', src => 'membership_application');
  perform test.eq(r, '{"ok": true}'::jsonb, 'valid application accepted');
  perform test.eq(test.n('select 1 from public.contacts'), before, 'matched to the existing contact by email');
  perform test.eq((select last_name || '|' || company_name from public.contacts where id = ana), 'Lopez|Studio A', 'contact details updated');
  perform test.eq(test.n($q$select 1 from public.applications where contact_id = '$q$ || ana || $q$' and status = 'submitted' and legacy_id is null$q$), 1::bigint, 'application stored as submitted');
  perform test.eq(test.n($q$select 1 from public.consents where contact_id = '$q$ || ana || $q$' and kind in ('privacy','community_standards')$q$), 2::bigint, 'privacy and standards recorded');
  perform test.eq((select email_opt_in from public.contacts where id = ana), false, 'unticked email box: no opt-in');

  r := test.submit('membership', '{"first_name":"Ana","last_name":"Lopez","email":"ana@example.com","city":"Gilbert","reason":"Short","interests":[],"standards_ack":false,"consent_privacy":true}', '10.3.0.2');
  perform test.eq(r->'fields'->>'reason', 'Tell us a little more: a sentence or two is plenty.', 'reason too short');
  perform test.eq(r->'fields'->>'interests', 'Pick at least one.', 'at least one interest');
  perform test.eq(r->'fields'->>'standards_ack', 'Please tick this box to continue.', 'standards acknowledgment required');

  raise notice '── sponsor inquiry';
  r := test.submit('sponsor', '{"company":"Desert Coffee","industry":"food-drink","first_name":"Hal","last_name":"Diaz","email":"hal@example.com","tier_interest":"presenting","scope":"event","budget":"500-1000","contact_method":"email","goals":"Put our coffee in front of locals.","consent_privacy":true}', '10.4.0.1');
  perform test.eq(r, '{"ok": true}'::jsonb, 'valid sponsor inquiry accepted');
  perform test.eq((select tier_interest || '|' || stage from public.sponsor_leads where organization = 'Desert Coffee'), 'presenting|new', 'sponsor lead stored');
  r := test.submit('sponsor', '{"company":"X","industry":"crypto","first_name":"Hal","last_name":"Diaz","email":"hal@example.com","tier_interest":"gold","scope":"event","goals":"Things.","consent_privacy":false}', '10.4.0.2');
  perform test.eq(r->'fields' ?& array['industry', 'tier_interest', 'goals', 'consent_privacy'], true, 'sponsor checks');

  raise notice '── contact';
  perform test.eq(test.submit('contact', '{"first_name":"Ivy","last_name":"Chen","email":"ivy@example.com","topic":"general","message":"Do you host private events?","consent_privacy":true}', '10.5.0.1'), '{"ok": true}'::jsonb, 'valid message accepted');
  perform test.eq(test.submit('contact', '{"first_name":"Ivy","last_name":"Chen","email":"ivy@example.com","topic":"sales","message":"Hi","consent_privacy":true}', '10.5.0.2') -> 'fields' ?& array['topic', 'message'], true, 'contact checks');

  raise notice '── request access to an experience';
  r := test.submit('rsvp', '{"event":"sunset-social","first_name":"Eve","last_name":"Park","email":"eve@example.com","party_size":"2","vip":true,"consent_privacy":true,"consent_email":true}', '10.6.0.1');
  perform test.eq(r, '{"ok": true}'::jsonb, 'valid request accepted');
  perform test.eq((select status || '|' || party_size || '|' || vip_interest || '|' || source from public.registrations where contact_id = eve), 'requested|2|true|event_sunset-social', 'asking again reopens and updates the one request');
  update public.event_rsvps set party_size = 4 where email = 'eve@example.com';
  perform test.eq((select party_size from public.registrations where contact_id = eve), 2, 'the original-form copy no longer overwrites it');
  perform test.eq(test.submit('rsvp', '{"event":"no-such-night","first_name":"Eve","last_name":"Park","email":"eve@example.com","party_size":"2","consent_privacy":true}', '10.6.0.2') ->> 'error', 'bad_request', 'unknown event refused');

  raise notice '── bad requests';
  perform test.eq(test.submit('newsletter', base, '10.7.0.1') ->> 'error', 'bad_request', 'unknown form');
  perform test.eq(test.submit('waitlist', '"text"'::jsonb, '10.7.0.2') ->> 'error', 'bad_request', 'payload must be an object');

  raise notice '── the public key can do nothing else';
  perform test.eq(test.as_anon('select * from public.contacts') like 'permission denied%', true, 'cannot read contacts');
  perform test.eq(test.as_anon($q$insert into public.contacts (email) values ('x@example.com')$q$) like 'permission denied%', true, 'cannot write contacts');
  perform test.eq(test.as_anon('select * from public.form_submissions') like 'permission denied%', true, 'cannot read submissions');
  perform test.eq(test.as_anon('select app_private.sync_legacy()') like 'permission denied%', true, 'cannot call private functions');
  perform test.eq(test.as_anon('select * from public.audit_logs') like 'permission denied%', true, 'cannot read the audit log');

  raise notice '── private backup';
  r := app_private.export_all();
  perform test.eq((r->'counts'->>'contacts')::bigint, test.n('select 1 from public.contacts'), 'backup has every contact');
  perform test.eq((r->'counts'->>'membership_applications')::bigint, test.n('select 1 from public.membership_applications'), 'and the original tables');
  perform test.eq(r ? 'form_rate_limits', false, 'but not the rate-limit log');
  perform test.eq(test.as_anon('select app_private.export_all()') like 'permission denied%', true, 'the public key cannot run it');

  raise notice '── audit log and staff roles';
  insert into public.audit_logs (action, entity_type, entity_id) values ('test.action', 'contacts', ana::text);
  begin
    update public.audit_logs set action = 'changed';
    raise exception 'FAIL audit log edit was allowed';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
    raise notice 'ok  audit log rows cannot be edited';
  end;
  begin
    delete from public.audit_logs;
    raise exception 'FAIL audit log delete was allowed';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
    raise notice 'ok  audit log rows cannot be deleted';
  end;

  insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000aa', 'owner@example.com');
  insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-0000000000aa', 'admin');
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000aa","aal":"aal1"}', true);
  perform test.eq(app_private.staff_role(), null::text, 'staff without a second factor get no role');
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000aa","aal":"aal2"}', true);
  perform test.eq(app_private.staff_role(), 'admin', 'staff with a second factor get their role');
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000bb","aal":"aal2"}', true);
  perform test.eq(app_private.staff_role(), null::text, 'non-staff get no role');
end;
$$;
