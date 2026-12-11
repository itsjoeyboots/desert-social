# Desert Social — website

The public site for Desert Social, at **desertsocialaz.com**. Static [Astro](https://astro.build) site, plain CSS, a little vanilla JavaScript, no framework. Forms store into Supabase. Hosted on GitHub Pages.

```bash
npm install
npm run dev       # http://localhost:4321
npm run build     # writes dist/
npm run check     # type and template check
npm run test:unit # signature and CSV tests
npm run test:db   # all database migrations on a local Postgres (tests/db/run.sh)
npm run test:e2e:admin  # the team admin in a real browser (after npm run build)
npm run test:e2e:a11y   # accessibility and keyboard (after PUBLIC_SHOW_ALL=1 npm run build)
npm run test:e2e:track  # visit counting sends nothing personal (after npm run build)
npm run test:lighthouse # mobile Lighthouse on the five key pages (needs Chrome)
```

The browser tests need Playwright with Chromium (`npx playwright install chromium`). TEST_REPORT.md has the latest results, DEPLOYMENT.md the release steps, CHANGELOG.md what changed.

The team admin (`/admin/`) is described in **ADMIN_GUIDE.md**.

## Changing content

Most changes are a one-file edit. Layouts don't need touching.

| To change | Edit |
| --- | --- |
| Email, Instagram, location, tagline | `src/data/site.ts` |
| The Founding membership: places, price, benefits | `src/data/membership.ts` |
| Add or edit an experience | `src/content/experiences/*.md`: one file each, ordered by `order` |
| An event: date, venue, tickets, run of show | `src/data/events.ts` (each event gets `/events/<slug>/`) |
| Publish or hide the event page and RSVP | `show.event` in `src/data/site.ts` |
| Stripe payment links (tickets, membership, sponsors) | `src/data/payments.ts`: a ticket button appears once its link is set |
| Sponsor packages | `sponsorPackages` in `src/data/forms.ts` **and** `allowed_packages` in `supabase/setup.sql` |
| Artwork and share images | `design/art.py` (run `python3 design/art.py`), philosophy in `design/horizon-ledger.md` |
| Form choices (interests, partner types, contact topics) | `src/data/forms.ts` **and** the matching list in `supabase/setup.sql` |
| Page copy | `src/pages/*.astro` |

Adding a second membership tier means adding another object to `tiers` in `src/data/membership.ts`.

## Forms

All four forms (membership, partners, contact, event RSVP) post to one database function, `submit_form`, in the Supabase project `morrbqpugsjgqrvqijqv`. It checks every field again on the server, ignores obvious bots (a hidden field, plus a minimum time on the page) and limits each visitor to 5 submissions per 10 minutes.

**Setup and updates:** in Supabase open **SQL Editor → New query**, paste all of `supabase/setup.sql` and click **Run**, then do the same with `supabase/alerts.sql`. Both are safe to run again, and running them again is how changes reach the database.

**Reading submissions:** Supabase → **Table Editor** → `membership_applications`, `partner_inquiries`, `contact_messages` or `event_rsvps`. Change an application's `status` as you review it.

The publishable key in `src/data/site.ts` is meant to be public. It can only call `submit_form` and can't read anything back. Never put the **secret** key in this repository.

**Email alerts:** each new submission emails info@desertsocialaz.com through [Resend](https://resend.com). Setup is in `supabase/alerts.sql`: store the Resend API key in Supabase Vault as `resend_api_key`, then run the file. If the key is missing or Resend is down, submissions are still saved; only the email is skipped. Alerts come from `onboarding@resend.dev` until desertsocialaz.com is verified in Resend (that needs DNS records added at GoDaddy).

**Email to members and guests** (phase 7, migration 008): confirmations, decisions, tickets, reminders and club news are queued in the database and sent by the `send-email` Edge Function. See DATA_FLOW.md and ADMIN_GUIDE.md ("Email"). Settings live in `app_private.email_settings` (mode `test` until launch, sender, mailing address). Function secrets: `EMAIL_WORKER_SECRET` (also in Vault as `email_worker_secret`), `UNSUBSCRIBE_SECRET`, `RESEND_API_KEY`, `RESEND_WEBHOOK_SECRET`, `AUTH_EMAIL_HOOK_SECRET`. Team sign-in emails (password reset, invitations) go through the `auth-email` function, Supabase Auth's "Send Email" hook, from the same address. Keep open and click tracking off in Resend: the privacy policy says there is none.

## Visit counts (no trackers)

`src/scripts/track.ts` reports page views, experience views, form starts and checkout clicks to `public.track_event` (migration 009). No cookies, nothing stored in the browser, nothing personal; only from desertsocialaz.com, and not at all when the browser sends Global Privacy Control or Do Not Track. Submissions and paid places are counted by the database. The team sees the last 30 days on the admin overview.

## Payments (Stripe)

Everything is paid on Stripe's own pages: no server, no card data on this site. Receipts, refunds, the ticket buyer list, members and sponsors all live in the [Stripe dashboard](https://dashboard.stripe.com).

| What | How people pay |
| --- | --- |
| Tickets: GA $39 (60 max), VIP $79 (15 max) | Payment Links, as Buy buttons on the event page |
| Founding membership: $199/year (50 max) | Payment Link, emailed only to accepted applicants. Members cancel at `payments.portal` |
| Sponsors: $250 / $500 / $1,000 / $2,500 | A Stripe invoice, emailed after you've talked |

Prices include tax. Each link sells one ticket per checkout, so the caps are exact.

**Create or update everything:** `STRIPE_API_KEY=rk_… node stripe/setup.mjs`. It reuses what already exists and writes the links into `src/data/payments.ts`. A test key makes test links; a live key makes live links. The live site only shows live links.

**Invoice a sponsor:** `STRIPE_API_KEY=rk_… node stripe/invoice-sponsor.mjs owner@business.com "Business Name" event`. The packages are `community`, `event`, `presenting` and `founding`. Or in the dashboard: **Invoices → Create invoice**, pick the sponsor package, then **Send**. Stripe emails a pay page (card or bank), due in 14 days.

**Use a restricted key** (Developers → API keys → Create restricted key) with Write on Products, Prices, Payment Links, Customers, Invoices, Customer portal and Checkout Sessions. Never commit it.

**Going live:**
1. Activate the account in Stripe (business details and bank).
2. Run `setup.mjs` with a live restricted key, then commit `src/data/payments.ts`.
3. Turn on email receipts: Settings → Customer emails → Successful payments.

**Sales tax:** collection is off. Once Desert Social is registered for Arizona TPT:
1. In Stripe, Tax → Settings: add the head office address.
2. Tax → Registrations: add Arizona.
3. Set `COLLECT_TAX = true` in `stripe/setup.mjs` and re-run it.
4. Confirm the tax codes at the top of that file with your accountant first.

Tax is taken out of the listed price, so people still pay $39 / $79 / $199.

## Deploying

Every push to `main` deploys through `.github/workflows/deploy.yml`.

- **Live** (default): https://desertsocialaz.com, set as the custom domain under **Settings → Pages**.
- **Preview** instead: set the repository variable `LIVE_DOMAIN` to `preview` and remove the custom domain; the site then builds for https://itsjoeyboots.github.io/desert-social/, hidden from search engines.

GitHub Pages must be set to **Settings → Pages → Source: GitHub Actions**.

### DNS for desertsocialaz.com (GoDaddy)

Change only these. Leave the MX, TXT, `app` and `deluxe` records and the nameservers alone; email depends on them.

| Type | Name | Value |
| --- | --- | --- |
| A | @ | 185.199.108.153 |
| A | @ | 185.199.109.153 |
| A | @ | 185.199.110.153 |
| A | @ | 185.199.111.153 |
| CNAME | www | itsjoeyboots.github.io |

Remove GoDaddy's two parked-page A records on `@` (3.33.130.190 and 15.197.148.33). Then in **Settings → Pages**, enter `desertsocialaz.com` as the custom domain and tick **Enforce HTTPS** once the certificate is issued.
