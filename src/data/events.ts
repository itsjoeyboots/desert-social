// Experiences. Each one gets a page at /events/<slug>/ and a card on the home
// and Experiences pages.
//
// Nothing here is public until `show.event` is true in src/data/site.ts.
// Leave `date`, `venue` and the venue-approved fields as null until they're
// signed: the page then says so plainly instead of guessing.
// Reserve buttons appear only once a tier has a payment link (src/data/payments.ts).
// Times are local to `timezone` (Arizona has no daylight saving).

export interface TicketTier {
  id: 'ga' | 'vip';
  name: string;
  price: number;
  capacity: number; // matches the Payment Link cap in Stripe
  includes: string[];
}

export type VenueDisclosure = 'public' | 'after_reservation' | 'after_approval';
export type Access = 'public' | 'request' | 'members';
export type CapacityStatus = 'planning' | 'open' | 'limited' | 'waitlist' | 'full';

export interface EventItem {
  slug: string;
  title: string;
  format: string;
  positioning: string;
  summary: string;
  date: string | null; // YYYY-MM-DD, local
  start: string; // HH:MM, local
  end: string; // HH:MM, local
  timezone: string;
  venue: string | null;
  area: string;
  venueDisclosure: VenueDisclosure;
  access: Access;
  audience: string;
  // Set by the venue (spec 8.4). null = not confirmed yet; never guess.
  ageRequirement: string | null;
  accessibility: string | null; // step-free access, seating, parking: from the venue
  safety: string | null; // venue-approved safety and alcohol rules for the whole evening
  capacityStatus: CapacityStatus;
  schedule: { time: string; what: string }[];
  tiers: TicketTier[];
  // Optional range session (spec 8.4): separate, optional, venue-defined.
  range: {
    offered: boolean;
    when: string | null; // e.g. "7:30 pm, after the social"
    safety: string | null; // venue-approved text, word for word
    eligibility: string | null; // venue-approved age and eligibility rules
  } | null;
}

export const events: EventItem[] = [
  {
    slug: 'sunset-social',
    title: 'Sunset Social',
    format: 'Rooftop social',
    positioning: 'A hosted rooftop evening at golden hour, built around good conversation.',
    summary:
      'Arrive as the light goes gold. A host makes introductions, there’s something to do together, and the evening stays small enough to meet people properly.',
    date: null,
    start: '17:00',
    end: '20:00',
    timezone: 'America/Phoenix',
    venue: null,
    area: 'Gilbert · East Valley',
    venueDisclosure: 'after_reservation',
    access: 'request',
    audience: 'Members and their guests first, then the public',
    ageRequirement: null,
    accessibility: null,
    safety: null,
    capacityStatus: 'planning',
    // Spec 8.3, public part. Setup at 4:30 pm isn't shown.
    schedule: [
      { time: '5:00 pm', what: 'VIP hosted arrival: welcome drink, introductions, sunset photos' },
      { time: '5:30 pm', what: 'General admission arrives; open social' },
      { time: '5:50 pm', what: 'A two-minute welcome and our community standards' },
      { time: '6:00 pm', what: 'Hosted shared activity or a short tasting' },
      { time: '6:30 pm', what: 'Open social, food and drinks' },
      { time: '7:15 pm', what: 'Giveaway and what’s next' },
      { time: '7:30 pm', what: 'Rooftop winds down with the weather; optional indoor after-social' },
    ],
    tiers: [
      {
        id: 'ga',
        name: 'General admission',
        price: 39,
        capacity: 60,
        includes: [
          'Rooftop access',
          'One drink ticket',
          'Music',
          'Hosted social activity',
          'Photography (ask us if you’d rather not be photographed)',
          'Giveaway entry',
        ],
      },
      {
        id: 'vip',
        name: 'VIP Sunset Experience',
        price: 79,
        capacity: 15,
        includes: [
          'Everything in general admission',
          'A 30-minute hosted arrival before general admission',
          'Premium welcome drink',
          'Facilitated small-group introductions',
          'Priority giveaway entry',
          'First choice of times for the optional range session, if the venue offers one',
        ],
      },
    ],
    range: {
      offered: true,
      when: null,
      safety: null,
      eligibility: null,
    },
  },
];

export const nextEvent = events[0];

const dayFormat = new Intl.DateTimeFormat('en-US', {
  weekday: 'long',
  month: 'long',
  day: 'numeric',
  timeZone: 'UTC',
});

function clock(hhmm: string): string {
  const [h, m] = hhmm.split(':').map(Number);
  const suffix = h >= 12 ? 'pm' : 'am';
  const hour = h % 12 || 12;
  return m ? `${hour}:${String(m).padStart(2, '0')} ${suffix}` : `${hour} ${suffix}`;
}

export function whenLine(e: EventItem): string {
  return e.date ? dayFormat.format(new Date(e.date + 'T00:00:00Z')) : 'Date announced soon';
}

export function timeLine(e: EventItem): string {
  return `${clock(e.start)} – ${clock(e.end)}`;
}

export function whereLine(e: EventItem): string {
  if (e.venue && e.venueDisclosure === 'public') return `${e.venue}, ${e.area}`;
  return e.area;
}

export const disclosureLabel: Record<VenueDisclosure, string> = {
  public: 'Venue listed below',
  after_reservation: 'Exact location shared after you reserve',
  after_approval: 'Exact location shared once your request is approved',
};

export const accessLabel: Record<Access, string> = {
  public: 'Open to the public',
  request: 'Request access, then reserve',
  members: 'Members and invited guests',
};

export const capacityLabel: Record<CapacityStatus, string> = {
  planning: 'Limited capacity · places open soon',
  open: 'Limited capacity · places available',
  limited: 'Limited capacity · few places left',
  waitlist: 'Full · waitlist open',
  full: 'Full',
};

export function capacityOf(e: EventItem): number {
  return e.tiers.reduce((sum, t) => sum + t.capacity, 0);
}

// Structured data for search engines (schema.org Event). Only what the page
// itself makes public: nothing at all until the date is set, the venue's name
// only once it is public, and offers only for tiers with a live payment link.
export function eventJsonLd(
  e: EventItem,
  opts: { url: string; image: string; org: { name: string; url: string }; links: Partial<Record<TicketTier['id'], string | null>> },
): Record<string, unknown> | null {
  if (!e.date) return null;
  // Arizona keeps -07:00 all year. Other zones are given as local time only.
  const offset = e.timezone === 'America/Phoenix' ? '-07:00' : '';
  const venuePublic = Boolean(e.venue) && e.venueDisclosure === 'public';
  const offers = e.tiers
    .filter((t) => opts.links[t.id])
    .map((t) => ({
      '@type': 'Offer',
      name: t.name,
      price: t.price.toFixed(2),
      priceCurrency: 'USD',
      url: opts.links[t.id],
      availability:
        e.capacityStatus === 'full' || e.capacityStatus === 'waitlist' ? 'https://schema.org/SoldOut' : 'https://schema.org/InStock',
    }));
  return {
    '@context': 'https://schema.org',
    '@type': 'Event',
    name: e.title,
    description: e.positioning,
    startDate: `${e.date}T${e.start}:00${offset}`,
    endDate: `${e.date}T${e.end}:00${offset}`,
    eventStatus: 'https://schema.org/EventScheduled',
    eventAttendanceMode: 'https://schema.org/OfflineEventAttendanceMode',
    location: {
      '@type': 'Place',
      name: venuePublic ? e.venue : e.area,
      address: { '@type': 'PostalAddress', addressLocality: e.area.split('·')[0].trim(), addressRegion: 'AZ', addressCountry: 'US' },
    },
    image: [opts.image],
    url: opts.url,
    organizer: { '@type': 'Organization', name: opts.org.name, url: opts.org.url },
    ...(offers.length ? { offers } : {}),
  };
}
