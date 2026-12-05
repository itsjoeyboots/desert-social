// Events. Each one gets a page at /events/<slug>/ and a card on the home page.
//
// Nothing here is public until `show.event` is true in src/data/site.ts.
// Leave `date` and `venue` as null until they're signed: the page then says
// "Date and venue announced soon" and offers the RSVP list instead of tickets.
// Ticket buttons appear only once a tier has a payment link (src/data/payments.ts).

export interface TicketTier {
  id: 'ga' | 'vip';
  name: string;
  price: number;
  includes: string[];
}

export interface EventItem {
  slug: string;
  title: string;
  kind: string;
  positioning: string;
  summary: string;
  date: string | null; // ISO date, YYYY-MM-DD
  venue: string | null;
  area: string;
  schedule: { time: string; what: string }[];
  tiers: TicketTier[];
}

export const events: EventItem[] = [
  {
    slug: 'sunset-social',
    title: 'Sunset Social',
    kind: 'Our first event',
    positioning: 'Not a networking event. A rooftop evening for ambitious, interesting people.',
    summary:
      'Drinks at golden hour, a DJ, a hosted activity and good introductions. Come for the sunset, stay for the people.',
    date: null,
    venue: null,
    area: 'Gilbert · East Valley',
    schedule: [
      { time: '5:00 pm', what: 'VIP admission opens' },
      { time: '5:30 pm', what: 'General admission opens' },
      { time: '6:00 pm', what: 'Welcome and introduction' },
      { time: '6:15 pm', what: 'Hosted experience' },
      { time: '6:45 pm', what: 'Open social time' },
      { time: '7:30 pm', what: 'Giveaways and announcements' },
      { time: '7:45 pm', what: 'Founding membership launch' },
      { time: '8:00 pm', what: 'Optional after party' },
    ],
    tiers: [
      {
        id: 'ga',
        name: 'General admission',
        price: 39,
        includes: [
          'Private rooftop access',
          'One complimentary drink',
          'Live DJ',
          'Hosted social activity',
          'Professional photography',
          'Giveaways and prizes',
        ],
      },
      {
        id: 'vip',
        name: 'VIP Sunset Experience',
        price: 79,
        includes: [
          'Everything in general admission',
          'Premium welcome cocktail',
          'Exclusive 30-minute pre-event rooftop social',
          'Host-facilitated introductions',
          'Guided range experience with instructor',
          'Priority giveaway entries',
          'Priority access to future limited-capacity events',
          'First opportunity for founding membership',
        ],
      },
    ],
  },
];

export const nextEvent = events[0];

const pretty = new Intl.DateTimeFormat('en-US', {
  weekday: 'long',
  month: 'long',
  day: 'numeric',
  timeZone: 'UTC',
});

export function whenLine(e: EventItem): string {
  return e.date ? pretty.format(new Date(e.date + 'T00:00:00Z')) : 'Date announced soon';
}

export function whereLine(e: EventItem): string {
  return e.venue ? `${e.venue}, ${e.area}` : `${e.area} · venue announced soon`;
}
