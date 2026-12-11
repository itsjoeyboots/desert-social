# Backup and rollback

Recovery point taken **8 December 2026**, before the Desert Social Club rebuild (spec step 1).
Everything below lets us return to exactly this state.

## What was saved

| Piece | Where the backup lives | Status |
| --- | --- | --- |
| Live website code (what desertsocialaz.com runs) | Git branch `backup-2026-12-08-live` = commit `0207418` | Saved on GitHub |
| Unpublished v2 work (Stripe live links, event, sponsors) | Git branch `backup-2026-12-08-v2` = commit `8d5c1bc` | Saved on GitHub |
| What visitors actually saw (7 pages, HTML/CSS/images) | `backups/2026-12-08/live-site-mirror.tar.gz` | Saved in this repo |
| Database structure (tables, functions, triggers, security) | `backups/2026-12-08/schema.sql`: a dump of the live database (structure only, no rows or secrets) | Saved in this repo |
| Database rows (every form submission) | `desert-social-rows-2026-12-08.json`, a private file sent to the owner, made with `backups/2026-12-08/export-all-rows.sql` | Sent to the owner. At backup time: 2 contact messages, 0 membership applications, 0 partner inquiries |
| Stripe catalog (products, prices, payment links, portal) | `backups/2026-12-08/stripe-catalog.json` (no customers, payments or secrets) | Saved in this repo. 7 products, 10 prices, 3 live Payment Links (0 purchases so far), 1 billing portal setup, no webhooks |

**The live database is the `main` version.** It has 3 form tables (`membership_applications`, `partner_inquiries`, `contact_messages`) plus `form_rate_limits`. The `event_rsvps` table and the sponsor `package` column from the unpublished v2 branch were never applied to it, and the migrations don't need them.

The recovery points are branches, not tags, because this work environment isn't allowed to push tags.
**Never delete the two `backup-2026-12-08-*` branches.**

The database rows are personal data (names, emails, phone numbers). They are never committed to this public repository. Keep the downloaded file somewhere private, such as your Google Drive.

## Baseline (spec step 1: build and test commands)

Recorded on the recovery point, Node 22, all passing:

| Command | Result on 8 Dec 2026 |
| --- | --- |
| `npm ci` | installs the 6 dependencies |
| `npm run check` | 0 errors, 0 warnings |
| `npm run build` | 9 pages (live variant: unpublished event hidden) |
| `PUBLIC_SHOW_ALL=1 npm run build` | 10 pages (preview variant: event page shown) |
| Automated tests | none exist yet; added in phase 8 |
| Stripe Payment Links (GA, VIP, membership, member portal) | all 4 answer 200 |

## How to roll back

### The website (about 5 minutes)

The site is rebuilt from `main` on every push, so rolling back means publishing the old commit again.

**Easiest, no code involved:**
1. Open the deploy run for commit `0207418`:
   https://github.com/itsjoeyboots/desert-social/actions/runs/44123552985
2. Click **Re-run all jobs**. The old site is live again in 2–3 minutes.

That restores the site, but `main` still holds the newer code, and the next push to `main` publishes the newer code again. To make the rollback permanent, also point `main` back at the backup:

```bash
git fetch origin
git push --force-with-lease origin origin/backup-2026-12-08-live:main
```

This rewrites `main`, so it is the owner's call. The newer work isn't lost: it stays on its own branch.

### The database

The rebuild only **adds** tables and columns. It never drops or rewrites the four existing tables (`membership_applications`, `partner_inquiries`, `contact_messages`, `event_rsvps`) or `submit_form`. So the old site keeps working against the new database, and a site rollback needs no database change.

Every migration in `supabase/migrations/` comes with a matching rollback file in `supabase/rollbacks/` that removes only what it added. To undo, run the rollbacks **newest first** in **Supabase → SQL Editor**:
https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/sql/new

| Rollback | What it removes | Data lost |
|---|---|---|
| `20261211120000_analytics.down.sql` | Visit counting: `track_event`, `admin_analytics`, the two counting triggers, the rate-limit table | Only the anonymous counts under the three names 009 added (page views, contact messages and access requests counted). Every other row stays. |
| `…150000_email.down.sql` | Email: the triggers that queue emails, the sender functions, club news, the scheduled jobs; team alerts go back to the sandbox sender | Club news messages and the email log's extra columns. The log rows, unsubscribes, consents and suppressions stay. Also delete the three Edge Functions (`send-email`, `unsubscribe`, `resend-webhook`) under Edge Functions in Supabase. |
| `…140000_admin.down.sql` | The admin functions (the `/admin/` pages then show "couldn't load") | None. Staff roles and the audit log stay. |
| `…130000_stripe_webhook.down.sql` | The Stripe webhook's database side: event log, link map, `stripe_record_event` | The event log only. Payments, tickets and memberships it created stay. Turn the webhook off in Stripe first (below). |
| `…120400_alerts_v2.down.sql` | Alert emails for new-site forms | None |
| `…120300_submit_form_v2.down.sql` | The new forms' database function (the new site's forms then show "email us") | None |
| `…120200_legacy_sync.down.sql` | Copying the original form tables into the CRM | None |
| `…120100_programme.down.sql` | Applications, memberships, events, tickets, registrations, payments, sponsor leads, inquiries | **Yes**: anything collected by the new site. Back up first (below). |
| `…120000_crm_core.down.sql` | Contacts, tags, consent, submissions, email logs, staff roles, audit and analytics | **Yes**: back up first. |

The first three are safe at any time. The original four tables and `submit_form` are never touched, by the migrations or by the rollbacks. `tests/db/run.sh` applies, checks, rolls back and re-applies everything on a local database to prove it.

If rows were ever lost, re-insert them from the private JSON backup. Each table's rows are listed under its name, with their original `id` and `created_at`.

Supabase's own automatic backups depend on the plan. Check what your plan keeps at **Database → Backups**:
https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/database/backups/scheduled

### Payments (Stripe)

Nothing in the rebuild deletes or changes the existing products, prices or Payment Links (spec 4.2). The current links in `src/data/payments.ts` stay as they are.

**The webhook** (added 8 December 2026) is the only thing the rebuild added in Stripe: one live endpoint, `we_1UkUScR4idcbE6dgM3PILYuR`, which sends payment events to the Edge Function `stripe-webhook`. To switch it off, open it in **Developers → Webhooks** and choose **Disable**:
https://dashboard.stripe.com/webhooks/we_1UkUScR4idcbE6dgM3PILYuR

While it is off, payments still go through, because Stripe Payment Links don't depend on it. The database just stops hearing about them. Once it is back on, Stripe re-sends anything from the last 3 days, and the database ignores repeats.

If a link were ever changed by mistake, run `node stripe/setup.mjs`. It recreates anything missing and writes the links back into `src/data/payments.ts`. Stripe also keeps its own permanent record of every payment, customer and invoice. That record is the source for reconciling payments, not a replacement for our database backup.

### Supabase Auth settings (changed 8 December 2026 for the admin)

| Setting | Before | Now |
|---|---|---|
| Allow new users to sign up | on | **off** (team logins are created in the dashboard) |
| Minimum password length | 6 | **12** |
| Site URL | `http://localhost:3000` | `https://desertsocialaz.com` |
| Redirect URLs | none | `https://desertsocialaz.com/**` |

To undo, change them back in **Authentication → Sign In / Providers** and **URL Configuration**:
- https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/auth/providers
- https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/auth/url-configuration

The public site doesn't use Supabase Auth, so none of these affect visitors.

### Email sending (connected 8 December 2026)

| Change | Undo |
|---|---|
| Sender `Desert Social Club <info@desertsocialaz.com>` (`app_private.email_settings.from_address`) | `update app_private.email_settings set from_address = 'Desert Social Club <onboarding@resend.dev>';` |
| Auth "Send Email" hook → `auth-email` function (team password resets, invitations) | Authentication → Auth Hooks: turn off **Send Email** (https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/auth/hooks). Supabase's built-in sender takes over again (team members of the Supabase project only, 2 an hour). |
| Sign-in email limit 2 → 30 an hour | Authentication → Rate Limits |
| Resend webhook to `…/functions/v1/resend-webhook` | Delete it on Resend's Webhooks page; delivery statuses then stop updating (emails still send). |
| DNS: `resend._domainkey` TXT and `send` CNAME at GoDaddy | Delete those two records. Email from the site then stops passing checks; Microsoft 365 mail is unaffected. |

**Lost authenticator (team member).** With the owner's approval, run this in the SQL Editor:
```sql
delete from auth.mfa_factors where user_id = (select id from auth.users where email = 'them@example.com');
```
They set up a new authenticator at their next sign-in.

## Before every future migration or deploy

1. Back up every row and keep the result privately. Before the CRM migrations, run `backups/2026-12-08/export-all-rows.sql`. After them, run `select jsonb_pretty(app_private.export_all());`, which covers every table, new ones included.
2. Run the migration on the staging project first, and compare row counts before and after.
3. Make sure the migration's rollback file exists and has been tried on staging.
4. Then run it on production.

## Recovery time and who does what

| What | Time to restore | Who |
| --- | --- | --- |
| Website | about 5 minutes (one re-run) | Owner or Claude |
| One migration | about 5 minutes (run its rollback file) | Claude, with owner approval |
| Lost rows | about 30 minutes (re-insert from the JSON backup) | Claude, with the owner's backup file |
| Stripe catalog | about 2 minutes (`node stripe/setup.mjs`) | Claude, with a Stripe key |
