# Deployment

How changes reach desertsocialaz.com, and the steps left before launch.
Rollback for every step is in BACKUP_ROLLBACK.md.

## Where things live

| Piece | Where | How it changes |
|---|---|---|
| Website (static) | GitHub Pages, built from `main` | Every push to `main` runs `.github/workflows/deploy.yml` |
| The rebuild (not live yet) | Branch `club` | Merged into `main` only when the owner says "go" |
| Database | Supabase project `morrbqpugsjgqrvqijqv` | `supabase/migrations/`, applied by hand in filename order |
| Edge Functions | Same Supabase project | `supabase/functions/` (`send-email`, `unsubscribe`, `resend-webhook`, `auth-email`, `stripe-webhook`) |
| Payments | Stripe (live mode) | Payment Links in `src/data/payments.ts`, written by `stripe/setup.mjs` |
| Email | Resend, domain desertsocialaz.com | Test mode until `select app_private.email_go_live();` |

## Applying a migration (the usual way)

Used for 001 to 008. Do these in order, in the Supabase SQL Editor:
https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/sql/new

1. **Backup.** Run `select jsonb_pretty(app_private.export_all());`, download the result and keep it privately (it holds personal data; never commit it).
2. **Dry run.** Paste `begin;`, then the whole migration file, then `rollback;`, and click **Run**. It must finish with no error. Nothing is kept.
3. **Apply.** Paste the migration file alone and click **Run**.
4. **Check.** Run the checks listed for that migration below.

If something goes wrong, run the matching file from `supabase/rollbacks/` the same way.

### Migration 009, analytics (applied 13 December 2026)

File: `supabase/migrations/20261211120000_analytics.sql`. Rollback: `supabase/rollbacks/20261211120000_analytics.down.sql`.
It only adds things, and the site works with or without it. Applied on 13 December 2026 with the steps above; the checks below passed (TEST_REPORT.md, "Live checks").

Checks after applying (SQL Editor):

```sql
-- 1. The two new functions exist
select proname from pg_proc where proname in ('track_event', 'admin_analytics');
-- 2. The public key may call track_event, but not admin_analytics
select has_function_privilege('anon', 'public.track_event(text, text, text, jsonb)', 'execute') as public_can_count,
       has_function_privilege('anon', 'public.admin_analytics(integer)', 'execute') as public_can_read;
-- expected: true, false
-- 3. The two counting triggers are on
select tgname from pg_trigger where tgname like 'analytics_on_%';
```

## Launch (only on the owner's "go")

Not started. In this order:

1. ~~Apply migration 009~~ (done 13 December 2026).
2. ~~Browser, speed and live checks~~ (done 13 December 2026, TEST_REPORT.md). Re-run `npm run test:e2e:admin` and `node tests/e2e/a11y.cjs` if anything changes before launch.
3. ~~Refund rules, terms and data retention~~ (approved 14 December 2026). The mailing address (OPEN_DECISIONS #15) is only needed before the first club news email, not for launch.
4. Merge `club` into `main` on GitHub. The site rebuilds in 2 to 3 minutes:
   https://github.com/itsjoeyboots/desert-social/compare/main...club
5. Check the live site: home, membership, partners, contact and a test form (then archive the test contact in the admin).
6. Turn email on: `select app_private.email_go_live();` in the SQL Editor. Anything queued during test mode is set aside, not sent.
7. When the venue and date are signed: fill them in `src/data/events.ts` and set `show.event` to `true` in `src/data/site.ts`, then push to `main`.
8. The "Before handoff" items in OPEN_DECISIONS.md (revoke the Supabase access token, swap the Resend key, inbox check).

To undo a launch: BACKUP_ROLLBACK.md, "The website".
