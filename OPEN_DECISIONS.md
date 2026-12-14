# Open decisions

Things the owner has to decide or supply. Until each is answered, the site says
so plainly (a "Confirmed with the venue before places open" line, or a draft
callout on a policy page) and never guesses. Updated: 2026-12-14.

Phase 8 progress is in CHANGELOG.md (top). How to deploy: DEPLOYMENT.md. Test results: TEST_REPORT.md.

## Needs the owner (blocking a later phase)

| # | Decision or input | Where it shows up | Blocks |
|---|---|---|---|
| 15 | **Mailing address for club news.** The law requires a postal address at the bottom of marketing email. A P.O. box is fine. | Club news footer | Sending club news (confirmations don't need it) |

## After launch

| # | What | When |
|---|---|---|
| 22 | **Yearly data cleanup**, to keep the periods in the privacy policy. The admin has no delete button and the team-changes log can't be edited, so it's done by a developer in the SQL Editor, or by a small scheduled job built before then. | First due December 2027 (the earliest anything reaches its period: declined applications after 12 months) |
| 23 | **Upgrade to Astro 6**, as its own task with the full test run (TEST_REPORT.md, "npm audit"). | When convenient after launch |

## Needs the owner (copy and policy)

| # | Decision or input | Where it shows up |
|---|---|---|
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

- Supabase access: token provided on 8 December 2026. Migrations 001–009 are live (009 on 13 December).
- #5 Refund rules: approved by the owner on 14 December 2026, as written on `/refunds/` (ticket refunds up to 7 days before, free transfers, membership refund within 14 days, renewal refund within 7 days). Draft note removed.
- #6 Terms: approved by the owner on 14 December 2026, as written on `/terms/`. Draft note removed.
- #7 How long we keep data: approved by the owner on 14 December 2026, as written on `/privacy/`. Draft note removed. Yearly cleanup: #22.
- #21 Astro: the owner chose to stay on Astro 5 (5.18.2) for launch, 14 December 2026. Upgrade later: #23.
- #18 Migration 009 on the live database: done 13 December 2026 (backup, dry run, apply, checks; DATA_MODEL.md).
- #19 Browser checks and Lighthouse: done 13 December 2026. Two fixes: the menu button was cut off on phones narrower than about 400 px, and scrollable admin tables couldn't be reached by keyboard (TEST_REPORT.md).
- #20 Live Stripe check: done 13 December 2026. All three Payment Links open Stripe checkout with the right product and price (nothing paid). The three link addresses in `src/data/payments.ts` are the ones in the 8 December backup, and each checkout shows the backed-up product name and price. A full catalog read needs a Stripe key; it isn't needed for launch.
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
