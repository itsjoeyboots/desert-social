// Desert Social: email a sponsor a Stripe invoice for their package.
//
//   STRIPE_API_KEY=rk_... node stripe/invoice-sponsor.mjs <email> "<business name>" <package>
//   e.g. node stripe/invoice-sponsor.mjs owner@example.com "Example Coffee Co" event
//
// Packages: community ($250), event ($500), presenting ($1,000), founding ($2,500).
// Run stripe/setup.mjs once first. Stripe emails the invoice with a pay button
// (card or bank), due in 14 days, and sends reminders and the receipt itself.
// The invoice shows up in the dashboard under Invoices.

import { fileURLToPath } from 'node:url';
import { stripe, listAll, catalog } from './setup.mjs';

const DAYS_TO_PAY = 14;

export async function invoiceSponsor(email, business, pkg, { send = true } = {}) {
  const item = catalog.find((c) => c.key === `sponsor-${pkg}`);
  if (!item) throw new Error(`Unknown package "${pkg}". Use community, event, presenting or founding.`);

  const product = (await listAll('products')).find((p) => p.metadata?.ds_key === item.key);
  if (!product) throw new Error('Sponsor packages are missing in Stripe. Run node stripe/setup.mjs first.');
  const price = (await listAll('prices', { product: product.id, active: true }))[0];

  // Reuse the customer if this email has been invoiced before.
  const existing = await stripe('GET', 'customers', { email, limit: 1 });
  const customer = existing.data[0] ?? (await stripe('POST', 'customers', { email, name: business }));

  const invoice = await stripe('POST', 'invoices', {
    customer: customer.id,
    collection_method: 'send_invoice',
    days_until_due: DAYS_TO_PAY,
    description: `Thank you for sponsoring Desert Social. Package: ${item.name}.`,
    auto_advance: true,
    metadata: { ds_key: item.key },
  });
  await stripe('POST', 'invoiceitems', { customer: customer.id, invoice: invoice.id, pricing: { price: price.id } });
  const finalized = await stripe('POST', `invoices/${invoice.id}/finalize`);
  return send ? stripe('POST', `invoices/${invoice.id}/send`) : finalized;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [email, business, pkg] = process.argv.slice(2);
  if (!email || !business || !pkg) {
    console.error('Usage: node stripe/invoice-sponsor.mjs <email> "<business name>" <community|event|presenting|founding>');
    process.exit(1);
  }
  invoiceSponsor(email, business, pkg)
    .then((inv) => {
      console.log(`Invoice ${inv.number} for $${(inv.amount_due / 100).toLocaleString()} sent to ${email} (${inv.status}).`);
      console.log(`Pay page: ${inv.hosted_invoice_url}`);
    })
    .catch((e) => {
      console.error(e.message);
      process.exit(1);
    });
}
