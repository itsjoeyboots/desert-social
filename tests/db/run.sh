#!/usr/bin/env bash
# Tests supabase/migrations on throwaway local Postgres databases (16+):
#   1. on the v2 branch's schema (supabase/setup.sql, all four original tables)
#      with made-up submissions: the full checks in test.sql, rollback, re-apply;
#   2. on an exact copy of the live database's structure
#      (backups/2026-12-08/schema.sql: three original tables, no RSVPs):
#      backfill counts, the live form, the new forms, rollback.
#
# Uses the usual PG* environment variables (PGHOST, PGUSER, ...) and needs a
# superuser. It creates and drops its own database. Never point it at Supabase.
set -euo pipefail
cd "$(dirname "$0")/../.."
DB="dsc_test_$$"
q() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" "$@"; }
val() { q -At -c "$1"; }
show() { sed -n -e 's/.*NOTICE:  //p' -e 's/.*\(ERROR:.*\)/\1/p' -e 's/.*\(WARNING:.*\)/\1/p'; }
quiet() { PGOPTIONS='-c client_min_messages=warning' q "$@" 2>&1 | show; }
up() { for f in supabase/migrations/*.sql; do quiet -f "$f"; done; }
down() { for f in $(ls -r supabase/rollbacks/*.down.sql); do quiet -f "$f"; done; }
legacy() { val "select (select count(*) from membership_applications) || '/' || (select count(*) from partner_inquiries) || '/' || (select count(*) from contact_messages) || '/' || (select count(*) from event_rsvps)"; }
expect() { if [ "$2" = "$3" ]; then echo "ok  $1"; else echo "FAIL $1: expected $3, got $2"; exit 1; fi; }

createdb "$DB"
trap 'dropdb --if-exists "$DB"' EXIT
set -o pipefail

echo "── setup: Supabase stand-ins, the live site's schema, made-up submissions"
q -f tests/db/shim.sql
quiet -f supabase/setup.sql
q -f tests/db/seed_legacy.sql >/dev/null
expect "original tables seeded (applications/partners/messages/rsvps)" "$(legacy)" "2/2/1/3"

echo "── migrations, applied twice (must be safe to re-run)"
up
up

q -f tests/db/test.sql 2>&1 | show
q -f tests/db/analytics.sql 2>&1 | show

echo "── migration 009 on its own: rollback, then apply again"
kept=$(val "select count(*) from public.analytics_events where name in ('waitlist_submitted','checkout_started','registration_confirmed')")
quiet -f supabase/rollbacks/20261211120000_analytics.down.sql
expect "track_event and admin_analytics removed" "$(val "select count(*) from pg_proc where proname in ('track_event','admin_analytics')")" "0"
expect "counting triggers removed" "$(val "select count(*) from pg_trigger where tgname like 'analytics_on_%'")" "0"
expect "counts under the core names kept" "$(val "select count(*) from public.analytics_events where name in ('waitlist_submitted','checkout_started','registration_confirmed')")" "$kept"
expect "core name list back" "$(val "select count(*) from public.analytics_events where name = 'page_viewed'")" "0"
quiet -f supabase/migrations/20261211120000_analytics.sql
expect "and back again" "$(val "select count(*) from pg_proc where proname in ('track_event','admin_analytics')")" "2"

echo "── rollback, newest first"
mid=$(legacy)
down
expect "CRM tables removed" "$(val "select count(*) from pg_tables where schemaname = 'public' and tablename in ('contacts','applications','registrations','form_submissions','audit_logs')")" "0"
expect "private schema removed" "$(val "select count(*) from pg_namespace where nspname = 'app_private'")" "0"
expect "original tables untouched" "$(legacy)" "$mid"
expect "live site form still works" "$(val "select set_config('request.headers', '{\"x-forwarded-for\":\"10.8.0.1\"}', false); select public.submit_form('contact', '{\"full_name\":\"Jo\",\"email\":\"jo@example.com\",\"topic\":\"Press\",\"message\":\"After the rollback.\"}', '', 5000, '/')->>'ok'" | tail -1)" "true"

echo "── apply again after a rollback"
up
expect "every original submitter is a contact again" "$(val "select count(*) from public.contacts")" "7"
expect "submit_form_v2 is back" "$(val "select count(*) from pg_proc where proname = 'submit_form_v2'")" "1"

echo "── the live database's shape (backups/2026-12-08/schema.sql)"
dropdb --if-exists "$DB"
createdb "$DB"
q -f tests/db/shim.sql
quiet -f backups/2026-12-08/schema.sql
q -f - >/dev/null <<'SQL'
create or replace function pg_temp.live(form text, body jsonb, ip text) returns void language plpgsql as $$
begin
  perform set_config('request.headers', jsonb_build_object('x-forwarded-for', ip)::text, true);
  if public.submit_form(form, body, '', 5000, '/test/') ->> 'ok' <> 'true' then raise exception 'live % failed', form; end if;
end;
$$;
select pg_temp.live('contact', '{"full_name":"Kim Lee","email":"kim@example.com","topic":"General question","message":"Are you hosting anything soon?"}', '10.11.0.1');
select pg_temp.live('contact', '{"full_name":"Kim Lee","email":"KIM@example.com ","topic":"Membership","message":"Following up on my question."}', '10.11.0.2');
select pg_temp.live('membership', '{"full_name":"Lou Park","email":"lou@example.com","phone":"480 555 0102","profession":"Chef","interests":["Social events"],"reason":"I would like to meet people who cook."}', '10.11.0.3');
select pg_temp.live('partner', '{"full_name":"Max Ruiz","email":"max@example.com","business":"Ruiz Garage","partner_type":"Automotive business","message":"Happy to host a drive."}', '10.11.0.4');
SQL
live_counts() { val "select (select count(*) from membership_applications) || '/' || (select count(*) from partner_inquiries) || '/' || (select count(*) from contact_messages)"; }
expect "no RSVP table, as on the live database" "$(val "select to_regclass('public.event_rsvps') is null")" "t"
before_live=$(live_counts)
up
up
expect "backfill: contacts / applications / sponsor leads / inquiries / requests" "$(val "select (select count(*) from contacts) || '/' || (select count(*) from applications) || '/' || (select count(*) from sponsor_leads) || '/' || (select count(*) from inquiries) || '/' || (select count(*) from registrations)")" "3/1/1/2/0"
expect "sync triggers on the three original tables" "$(val "select count(*) from pg_trigger where tgname like '%_to_crm'")" "3"
expect "live form still works and reaches the CRM" "$(val "select set_config('request.headers', '{\"x-forwarded-for\":\"10.11.0.9\"}', false); select public.submit_form('contact', '{\"full_name\":\"Ned\",\"email\":\"ned@example.com\",\"topic\":\"Press\",\"message\":\"Writing about the club.\"}', '', 5000, '/')->>'ok'; select count(*) from contacts where email = 'ned@example.com'" | tail -1)" "1"
expect "new waitlist form works" "$(val "select set_config('request.headers', '{\"x-forwarded-for\":\"10.11.0.10\"}', false); set role anon; select public.submit_form_v2('waitlist', '{\"first_name\":\"Oli\",\"last_name\":\"Ng\",\"email\":\"oli@example.com\",\"city\":\"Chandler\",\"consent_email\":true}', '', 5000, '/', null, '{}', '2026-12-08', null)->>'ok'" | tail -1)" "true"
expect "new request-access form works" "$(val "select set_config('request.headers', '{\"x-forwarded-for\":\"10.11.0.11\"}', false); set role anon; select public.submit_form_v2('rsvp', '{\"event\":\"sunset-social\",\"first_name\":\"Oli\",\"last_name\":\"Ng\",\"email\":\"oli@example.com\",\"party_size\":\"2\",\"consent_privacy\":true}', '', 5000, '/', null, '{}', '2026-12-08', null)->>'ok'" | tail -1)" "true"
mid_live=$(live_counts)
expect "original tables only grew by the live form above" "$mid_live" "${before_live%/*}/$(( ${before_live##*/} + 1 ))"
down
expect "rollback leaves only the original tables" "$(val "select string_agg(tablename, ',' order by tablename) from pg_tables where schemaname = 'public'")" "contact_messages,form_rate_limits,membership_applications,partner_inquiries"
expect "original rows untouched by the rollback" "$(live_counts)" "$mid_live"

echo "── option lists match the website"
node tests/db/options.mjs

echo "All database checks passed."
