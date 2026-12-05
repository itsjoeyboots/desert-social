// Stripe Payment Links. Paste each link's URL here (https://buy.stripe.com/…).
// A ticket button only appears on the site once its link is set.
// Payments, receipts and the attendee list live in the Stripe dashboard.

export const payments = {
  tickets: {
    ga: null as string | null, // General admission $39, capped at 60
    vip: null as string | null, // VIP Sunset Experience $79, capped at 15
  },
  // Sent by email after acceptance or a sponsor conversation; never shown on the site.
  membership: null as string | null, // Founding membership $199/year
  sponsors: {
    community: null as string | null, // $250
    event: null as string | null, // $500
    presenting: null as string | null, // $1,000
    founding: null as string | null, // $2,500
  },
};
