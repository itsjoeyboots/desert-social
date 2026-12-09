# Route map

Spec 4.3. "Now" is the recovery point (8 Dec 2026). "Planned" routes arrive in later phases and are marked as such.

## Public pages (desertsocialaz.com)

| Route | Now | Indexed | Main action now | Planned |
| --- | --- | --- | --- | --- |
| `/` | Home | yes | Apply for membership | Stay in the Loop form (spec 6) |
| `/experiences/` | Experience formats (5 Markdown entries) | yes | Apply | Upcoming experiences and access states; "Request an Invitation" when none are public |
| `/membership/` | Founding membership, application form | yes | Apply | Honest benefits, process, standards (spec 7.2) |
| `/about/` | Story and house rules | yes | Apply | Mission, values, standards, vision (spec 7.1) |
| `/partners/` | Sponsor packages, partner form | yes | Start the conversation | Tier comparison table and the 9.3 inquiry form |
| `/contact/` | Contact form | yes | Send a message | Kept; linked from the footer instead of the nav |
| `/privacy/` | Privacy note | yes | — | Rewritten (spec 12.4) |
| `/events/sunset-social/` | Event page with tickets and RSVP | **hidden on live** (`show.event = false`) | RSVP / buy | Access states, safety block from the event record |
| `/thanks/?for=ga\|vip\|membership` | Post-checkout message | noindex, not in sitemap | — | Unchanged |
| `/404` | Not found | noindex | — | Unchanged |
| `/terms/`, `/standards/`, `/refunds/`, `/accessibility/` | — | — | — | **Planned** (spec 5.2, 14) |
| `/preferences/` | Email preferences; with `?t=` (the link in our emails) it shows and changes that person's club news setting | noindex, not in sitemap | Unsubscribe / subscribe again | Built (phase 7) |
| `/admin/news/` | Club news to a group (owner, admin) | noindex | Send | Built (phase 7) |

Generated files: `/robots.txt`, `/site.webmanifest`, `/sitemap-index.xml`, `/sitemap-0.xml`, `/og.png`.

## Authenticated and admin

| Route | Now | Planned |
| --- | --- | --- |
| Supabase dashboard | Owner reads the tables | Kept for infrastructure only |
| `/sign-in/` | `src/pages/sign-in.astro` | Members: Stripe portal. Team: link to team sign-in. noindex, not in the sitemap |
| `/admin/sign-in/`, `/admin/reset/` | `src/pages/admin/` | Team sign-in (email, password, then a 6-digit authenticator code; QR setup the first time) and password reset (the email links here with `?token_hash=…&type=recovery`; the page checks it and clears it from the address bar) |
| `/admin/` and below | `src/pages/admin/` | The CRM: overview, people, applications, experiences (door list), partners, messages, audit log, team. noindex, strict CSP, not in the sitemap. Every request is checked by role and second factor inside the database (ADMIN_GUIDE.md) |

No member or applicant accounts are planned yet (spec 13.1: "if accounts are implemented"). Members manage billing in the Stripe portal.

## API

| Endpoint | Now | Who may call |
| --- | --- | --- |
| `POST https://morrbqpugsjgqrvqijqv.supabase.co/rest/v1/rpc/submit_form` | All four forms | Anyone with the publishable key; validated and rate-limited inside |
| `POST …/rpc/submit_form_v2` (name to be confirmed) | **Planned**: CRM-aware forms | Same |
| `POST …/rpc/admin_*` | Admin reads and writes (migration 007) | Signed-in staff with the right role and a completed second factor |

## Webhooks

| Endpoint | Now | Planned |
| --- | --- | --- |
| Stripe → our server | **None** | `https://morrbqpugsjgqrvqijqv.supabase.co/functions/v1/stripe-webhook` (Edge Function, signature-verified, idempotent) |
| Resend → our server | `…/functions/v1/resend-webhook` (Svix signature): delivered, bounced, complained | Live; webhook created in Resend 8 December 2026 |
| Supabase Auth → our server | `…/functions/v1/auth-email` (Standard Webhooks signature): team password reset, invitation, sign-in link, security notices | Live ("Send Email" hook) |
| Database → our server | `…/functions/v1/send-email` (worker secret): sends queued email | Built (phase 7) |
| Mail apps and `/preferences/` → our server | `…/functions/v1/unsubscribe` (signed token): one-click unsubscribe, preferences | Built (phase 7) |

## Outbound (third-party pages people are sent to)

| URL | Purpose |
| --- | --- |
| `https://buy.stripe.com/5kQ7sN1IRbRugvpacz8og00` | GA ticket checkout |
| `https://buy.stripe.com/5kQdRb3QZ8Fi1AvbgD8og01` | VIP ticket checkout |
| `https://buy.stripe.com/fZu9AVafng7K5QL5Wj8og02` | Founding membership checkout (emailed to approved applicants only) |
| `https://billing.stripe.com/p/login/5kQ7sN1IRbRugvpacz8og00` | Members manage or cancel |
| Stripe-hosted invoice pages | Sponsor payment |
| `https://www.instagram.com/desertsocialaz/` | Instagram |
