// One place for the facts every page repeats. Change them here only.

export const site = {
  name: 'Desert Social',
  domain: 'desertsocialaz.com',
  url: 'https://desertsocialaz.com',
  tagline: 'Good company is built in person.',
  description:
    'Desert Social is a community in Gilbert and the East Valley for people who build things and would rather meet in person. Gatherings, drives, dinners and good introductions.',
  location: 'Gilbert · East Valley, Arizona',
  email: 'info@desertsocialaz.com',
  // Remove an entry and it disappears from the site.
  social: [
    { label: 'Instagram', handle: '@desertsocialaz', url: 'https://www.instagram.com/desertsocialaz/' },
  ],
  // All three forms post to one database function (supabase/setup.sql).
  // The publishable key is meant to be public: it can only call that function.
  forms: {
    endpoint: 'https://morrbqpugsjgqrvqijqv.supabase.co/rest/v1/rpc/submit_form',
    publishableKey: 'sb_publishable_WjbF0K2uVAzRYjdI1XXlbQ_LFofk7e8',
  },
};

// What's public. Flip `event` to true to publish the Sunset Social page, its
// RSVP and the nav link. Preview builds (PUBLIC_SHOW_ALL=1) show everything.
export const showAll = import.meta.env.PUBLIC_SHOW_ALL === '1';
export const show = {
  event: showAll || false,
};

export const nav = [
  ...(show.event ? [{ label: 'Event', path: '/events/sunset-social/' }] : []),
  { label: 'Membership', path: '/membership/' },
  { label: 'Partners', path: '/partners/' },
  { label: 'About', path: '/about/' },
  { label: 'Contact', path: '/contact/' },
];

// Prefix an internal path with the deploy base (a preview build lives under
// /desert-social/, production lives at /).
export function href(path: string): string {
  const base = import.meta.env.BASE_URL.replace(/\/$/, '');
  return base + (path.startsWith('/') ? path : '/' + path);
}
