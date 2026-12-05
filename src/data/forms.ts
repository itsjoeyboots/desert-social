// Options shared by the forms. The database validates against the same lists
// (supabase/setup.sql, submit_form): keep the two in step.

export const interests = [
  'Automotive gatherings',
  'Social events',
  'Business networking',
  'Private gatherings',
  'Collaborations',
];

export const partnerTypes = [
  'Venue',
  'Automotive business',
  'Local business',
  'Brand',
  'Sponsor',
  'Individual',
  'Something else',
];

export const contactTopics = ['General question', 'Membership', 'Press', 'Something else'];

export const partySizes = ['1', '2', '3', '4'];

// Sponsor packages, shown on the Partners page and offered in the partner form.
export const sponsorPackages = [
  {
    id: 'community',
    name: 'Community Sponsor',
    price: 250,
    includes: [
      'Logo on event signage',
      'Logo on the registration page',
      'One social media mention',
      'Promotional item in the giveaway area',
      'Recognition during the sponsor thank-you',
    ],
  },
  {
    id: 'event',
    name: 'Event Sponsor',
    price: 500,
    includes: [
      'Everything in Community',
      'Sponsor table or display area',
      'Two event tickets',
      'Featured social media post',
      'Logo on event graphics',
      'Mention in the attendee follow-up email',
      'Business introduction during the welcome',
    ],
  },
  {
    id: 'presenting',
    name: 'Presenting Sponsor',
    price: 1000,
    includes: [
      'Everything in Event',
      '“Presented by” branding',
      'Premium logo placement on marketing',
      'Four event tickets',
      'Opportunity to provide a welcome gift',
      'Dedicated sponsor spotlight post',
      'Two-minute welcome message',
      'First right of refusal for future events',
    ],
  },
  {
    id: 'founding',
    name: 'Founding Sponsor',
    price: 2500,
    includes: [
      'Recognition at every year-one event',
      'Logo on founding member materials',
      'Four VIP tickets to every event',
      'Featured website placement',
      'Ongoing social media recognition',
      'First annual renewal option',
      'Recognition as launch partner',
    ],
  },
];

// The partner form's package choice. Must match allowed_packages in supabase/v2.sql.
export const packageChoices = [
  ...sponsorPackages.map((p) => `${p.name} – $${p.price.toLocaleString('en-US')}`),
  'Not sure yet',
  'Not a sponsorship',
];
