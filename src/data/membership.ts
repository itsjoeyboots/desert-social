// The membership offer. Every page that mentions membership reads from here.
// To add a tier later, add another object to `tiers`: the layouts loop.

export interface Tier {
  id: string;
  name: string;
  open: boolean;
  cap: number;
  capWords: string;
  yearly: number;
  summary: string;
  terms: { billing: string; cancel: string };
  benefits: { title: string; detail: string }[];
}

export const tiers: Tier[] = [
  {
    id: 'founding',
    name: 'Founding',
    open: true,
    cap: 50,
    capWords: 'Fifty',
    yearly: 199,
    summary:
      'One membership, open to the first fifty. Founding members are here from the start and get first claim on everything that follows.',
    terms: {
      billing: 'Billed once a year.',
      cancel: 'Yes, anytime. Cancel and your membership won’t renew next year.',
    },
    benefits: [
      { title: 'Discounted event pricing', detail: 'Members pay less for every Desert Social event.' },
      { title: 'Early registration', detail: 'Tickets open to members before anyone else.' },
      { title: 'Member-only events', detail: 'Evenings that aren’t open to the public.' },
      { title: 'Private member community', detail: 'A members-only space to stay in touch between events.' },
      { title: 'Guest pricing', detail: 'Bring someone along at the member rate.' },
      { title: 'Future venue priority', detail: 'First access to new venues and spaces as they open.' },
    ],
  },
];

export const founding = tiers[0];

export const usd = (n: number) => '$' + n.toLocaleString('en-US');
