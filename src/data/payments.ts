// Written by stripe/setup.mjs. Re-run it instead of editing by hand.
// TEST mode links. The site only shows live links;
// preview builds (PUBLIC_SHOW_ALL=1) also show test links.
// Payments, receipts and the attendee list live in the Stripe dashboard.

export const payments = {
  livemode: false,
  tickets: {
    ga: 'https://buy.stripe.com/test_14AdRa4nO7PJc5n7Ua4AU00' as string | null, // General admission $39, capped at 60
    vip: 'https://buy.stripe.com/test_eVqdRa2fG6LF4CVa2i4AU01' as string | null, // VIP Sunset Experience $79, capped at 15
  },
  // Emailed to accepted applicants only; never shown on the site.
  membership: 'https://buy.stripe.com/test_aFaaEY07ygmf0mFfmC4AU02' as string | null, // Founding membership $199/year, capped at 50
  // Members manage or cancel their membership here (they sign in with their email).
  portal: 'https://billing.stripe.com/p/login/test_14AdRa4nO7PJc5n7Ua4AU00' as string | null,
};
