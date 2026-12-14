# Changelog

The Desert Social Club rebuild, on branch `club`. `main` (the live site) is unchanged until the owner says "go".

## Progress (read this first when picking the work back up)

Updated **14 December 2026**.

| Phase | State |
|---|---|
| 0 to 7 | Done, live on the database (migrations 001 to 008). Email in test mode. |
| 8.1 Analytics without trackers | **Done.** Migration 009 is **on the live database** (13 Dec: backup, dry run, apply, live checks). The site starts counting at launch. |
| 8.2 Accessibility | **Done.** Browser run on 13 Dec: public pages at 320 and 1280 px, keyboard pass, signed-in admin pages. Two fixes (menu button on small phones, keyboard access to admin tables). |
| 8.3 Speed and search | **Done.** Lighthouse (mobile) on 13 Dec: performance 92 to 97, accessibility, best practices and SEO 100 on all five pages. |
| 8.4 Security and payments | **Done.** Live on 13 Dec: the three Payment Links show the right product and price (nothing paid); all admin functions refuse the public key; a live form test saved and was deleted. Staying on Astro 5 (owner, 14 Dec). |
| 8.5 Handoff docs | **Done**, updated 13 Dec with the results. |
| Owner sign-offs | **Done 14 Dec:** refunds, terms and data retention approved (draft notes removed); staying on Astro 5. |
| 8.6 Launch | Not started. Ready; waits only on the owner's "go". The mailing address is needed before the first club news email, not for launch. |

Nothing from phases 0 to 7 was changed or redone in phase 8, apart from: the `26 admin functions` count in `tests/db/test.sql` is now 27 (the new `admin_analytics`), three colours in `global.css` were darkened slightly for contrast, and (13 December) the header's layout on small phones and four admin table boxes were fixed for accessibility.

## 2026-12-14 · Owner sign-offs

- The owner approved the refund rules, the terms and the data-keeping periods as written. The "Draft" notes are gone from `/refunds/`, `/terms/` and `/privacy/`; refunds and terms now say "Updated December 2026".
- Staying on Astro 5 (5.18.2) for launch; an Astro 6 upgrade is listed for after launch (OPEN_DECISIONS #23).
- ADMIN_GUIDE.md: how long we keep data, and the yearly cleanup (first due December 2027, OPEN_DECISIONS #22).
- DEPLOYMENT.md and OPEN_DECISIONS.md updated. Nothing else changed.

## 2026-12-13 · Phase 8: browser, speed and live checks

- **Ran what the 11 December pass couldn't** (it had no browser and no access to the live services): admin, forms, accessibility and visit-counting tests in Chromium, screenshots at 320, 390 and 1280 px, and Lighthouse on five pages. Results are in TEST_REPORT.md.
- **Fixed:** the menu button was partly off screen on phones narrower than about 400 px (`Header.astro`), with a new test for it; scrollable admin tables are now reachable by keyboard (People, News, Activity, Team).
- **Test tools:** axe injection works under the admin's security policy; `tests/lighthouse.sh` takes `CHROME_PATH`, `LH_CHROME_FLAGS` and any report folder.
- **Live database:** migration 009 applied after a private backup and a dry run. A live `track_event` call and a live waitlist test passed, then their rows were deleted.
- **Live checks:** the Payment Links show the right product and price (nothing paid), and every admin function refuses the public key.
- Nothing from earlier phases was redone. `main` is unchanged.

## 2026-12-11 · Phase 8: quality

- **Visit counts without trackers.** Migration 009 (`20261211120000_analytics`) and its rollback: `track_event()` for the website (allow-listed names, path only, campaign tag, a few known properties, 60 per visitor per 10 minutes, nothing personal); triggers count submissions and confirmed places; `admin_analytics()` for the team. `src/scripts/track.ts`: no cookies or storage, live domain only, honours Global Privacy Control and Do Not Track. Admin overview: Last 30 days. Privacy policy: a line on visit counts.
- **Accessibility.** axe-core checks in a browser for public and admin pages at 320 and 1280 px, plus a keyboard pass. Contrast fixes in `global.css`.
- **Search.** Event structured data, only once the date is set and only with public details. A shorter home description. `/preferences/` out of the sitemap. Checks on the build in `tests/unit/seo.test.mjs`.
- **Release hygiene.** `tests/unit/repo.test.mjs`: every migration has a rollback, no secrets, payment links only to Stripe, Astro stays on 5.
- **Docs.** DEPLOYMENT.md, TEST_REPORT.md, this changelog, `.env.example` (names only), OPEN_DECISIONS.md refreshed.

## 2026-12-08 to 12-09 · Phases 0 to 7

- **0** Recovery point: backup branches, live-site mirror, database structure and Stripe catalog (BACKUP_ROLLBACK.md).
- **1** Audit, route map and data flow (AUDIT.md, ROUTE_MAP.md, DATA_FLOW.md).
- **2** Competitor and local research (COMPETITOR_RESEARCH.md).
- **3** Repositioned as Desert Social Club: new pages and copy.
- **4** CRM database (migrations 001 to 005) and `submit_form_v2`; applied to the live database.
- **5** Stripe webhook records payments, tickets and memberships (006).
- **6** Team admin with a second sign-in step (007, ADMIN_GUIDE.md).
- **7** Club emails, unsubscribe and privacy (008); sending domain connected; team password resets through the club's sender.
