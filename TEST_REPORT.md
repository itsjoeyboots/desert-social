# Test report

Phase 8 quality checks. Latest run: **11 December 2026**, branch `club`, Node 22, PostgreSQL 16 (local, throwaway databases).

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

## Still to run (needs a browser, or the live services)

This environment has no browser and can't reach Supabase or Stripe, so these were written but not run. Each is one command on a computer with Chrome (`npx playwright install chromium` once):

| Check | Command | What it proves |
|---|---|---|
| Admin end to end | `npm run build && npm run test:e2e:admin` | The team admin, now including the Last 30 days section |
| Forms end to end | see the top of `tests/e2e/forms-db.cjs` | Every form saves a record (local database) |
| Accessibility in a browser | `PUBLIC_SHOW_ALL=1 npm run build && npm run test:e2e:a11y` | No serious or critical problems on public and admin pages at 320 and 1280 px; keyboard pass; no sideways scrolling |
| Screenshots | `SHOTS=screenshots node tests/e2e/a11y.cjs` | Every page at 320, 390 and 1280 px |
| Visit counting | `npm run build && npm run test:e2e:track` | Path only, no query string, no form contents, no cookies or storage, nothing with Global Privacy Control |
| Lighthouse | `npm run test:lighthouse` | Mobile scores on Home, Experiences, event page, Membership, Partners; target 90+ |
| Live: Payment Links | Open each link in `src/data/payments.ts` and stop at the payment page | It shows the right product and price. Don't pay |
| Live: Stripe catalog | `stripe/setup.mjs` reads it; compare with `backups/2026-12-08/stripe-catalog.json` | Nothing changed since the backup |
| Live: admin refuses the public key | `curl -X POST https://morrbqpugsjgqrvqijqv.supabase.co/rest/v1/rpc/admin_me -H "apikey: <publishable key from src/data/site.ts>"` | Permission denied (checked on 8 December; the local tests check it on every run) |
