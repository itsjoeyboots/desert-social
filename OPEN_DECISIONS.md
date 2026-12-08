# Open decisions

Things the owner has to decide or supply. Until each is answered, the site says
so plainly (a "Confirmed with the venue before places open" line, or a draft
callout on a policy page) and never guesses. Updated: 2026-12-08.

## Needs the owner (blocking a later phase)

| # | Decision or input | Where it shows up | Blocks |
|---|---|---|---|
| 3 | **Resend sending domain.** DNS records for a new `send.` subdomain at GoDaddy (records list to follow). Nothing existing is changed. | Email | Phase 7 email |
| 4 | **Your team login.** Create it yourself in Supabase, so the password is only ever yours: open https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/auth/users, choose **Add user → Create new user**, enter your email and a 12+ character password, leave **Auto Confirm User** on, and choose **Create user**. Then say "done", and Claude makes it the owner. | `/admin/` | Using the admin once the site is live |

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

## Resolved

- Supabase access: token provided on 8 December 2026. Migrations 001–007 are live.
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
