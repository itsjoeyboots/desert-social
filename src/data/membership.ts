// The membership offer. Every page that mentions membership reads from here.
// Only list benefits the club can deliver today (spec 7.2). Add more when
// they are real, not before.

export interface Tier {
  id: string;
  name: string;
  open: boolean;
  cap: number; // enforced by the Stripe Payment Link (stripe/setup.mjs)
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
      'For people who want to be part of Desert Social Club from the start: to show up, meet people properly and help shape what comes next.',
    terms: {
      billing: 'Billed once a year.',
      cancel: 'Yes, any time, from the secure Stripe page. Your membership simply won’t renew.',
    },
    benefits: [
      {
        title: 'First to hear, first to reserve',
        detail: 'Members hear about every experience before it’s announced, and can reserve before places open to anyone else.',
      },
      {
        title: 'A say in what’s next',
        detail: 'Founding members help choose where we go, what we do and who we work with.',
      },
      {
        title: 'Member updates',
        detail: 'A short note to members with what’s coming up and what we’ve learned.',
      },
      {
        title: 'Your founding rate',
        detail: 'Your yearly rate stays the same for as long as you remain a member.',
      },
    ],
  },
];

export const founding = tiers[0];

export const usd = (n: number) => '$' + n.toLocaleString('en-US');
