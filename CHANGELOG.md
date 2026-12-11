# Changelog

The Desert Social Club rebuild, on branch `club`. `main` (the live site) is unchanged until the owner says "go".

## Progress (read this first when picking the work back up)

Updated **11 December 2026**.

| Phase | State |
|---|---|
| 0 to 7 | Done, live on the database (migrations 001 to 008). Email in test mode. |
| 8.1 Analytics without trackers | **Done in code**, tested locally, pushed. Migration 009 is **not on the live database yet** (DEPLOYMENT.md). |
| 8.2 Accessibility | **Done in code**: axe-core dev dependency, `tests/e2e/a11y.cjs`, `A11Y=1` admin checks, contrast fixes. Offline scan clean. **Browser run still to do** (TEST_REPORT.md). |
| 8.3 Speed and search | **Done in code**: Event structured data, per-page descriptions checked, sitemap and noindex rules, `tests/lighthouse.sh`. **Lighthouse run still to do.** |
| 8.4 Security and payments | **Done where possible**: rollbacks 9 of 9, secrets scan clean, npm audit reviewed (no fix inside Astro 5), admin refusal tested locally. **Live checks (Payment Links, Stripe catalog, live admin refusal) still to do.** |
| 8.5 Handoff docs | **Done**: this file, DEPLOYMENT.md, TEST_REPORT.md, .env.example, OPEN_DECISIONS.md. |
| 8.6 Launch | Not started. Only on the owner's "go". |

Nothing from phases 0 to 7 was changed or redone in phase 8, apart from: the `26 admin functions` count in `tests/db/test.sql` is now 27 (the new `admin_analytics`), and three colours in `global.css` were darkened slightly for contrast.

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
