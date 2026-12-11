# Open decisions

Things the owner has to decide or supply. Until each is answered, the site says
so plainly (a "Confirmed with the venue before places open" line, or a draft
callout on a policy page) and never guesses. Updated: 2026-12-11.

Phase 8 progress is in CHANGELOG.md (top). How to deploy: DEPLOYMENT.md. Test results: TEST_REPORT.md.

## Needs the owner (blocking a later phase)

| # | Decision or input | Where it shows up | Blocks |
|---|---|---|---|
| 15 | **Mailing address for club news.** The law requires a postal address at the bottom of marketing email. A P.O. box is fine. | Club news footer | Sending club news (confirmations don't need it) |

## Phase 8: waiting on the owner (added 2026-12-11)

| # | What | How |
|---|---|---|
| 18 | **Put migration 009 (visit counts) on the live database.** Until then the site's counting calls fail quietly (no effect on visitors) and the admin hides the Last 30 days section. | DEPLOYMENT.md, "Migration 009": backup, dry run, apply, in the SQL Editor |
| 19 | **Run the browser checks** (admin, forms, accessibility, visit counting, screenshots, Lighthouse). This build environment has no browser. | TEST_REPORT.md, "Still to run": one command each on a computer with Chrome |
| 20 | **Live Stripe check.** Open each Payment Link and stop at the payment page (right product and price, don't pay); compare the catalog with `backups/2026-12-08/stripe-catalog.json`. Needs the Stripe dashboard or a key, which this build doesn't have. | Stripe dashboard → Payment Links |
| 21 | **Astro 5 or a newer Astro.** `npm audit` lists 8 advisories that only Astro 6 or 7 fixes. They mostly don't apply to a static site like this one (TEST_REPORT.md, "npm audit"). The plan says stay on 5; say if you'd rather upgrade after launch. | Decision only |

## Needs the owner (copy and policy)

| # | Decision or input | Where it shows up |
|---|---|---|
| 5 | **Refund rules.** Proposed: ticket refunds up to 7 days before, free transfers, membership refund within 14 days of joining, renewal refund within 7 days. Sign off or change. | `/refunds/` (draft callout) |
| 6 | **Terms.** Review the draft. | `/terms/` (draft callout) |
| 7 | **How long we keep data.** Proposed retention periods in the privacy policy. | `/privacy/` (draft callout) |
| 8 | **Application response time.** How quickly applications are answered, if you want to promise one. | `/membership/` "How it works" |
| 9 | **"The waitlist hears first."** Confirm it's a commitment you'll keep. | Home and Experiences |
| 10 | **Founder story.** Only the facts you give us. | `/about/` |
| 11 | **Real photos** (spec 15.5 shot list). The Horizon Ledger art stays until then. | Every page |
| 12 | **Venue details** for Sunset Social: venue name, date, age rule, accessibility, venue rules and safety. | Event page "Good to know" |
| 13 | **Range session.** Whether the venue offers one, its time, eligibility, and its safety text word for word. | Event page "Optional range session" |
| 14 | **Member pricing.** A Stripe promotion code if members get a ticket discount. | Event tiers |

## Before handoff

- **Revoke the Supabase access token** used for this build. It was pasted in chat, so it shouldn't outlive the work. Open https://supabase.com/dashboard/account/tokens and choose **Revoke** next to it.
- Re-check that only the expected people have team roles (admin → Team).
- **Swap the Resend key for a sending-only one.** The key in the Supabase function secrets (`RESEND_API_KEY`) has full access because it was used to create the delivery webhook. Make a new key in Resend (API Keys → **Create API Key**, permission **Sending access**, domain desertsocialaz.com), paste it over `RESEND_API_KEY` in Supabase (Edge Functions → Secrets), then delete the old full-access key in Resend.
- **Inbox check before launch.** Send a club news test to a Gmail and an Outlook address and confirm they land in the inbox, not spam. The first tests to Yahoo went to spam (a brand-new sending domain). SPF, DKIM and DMARC are set up.
- **Older Resend key.** Team alerts (new form, payment problem) still use the key saved in Supabase Vault (`resend_api_key`). Keep that key in Resend until the alerts move to the new sender.

## Resolved

- Email sending (Resend): domain verified (8 December 2026). Emails come from `info@desertsocialaz.com`; delivery reports, bounces and complaints are recorded; team password resets go through the club's sender (Supabase "Send Email" hook → `auth-email`). Test mode until launch.

- Your team login: created by you, made the owner on 8 December 2026. First sign-in at `desertsocialaz.com/admin/sign-in/` after launch, with an authenticator app.

- Supabase access: token provided on 8 December 2026. Migrations 001–008 are live; 009 waits (#18).
- Stripe key: provided, used for the webhook setup, then rolled by the owner. A new one goes through the secure form if it's ever needed again.

## Questions about the spec

| # | Question |
|---|---|
| 15 | Which "Drivers Club" the research list meant (several exist). |
| 16 | Spec pages 11, 16 and 20–24 weren't in the photos. Please send them so nothing is missed. |
| 17 | Optionally allow the competitor sites on the network so the homepage review can be finished (research currently from search results only). |

## Decided (spec section 22, accepted)

- Primary call to action: **Stay in the Loop**.
- Membership applications are reviewed by hand.
- First event: public teaser; the exact location is shared after reserving.
- Prices: $39 general admission, $79 VIP, $199 a year founding membership, capped at 50.
- No text messages yet. No member directory yet.
- Sponsors never get attendee data without consent.
- Photo release: venue notice plus individual permission.
- Stripe Payment Links and the billing portal are kept exactly as they are.
- `main` (the live site) changes only when the owner says "go".
