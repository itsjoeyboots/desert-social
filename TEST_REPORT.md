# Test report

Phase 8 quality checks. Latest run: **13 December 2026**, branch `club`, Node 22, PostgreSQL 16 (local, throwaway databases), Chromium (Playwright) and Lighthouse 12. The first pass (11 December) had no browser; the browser, speed and live checks below were run on 13 December.

## Ran and passed

| Check | Command | Result |
|---|---|---|
| Types and templates | `npm run check` | 0 errors, 0 warnings, 0 hints |
| Build | `npm run build` | 26 pages |
| Unit tests | `npm run test:unit` | 45 passed: signatures, CSV, consent wording, email, search basics on the build (`seo.test.mjs`), release hygiene (`repo.test.mjs`) |
| Database | `npm run test:db` | All checks passed: migrations 001 to 009 applied twice, every check in `test.sql` and `analytics.sql`, 009 rolled back and re-applied on its own, everything rolled back and re-applied, and the same on a copy of the live database's structure |
| Accessibility, offline | axe-core 4.14 on every built page (jsdom, colour contrast checked separately) | 0 problems on 25 pages |
| Colour contrast | Worked out from the palette in `src/styles/global.css` | Every text colour is 4.5:1 or better on every surface it sits on, after three small changes (below) |
| Secrets | `repo.test.mjs`, plus a scan of the whole git history and the live-site mirror | None found. Only placeholders such as `rk_live_…` and made-up test values |
| Every migration has a rollback | `repo.test.mjs` | 9 of 9 |
| Payment links point only at Stripe | `repo.test.mjs` | 4 of 4 (`buy.stripe.com`, `billing.stripe.com`) |

Contrast changes: `--stone` `#8a8377` → `#8d867a` (it was 4.497:1 on the admin's darker panels), and on light sections `--fg-faint` `#6f695f` → `#665f56` and the accent `#9a5a30` → `#8f532c` (they were about 4.05:1 on the raised cards). The difference is hard to see.

## npm audit

8 findings (1 critical, 3 high, 3 moderate, 1 low), all inside Astro 5 or its own dependencies (`sharp`, `zod`, `svgo`, `esbuild`). Astro 5.18.2 is the newest 5.x, and every fix needs Astro 6 or 7, which the plan rules out. How much they matter here:

- The site is fully static. There is no server, no server islands, no image optimisation (`astro:assets` isn't used), no view transitions, and nothing visitors type is built into a page. The critical one (AVIF image optimisation) and the SSRF and server-island ones need things this site doesn't use.
- They affect the build machine, not visitors. The build only reads this repository.
- Moving to Astro 6 or 7 is an owner decision (OPEN_DECISIONS.md).

## Browser checks (13 December 2026)

| Check | Command | Result |
|---|---|---|
| Admin end to end | `npm run build && npm run test:e2e:admin` | All passed, including Last 30 days and the password-reset flow |
| Admin accessibility | `A11Y=1 node tests/e2e/admin.cjs` | All passed after one fix (below) |
| Forms end to end | `node tests/e2e/forms-db.cjs` (preview build at :4329, local database `dsc_e2e` with every migration) | 5 of 5 forms saved; each was also counted by the 009 triggers |
| Public accessibility | `PUBLIC_SHOW_ALL=1 npm run build && node tests/e2e/a11y.cjs` | All passed at 320 and 1280 px: no serious or critical problems, keyboard pass, no sideways scrolling, header controls on screen |
| Visit counting | `npm run build && npm run test:e2e:track` | 11 of 11: path only, no form contents, no cookies or storage, nothing with Global Privacy Control |
| Screenshots | `SHOTS=dir node tests/e2e/a11y.cjs` | Every page at 320, 390 and 1280 px, looked over |

Fixes from this run:

- **Menu button cut off on small phones.** At 320 to about 400 px the wordmark, the gap and the word "Menu" didn't fit, so the button sat partly off screen (hidden, not scrollable, so the sideways-scroll check missed it). Under 400 px the word "Menu" is now visually hidden (screen readers still hear it) and the gap is smaller; under 360 px the wordmark is slightly smaller. `tests/e2e/a11y.cjs` now also checks every header control is fully on screen at 320 px (it fails on the old header).
- **Scrollable admin tables weren't reachable by keyboard** (axe `scrollable-region-focusable`, People, News, Activity, Team). Each table box is now a labelled, focusable region.
- Test harness: axe is injected with `page.evaluate`, because the admin's security policy (correctly) blocks inline scripts.

## Lighthouse, mobile (13 December 2026)

`CHROME_PATH=/opt/pw-browsers/chromium LH_CHROME_FLAGS=--no-sandbox bash tests/lighthouse.sh` (local preview build, Lighthouse's default mobile throttling). Target 90+ in every category: met.

| Page | Performance | Accessibility | Best practices | SEO | LCP | CLS |
|---|---|---|---|---|---|---|
| Home | 92 | 100 | 100 | 100 | 3.2 s | 0 |
| Experiences | 92 | 100 | 100 | 100 | 3.2 s | 0.003 |
| Sunset Social | 97 | 100 | 100 | 100 | 2.6 s | 0 |
| Membership | 93 | 100 | 100 | 100 | 3.0 s | 0.002 |
| Partners | 93 | 100 | 100 | 100 | 3.0 s | 0.002 |

Total blocking time is 0 ms on every page.

## Live checks (13 December 2026)

| Check | How | Result |
|---|---|---|
| Payment Links | Opened each link in `src/data/payments.ts` in a browser, stopped at the payment page, entered nothing | GA "Sunset Social: General admission" $39.00; VIP "Sunset Social: VIP Sunset Experience" $79.00; "Desert Social Founding Membership" $199.00 per year. Same links, names and prices as `backups/2026-12-08/stripe-catalog.json`. The member portal link opens on billing.stripe.com |
| Admin refuses the public key | Called all 26 live `admin_*` functions (and `admin_analytics` after 009) with the publishable key | Every one: 401, permission denied |
| Forms save on the live database | One "Stay in the Loop" test through `submit_form_v2` with the publishable key | Saved: contact, submission, consent, Waitlist tag; welcome email held ("not live yet"); counted by the trigger. All test rows deleted afterwards; counts match the backup |
| Migration 009 | Private backup, dry run (rolled back), apply, DEPLOYMENT.md checks, one live `track_event` | Applied. `track_event` kept the path only and dropped an unknown property; a bad name got `bad_request`; the test row was deleted |

Not checked: a full Stripe catalog read (needs a Stripe key; the old one was rolled on purpose). The checkout pages show the right products and prices.
