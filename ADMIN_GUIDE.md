# Admin guide

The team admin lives at **desertsocialaz.com/admin/** (once the new site is live). It's where the club's team sees who has signed up, answers applications and requests, runs the door on the night, follows up with partners and exports lists.

## Signing in

1. Go to **Sign in → Team sign-in** (or straight to `/admin/sign-in/`).
2. Enter your email and password.
3. Enter the 6-digit code from your authenticator app.

**The first time**, step 3 shows a QR code instead. Open an authenticator app on your phone (Google Authenticator, Microsoft Authenticator, 1Password or Authy), add an account, scan the code, then type the 6 digits it shows. From then on, the app gives you a new code every 30 seconds.

Every team member needs the second step, whatever their role. The database refuses every admin request without it, even with the right password.

You're signed out when you close the browser, and after an hour of no activity.

## Roles

| Role | Can do |
|---|---|
| **Owner** | Everything, plus adding and removing team members |
| **Admin** | Everything except the team |
| **CRM manager** | People, tags, applications, requests, partners, messages, check-in. No exports and no audit log. |
| **Event staff** | The door list and check-in only: names, party size and ticket type. No emails, phone numbers or other records. |

The roles are enforced inside the database, not just by hiding buttons.

## The screens

| Screen | What it's for |
|---|---|
| **Overview** | Counts at a glance: people, waitlist, applications to answer, members, partner leads, new messages, money in, and each upcoming experience's numbers. **Last 30 days** (owner, admin, CRM manager; after migration 009): page views and the most viewed page, forms started against forms sent, checkouts started against places confirmed, and the top campaign tags. Counted without cookies or visitor ids, so they are a floor, not an exact total. |
| **People** | Search by name, email, phone or company. Filter by tag, interest, where they came from, or whether they're on the email list. Open someone to see everything: forms, applications, tickets, payments, consent and staff actions. Tick people to add or remove a tag in one go, or create a new tag. |
| **Applications** | Start review, ask for more information, approve or decline. The reason and notes are for staff only and are never shown to the applicant. **Approve** emails them the membership payment link automatically; **Decline** sends a short, kind note (never your reason). **Write to them yourself** opens your email with a message ready if you want to add something. |
| **Experiences** | Ticket numbers per tier. The **door list** of paid and invited guests, with a big Check in button for a phone at the door. **Requests**: invite or decline. Inviting emails them the ticket links automatically. |
| **Partners** | The sponsor pipeline: stage, next step and date, and notes. Marking a lead **Won** tags them Sponsor. |
| **Messages** | Contact-page messages. Reply from your email, then mark them replied or closed. |
| **Club news** | Owner and admin. Write to a group (members, waitlist, past attendees, VIP, applicants). Only people who said yes and haven't unsubscribed get it. **Send me a test** first. |
| **Audit log** | Every change, export and opened record: who, when and what. Entries can't be edited or deleted. |
| **Team** | Owner only. Give someone a role, change it, or remove it. |

Checking someone in tags them **Past attendee**, and **VIP attendee** for a VIP ticket, so you can find them for the next invitation.

## Exports

Owner and admin only. Every export is logged with who made it and how many rows it had.

- **Everyone:** all active people, with their email-list status.
- **The email list:** only people who ticked the email box and haven't unsubscribed, bounced or complained. Use this one for newsletters.
- **An experience's list:** for the venue or the door.
- **Applications** and **partners:** staff notes are left out unless you tick **Include staff notes**.

Files open in Excel, Numbers or Google Sheets. Treat them as private: they contain personal details. Delete them when you're done.

## Adding someone to the team

1. In Supabase, open **Authentication → Users**: https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/auth/users
2. Choose **Add user → Create new user**. Enter their email and a temporary password, leave **Auto Confirm User** on, and choose **Create user**. (Sign-up from the website is switched off, so this is the only way in.)
3. In the admin, open **Team**, enter their email, pick a role and choose **Give access**.
4. Send them the temporary password privately, not in the same message as the email address. They set up their authenticator the first time they sign in. Ask them to change it under **Forgot your password?** on the sign-in page.

To remove someone, choose **Remove** on the Team screen. They lose access straight away. The last owner can't be removed.

## Email

The site sends these by itself, from the club's address, with replies going to info@:

| When | Email |
|---|---|
| Someone joins the list | Welcome to the list (once per person) |
| An application arrives / is approved / is declined | Received · You're in, with the membership link · A kind no (your reason is never included) |
| A partner inquiry arrives | Thanks, we'll reply |
| You invite a request | The ticket links |
| A ticket is bought / a membership starts | Confirmation with the details / Welcome |
| The day before an experience (9 am) / the day after | Reminder to ticket holders / Thank-you to who checked in |

Each person's page under **People** lists every email in their timeline, with its status. "Suppressed" means it wasn't sent on purpose (not live yet, unsubscribed, or the address bounced).

**Someone asks to stop club news** (by email or in person): open them under **People** and choose **Unsubscribe them**. Emails about things they booked still go.

**Club news** needs the club's mailing address in the footer (the law requires it; a P.O. box is fine). Until the site launches, email is in test mode: only the team receives anything. Resend's free plan sends 100 emails a day, so a big group goes out over a few days.

## How long we keep data

The privacy page (`/privacy/`, "How long we keep it") sets the periods, approved on 14 December 2026: inactive sign-ups two years, declined applications twelve months, partner inquiries that went nowhere two years, payment and refund records seven years, team changes and the email log two years. Unsubscribed and bounced addresses stay on the do-not-email list.

The admin has no delete button, so the yearly cleanup is done by a developer (OPEN_DECISIONS #22). The first one is due in December 2027. Anyone who asks to be deleted sooner: forward the email to the developer, and reply within 30 days.

## When something goes wrong

**"That code didn't work."** Use the newest code in the app. Check the phone's clock is set automatically. If you switched between Wi-Fi and mobile data mid-sign-in, start again: the code request and the code must come from the same connection.

**Forgot password.** Type your email on the sign-in page, then choose **Forgot your password?**. The reset email comes from info@desertsocialaz.com within a minute; the link works once, for an hour. At most 30 sign-in emails go out an hour for the whole team. If it doesn't arrive, check spam, then ask the owner. The club's sending domain is new, so the first emails can land in spam: mark them **Not spam** and add info@desertsocialaz.com to your contacts.

**Lost or replaced phone.** Ask the owner. With the owner's approval, Claude clears that person's authenticator in Supabase. They then set up a new one at their next sign-in.

**"This login doesn't have a team role yet."** The login exists, but no role has been given. The owner adds it on the Team screen.

## The first owner

Done on 8 December 2026 for the owner's login. The very first owner is set by hand, once, because there's nobody yet to give the role. Run this in the SQL Editor with the owner's login email: https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/sql/new

```sql
select app_private.bootstrap_owner('owner@example.com');
```

It refuses to run once an owner exists, and it's logged in the audit log as `staff.bootstrap`.

## For developers

- **Pages:** `src/pages/admin/`, using the layout `src/layouts/Admin.astro`, with a strict Content-Security-Policy, noindex and no public header.
- **Scripts:** `src/scripts/admin/`. Data is always set as text, never as HTML.
- **Database:** every read and write is an `admin_*` function in `supabase/migrations/20261208140000_admin.sql` (see DATA_MODEL.md).
- **Tests:** `npm run test:db` covers the role matrix. `npm run build && npm run test:e2e:admin` runs the screens in a real browser against a local database.
