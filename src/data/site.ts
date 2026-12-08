// One place for the facts every page repeats. Change them here only.

const supabaseUrl = 'https://morrbqpugsjgqrvqijqv.supabase.co';

export const site = {
  name: 'Desert Social Club',
  domain: 'desertsocialaz.com',
  url: 'https://desertsocialaz.com',
  tagline: 'Meet great people. Do interesting things.',
  mission:
    'Real-world connection through hosted local experiences, welcoming hospitality and a community people are proud to help build.',
  description:
    'Desert Social Club brings together interesting, community-minded people through hosted experiences in Gilbert and the East Valley, Arizona. Built for genuine connection, not forced networking.',
  location: 'Gilbert · East Valley, Arizona',
  email: 'info@desertsocialaz.com',
  // Remove an entry and it disappears from the site.
  social: [
    { label: 'Instagram', handle: '@desertsocialaz', url: 'https://www.instagram.com/desertsocialaz/' },
  ],
  // Every form posts to one database function (supabase/migrations/).
  // The publishable key is meant to be public: it can only call that function.
  supabaseUrl,
  forms: {
    endpoint: `${supabaseUrl}/rest/v1/rpc/submit_form_v2`,
    publishableKey: 'sb_publishable_WjbF0K2uVAzRYjdI1XXlbQ_LFofk7e8',
  },
};

// What's public. Flip `event` to true to publish the Sunset Social page and
// its card. Preview builds (PUBLIC_SHOW_ALL=1) show everything.
export const showAll = import.meta.env.PUBLIC_SHOW_ALL === '1';
export const show = {
  event: showAll || false,
};

// Main navigation (spec 5.1). The wordmark links home, so "Home" appears
// only in the mobile menu. Contact lives in the footer.
export const nav = [
  { label: 'Experiences', path: '/experiences/' },
  { label: 'Membership', path: '/membership/' },
  { label: 'About', path: '/about/' },
  { label: 'Partners', path: '/partners/' },
];

export const signIn = { label: 'Sign in', path: '/sign-in/' };

// The primary action everywhere (spec 22): the Stay in the Loop form at the
// bottom of the home page.
export const loop = { label: 'Stay in the loop', path: '/#stay-in-the-loop' };

// Footer policy links (spec 5.2).
export const policies = [
  { label: 'Privacy', path: '/privacy/' },
  { label: 'Terms', path: '/terms/' },
  { label: 'Community standards', path: '/standards/' },
  { label: 'Refunds', path: '/refunds/' },
  { label: 'Accessibility', path: '/accessibility/' },
  { label: 'Email preferences', path: '/preferences/' },
];

// Prefix an internal path with the deploy base (a preview build lives under
// /desert-social/, production lives at /).
export function href(path: string): string {
  const base = import.meta.env.BASE_URL.replace(/\/$/, '');
  return base + (path.startsWith('/') ? path : '/' + path);
}
