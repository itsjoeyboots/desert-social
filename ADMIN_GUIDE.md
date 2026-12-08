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
| **Overview** | Counts at a glance: people, waitlist, applications to answer, members, partner leads, new messages, money in, and each upcoming experience's numbers. |
| **People** | Search by name, email, phone or company. Filter by tag, interest, where they came from, or whether they're on the email list. Open someone to see everything: forms, applications, tickets, payments, consent and staff actions. Tick people to add or remove a tag in one go, or create a new tag. |
| **Applications** | Start review, ask for more information, approve or decline. The reason and notes are for staff only and are never shown to the applicant. **Approve** gives you the membership payment link and an **Email them** button that opens your email with a message ready to send. (Phase 7 sends this automatically.) |
| **Experiences** | Ticket numbers per tier. The **door list** of paid and invited guests, with a big Check in button for a phone at the door. **Requests**: invite or decline. Inviting gives you an **Email them** button with the ticket links. |
| **Partners** | The sponsor pipeline: stage, next step and date, and notes. Marking a lead **Won** tags them Sponsor. |
| **Messages** | Contact-page messages. Reply from your email, then mark them replied or closed. |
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
4. Send them the temporary password privately, not in the same message as the email address. They set up their authenticator the first time they sign in. Ask them to change the password under **Forgot your password?** once email sending is set up (Phase 7).

To remove someone, choose **Remove** on the Team screen. They lose access straight away. The last owner can't be removed.

## When something goes wrong

**"That code didn't work."** Use the newest code in the app. Check the phone's clock is set automatically. If you switched between Wi-Fi and mobile data mid-sign-in, start again: the code request and the code must come from the same connection.

**Forgot password.** Type your email on the sign-in page, then choose **Forgot your password?**. Until Phase 7 sets up the club's own email sending, Supabase's built-in sender only delivers to people on the Supabase project's team, at most 2 emails an hour. If the email doesn't arrive, ask Claude or the owner to reset it.

**Lost or replaced phone.** Ask the owner. With the owner's approval, Claude clears that person's authenticator in Supabase. They then set up a new one at their next sign-in.

**"This login doesn't have a team role yet."** The login exists, but no role has been given. The owner adds it on the Team screen.

## The first owner

The very first owner is set by hand, once, because there's nobody yet to give the role. Run this in the SQL Editor with the owner's login email: https://supabase.com/dashboard/project/morrbqpugsjgqrvqijqv/sql/new

```sql
select app_private.bootstrap_owner('owner@example.com');
```

It refuses to run once an owner exists, and it's logged in the audit log as `staff.bootstrap`.

## For developers

- **Pages:** `src/pages/admin/`, using the layout `src/layouts/Admin.astro`, with a strict Content-Security-Policy, noindex and no public header.
- **Scripts:** `src/scripts/admin/`. Data is always set as text, never as HTML.
- **Database:** every read and write is an `admin_*` function in `supabase/migrations/20261208140000_admin.sql` (see DATA_MODEL.md).
- **Tests:** `npm run test:db` covers the role matrix. `npm run build && npm run test:e2e:admin` runs the screens in a real browser against a local database.
