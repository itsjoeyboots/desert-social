#!/usr/bin/env bash
# Tests supabase/migrations on a throwaway local Postgres (16+): applies them
# on top of the live site's schema and made-up submissions, runs the checks in
# test.sql, rolls everything back, and applies it again.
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

echo "── option lists match the website"
node tests/db/options.mjs

echo "All database checks passed."
