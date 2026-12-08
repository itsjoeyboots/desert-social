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

-- ── Stripe webhook (migration 006) ──────────────────────────────────────
create or replace function test.ev(id text, type text, created bigint, obj jsonb) returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'type', type, 'created', created, 'livemode', true, 'data', jsonb_build_object('object', obj))
$$;

do $$
declare
  r jsonb;
  eve uuid;
  ga constant text := 'plink_1UjAwTR4idcbE6dgeSgQUMxP';
  vip constant text := 'plink_1UjAwVR4idcbE6dg617dH6Rh';
  mem constant text := 'plink_1UjAwWR4idcbE6dgWzqiAHdq';
  before bigint;
begin
  raise notice '── Stripe: tickets';
  select id into eve from public.contacts where email = 'eve@example.com';
  before := test.n('select 1 from public.contacts');
  r := public.stripe_record_event(test.ev('evt_ga1', 'checkout.session.completed', 1765000000,
    jsonb_build_object('id', 'cs_ga1', 'payment_link', ga, 'payment_status', 'paid', 'amount_total', 3900, 'currency', 'usd',
      'customer', 'cus_eve', 'payment_intent', 'pi_ga1',
      'customer_details', jsonb_build_object('email', ' Eve@Example.com ', 'name', 'E. Card-Holder', 'phone', '+14805550199'))));
  perform test.eq(r->>'outcome', 'processed', 'GA purchase recorded');
  perform test.eq(test.n('select 1 from public.contacts'), before, 'buyer matched to the existing contact');
  perform test.eq((select first_name from public.contacts where id = eve), 'Eve', 'card-holder name does not overwrite');
  perform test.eq((select status || '|' || amount_cents || '|' || kind from public.payments where checkout_id = 'cs_ga1'), 'paid|3900|ticket', 'payment stored');
  perform test.eq((select tt.code || '|' || g.status from public.registrations g join public.ticket_types tt on tt.id = g.ticket_type_id where g.contact_id = eve and g.kind = 'ticket'), 'ga|paid', 'GA place recorded');
  perform test.eq((select status from public.registrations where contact_id = eve and kind = 'request'), 'converted', 'their request is marked converted');

  r := public.stripe_record_event(test.ev('evt_ga1', 'checkout.session.completed', 1765000000,
    jsonb_build_object('id', 'cs_ga1', 'payment_link', ga, 'payment_status', 'paid', 'amount_total', 3900,
      'customer_details', jsonb_build_object('email', 'eve@example.com'))));
  perform test.eq(r->>'duplicate', 'true', 'a replayed event is a duplicate');
  r := public.stripe_record_event(test.ev('evt_ga1b', 'checkout.session.async_payment_succeeded', 1765000005,
    jsonb_build_object('id', 'cs_ga1', 'payment_link', ga, 'payment_status', 'paid', 'amount_total', 3900,
      'customer_details', jsonb_build_object('email', 'eve@example.com'))));
  perform test.eq(test.n($q$select 1 from public.registrations where kind = 'ticket'$q$), 1::bigint, 'the same checkout twice gives one place');

  before := test.n('select 1 from public.contacts');
  r := public.stripe_record_event(test.ev('evt_vip1', 'checkout.session.completed', 1765000100,
    jsonb_build_object('id', 'cs_vip1', 'payment_link', vip, 'payment_status', 'paid', 'amount_total', 7900, 'currency', 'usd',
      'payment_intent', 'pi_vip1', 'customer_details', jsonb_build_object('email', 'pia@example.com', 'name', 'Pia Lane'))));
  perform test.eq(test.n('select 1 from public.contacts'), before + 1, 'a new buyer becomes a contact');
  perform test.eq((select first_name || '|' || last_name || '|' || source || '|' || email_opt_in from public.contacts where email = 'pia@example.com'), 'Pia|Lane|stripe_checkout|false', 'not opted in to email by buying');
  perform test.eq((select vip_interest from public.registrations g join public.contacts c on c.id = g.contact_id where c.email = 'pia@example.com'), true, 'VIP place recorded');

  r := public.stripe_record_event(test.ev('evt_other', 'checkout.session.completed', 1765000200,
    jsonb_build_object('id', 'cs_other', 'payment_link', 'plink_unknown', 'payment_status', 'paid', 'customer_details', jsonb_build_object('email', 'x@example.com'))));
  perform test.eq(r->>'outcome', 'ignored', 'someone else''s link is ignored');
  r := public.stripe_record_event(test.ev('evt_unpaid', 'checkout.session.completed', 1765000300,
    jsonb_build_object('id', 'cs_unpaid', 'payment_link', ga, 'payment_status', 'unpaid', 'customer_details', jsonb_build_object('email', 'qa@example.com'))));
  perform test.eq(r->>'outcome', 'deferred', 'an unpaid checkout waits');
  perform test.eq(test.n($q$select 1 from public.payments where checkout_id = 'cs_unpaid'$q$), 0::bigint, 'and records no payment');
  r := public.stripe_record_event(test.ev('evt_noemail', 'checkout.session.completed', 1765000310,
    jsonb_build_object('id', 'cs_noemail', 'payment_link', ga, 'payment_status', 'paid', 'customer_details', '{}'::jsonb)));
  perform test.eq(r->>'outcome', 'needs_review', 'a paid checkout without email is flagged for a person');

  raise notice '── Stripe: refunds';
  perform public.stripe_record_event(test.ev('evt_rf1', 'charge.refunded', 1765001000,
    jsonb_build_object('id', 'ch_1', 'payment_intent', 'pi_ga1', 'amount', 3900, 'amount_refunded', 3900)));
  perform test.eq((select p.status || '|' || g.status from public.payments p join public.registrations g on g.payment_id = p.id where p.checkout_id = 'cs_ga1'), 'refunded|refunded', 'full refund');
  perform public.stripe_record_event(test.ev('evt_rf2', 'charge.refunded', 1765001100,
    jsonb_build_object('id', 'ch_2', 'payment_intent', 'pi_vip1', 'amount', 7900, 'amount_refunded', 2000)));
  perform test.eq((select p.status || '|' || g.status from public.payments p join public.registrations g on g.payment_id = p.id where p.checkout_id = 'cs_vip1'), 'partially_refunded|paid', 'partial refund keeps the place');

  raise notice '── Stripe: membership';
  r := public.stripe_record_event(test.ev('evt_sub_created', 'customer.subscription.created', 1765002000,
    jsonb_build_object('id', 'sub_1', 'status', 'active', 'start_date', 1765002000,
      'items', jsonb_build_object('data', jsonb_build_array(jsonb_build_object('current_period_end', 1796538000))))));
  perform test.eq(r->>'outcome', 'deferred', 'subscription before its checkout waits');
  r := public.stripe_record_event(test.ev('evt_mem1', 'checkout.session.completed', 1765002001,
    jsonb_build_object('id', 'cs_mem1', 'payment_link', mem, 'payment_status', 'paid', 'amount_total', 19900, 'currency', 'usd',
      'customer', 'cus_rae', 'subscription', 'sub_1', 'customer_details', jsonb_build_object('email', 'rae@example.com', 'name', 'Rae Holt'))));
  perform test.eq(r->>'outcome', 'processed', 'membership checkout recorded');
  perform test.eq((select status || '|' || plan || '|' || (current_period_end = to_timestamp(1796538000)) from public.memberships where provider_subscription_id = 'sub_1'), 'active|founding|true', 'the waiting subscription event is applied');
  perform test.eq((select outcome from public.stripe_events where id = 'evt_sub_created'), 'processed', 'and marked processed');
  perform test.eq(test.n($q$select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id join public.contacts c on c.id = ct.contact_id where t.slug = 'member' and c.email = 'rae@example.com'$q$), 1::bigint, 'member tag');
  perform public.stripe_record_event(test.ev('evt_sub_u3', 'customer.subscription.updated', 1765003000, jsonb_build_object('id', 'sub_1', 'status', 'past_due')));
  perform public.stripe_record_event(test.ev('evt_sub_u2', 'customer.subscription.updated', 1765002500, jsonb_build_object('id', 'sub_1', 'status', 'active')));
  perform test.eq((select status from public.memberships where provider_subscription_id = 'sub_1'), 'past_due', 'an older event arriving late is skipped');
  perform public.stripe_record_event(test.ev('evt_inv_create', 'invoice.paid', 1765002002,
    jsonb_build_object('id', 'in_1', 'billing_reason', 'subscription_create', 'amount_paid', 19900, 'parent', jsonb_build_object('subscription_details', jsonb_build_object('subscription', 'sub_1')))));
  perform test.eq(test.n($q$select 1 from public.payments where kind = 'membership'$q$), 1::bigint, 'first invoice is not a second payment');
  perform public.stripe_record_event(test.ev('evt_inv_renew', 'invoice.paid', 1796538100,
    jsonb_build_object('id', 'in_2', 'billing_reason', 'subscription_cycle', 'amount_paid', 19900, 'currency', 'usd', 'customer', 'cus_rae',
      'subscription', 'sub_1', 'lines', jsonb_build_object('data', jsonb_build_array(jsonb_build_object('period', jsonb_build_object('end', 1828074100)))))));
  perform test.eq(test.n($q$select 1 from public.payments where kind = 'membership'$q$), 2::bigint, 'a renewal is a payment');
  perform test.eq((select current_period_end from public.memberships where provider_subscription_id = 'sub_1'), to_timestamp(1828074100), 'renewal extends the period');
  perform public.stripe_record_event(test.ev('evt_sub_del', 'customer.subscription.deleted', 1828074200, jsonb_build_object('id', 'sub_1', 'status', 'canceled')));
  perform test.eq((select status from public.memberships where provider_subscription_id = 'sub_1'), 'cancelled', 'cancellation');

  raise notice '── Stripe: other events and failures';
  perform test.eq(public.stripe_record_event(test.ev('evt_prod', 'product.updated', 1765004000, '{"id":"prod_1"}')) ->> 'outcome', 'ignored', 'other event types are logged and ignored');
  begin
    perform public.stripe_record_event('{"hello":"world"}');
    raise exception 'FAIL a non-event was accepted';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
    raise notice 'ok  a non-event is refused';
  end;
  perform public.stripe_report_failure('evt_retry', 'checkout.session.completed', 'database was busy');
  perform test.eq((select outcome from public.stripe_events where id = 'evt_retry'), 'error', 'a failure is logged once');
  perform public.stripe_record_event(test.ev('evt_retry', 'product.updated', 1765005000, '{"id":"prod_2"}'));
  perform test.eq((select outcome from public.stripe_events where id = 'evt_retry'), 'ignored', 'and Stripe''s retry is processed normally');
  perform test.eq(has_function_privilege('anon', 'public.stripe_record_event(jsonb)', 'execute'), false, 'the public key cannot record payments');
  perform test.eq(has_function_privilege('service_role', 'public.stripe_record_event(jsonb)', 'execute'), true, 'the webhook''s service key can');
  perform test.eq(test.as_anon('select * from public.stripe_events') like 'permission denied%', true, 'the public key cannot read Stripe events');
end;
$$;

-- ── Team admin (migration 007) ──────────────────────────────────────────
-- Call SQL as a signed-in user (sub) at a sign-in level (aal1/aal2), the way
-- PostgREST does. Returns the result as text, or 'ERR: <message>'.
create or replace function test.as_user(sub text, aal text, sql text) returns text language plpgsql as $$
declare
  res text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sub, 'aal', aal, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute 'select (' || sql || ')::text' into res;
  exception when others then
    reset role;
    perform set_config('request.jwt.claims', '', true);
    return 'ERR: ' || sqlerrm;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return res;
end;
$$;

do $$
declare
  boss constant text := '00000000-0000-0000-0000-0000000000a1';
  adm  constant text := '00000000-0000-0000-0000-0000000000aa';   -- admin, from the staff checks above
  crm  constant text := '00000000-0000-0000-0000-0000000000a3';
  door constant text := '00000000-0000-0000-0000-0000000000a4';
  nobody constant text := '00000000-0000-0000-0000-0000000000a5';
  r jsonb;
  t text;
  ev uuid;
  gia uuid;
  eve uuid;
  app uuid;
  req uuid;
  vipreg uuid;
  refunded uuid;
  lead uuid;
  inq uuid;
  audits bigint;
  fn record;
begin
  insert into auth.users (id, email) values (boss::uuid, 'boss@example.com'), (crm::uuid, 'crm@example.com'),
    (door::uuid, 'door@example.com'), (nobody::uuid, 'nobody@example.com'), ('00000000-0000-0000-0000-0000000000a6', 'New.Hire@example.com');
  insert into public.staff_roles (user_id, role) values (boss::uuid, 'owner'), (crm::uuid, 'crm_manager'), (door::uuid, 'event_staff');
  select id into ev from public.events where slug = 'sunset-social';
  select id into gia from public.contacts where email = 'gia@example.com';
  select id into eve from public.contacts where email = 'eve@example.com';

  raise notice '── admin: who may call what';
  for fn in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname like 'admin\_%' loop
    if has_function_privilege('anon', fn.oid, 'execute') then raise exception 'FAIL anon can run %', fn.proname; end if;
    if not has_function_privilege('authenticated', fn.oid, 'execute') then raise exception 'FAIL staff cannot run %', fn.proname; end if;
  end loop;
  perform test.eq(test.n($q$select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'admin\_%'$q$), 26::bigint, '26 admin functions, none open to the public key');
  perform test.eq(test.as_anon('select public.admin_me()') like 'permission denied%', true, 'the public key cannot call the admin');
  perform test.eq(test.as_user(nobody, 'aal2', 'public.admin_me()'), 'ERR: not_authorized', 'a signed-in non-staff user is refused');
  perform test.eq(test.as_user(boss, 'aal1', 'public.admin_overview()'), 'ERR: not_authorized', 'the owner without the second step is refused');
  perform test.eq(test.as_user(boss, 'aal2', 'public.admin_me()')::jsonb, '{"role":"owner","email":"boss@example.com"}'::jsonb, 'the owner with the second step is in');
  perform test.eq(test.as_user(boss, 'aal2', 'public.admin_contacts()')::jsonb ? 'rows', true, 'owner can list people');
  perform test.eq(test.as_user(crm, 'aal2', 'public.admin_contacts()')::jsonb ? 'rows', true, 'CRM manager can list people');
  perform test.eq(test.as_user(crm, 'aal2', $q$public.admin_export('contacts')$q$), 'ERR: not_authorized', 'CRM manager cannot export');
  perform test.eq(test.as_user(crm, 'aal2', 'public.admin_audit()'), 'ERR: not_authorized', 'CRM manager cannot read the audit log');
  perform test.eq(test.as_user(crm, 'aal2', 'public.admin_staff()'), 'ERR: not_authorized', 'CRM manager cannot manage the team');
  perform test.eq(test.as_user(adm, 'aal2', 'public.admin_staff()'), 'ERR: not_authorized', 'admin cannot manage the team');
  perform test.eq(test.as_user(door, 'aal2', 'public.admin_contacts()'), 'ERR: not_authorized', 'door staff cannot list people');
  perform test.eq(test.as_user(door, 'aal2', format('public.admin_contact(%L)', gia)), 'ERR: not_authorized', 'door staff cannot open a person');
  r := test.as_user(door, 'aal2', 'public.admin_overview()')::jsonb;
  perform test.eq(r ? 'events' and not r ? 'contacts', true, 'door staff see the events card only');
  perform test.eq(test.as_anon('select app_private.bootstrap_owner(''x@example.com'')') like 'permission denied%', true, 'the public key cannot make an owner');

  raise notice '── admin: overview and people';
  r := test.as_user(adm, 'aal2', 'public.admin_overview()')::jsonb;
  perform test.eq((r->'contacts'->>'total')::bigint, test.n($q$select 1 from public.contacts where status = 'active'$q$), 'overview counts people');
  perform test.eq(jsonb_array_length(r->'events'), 1, 'and the upcoming event');
  r := test.as_user(crm, 'aal2', $q$public.admin_contacts(q => 'GIA')$q$)::jsonb;
  perform test.eq((r->>'total')::int || '|' || (r->'rows'->0->>'email'), '1|gia@example.com', 'search by name, any case');
  perform test.eq((test.as_user(crm, 'aal2', $q$public.admin_contacts(q => '%')$q$)::jsonb->>'total')::int, 0, 'a typed % is matched literally');
  perform test.eq((test.as_user(crm, 'aal2', $q$public.admin_contacts(tag => 'sponsor-lead')$q$)::jsonb->>'total')::bigint,
                  test.n($q$select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id where t.slug = 'sponsor-lead'$q$), 'filter by tag');
  r := test.as_user(crm, 'aal2', $q$public.admin_contacts(consent => 'email', lim => 200)$q$)::jsonb;
  perform test.eq(r->'rows' @> '[{"email":"gia@example.com"}]', false, 'the opted-in filter leaves out suppressed people');
  perform test.eq(jsonb_array_length(test.as_user(crm, 'aal2', $q$public.admin_contacts(lim => 2)$q$)::jsonb->'rows'), 2, 'paging limit');

  audits := test.n('select 1 from public.audit_logs');
  r := test.as_user(crm, 'aal2', format('public.admin_contact(%L)', eve))::jsonb;
  perform test.eq(r->'contact'->>'email', 'eve@example.com', 'open a person');
  perform test.eq(r->'timeline' @> '[{"kind":"payment"}]' and r->'timeline' @> '[{"kind":"registration"}]' and r->'timeline' @> '[{"kind":"form"}]', true, 'timeline: forms, places and payments');
  perform test.eq(test.n('select 1 from public.audit_logs') - audits, 1::bigint, 'opening a person is logged');
  perform test.eq((select actor_role || '|' || action from public.audit_logs order by id desc limit 1), 'crm_manager|contact.view', 'with who and what');

  raise notice '── admin: tags';
  perform test.eq(test.as_user(crm, 'aal2', $q$public.admin_create_tag('Rooftop VIPs', 'x')$q$) like 'ERR: Use 2 to 40%', true, 'tag names are checked');
  perform test.eq(test.as_user(crm, 'aal2', $q$public.admin_create_tag('rooftop-vips', 'Rooftop VIPs')$q$)::jsonb->>'slug', 'rooftop-vips', 'create a tag');
  perform test.eq(test.as_user(crm, 'aal2', $q$public.admin_create_tag('rooftop-vips', 'Again')$q$), 'ERR: That tag already exists.', 'no duplicate tags');
  audits := test.n('select 1 from public.audit_logs');
  perform test.eq(test.as_user(crm, 'aal2', format('public.admin_tag(array[%L, %L]::uuid[], %L)', gia, eve, 'rooftop-vips'))::int, 2, 'tag two people at once');
  perform test.eq(test.as_user(crm, 'aal2', format('public.admin_tag(array[%L, %L]::uuid[], %L)', gia, eve, 'rooftop-vips'))::int, 0, 'tagging again changes nothing');
  perform test.eq(test.n('select 1 from public.audit_logs') - audits, 2::bigint, 'one log row per person tagged');
  perform test.eq(test.as_user(crm, 'aal2', format('public.admin_tag(array[%L]::uuid[], %L, false)', gia, 'rooftop-vips'))::int, 1, 'untag');
  perform test.eq(test.as_user(crm, 'aal2', $q$public.admin_delete_tag('waitlist')$q$) like 'ERR: The site uses this tag%', true, 'the site''s own tags cannot be deleted');
  perform test.eq(test.as_user(crm, 'aal2', $q$public.admin_delete_tag('rooftop-vips')$q$)::int, 1, 'delete a staff tag');
  perform test.eq((test.as_user(crm, 'aal2', 'public.admin_lookups()')::jsonb->'tags') @> '[{"slug":"rooftop-vips"}]', false, 'and it is gone');

  raise notice '── admin: applications';
  select id into app from public.applications where status = 'submitted' order by created_at limit 1;
  r := test.as_user(crm, 'aal2', format($q$public.admin_review_application(%L, 'approved', notes => 'Met at the soft launch; secret note')$q$, app))::jsonb;
  perform test.eq(r->>'status', 'approved', 'approve an application');
  perform test.eq(r->>'membership_link', 'https://buy.stripe.com/fZu9AVafng7K5QL5Wj8og02', 'approval returns the membership link');
  perform test.eq((select (reviewed_by = crm::uuid) and internal_notes like 'Met at%' from public.applications where id = app), true, 'reviewer and notes saved');
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_review_application(%L, 'declined')$q$, app)), 'ERR: An application that is approved can''t be moved to declined.', 'approved cannot jump to declined');
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_review_application(%L, 'reviewing')$q$, app))::jsonb->>'status', 'reviewing', 'but can be reopened');
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_review_application(%L, 'approved')$q$, app))::jsonb->>'status', 'approved', 'and approved again');
  perform test.eq(test.as_user(door, 'aal2', 'public.admin_applications()'), 'ERR: not_authorized', 'door staff cannot see applications');

  raise notice '── admin: requests, door list and check-in';
  select id into req from public.registrations where kind = 'request' and status = 'requested' order by created_at limit 1;
  r := test.as_user(crm, 'aal2', format($q$public.admin_set_request(%L, 'invited')$q$, req))::jsonb;
  perform test.eq(r->>'status' || '|' || jsonb_array_length(r->'links'), 'invited|2', 'invite returns both ticket links');
  perform test.eq(test.as_user(door, 'aal2', format($q$public.admin_set_request(%L, 'declined')$q$, req)), 'ERR: not_authorized', 'door staff cannot answer requests');
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_set_request(%L, 'declined')$q$,
                    (select id from public.registrations where contact_id = eve and kind = 'request'))), 'ERR: They already bought a ticket.', 'a converted request stays');
  r := test.as_user(door, 'aal2', format('public.admin_registrations(%L)', ev))::jsonb;
  perform test.eq(jsonb_path_exists(r, '$[*] ? (exists(@.email) || exists(@.phone))'), false, 'the door list has no email or phone');
  perform test.eq(jsonb_path_exists(r, '$[*] ? (@.status != "paid" && @.status != "invited")'), false, 'and only people who are coming');
  perform test.eq(jsonb_path_exists(test.as_user(adm, 'aal2', format('public.admin_registrations(%L)', ev))::jsonb, '$[*].email'), true, 'office staff see contact details');
  select g.id into vipreg from public.registrations g join public.ticket_types tt on tt.id = g.ticket_type_id where tt.code = 'vip' and g.status = 'paid';
  select g.id into refunded from public.registrations g where g.contact_id = eve and g.kind = 'ticket';
  perform test.eq(test.as_user(door, 'aal2', format('public.admin_check_in(%L)', vipreg))::jsonb->>'checked_in_at' is not null, true, 'door staff check someone in');
  perform test.eq(test.n(format($q$select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id join public.registrations g on g.contact_id = ct.contact_id
                    where g.id = %L and t.slug in ('past-attendee', 'vip-attendee')$q$, vipreg)), 2::bigint, 'and they are tagged past and VIP attendee');
  perform test.eq(test.as_user(door, 'aal2', format('public.admin_check_in(%L)', refunded)) like 'ERR: Only people with a ticket%', true, 'a refunded ticket cannot be checked in');
  perform test.eq(test.as_user(door, 'aal2', format('public.admin_check_in(%L, false)', vipreg))::jsonb->>'checked_in_at', null, 'undo a check-in');

  raise notice '── admin: partners and messages';
  select id into lead from public.sponsor_leads where organization = 'Ortiz Motors';
  r := test.as_user(crm, 'aal2', format($q$public.admin_update_sponsor_lead(%L, '{"stage":"won","next_action":"Send the invoice","notes":"Budget agreed"}')$q$, lead))::jsonb;
  perform test.eq(r->>'stage' || '|' || (r->>'owner_id'), 'won|' || crm, 'move a partner along');
  perform test.eq(test.n(format($q$select 1 from public.contact_tags ct join public.tags t on t.id = ct.tag_id where t.slug = 'sponsor' and ct.contact_id = %L$q$, r->>'contact_id')), 1::bigint, 'a won partner is tagged sponsor');
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_update_sponsor_lead(%L, '{"organization":"X"}')$q$, lead)) like 'ERR: Only stage%', true, 'other fields cannot be changed');
  select id into inq from public.inquiries limit 1;
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_update_inquiry(%L, 'replied')$q$, inq))::jsonb->>'status', 'replied', 'mark a message replied');
  perform test.eq(test.as_user(crm, 'aal2', format($q$public.admin_update_inquiry(%L, 'spam')$q$, inq)), 'ERR: Choose new, replied or closed.', 'unknown status refused');

  raise notice '── admin: exports';
  audits := test.n('select 1 from public.audit_logs');
  r := test.as_user(adm, 'aal2', $q$public.admin_export('marketing')$q$)::jsonb;
  perform test.eq(jsonb_array_length(r->'rows')::bigint,
                  test.n($q$select 1 from public.contacts c where c.status = 'active' and c.email_opt_in and not exists (select 1 from public.suppressions s where s.email = c.email)$q$),
                  'marketing export: opted in and not suppressed only');
  perform test.eq(jsonb_path_exists(r, '$.rows[*][0] ? (@ == "gia@example.com")'), false, 'a bounced address is left out');
  perform test.eq((select action || '|' || (metadata->>'rows') from public.audit_logs order by id desc limit 1), 'export.marketing|' || jsonb_array_length(r->'rows'), 'the export is logged with its size');
  r := test.as_user(adm, 'aal2', $q$public.admin_export('applications')$q$)::jsonb;
  perform test.eq(r->'columns' ? 'internal_notes' or r::text like '%secret note%', false, 'notes are left out by default');
  r := test.as_user(adm, 'aal2', $q$public.admin_export('applications', include_notes => true)$q$)::jsonb;
  perform test.eq(r->'columns' ? 'internal_notes' and r::text like '%secret note%', true, 'and included when chosen');
  perform test.eq(test.as_user(adm, 'aal2', $q$public.admin_export('registrations')$q$), 'ERR: Choose an event.', 'an event list needs an event');
  perform test.eq(jsonb_array_length(test.as_user(boss, 'aal2', format($q$public.admin_export('registrations', %L)$q$, ev))::jsonb->'rows')::bigint,
                  test.n(format('select 1 from public.registrations where event_id = %L', ev)), 'event list export');
  perform test.eq(test.n('select 1 from public.audit_logs') - audits, 4::bigint, 'every export is logged');

  raise notice '── admin: audit log and team';
  r := test.as_user(adm, 'aal2', 'public.admin_audit(lim => 3)')::jsonb;
  perform test.eq(jsonb_array_length(r) || '|' || (r->0->>'action') || '|' || (r->0->>'by'), '3|export.registrations|boss@example.com', 'audit log, newest first, with who');
  perform test.eq(test.n($q$select 1 from public.audit_logs where metadata::text like '%@%' or metadata::text like '%secret note%'$q$), 0::bigint, 'no emails or notes in the audit log');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_set_staff(' new.hire@EXAMPLE.com ', 'event_staff')$q$)::jsonb->>'role', 'event_staff', 'owner adds a team member');
  perform test.eq(jsonb_array_length(test.as_user(boss, 'aal2', 'public.admin_staff()')::jsonb), 5, 'the team list');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_set_staff('stranger@example.com', 'admin')$q$), 'ERR: No login with that email. Create it in Supabase first.', 'only existing logins');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_set_staff('boss@example.com', 'admin')$q$), 'ERR: This is the only owner. Make someone else owner first.', 'the last owner stays');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_set_staff('new.hire@example.com', null)$q$)::jsonb->>'role', null, 'remove a team member');
  perform test.eq(test.as_user('00000000-0000-0000-0000-0000000000a6', 'aal2', 'public.admin_me()'), 'ERR: not_authorized', 'and they are out at once');
  begin
    perform app_private.bootstrap_owner('crm@example.com');
    raise exception 'FAIL a second owner was bootstrapped';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
    raise notice 'ok  the first-owner shortcut works only once';
  end;
end;
$$;

-- ── Email (migration 008) ───────────────────────────────────────────────
create or replace function test.q(template text, contact uuid) returns bigint language sql as $$
  select count(*) from public.communications where template = $1 and contact_id = $2
$$;

do $$
declare
  boss constant text := '00000000-0000-0000-0000-0000000000a1';
  crm  constant text := '00000000-0000-0000-0000-0000000000a3';
  r     jsonb;
  job   jsonb;
  wen   uuid;
  mo    uuid;
  hal   uuid;
  me    uuid;
  app   uuid;
  ev    uuid;
  tkt   uuid;
  paid  uuid;
  invit uuid;
  mem   uuid;
  cid   uuid;
  n     bigint;
  audits bigint;
  fn    record;
begin
  raise notice '── email: who may call what';
  for fn in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname like 'email\_%' loop
    if has_function_privilege('anon', fn.oid, 'execute') or has_function_privilege('authenticated', fn.oid, 'execute') then
      raise exception 'FAIL the public or a signed-in user can run %', fn.proname;
    end if;
    if not has_function_privilege('service_role', fn.oid, 'execute') then raise exception 'FAIL the sender cannot run %', fn.proname; end if;
  end loop;
  perform test.eq(test.n($q$select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'email\_%'$q$), 6::bigint, '6 sender functions, for the Edge Functions only');
  perform test.eq(test.as_anon('select public.admin_segments()') like 'permission denied%', true, 'the public key cannot see the groups');
  perform test.eq(test.as_user(crm, 'aal2', 'public.admin_segments()'), 'ERR: not_authorized', 'CRM manager cannot send club news');
  perform test.eq((select bool_and(prosrc like '%email_from()%') from pg_proc where proname in ('alert_admin', 'notify_form_submission')), true, 'team alerts use the sender setting');
  perform test.eq((select mode from app_private.email_settings), 'test', 'starts in test mode');

  raise notice '── email: what gets queued, once';
  perform test.eq(test.submit('waitlist', '{"first_name":"Wen","last_name":"Ho","email":"wen@example.com","city":"Mesa","consent_email":true}', '10.20.0.1'), '{"ok": true}'::jsonb, 'waitlist sign-up');
  select id into wen from public.contacts where email = 'wen@example.com';
  perform test.submit('waitlist', '{"first_name":"Wen","last_name":"Ho","email":"wen@example.com","city":"Mesa","consent_email":true}', '10.20.0.2');
  perform test.eq(test.q('waitlist_welcome', wen), 1::bigint, 'one welcome, however often they sign up');
  perform test.eq((select kind || '|' || status || '|' || payload::text from public.communications where contact_id = wen), 'transactional|queued|{}', 'queued as a confirmation, ids only');

  perform test.submit('membership', '{"first_name":"Mo","last_name":"Diaz","email":"mo@example.com","city":"Tempe","reason":"I want to meet people outside of work.","interests":["golf"],"standards_ack":true,"consent_privacy":true,"consent_email":true}', '10.20.0.3');
  select id into mo from public.contacts where email = 'mo@example.com';
  select id into app from public.applications where contact_id = mo;
  perform test.eq((select payload->>'application_id' from public.communications where contact_id = mo and template = 'application_received'), app::text, 'application received, with its id');
  update public.applications set status = 'reviewing' where id = app;
  perform test.eq(test.n('select 1 from public.communications where contact_id = ''' || mo || ''''), 1::bigint, 'reviewing sends nothing');
  update public.applications set status = 'approved' where id = app;
  update public.applications set status = 'reviewing' where id = app;
  update public.applications set status = 'approved' where id = app;
  perform test.eq(test.q('application_approved', mo), 1::bigint, 'approval email once, even if approved twice');
  perform test.eq(test.n($q$select 1 from public.communications c join public.applications a on a.id = (c.payload->>'application_id')::uuid where a.legacy_id is not null and c.template = 'application_received'$q$), 0::bigint, 'no "received" email for applications copied from the original site');

  perform test.submit('sponsor', '{"company":"Mesa Motors","industry":"automotive","first_name":"Hal","last_name":"Diaz","email":"hal@example.com","tier_interest":"event","scope":"event","goals":"Meet drivers who like old cars.","consent_privacy":true}', '10.20.0.4');
  select id into hal from public.contacts where email = 'hal@example.com';
  perform test.eq((select count(*) from public.communications where template = 'sponsor_received'
                     and payload->>'sponsor_lead_id' = (select id::text from public.sponsor_leads where organization = 'Mesa Motors')), 1::bigint, 'sponsor inquiry received, per inquiry');

  select id into ev from public.events where slug = 'sunset-social';
  select id into tkt from public.ticket_types where event_id = ev and code = 'ga';
  update public.events set status = 'on_sale', venue_name = 'Rooftop 9', venue_visibility = 'after_reservation',
         starts_at = ((now() at time zone 'America/Phoenix')::date + 1 + time '18:00') at time zone 'America/Phoenix',
         ends_at = ((now() at time zone 'America/Phoenix')::date + 1 + time '21:00') at time zone 'America/Phoenix'
   where id = ev;
  insert into public.registrations (event_id, contact_id, ticket_type_id, kind, status) values (ev, wen, tkt, 'ticket', 'paid') returning id into paid;
  perform test.eq(test.q('ticket_confirmed', wen), 1::bigint, 'ticket confirmation');
  insert into public.registrations (event_id, contact_id, kind, status) values (ev, mo, 'request', 'requested') returning id into invit;
  update public.registrations set status = 'invited' where id = invit;
  update public.registrations set status = 'invited' where id = invit;
  perform test.eq(test.q('request_invited', mo), 1::bigint, 'invitation to buy, once');
  insert into public.memberships (contact_id, status) values (mo, 'active') returning id into mem;
  perform test.eq(test.q('membership_welcome', mo), 1::bigint, 'membership welcome');

  n := test.n(format($q$select 1 from public.registrations where event_id = %L and status = 'paid'$q$, ev));
  perform test.eq(app_private.queue_event_emails()::bigint, n, 'the day before: a reminder to each paid ticket (' || n || ')');
  perform test.eq(test.q('event_reminder', mo), 0::bigint, 'none for an invitation not yet bought');
  perform test.eq(app_private.queue_event_emails(), 0, 'and not twice');
  update public.registrations set checked_in_at = now() where id = paid;
  n := test.n(format($q$select 1 from public.registrations where event_id = %L and checked_in_at is not null$q$, ev));
  perform test.eq(app_private.queue_event_emails((now() at time zone 'America/Phoenix')::date + 2)::bigint, n, 'the day after: a thank-you to each person who came');

  raise notice '── email: who it goes to (test mode)';
  insert into public.contacts (email, first_name) values ('boss@example.com', 'Bo') returning id into me;
  perform app_private.queue_email(me, 'waitlist_welcome', 'transactional', '{}', 'test-boss');
  r := public.email_claim(100);
  perform test.eq((select count(*) from jsonb_array_elements(r->'jobs')), 1::bigint, 'only the team gets email before launch');
  perform test.eq(r->'jobs'->0->>'to', 'boss@example.com', 'the team member');
  perform test.eq(test.n($q$select 1 from public.communications where status = 'queued' and claimed_at is null$q$), 0::bigint, 'every queued email was decided');
  perform test.eq((select error from public.communications where contact_id = wen and template = 'waitlist_welcome'), 'Not live yet: only the team gets email', 'the rest are logged with the reason');
  perform test.eq((select status from public.communications where contact_id = wen and template = 'waitlist_welcome'), 'suppressed', 'as suppressed');
  perform test.eq((public.email_claim(100)->'jobs'), '[]'::jsonb, 'a claimed email is not handed out twice');

  raise notice '── email: what it says (live mode)';
  update app_private.email_settings set mode = 'live';
  update public.communications set status = 'queued', error = null, claimed_at = null, attempts = 0
   where template in ('ticket_confirmed', 'request_invited', 'application_approved', 'event_reminder');
  r := public.email_claim(100);
  select j into job from jsonb_array_elements(r->'jobs') j where j->>'template' = 'ticket_confirmed' and (j->>'contact_id')::uuid = wen;
  perform test.eq(job->'data'->'event'->>'venue', 'Rooftop 9', 'a ticket shows the venue');
  perform test.eq(job->'data'->'event'->>'when' like '%6:00 PM–9:00 PM', true, 'time in Phoenix: ' || (job->'data'->'event'->>'when'));
  perform test.eq(job->'data'->>'ticket', 'General admission', 'and the ticket');
  select j into job from jsonb_array_elements(r->'jobs') j where j->>'template' = 'request_invited' and (j->>'contact_id')::uuid = mo;
  perform test.eq(job->'data'->'event' ? 'venue', false, 'an invitation keeps the venue back (after reservation)');
  perform test.eq(jsonb_array_length(job->'data'->'links'), 2, 'and links both tickets');
  select j into job from jsonb_array_elements(r->'jobs') j where j->>'template' = 'application_approved' and (j->>'contact_id')::uuid = mo;
  perform test.eq(job->'data'->>'membership_link', 'https://buy.stripe.com/fZu9AVafng7K5QL5Wj8og02', 'approval carries the membership link');
  perform test.eq(job->'data'->>'first_name', 'Mo', 'and their first name');
  perform test.eq((job->'data')::text like '%reason%', false, 'never the decision reason');
  perform test.eq(r->'settings'->>'reply_to', 'info@desertsocialaz.com', 'replies go to the club');

  raise notice '── email: results and delivery reports';
  select (j->>'id')::uuid into cid from jsonb_array_elements(r->'jobs') j where j->>'template' = 'application_approved' and (j->>'contact_id')::uuid = mo;
  perform test.eq(public.email_result(cid, 'sent', 're_1', 'You’re in'), true, 'sent');
  perform test.eq((select status || '|' || provider_id || '|' || subject from public.communications where id = cid), 'sent|re_1|You’re in', 'logged with the provider id');
  perform test.eq(public.email_result(cid, 'failed', null, null, 'late'), false, 'a sent email cannot be changed back');
  perform test.eq(public.email_event('re_1', 'delivered'), true, 'delivery report');
  perform test.eq((select status from public.communications where id = cid), 'delivered', 'delivered');
  perform test.eq(public.email_event('re_unknown', 'delivered'), false, 'unknown ids are ignored');

  select (j->>'id')::uuid into cid from jsonb_array_elements(r->'jobs') j where j->>'template' = 'ticket_confirmed' and (j->>'contact_id')::uuid = wen;
  perform public.email_result(cid, 'retry', null, null, 'Resend 500');
  perform test.eq((select status || '|' || attempts from public.communications where id = cid), 'queued|1', 'a failure is retried');
  perform test.eq(public.email_claim(100)->'jobs', '[]'::jsonb, 'but not straight away');
  update public.communications set claimed_at = now() - interval '6 minutes', attempts = 5 where id = cid;
  perform public.email_result(cid, 'retry', null, null, 'Resend 500');
  perform test.eq((select status from public.communications where id = cid), 'failed', 'and gives up after 5 tries');
  select (j->>'id')::uuid into cid from jsonb_array_elements(r->'jobs') j where j->>'template' = 'event_reminder' and (j->>'contact_id')::uuid = wen;
  perform public.email_result(cid, 'deferred', null, null, 'daily limit');
  perform test.eq((select status || '|' || attempts || '|' || (claimed_at > now() + interval '50 minutes')
                     from public.communications where id = cid), 'queued|0|true', 'the sending limit waits an hour, without using a try');

  raise notice '── email: unsubscribe and suppression';
  r := public.email_preferences(wen);
  perform test.eq(r, '{"found": true, "email": "w•••@example.com", "blocked": false, "subscribed": true}'::jsonb, 'preferences show a masked address');
  perform test.eq(public.email_preferences(gen_random_uuid()), '{"found": false}'::jsonb, 'unknown person');
  perform test.eq(public.email_unsubscribe(wen, 'one_click'), '{"ok": true, "changed": true}'::jsonb, 'one-click unsubscribe');
  perform test.eq(public.email_unsubscribe(wen, 'link'), '{"ok": true, "changed": false}'::jsonb, 'twice is fine');
  perform test.eq((select email_opt_in from public.contacts where id = wen), false, 'opted out');
  perform test.eq((select reason || '|' || source from public.suppressions where email = 'wen@example.com'), 'unsubscribed|one_click', 'on the suppression list');
  perform test.eq(test.n($q$select 1 from public.consents c join public.contacts p on p.id = c.contact_id where p.email = 'wen@example.com' and c.kind = 'email_marketing' and not c.granted$q$), 1::bigint, 'one consent row records the withdrawal');
  perform test.eq(test.n($q$select 1 from public.analytics_events where name = 'email_preference_updated' and props->>'action' = 'unsubscribe'$q$), 1::bigint, 'counted, without personal data');
  perform app_private.queue_email(wen, 'event_thanks', 'transactional', jsonb_build_object('registration_id', paid), 'test-after-unsub');
  perform test.eq((select count(*) from jsonb_array_elements(public.email_claim(100)->'jobs') j where (j->>'contact_id')::uuid = wen), 1::bigint, 'confirmations still reach someone who unsubscribed');
  perform test.eq(public.email_resubscribe(wen, 'bad'), '{"ok": false, "error": "bad_request"}'::jsonb, 'resubscribe needs the wording version');
  perform test.eq(public.email_resubscribe(wen, '2026-12-09'), '{"ok": true}'::jsonb, 'resubscribe');
  perform test.eq((select email_opt_in from public.contacts where id = wen) and not exists (select 1 from public.suppressions where email = 'wen@example.com'), true, 'back on the list');

  perform test.eq(public.email_event('re_1', 'bounced'), true, 'a bounce');
  perform test.eq((select reason from public.suppressions where email = 'mo@example.com'), 'bounced', 'blocks the address');
  perform test.eq(public.email_resubscribe(mo, '2026-12-09'), '{"ok": false, "error": "blocked"}'::jsonb, 'resubscribing cannot lift a bounce');
  perform test.submit('waitlist', '{"first_name":"Mo","last_name":"Diaz","email":"mo@example.com","city":"Tempe","consent_email":true}', '10.20.0.5');
  perform test.eq((select reason from public.suppressions where email = 'mo@example.com'), 'bounced', 'nor can a new sign-up');
  perform app_private.queue_email(mo, 'event_thanks', 'transactional', jsonb_build_object('registration_id', paid), 'test-bounced');
  perform public.email_claim(100);
  perform test.eq((select status || '|' || error from public.communications where dedupe_key = 'test-bounced'), 'suppressed|Address blocked (bounced)', 'nothing more goes to a bounced address');
  perform public.email_result(cid, 'sent', 're_2');
  update public.communications set contact_id = wen where id = cid;
  perform test.eq(public.email_event('re_2', 'complained'), true, 'a spam complaint');
  perform test.eq((select reason from public.suppressions where email = 'wen@example.com') || '|' || (select email_opt_in from public.contacts where id = wen),
                  'complained|false', 'blocks the address and ends club news');

  raise notice '── email: the team unsubscribes someone';
  perform test.eq(test.as_user('00000000-0000-0000-0000-0000000000a4', 'aal2', format('public.admin_unsubscribe(%L)', hal)), 'ERR: not_authorized', 'door staff cannot');
  update public.contacts set email_opt_in = true where id = hal;
  audits := test.n('select 1 from public.audit_logs');
  perform test.eq(test.as_user(crm, 'aal2', format('public.admin_unsubscribe(%L)', hal))::jsonb->>'changed', 'true', 'CRM manager can');
  perform test.eq((select reason || '|' || source from public.suppressions where email = 'hal@example.com'), 'unsubscribed|staff', 'recorded as done by the team');
  perform test.eq(test.n($q$select 1 from public.audit_logs where action = 'contact.unsubscribe'$q$), 1::bigint, 'and logged');
  perform test.eq(test.as_user(crm, 'aal2', format('public.admin_unsubscribe(%L)', gen_random_uuid())), 'ERR: That person was not found.', 'unknown person');

  raise notice '── email: club news';
  r := test.as_user(boss, 'aal2', 'public.admin_segments()')::jsonb;
  perform test.eq(jsonb_array_length(r->'segments'), 11, 'eleven groups to choose from');
  perform test.eq((select bool_and((s->>'eligible')::int <= (s->>'total')::int) from jsonb_array_elements(r->'segments') s), true, 'only people who said yes can be sent to');
  perform test.eq((select (s->>'eligible')::bigint from jsonb_array_elements(r->'segments') s where s->>'segment' = 'subscribers'),
                  test.n($q$select 1 from public.contacts c where c.status = 'active' and c.email_opt_in and not exists (select 1 from public.suppressions s where s.email = c.email)$q$),
                  'subscribers = opted in and not suppressed');
  perform test.eq(r->>'postal_address', 'false', 'the mailing address is still needed');
  audits := test.n('select 1 from public.audit_logs');
  r := test.as_user(boss, 'aal2', $q$public.admin_broadcast('Spring plans', 'Hello,' || chr(10) || 'News soon.', 'subscribers')$q$)::jsonb;
  perform test.eq(r->>'recipients', '1', 'a test goes to one person');
  perform test.eq((select to_email || '|' || kind from public.communications where broadcast_id = (r->>'id')::uuid), 'boss@example.com|internal', 'the sender themself');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('', 'x', 'subscribers', null, false)$q$), 'ERR: Add a subject (up to 150 characters).', 'subject required');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('Hi', 'x', 'everyone', null, false)$q$), 'ERR: Choose who gets it.', 'a known group only');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('Hi', 'x', 'waitlist', 'approved', false)$q$), 'ERR: Choose who gets it.', 'a status only for applicants');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('Hi', 'x', 'subscribers', null, false)$q$), 'ERR: Add the club’s mailing address first: the law requires it at the bottom of club news.', 'no club news without a mailing address');
  update app_private.email_settings set postal_address = 'PO Box 1, Gilbert, AZ 85234';
  update app_private.email_settings set mode = 'test';
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('Hi', 'x', 'subscribers', null, false)$q$), 'ERR: Club news can go out once the site is live. Send yourself a test for now.', 'and not before launch');
  update app_private.email_settings set mode = 'live';
  n := test.n($q$select 1 from public.contacts c where c.status = 'active' and c.email_opt_in and not exists (select 1 from public.suppressions s where s.email = c.email)$q$);
  r := test.as_user(boss, 'aal2', $q$public.admin_broadcast('Spring plans', 'News soon.', 'subscribers', null, false)$q$)::jsonb;
  perform test.eq((r->>'recipients')::bigint, n, 'sent to everyone who said yes (' || n || ')');
  perform test.eq(test.n(format($q$select 1 from public.communications m join public.contacts c on c.id = m.contact_id where m.broadcast_id = %L and (not c.email_opt_in or exists (select 1 from public.suppressions s where s.email = c.email))$q$, r->>'id')), 0::bigint, 'nobody who said no or unsubscribed');
  delete from public.suppressions where email = 'mo@example.com';
  update public.applications set status = 'submitted' where id = app;
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('Applicants', 'Hello.', 'applicants', 'submitted', false)$q$)::jsonb->>'recipients',
                  test.n($q$select 1 from public.applications a join public.contacts c on c.id = a.contact_id where a.status = 'submitted' and c.email_opt_in and not exists (select 1 from public.suppressions s where s.email = c.email)$q$)::text,
                  'applicants by status');
  update public.contacts set email_opt_in = false where id in (select contact_id from public.applications where status = 'declined');
  perform test.eq(test.as_user(boss, 'aal2', $q$public.admin_broadcast('Applicants', 'Hello.', 'applicants', 'declined', false)$q$), 'ERR: Nobody in that group has said yes to club news yet.', 'an empty group sends nothing');
  perform test.eq(test.n('select 1 from public.audit_logs') - audits, 3::bigint, 'tests and sends are logged');
  perform test.eq(test.n($q$select 1 from public.audit_logs where action like 'broadcast.%' and metadata::text like '%@%'$q$), 0::bigint, 'without email addresses');
  r := test.as_user(boss, 'aal2', 'public.admin_broadcasts()')::jsonb;
  perform test.eq(jsonb_array_length(r), 2, 'the sent list leaves out tests');
  perform test.eq(r->0->>'sent_by', 'boss@example.com', 'with who sent it');
  update app_private.email_settings set mode = 'test', postal_address = null;

  raise notice '── email: launch day';
  perform app_private.queue_email(hal, 'waitlist_welcome', 'transactional', '{}', 'test-before-launch');
  n := test.n($q$select 1 from public.communications where status = 'queued'$q$);
  perform test.eq(app_private.email_go_live()::bigint, n, 'everything queued before launch is set aside (' || n || ')');
  perform test.eq((select status || '|' || error from public.communications where dedupe_key = 'test-before-launch'), 'suppressed|Queued before launch; not sent', 'and marked as not sent');
  perform test.eq((select mode from app_private.email_settings), 'live', 'then email goes live');
  update app_private.email_settings set mode = 'test';
end;
$$;
