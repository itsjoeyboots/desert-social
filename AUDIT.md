# Audit: the site as of 8 December 2026

Spec phase 1 (sections 4.1–4.3). Audited at recovery point `backup-2026-12-08-v2` (`8d5c1bc`); the live site is `backup-2026-12-08-live` (`0207418`).
See also [ROUTE_MAP.md](ROUTE_MAP.md), [DATA_FLOW.md](DATA_FLOW.md) and [BACKUP_ROLLBACK.md](BACKUP_ROLLBACK.md).

## Architecture

| Area | What it is |
| --- | --- |
| Framework | Astro 5, static output (`astro build` → `dist/`), TypeScript, no UI framework |
| Language / package manager | TypeScript + vanilla JS; npm (`package-lock.json`) |
| Directories | `src/pages` (routes), `src/components`, `src/layouts/Base.astro`, `src/data` (all facts and copy lists), `src/content/experiences` (Markdown), `src/scripts` (browser JS), `src/styles/global.css` (tokens), `public/` (static art), `supabase/` (SQL), `stripe/` (Node scripts), `design/` (art generator) |
| Styling | One global stylesheet of CSS custom properties plus scoped `<style>` blocks. Near-black / charcoal / bone palette, copper accent; Newsreader (display serif) + Archivo (body sans), both self-hosted, OFL-licensed via Fontsource |
| Hosting | GitHub Pages, deployed by `.github/workflows/deploy.yml` on every push to `main` |
| Database | Supabase Postgres, project `morrbqpugsjgqrvqijqv` |
| Auth | None on the site. The owner reads data in the Supabase dashboard |
| Email | Resend, called from a Postgres trigger through `pg_net`; alerts only, to info@desertsocialaz.com |
| Payments | Stripe Payment Links (hosted checkout), live account `acct_1Uj8AHR4idcbE6dg`, API version `2026-11-18.endive`. No SDK; `stripe/setup.mjs` uses the REST API directly |
| Analytics | None |
| Build / check / test | `npm ci`, `npm run check` (0 errors), `npm run build` (9 pages), `PUBLIC_SHOW_ALL=1 npm run build` (10 pages). No automated tests |

## Environment variables and secrets (names only)

| Name | Where | Purpose |
| --- | --- | --- |
| `SITE_URL`, `BASE_PATH` | Deploy workflow | Production vs. preview URL |
| `LIVE_DOMAIN` | GitHub repository variable | `preview` switches the deploy to the hidden preview |
| `PUBLIC_SHOW_ALL` | Build env | `1` = preview build that shows unpublished pages |
| `PUBLIC_NOINDEX` | Build env | Keeps preview builds out of search engines |
| `STRIPE_API_KEY` | Local shell, scripts only | `stripe/setup.mjs`, `stripe/invoice-sponsor.mjs`; never in the site |
| `resend_api_key` | Supabase Vault | Read by the alert trigger |
| Supabase publishable key | `src/data/site.ts` (public by design) | Can only call `submit_form` |

There is no `.env.example` yet (added in phase 8).

## Pages and components

Nine public pages: Home, About, Membership, Experiences, Partners, Contact, Privacy, 404 and Thanks (noindex). The Sunset Social event page exists but is hidden on the live build. Full list in [ROUTE_MAP.md](ROUTE_MAP.md).

Reusable components: `Header`, `Footer`, `Wordmark`, `Ridges` (generated art), `Invitation` (membership call to action), `Form` (shared form shell with honeypot and status), `Field`, and one component per form (`ApplyForm`, `PartnerForm`, `ContactForm`, `RsvpForm`).

## Forms

All four post to one Postgres function, `public.submit_form` (SECURITY DEFINER). It:
- validates every field on the server
- drops bots (honeypot plus a 3-second minimum)
- limits each visitor to 5 submissions per 10 minutes, keyed on a one-way hash of the IP address
- writes to one of four tables

The browser key can't read anything.

| Form | Page | Table | Fields |
| --- | --- | --- | --- |
| Membership application | /membership/#apply | `membership_applications` | full name, email, phone, profession, Instagram, interests[], reason |
| Partner / sponsor inquiry | /partners/ | `partner_inquiries` | full name, business, email, phone, partner type, package, link, message |
| Contact | /contact/ | `contact_messages` | full name, email, topic, message |
| Event RSVP (hidden) | /events/sunset-social/ | `event_rsvps` | event, full name, email, phone, party size, VIP interest |

## Payments (spec 4.2 inventory, treated as protected)

| Item | Stripe object | Price | Cap | Checkout | Success route |
| --- | --- | --- | --- | --- | --- |
| GA ticket | Payment Link `…8og00` | $39, tax-inclusive | 60 completed sessions | Stripe-hosted | `/thanks/?for=ga` |
| VIP ticket | Payment Link `…8og01` | $79, tax-inclusive | 15 | Stripe-hosted | `/thanks/?for=vip` |
| Founding membership | Payment Link `…8og02` | $199/year, tax-inclusive | 50 | Stripe-hosted, subscription | `/thanks/?for=membership` |
| Member self-service | Billing portal login page | — | — | Stripe-hosted | — |
| Sponsor packages | 4 products ($250 / $500 / $1,000 / $2,500) | — | — | Stripe Invoice by email (`stripe/invoice-sponsor.mjs`) | Stripe-hosted invoice page |

- **Webhooks:** none.
- **Order records in our database:** none. Stripe is the only record of who paid.
- **Refunds:** done by hand in the Stripe dashboard. No written policy yet.
- **Tax:** prices are tax-inclusive. Collection is off until Arizona TPT registration.
- **Cancel route:** Payment Links have none. Closing the checkout returns the buyer to the page they came from.
- **Verification on 8 Dec:** all four public Stripe URLs answer 200. The live catalog export and a test purchase wait on a new Stripe key; the earlier verification in test and live mode is recorded in the README.

The rebuild keeps all of this unchanged. Price IDs, link URLs and caps stay as they are.

## Database

Tables:
- `membership_applications`, `partner_inquiries`, `contact_messages`, `event_rsvps`
- `form_rate_limits` (pruned daily)

Security:
- Row-level security is on, with no policies.
- `anon` and `authenticated` have every privilege revoked.

Functions and triggers:
- `submit_form`
- `notify_new_submission`: a trigger on each of the four tables that sends the Resend alert.

Not yet confirmed against the live database: whether the RSVP table and the `package` column were applied. That needs a schema dump, which waits on database access.

## Findings

### Positioning (spec 1–2): rewrite

| Where | Says | Problem |
| --- | --- | --- |
| Home | "A social network that exists in the real world." | Networking frame |
| Home | "Friendships, introductions and the occasional deal follow on their own." | Deal-making as a benefit |
| Home | "Who it's for: Founders and owners, professionals, … investors" | Leads with professional status |
| Experiences: The Room | "Business and entrepreneur meetups … someone in the room has already solved it" | A business meetup, the thing the spec says the club is not |
| Interests list (`forms.ts`, `submit_form`) | "Business networking" | Networking as an interest |
| Event | "A rooftop evening for ambitious, interesting people" | Status-flavoured; also VIP says "Exclusive" |
| Header | "Apply" is the only call to action | The spec's primary action is Stay in the Loop |
| Alert email | "New Founders application" | Old name |

### Honesty (spec 2.5, 7.2, 7.3): fix

- Membership benefits promise things that don't exist yet: a "Private member community", "Member-only events", "Guest pricing" and "Future venue priority". The spec says not to promise these until they are ready.
- The experiences page describes formats (The Drive, The Table, Behind Closed Doors) as if they already run. They have to read as plans.
- "Professional photography" and "Live DJ" on GA are fine only once a venue and vendors are booked. They stay on the hidden event page and are rechecked before it is published.

### Safety (spec 8.4): fix before the event is published

- The VIP tier lists "Premium welcome cocktail" and "Guided range experience with instructor" together. That implies alcohol and firearms in one experience.
- The range has to be optional and scheduled separately. Its safety text and age rule must come from the venue and be stored with the event, not hard-coded.

### Data and operations

1. **No contact record.** The same person can appear in four tables with no link between them. There are no consent records, no tags and no way to deduplicate.
2. **Payments aren't linked.** With no webhook, a ticket or membership purchase never reaches our database. Registration, check-in and membership status only exist in Stripe.
3. **The membership link bypasses review.** The Payment Link is a public URL. Anyone who gets it can pay without an approved application. A webhook can flag a membership with no approved application.
4. **The thanks page trusts the URL.** It shows "You're in" based on `?for=`. It only shows a message, but confirmation emails must come from the verified webhook, never from this page.
5. **No admin.** The Supabase Table Editor is the only interface. There are no roles, no audit log and no exports.
6. **No unsubscribe or communication preferences.** No email goes to the public yet, but this is needed before any does.
7. **Email sending domain is not verified.** Alerts come from `onboarding@resend.dev`. Sending to the public needs SPF, DKIM and DMARC on desertsocialaz.com.
8. **No tests, no monitoring.** Form errors and failed alerts are invisible.

### Code housekeeping

- `src/data/forms.ts` points to `supabase/v2.sql`, which no longer exists; its contents were merged into `supabase/setup.sql`.
- The privacy page is dated November 2026 and doesn't cover payments or email preferences.
- No Terms, Community Standards, Refund/Cancellation or Accessibility pages.
- The nav has Contact but no Experiences or Sign In (spec 5.1).

### Access (operational, for the owner)

- The Supabase API token saved on the environment is revoked.
- The Stripe key saved on the environment expired.
- Until new ones are provided, database changes are prepared as SQL files and run from the Supabase SQL Editor.

## Proposed changes

In spec phase order; details in the plan:

1. **Content:** reposition every page per sections 2, 5, 6 and 7. New nav: Home · Experiences · Membership · About · Partners · Sign In. Contact moves to the footer. The route stays.
2. **Data:** additive migrations for the section 10 entities. Each has a rollback and a backfill of the four legacy tables into `contacts`, deduplicated on normalized email. Legacy tables and `submit_form` keep working: the new function is added beside them.
3. **Forms:** a Stay in the Loop waitlist, a richer application and the sponsor inquiry form from 9.3. Every submission creates or updates a contact, with source, consent and tags.
4. **Payments:** a Stripe webhook as a Supabase Edge Function. It verifies the signature on the raw request body, is idempotent on the event ID, and records payments, registrations and memberships. Links, prices and caps stay unchanged.
5. **Admin:** `/admin/`, a static noindex page. Supabase Auth with required TOTP for owner and admin. Every read and write is authorized inside Postgres by role.
6. **Email:** transactional templates, a `communications` log, unsubscribe and suppression.
7. **Policies:** Terms, Community Standards, Refund/Cancellation and Accessibility. Refund terms are a draft for owner sign-off.
8. **Quality:** unit tests, database tests against a local Postgres, an end-to-end check of the forms, accessibility checks, and 320px screenshots.
