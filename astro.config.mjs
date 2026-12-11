import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';

// SITE_URL / BASE_PATH are set by the deploy workflow. Defaults are the
// production values, so a plain `npm run build` produces the live site.
// Pages kept out of the sitemap also carry noindex: 404, thanks, sign-in,
// preferences and everything under /admin/.
const site = process.env.SITE_URL || 'https://desertsocialaz.com';
const base = process.env.BASE_PATH || '/';

export default defineConfig({
  site,
  base,
  trailingSlash: 'always',
  integrations: [sitemap({ filter: (page) => !page.includes('/404') && !page.includes('/thanks/') && !page.includes('/sign-in/') && !page.includes('/admin/') && !page.includes('/preferences/') })],
  build: { inlineStylesheets: 'auto' },
});
