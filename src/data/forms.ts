// Options shared by the forms. The database validates against the same lists
// (supabase/migrations/, submit_form_v2 and the `interests` table): keep the
// two in step. Values are the stable slugs; labels are what people see.

export interface Option {
  value: string;
  label: string;
}

// Controlled interest vocabulary (spec 10.2, 14.2).
export const interests: Option[] = [
  { value: 'rooftop-socials', label: 'Rooftop socials' },
  { value: 'food-drink', label: 'Food and drink' },
  { value: 'cars-drives', label: 'Cars and drives' },
  { value: 'outdoors', label: 'Outdoors' },
  { value: 'golf', label: 'Golf' },
  { value: 'private-dinners', label: 'Private dinners' },
  { value: 'entrepreneurship', label: 'Entrepreneurship' },
];

export const heardFrom: Option[] = [
  { value: 'instagram', label: 'Instagram' },
  { value: 'friend', label: 'A friend or member' },
  { value: 'event', label: 'At an experience' },
  { value: 'partner', label: 'A partner venue or business' },
  { value: 'search', label: 'Search' },
  { value: 'other', label: 'Somewhere else' },
];

export const contactTopics: Option[] = [
  { value: 'general', label: 'General question' },
  { value: 'membership', label: 'Membership' },
  { value: 'experiences', label: 'An experience' },
  { value: 'press', label: 'Press' },
  { value: 'other', label: 'Something else' },
];

export const partySizes: Option[] = ['1', '2', '3', '4'].map((n) => ({ value: n, label: n }));

// Sponsorship (spec 9). Prices match the Stripe sponsor products, which are
// unchanged (stripe/setup.mjs).
export const sponsorTiers = [
  { id: 'community', name: 'Community', price: 250 },
  { id: 'event', name: 'Event', price: 500 },
  { id: 'presenting', name: 'Presenting', price: 1000 },
  { id: 'founding', name: 'Founding', price: 2500 },
] as const;

// Spec 9.1 comparison table: one row per benefit, one cell per tier above.
export const sponsorBenefits: { benefit: string; cells: [string, string, string, string] }[] = [
  { benefit: 'Logo on the experience page', cells: ['Yes', 'Yes', 'Premium placement', 'Year-round'] },
  { benefit: 'Social recognition', cells: ['One mention', 'Featured post', 'Dedicated spotlight', 'Ongoing, on an agreed schedule'] },
  { benefit: 'Tickets', cells: ['Up to 1', '2 general admission', '4 in total', 'Set in the agreement'] },
  { benefit: 'On-site presence', cells: ['Giveaway item', 'Display table', 'Premium placement', 'Priority across year-one experiences'] },
  { benefit: 'On the night', cells: ['Thank-you', 'Introduction during the welcome', 'Welcome of up to 2 minutes', 'Recognised as a launch partner'] },
  { benefit: 'Email inclusion', cells: ['—', 'Mention in the follow-up', 'Before and after the experience', 'Reasonable recurring inclusion'] },
  { benefit: 'Category priority', cells: ['—', '—', 'First option on the next experience', 'First renewal conversation'] },
  { benefit: 'Custom activation', cells: ['—', 'Optional add-on', 'Planning conversation included', 'Custom annual plan'] },
];

export const sponsorInterest: Option[] = [
  ...sponsorTiers.map((t) => ({
    value: t.id,
    label: `${t.name} sponsor – $${t.price.toLocaleString('en-US')}`,
  })),
  { value: 'venue', label: 'Venue partnership' },
  { value: 'in-kind', label: 'In-kind partnership' },
  { value: 'custom', label: 'Something custom, or not sure yet' },
];

export const sponsorScope: Option[] = [
  { value: 'event', label: 'One experience' },
  { value: 'annual', label: 'The whole year' },
  { value: 'unsure', label: 'Not sure yet' },
];

export const sponsorBudget: Option[] = [
  { value: 'under-250', label: 'Under $250' },
  { value: '250-500', label: '$250 – $500' },
  { value: '500-1000', label: '$500 – $1,000' },
  { value: '1000-2500', label: '$1,000 – $2,500' },
  { value: '2500-plus', label: '$2,500 or more' },
  { value: 'unsure', label: 'Not sure yet' },
];

export const industries: Option[] = [
  { value: 'venue-hospitality', label: 'Venue or hospitality' },
  { value: 'food-drink', label: 'Food and drink' },
  { value: 'automotive', label: 'Automotive' },
  { value: 'health-wellness', label: 'Health and wellness' },
  { value: 'retail-brand', label: 'Retail or consumer brand' },
  { value: 'real-estate', label: 'Real estate' },
  { value: 'financial', label: 'Financial services' },
  { value: 'professional', label: 'Professional services' },
  { value: 'other', label: 'Something else' },
];

export const contactMethods: Option[] = [
  { value: 'email', label: 'Email' },
  { value: 'phone', label: 'Phone call' },
  { value: 'text', label: 'Text message' },
];

// Consent wording is versioned: the database stores the version with every
// consent, so we can always show what someone agreed to. Every consent label
// on the site is built from this one object. If any wording here changes,
// change `version` too (tests/unit/consent.test.mjs checks).
export const consentText = {
  version: '2026-12-08',
  email: 'Email me invitations and club news. I can unsubscribe any time.',
  // "I’ve read the [privacy policy] and agree to be contacted about <about>."
  privacy: { lead: 'I’ve read the', link: 'privacy policy', tail: 'and agree to be contacted about' },
  privacyAbout: {
    membership: 'my application',
    contact: 'my message',
    rsvp: 'this experience',
    sponsor: 'this inquiry',
  },
  // "I’ve read the [community standards] and will follow them."
  standards: { lead: 'I’ve read the', link: 'community standards', tail: 'and will follow them.' },
};
