// Written by stripe/setup.mjs. Re-run it instead of editing by hand.
// LIVE mode links. The site only shows live links;
// preview builds (PUBLIC_SHOW_ALL=1) also show test links.
// Payments, receipts and the attendee list live in the Stripe dashboard.

export const payments = {
  livemode: true,
  tickets: {
    ga: 'https://buy.stripe.com/5kQ7sN1IRbRugvpacz8og00' as string | null, // General admission $39, capped at 60
    vip: 'https://buy.stripe.com/5kQdRb3QZ8Fi1AvbgD8og01' as string | null, // VIP Sunset Experience $79, capped at 15
  },
  // Emailed to accepted applicants only; never shown on the site.
  membership: 'https://buy.stripe.com/fZu9AVafng7K5QL5Wj8og02' as string | null, // Founding membership $199/year, capped at 50
  // Members manage or cancel their membership here (they sign in with their email).
  portal: 'https://billing.stripe.com/p/login/5kQ7sN1IRbRugvpacz8og00' as string | null,
};
