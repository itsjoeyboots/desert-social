# Data flow

Spec 4.3: how form data, payment data, email and admin updates move through the system.

## Now (8 Dec 2026)

```
Visitor's browser
  │  validates fields (src/scripts/forms.ts)
  │  POST JSON + publishable key
  ▼
Supabase: public.submit_form()  ── SECURITY DEFINER
  │  honeypot / 3-second check → silently accept bots, store nothing
  │  rate limit: 5 per 10 min per hashed IP (form_rate_limits)
  │  server-side validation → { ok:false, fields } back to the form
  ▼
One of four tables (RLS on, no public access)
  membership_applications · partner_inquiries · contact_messages · event_rsvps
  │
  │  AFTER INSERT trigger notify_new_submission()
  ▼
pg_net → Resend API → alert email to info@desertsocialaz.com
         (if the key is missing or Resend fails, the row is still saved)

Owner reads and updates rows in the Supabase Table Editor.
```

```
Ticket / membership buyer
  │  clicks a Payment Link (buy.stripe.com)
  ▼
Stripe-hosted checkout → Stripe stores customer, payment, subscription
  │  redirect
  ▼
/thanks/?for=… (static message only; nothing is recorded by us)

Sponsor: owner runs stripe/invoice-sponsor.mjs → Stripe emails an invoice → sponsor pays on Stripe.
```

**Gaps:**
- Payments never reach our database.
- The same person in two forms is two unrelated rows.
- No consent is recorded.
- No email ever goes to the person who submitted.

## Planned (this rebuild)

```
Browser form (waitlist · application · sponsor · contact · RSVP)
  │  idempotency key per submission, honeypot, timing, UTM + source page
  ▼
submit_form_v2()  (legacy submit_form() stays for the old site)
  │  validate → normalize email (lower, trim)
  │  upsert contacts (unique normalized email; never overwrite with blanks)
  │  insert consents (text version, timestamp, source)
  │  insert the form record (membership_applications / sponsor_leads / registrations …)
  │  add tags (Waitlist, Applicant, Sponsor Lead …) and interests
  ▼
Internal alert to info@ (unchanged trigger)
```

### Email to the people themselves (migration 008, `supabase/functions/send-email`)

```
A trigger sees: a form stored · an application approved/declined · a request
invited · a ticket paid · a membership started · (pg_cron, 9:00 Phoenix) an
event tomorrow / yesterday · a team member sends club news
  │  queue_email(): one communications row, ids only, a dedupe key so it's queued once
  ▼
pg_net pings send-email (and pg_cron sweeps every 10 minutes)
  ▼
email_claim()  decides each row, in the database:
  │  mode 'test' (until launch): team addresses only; the rest → suppressed
  │  bounced / complained / blocked by hand → suppressed (every kind of email)
  │  club news also needs: opted in, not unsubscribed, active, mailing address set
  ▼
send-email writes the email (supabase/functions/_shared/email.js), adds the
person's own unsubscribe link (signed token) and, for club news, one-click
List-Unsubscribe headers, then sends through Resend (idempotency key = row id)
  │  email_result(): sent + Resend id · retry (5 tries) · deferred (daily limit) · failed
  ▼
Resend → resend-webhook (Svix signature) → email_event(): delivered · bounced
(blocks the address) · complained (blocks it, ends club news)

Unsubscribe: link → /preferences/?t=… → unsubscribe function → email_unsubscribe()
  (consent row granted=false, suppression 'unsubscribed', analytics event)
One-click from the mail app: POST unsubscribe?t=… (RFC 8058), same result.
```

```
Stripe checkout (Payment Links, unchanged)
  ▼
Stripe → POST /functions/v1/stripe-webhook
  │  verify Stripe-Signature on the raw body (reject if invalid)
  │  idempotency: insert payments(raw_event_id unique) … on conflict do nothing
  │  checkout.session.completed → match the contact by email → registrations (ticket) or memberships (subscription)
  │  customer.subscription.updated / deleted → membership status
  │  charge.refunded → payments.status = refunded, registration = refunded
  │  any failure → 500 (Stripe retries) + admin alert with IDs only
  ▼
Admin CRM sees the payment on the contact timeline.
```

```
Staff sign-in (Supabase Auth: password + TOTP)
  ▼
/admin/ → calls admin_* RPCs with the session token
  │  each RPC checks staff_roles + aal2 (second factor done) inside Postgres
  │  every change writes audit_logs (actor, action, entity, metadata)
  │  exports are logged and respect consent and suppression
  ▼
Tables
```
