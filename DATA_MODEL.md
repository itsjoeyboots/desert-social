# Data model

One Postgres database (Supabase project `morrbqpugsjgqrvqijqv`). Source of truth: `supabase/migrations/`, applied in filename order. Each migration has an undo file in `supabase/rollbacks/`. Run `tests/db/run.sh` to test the whole set on a local database.

## On the live database

Migrations 001–005 were applied to the live project on **8 December 2026**, after the backup in `backups/2026-12-08/`:
- **Dry run first.** All five ran inside one transaction that was then thrown away, against the real schema. Nothing was kept.
- **Then the real run, one file at a time.**
- **Result:**
  - The 2 existing contact messages became 2 contacts and 2 inquiries. No one is opted in to email.
  - Sync triggers sit on the 3 original tables.
  - `submit_form` is byte-for-byte unchanged.
  - The public key can call only `submit_form` and `submit_form_v2`. Every table refuses it.

Migrations 006 (the Stripe webhook) and 007 (the team admin) followed on the same day, the same way: dry run, then the real run. After 007, a temporary test account confirmed on the live project:
- with a password only, or with no role, every admin function refuses;
- with the second step and a role, it gets exactly that role's access.

The account was then deleted. Supabase Auth was also locked down: website sign-up is off, and passwords need 12 or more characters.

Migration 008 (email) went live the same evening, the same way, in **test mode**:
- Emails only reach team members until launch day (`select app_private.email_go_live();`).
- The three functions (`send-email`, `unsubscribe`, `resend-webhook`) are deployed. Checks on the live project:
  - the sender refuses a request without the worker secret;
  - the database can wake it, and it answers "not configured" until it is given the Resend key;
  - forged unsubscribe links are refused;
  - only the club's site may call the preferences endpoint from a browser.
- The owner connected desertsocialaz.com in Resend (DKIM at `resend._domainkey`; `send` points to Resend's sending service). Emails now go from `Desert Social Club <info@desertsocialaz.com>` (`app_private.email_settings.from_address`; to undo, set it back to `Desert Social Club <onboarding@resend.dev>`).
- Connected the same night:
  - the Resend key, saved by the owner as a function secret
  - the delivery webhook (created by a one-time setup function, since deleted)
  - team sign-in emails through the `auth-email` function (Supabase "Send Email" hook)
- Live checks:
  - a test club news email to the owner went **sent → delivered**
  - a password reset was accepted and sent
  - forged hook and delivery calls are refused
- Still waiting on the owner: the mailing address for club news (OPEN_DECISIONS #15).

Migration 009 (analytics, phase 8) went on the live database on **13 December 2026**: private row backup, dry run (rolled back), then applied. Checks: `track_event` and `admin_analytics` exist; the public key may call `track_event` but not `admin_analytics`; both counting triggers are on. A live `track_event` call kept only the path (query string cut) and dropped an unknown property; a live waitlist test was counted by the trigger. Both test rows were then deleted. The site only starts counting once the rebuild launches (`main` doesn't load `track.ts`).

The live database never had `event_rsvps` or the sponsor `package` column (those belonged to the unpublished v2 schema). Migration 003 works with or without them, and `tests/db/run.sh` tests both shapes.

## Rules (spec 11.1)

- **One contact per email.** Emails are stored trimmed and lower case. A second form from the same address updates the same contact. Blanks never erase what we already have.
- **No login needed** to be a contact. Staff sign in through Supabase Auth with a second factor.
- **Keys, money and time:** UUID keys, money in integer cents, timestamps in UTC. Events are shown in `America/Phoenix`.
- **Consent is a record, not a flag.** Every consent is a row in `consents`, with the wording version (`consentText.version` in `src/data/forms.ts`) and where it was given. `contacts.email_opt_in` is a summary of those rows. An unticked box never withdraws consent; only unsubscribing does.
- **Nothing is public.** Row-level security is on for every table, with no public policies. The website's public key can call exactly two functions, `submit_form` (live site) and `submit_form_v2` (new site), and nothing else.
- **No card data.** Only Stripe ids.

## Tables

### People
| Table | What it holds | Key fields |
|---|---|---|
| `contacts` | Everyone who has filled in a form | `email` (unique), name, phone, city, occupation, company, Instagram, `status` (active / archived), `source` (first form), `email_opt_in`, `first_seen_at`, `last_activity_at` |
| `interests` | The interest list (rooftop-socials, food-drink, cars-drives, outdoors, golf, private-dinners, entrepreneurship) | `slug`, `name`, `active` |
| `contact_interests` | Which interests each contact picked | contact, interest |
| `tags` | Segments: waitlist, applicant, member, past-attendee, vip-attendee, sponsor-lead, sponsor | `slug`, `system` |
| `contact_tags` | Tags on contacts, with who added them | contact, tag, `assigned_by` (null = the site) |
| `consents` | Each consent given | `kind` (email_marketing, sms_marketing, privacy, community_standards), `text_version`, `source`, `page` |

### What people asked for
| Table | Created by | Statuses |
|---|---|---|
| `applications` | Membership form | submitted → reviewing → more_info → approved / declined (or withdrawn). `answers` holds the form, `internal_notes` and `decision_reason` are staff-only. |
| `sponsor_leads` | Partners form | new → contacted → meeting → proposal → won / lost. `closed` = an older inquiry closed before outcomes were recorded. |
| `inquiries` | Contact page | new → replied → closed |
| `registrations` | Request access (`kind` request) or a ticket purchase (`kind` ticket, phase 5) | Request: requested → invited / declined / cancelled, or converted (bought a ticket). Ticket: pending → paid → refunded / cancelled. `checked_in_at` on the night. One request per person per event. |

### Experiences and money
| Table | What it holds |
|---|---|
| `events` | One row per experience: slug, title, format, `starts_at`/`ends_at` (null until set), timezone, venue and `venue_visibility`, `access_type`, capacity, status, venue-approved age, accessibility and safety text |
| `ticket_types` | GA ($39, 60 places) and VIP ($79, 15 places) for Sunset Social, with `price_cents`, capacity and the Stripe Payment Link |
| `payments` | One row per verified Stripe event (phase 5). `provider_event_id` is unique, so a replayed webhook is ignored. |
| `memberships` | Founding memberships from Stripe subscriptions (phase 5): status, period end, Stripe customer and subscription ids, and `last_event_at` so an older Stripe event never overwrites a newer one |
| `payment_links` | The 3 live Stripe Payment Links and what each one sells: GA ticket, VIP ticket or the founding membership |
| `stripe_events` | Every verified Stripe event, stored once by its id, with the outcome: processed, ignored, deferred (arrived before the purchase it belongs to; replayed automatically later), needs_review (emails the admin) or error |

### Records and email
| Table | What it holds |
|---|---|
| `form_submissions` | Every new-site submission as received: form, source, page, campaign tags, payload, consent version and the record it created. `idempotency_key` is unique, so a browser retry is stored once. |
| `suppressions` | Addresses we must not email: unsubscribed, bounced, complained or manual. A fresh opt-in lifts an unsubscribe, never a bounce or complaint. |
| `communications` | Every email we send or decided not to send: template, kind (transactional, marketing, internal), status (queued, sent, delivered, bounced, complained, failed, suppressed) and why, Resend's id. `payload` holds ids only; the words are written fresh when it's sent. `dedupe_key` means each email is queued once. |
| `broadcasts` | Club news a team member sent: subject, text, group, how many it went to (tests are marked). |
| `audit_logs` | Who did what in the admin. Append-only: rows can't be edited, and deletion only happens through the retention purge. |
| `staff_roles` | owner, admin, crm_manager, event_staff (spec 13.1). A role only counts when the person signed in with a second factor (`app_private.staff_role()`). |
| `analytics_events` | Event name, page path, campaign tag (`source`) and a few known props (experience slug, ticket tier, referring site). Nothing personal: no address, hash, visitor id or contact. Page views, experience views, form starts and checkout starts come from the website through `track_event` (migration 009); submissions and confirmed places are written by database triggers. |

### The original tables (unchanged)
`membership_applications`, `partner_inquiries`, `contact_messages`, `event_rsvps`, `form_rate_limits`, and `submit_form()`. The live site still writes to these. Migration 003 copies every row into the tables above, and triggers keep copying new and changed rows until the new site goes live. A copy problem never blocks a live submission.

How the copy maps old fields:

| Original | Copied to | Notes |
|---|---|---|
| any table | `contacts` | Merged by email. Name from the latest form; other details fill gaps only. No email consent is assumed. |
| `membership_applications` | `applications` + tag applicant | accepted → approved, new → submitted. Old interest labels are mapped to slugs ("Collaborations" has no match and stays in `answers`). |
| `partner_inquiries` | `sponsor_leads` + tag sponsor-lead | The package becomes `tier_interest`; a venue without a package becomes `venue`. replied → contacted. |
| `contact_messages` | `inquiries` | Topic labels become slugs. |
| `event_rsvps` | `registrations` (request) + tag waitlist | The latest RSVP per person wins. bought → converted, not_coming → cancelled. Once the person asks again on the new site, the copy stops updating it. |

## The form function: `submit_form_v2`

Request: `{form_name, payload, nickname, elapsed_ms, page, source, utm, consent_version, idempotency_key}`. `form_name` is waitlist, membership, sponsor, contact or rsvp.

In order, it:
1. Refuses unknown forms or payloads that aren't objects (`bad_request`).
2. Answers bots with `ok` and stores nothing. A bot is caught by the hidden field or by sending in under 3 seconds.
3. Treats a known idempotency key as a retry: it answers `ok` and stores nothing new.
4. Rate-limits each visitor to 5 submissions per 10 minutes (`rate_limited`), shared with `submit_form`. The visitor is identified by a one-way hash of their address, never the address itself.
5. Checks every field against the same rules and option lists as the browser. It answers `{ok:false, error:'invalid', fields:{name: message}}`. `tests/db/options.mjs` fails if the lists drift from `src/data/forms.ts`.
6. In one transaction: upserts the contact, adds interests, records consents, creates the record and tags it, and logs the submission.

| Form | Creates | Tags | Consents recorded |
|---|---|---|---|
| waitlist | (contact only) | waitlist | email_marketing (required) |
| membership | `applications` | applicant | privacy, community_standards, email_marketing if ticked |
| sponsor | `sponsor_leads` | sponsor-lead | privacy |
| contact | `inquiries` | (none) | privacy |
| rsvp | `registrations` (request) | waitlist | privacy, email_marketing if ticked |

Each stored submission also emails info@desertsocialaz.com through Resend (migration 005), as the live site does today. If email fails, the submission is still saved.

## Payments: the Stripe webhook

Stripe tells the database about payments through one webhook endpoint (`we_1UkUScR4idcbE6dgM3PILYuR`, live mode), which calls the Edge Function `supabase/functions/stripe-webhook`.

1. **The function checks the signature** on the raw request with the endpoint's signing secret, which is stored only in the function's secrets. If the signature is missing, wrong or older than 5 minutes, it answers 400 and stores nothing.
2. **It passes the event to `public.stripe_record_event(event)`**, which only the service key can run. The function does the work in one transaction:

| Stripe event | What happens |
|---|---|
| `checkout.session.completed` (paid), `…async_payment_succeeded` | The Payment Link says what was bought. The buyer becomes a contact (by email; fills gaps only, **no marketing consent**) and gets a `payments` row. **Ticket:** a paid `registrations` row (VIP flagged), and any earlier request for that event is marked converted. **Membership:** an active `memberships` row and the `member` tag. |
| `customer.subscription.created / updated / deleted` | Membership status and period end. Older events never overwrite newer ones. |
| `invoice.paid` | A renewal adds a payment and extends the membership. The first invoice is already covered by the checkout. |
| `charge.refunded` | The payment is refunded or partially refunded. A full refund also refunds the ticket. |
| `…async_payment_failed`, `invoice.payment_failed`, a purchase with no email | Logged as needs_review, and the admin is emailed. |
| Anything else | Logged as ignored. |

3. **Replays are harmless.** The event id is stored once, and each payment is unique by checkout. A replayed or duplicated event changes nothing.
4. **If processing fails**, the function answers 500 so Stripe retries (for up to 3 days), logs the error and emails the admin once.

Run `npm run test:unit` for the signature checks and `npm run test:db` for the database side (GA, VIP, replay, refunds, membership lifecycle, out-of-order events).

## The team admin: `admin_*` functions (migration 007)

The `/admin/` pages call only these. Each one checks, inside the database, three things:
- the caller is signed in;
- they have passed the second sign-in step (`aal2` in their token);
- their role in `staff_roles` allows the action.

The public key can't call any of them. Changes, exports and opened records are written to `audit_logs`, with ids and counts only and never personal details.

| Function | Owner | Admin | CRM manager | Event staff | Logged |
|---|---|---|---|---|---|
| `admin_me`, `admin_events`, `admin_check_in` | ✓ | ✓ | ✓ | ✓ | check-in |
| `admin_overview` | ✓ | ✓ | ✓ | events only | |
| `admin_registrations` | ✓ | ✓ | ✓ | door list only: no email or phone, only paid or invited | |
| `admin_lookups`, `admin_contacts`, `admin_contact` | ✓ | ✓ | ✓ | | opening a record |
| `admin_tag`, `admin_create_tag`, `admin_delete_tag` (staff tags only) | ✓ | ✓ | ✓ | | ✓ |
| `admin_applications`, `admin_review_application` | ✓ | ✓ | ✓ | | ✓ |
| `admin_set_request` (invite or decline a request) | ✓ | ✓ | ✓ | | ✓ |
| `admin_sponsor_leads`, `admin_update_sponsor_lead` | ✓ | ✓ | ✓ | | ✓ |
| `admin_inquiries`, `admin_update_inquiry` | ✓ | ✓ | ✓ | | ✓ |
| `admin_export` | ✓ | ✓ | | | ✓ with a row count |
| `admin_audit` | ✓ | ✓ | | | |
| `admin_staff`, `admin_set_staff` | ✓ | | | | ✓ |
| `admin_analytics` (migration 009) | ✓ | ✓ | ✓ | | |

**Exports respect consent.**
- `marketing` contains only people who opted in to email and aren't on the suppression list.
- Application and partner exports leave out staff notes unless `include_notes` is set.

**Status rules.**
- Applications move submitted → reviewing / more_info → approved / declined. A decision can be reopened, but not flipped straight to the other decision.
- A request that turned into a ticket can't be changed.
- Only paid or invited guests can be checked in.
- The last owner can't be removed or demoted.

The very first owner is set once by hand with `app_private.bootstrap_owner(email)` (see ADMIN_GUIDE.md).

## Private functions (`app_private`, never reachable with the public key)

| Function | Use |
|---|---|
| `export_all()` | A full private backup: `select jsonb_pretty(app_private.export_all());` |
| `sync_legacy()` | Re-run the copy from the original tables by hand |
| `staff_role()` | The caller's staff role, only with a second factor. The admin (phase 6) checks it inside the database for every read and write. |
| `apply_subscription()`, `alert_admin()`, `unix_ts()` | Webhook helpers |
| `require_staff()`, `audit()`, `bootstrap_owner()`, `full_name()` | Admin helpers |
| `tag_contact()`, `clean()`, `normalize_email()`, `check_*()` | Helpers |
| `email_settings` (table), `queue_email()`, `queue_event_emails()`, `email_data()`, `segment_ids()`, `kick_email_worker()`, `email_sweep()` | Email (migration 008) |
| `email_go_live()` | Launch day: sets aside anything queued before launch, then switches email from test to live |

## Email (migration 008)

| Function | Called by | Does |
|---|---|---|
| `email_claim(lim)` | `send-email` (service role only) | Picks queued emails, applies every rule (test mode, suppression, consent, mailing address), returns what to send |
| `email_result(id, outcome, …)` | `send-email` | sent · retry (up to 5) · deferred (Resend's daily limit, an hour later) · failed |
| `email_event(provider_id, event)` | `resend-webhook` | delivered · bounced (address blocked) · complained (blocked, club news off) |
| `email_preferences` / `email_unsubscribe` / `email_resubscribe` | `unsubscribe` | The `/preferences/` page and one-click unsubscribe. Every change writes a consent row and an analytics event. Resubscribing never lifts a bounce or complaint. |
| `admin_segments()`, `admin_broadcast(…)`, `admin_broadcasts()` | `/admin/news/` (owner, admin) | Groups with counts, a test to yourself or a send (only once live, only with a mailing address), the sent list |
| `admin_unsubscribe(contact_id)` | People screen (owner, admin, CRM manager) | Someone asked by email: unsubscribe them, logged |

Groups (spec 14.2): everyone who said yes, members (active), waitlist, past attendees, VIP attendees, applicants (optionally by status). Club news only ever goes to the people in a group who said yes and haven't unsubscribed.

## Indexes (spec 11.3)

- Unique: email, interest and tag slugs, event slug, idempotency key, Stripe event id, Stripe subscription id, legacy ids.
- Lookups: event start, registrations by event and by contact, application status, sponsor lead stage, membership status, both sides of the tag and interest joins, consents by contact, audit log by entity and by time.
