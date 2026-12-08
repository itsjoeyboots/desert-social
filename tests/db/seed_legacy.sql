-- Made-up submissions through the original submit_form(), as the live site
-- sends them. Five people, some of them more than once.
create or replace function pg_temp.legacy(form text, body jsonb, ip text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.headers', jsonb_build_object('x-forwarded-for', ip)::text, true);
  execute 'set local role anon';
  r := public.submit_form(form, body, '', 5000, '/test/');
  reset role;
  if r->>'ok' <> 'true' then raise exception 'legacy % failed: %', form, r; end if;
  return r;
end;
$$;

select pg_temp.legacy('membership', '{"full_name":"Ana Lopez","email":"ana@example.com","phone":"480 555 0101","profession":"Architect","interests":["Automotive gatherings","Collaborations"],"reason":"I want to meet people outside work."}', '10.1.0.1');
select pg_temp.legacy('membership', '{"full_name":"Ana Lopez-Reyes","email":" ANA@Example.com ","phone":"480 555 0101","profession":"Architect","instagram":"@ana","interests":["Social events"],"reason":"Applying again with my Instagram handle."}', '10.1.0.2');
select pg_temp.legacy('partner', '{"full_name":"Ben Ortiz","email":"ben@example.com","business":"Ortiz Motors","partner_type":"Automotive business","package":"Event Sponsor – $500","message":"We would like to sponsor the first evening."}', '10.1.0.3');
select pg_temp.legacy('partner', '{"full_name":"Cara Smith","email":"cara@example.com","business":"Rooftop 9","partner_type":"Venue","message":"Our rooftop could host an evening."}', '10.1.0.4');
select pg_temp.legacy('contact', '{"full_name":"Dee","email":"dee@example.com","topic":"Press","message":"Writing a piece on East Valley clubs."}', '10.1.0.5');
select pg_temp.legacy('rsvp', '{"event":"sunset-social","full_name":"Ana L","email":"ana@example.com","party_size":"2","vip":["yes"]}', '10.1.0.6');
select pg_temp.legacy('rsvp', '{"event":"sunset-social","full_name":"Eve Park","email":"eve@example.com","party_size":"1"}', '10.1.0.7');
select pg_temp.legacy('rsvp', '{"event":"sunset-social","full_name":"Eve Park","email":"eve@example.com","party_size":"3"}', '10.1.0.8');

-- Staff edits made in the Table Editor.
update public.membership_applications set status = 'accepted' where full_name = 'Ana Lopez';
update public.partner_inquiries set status = 'replied' where business = 'Ortiz Motors';
update public.event_rsvps set status = 'bought' where email = 'eve@example.com' and party_size = 1;
