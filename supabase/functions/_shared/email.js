// The club's emails: one plain layout, one function per template.
// Every value from the database is escaped before it goes into HTML.
// Plain JS (no Deno or Node APIs) so the Node tests render the same code.
//
// render(job, settings, links) → { subject, html, text, headers }
//   job       from email_claim(): { template, kind, to, data }
//   settings  { from, reply_to, site_url, postal_address }
//   links     { preferences, oneClick }: the person's own unsubscribe URLs
//             (preferences without a token for a test sent to the team)

const esc = (v) =>
  String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

const money = (cents) => `$${(Number(cents) / 100).toFixed(Number(cents) % 100 ? 2 : 0)}`;

const hi = (d) => (d.first_name ? `Hi ${d.first_name},` : 'Hi,');

// Event details as label/value rows, only the ones we have.
function eventRows(ev = {}, extra = []) {
  return [
    ['When', ev.when ?? 'Date to be announced'],
    ['Where', ev.venue ? [ev.venue, ev.area].filter(Boolean).join(' · ') : ev.area ? `${ev.area} (we’ll email the exact address before the night)` : null],
    ...extra,
    ['Age', ev.age],
    ['Accessibility', ev.accessibility],
  ].filter(([, v]) => v);
}

// Blocks: { p }, { rows: [[label, value]] }, { button: { label, url } }, { note }
const TEMPLATES = {
  waitlist_welcome: (d, s) => ({
    subject: 'You’re on the list',
    blocks: [
      { p: hi(d) },
      { p: 'Thanks for joining the Desert Social Club list. We’ll email you when there’s something worth knowing about: new experiences, invitations and club news. No noise.' },
      { p: 'If you’d like to be part of the founding group, you can apply for membership any time.' },
      { button: { label: 'About membership', url: `${s.site_url}/membership/` } },
    ],
  }),

  application_received: (d) => ({
    subject: 'We’ve got your application',
    blocks: [
      { p: hi(d) },
      { p: 'Thanks for applying to Desert Social Club. A person reads every application, and we’ll email you as soon as we’ve had a look.' },
      { p: 'If you think of anything you’d like to add, just reply to this email.' },
    ],
  }),

  application_approved: (d, s) => ({
    subject: 'You’re in: welcome to Desert Social Club',
    blocks: [
      { p: hi(d) },
      { p: 'Good news: your membership application has been approved. We’d love to have you.' },
      { p: 'To finish joining, set up your membership here. It takes a minute and payment is handled securely by Stripe.' },
      d.membership_link ? { button: { label: 'Become a member', url: d.membership_link } } : { p: `Reply to this email and we’ll send you the link.` },
      { p: 'Questions first? Just reply.' },
    ],
  }),

  application_declined: (d, s) => ({
    subject: 'About your Desert Social Club application',
    blocks: [
      { p: hi(d) },
      { p: 'Thank you for applying to Desert Social Club and for telling us about yourself. We’re keeping the founding group small, and we can’t offer you a place right now.' },
      { p: 'We hope to see you at one of our open experiences, and you’re welcome to apply again in the future.' },
      { button: { label: 'See experiences', url: `${s.site_url}/experiences/` } },
    ],
  }),

  sponsor_received: (d) => ({
    subject: 'Thanks for reaching out about partnering',
    blocks: [
      { p: hi(d) },
      { p: `Thanks for telling us about ${d.organization || 'your business'}. We read every partner inquiry and will reply by email.` },
      { p: 'If there’s anything you’d like to add in the meantime, just reply to this email.' },
    ],
  }),

  request_invited: (d, s) => ({
    subject: `You’re invited: ${d.event?.title ?? 'a Desert Social Club experience'}`,
    blocks: [
      { p: hi(d) },
      { p: `There’s a place for you at ${d.event?.title ?? 'our next experience'}. Places are limited, so book when you’re ready.` },
      { rows: eventRows(d.event, d.party_size > 1 ? [['You asked for', `${d.party_size} places`]] : []) },
      ...(d.links ?? []).map((l) => ({ button: { label: `${l.name} · ${money(l.price_cents)}`, url: l.url } })),
      { note: `Before you book, please read our refund rules: ${s.site_url}/refunds/` },
    ],
  }),

  ticket_confirmed: (d, s) => ({
    subject: `You’re going: ${d.event?.title ?? 'your Desert Social Club experience'}`,
    blocks: [
      { p: hi(d) },
      { p: 'Thanks for booking. Here are your details; keep this email handy.' },
      { rows: eventRows(d.event, [['Ticket', d.ticket]]) },
      ...(d.event?.safety ? [{ p: d.event.safety }] : []),
      { p: 'Your receipt comes separately from Stripe. If plans change, reply to this email.' },
      { note: `Refunds and cancellations: ${s.site_url}/refunds/` },
    ],
  }),

  membership_welcome: (d, s) => ({
    subject: 'Welcome to Desert Social Club',
    blocks: [
      { p: hi(d) },
      { p: 'Your membership is active. Thank you for joining us.' },
      { p: 'We’ll email you invitations to member experiences as they’re announced. To update your payment details or membership, use the member sign-in.' },
      { button: { label: 'Member sign-in', url: `${s.site_url}/sign-in/` } },
    ],
  }),

  event_reminder: (d) => ({
    subject: `See you tomorrow: ${d.event?.title ?? 'Desert Social Club'}`,
    blocks: [
      { p: hi(d) },
      { p: `A quick reminder: ${d.event?.title ?? 'your experience'} is tomorrow.` },
      { rows: eventRows(d.event, [['Ticket', d.ticket]]) },
      ...(d.event?.safety ? [{ p: d.event.safety }] : []),
      { p: 'If you can’t make it after all, reply to let us know.' },
    ],
  }),

  event_thanks: (d) => ({
    subject: `Thanks for coming to ${d.event?.title ?? 'Desert Social Club'}`,
    blocks: [
      { p: hi(d) },
      { p: 'It was good to see you. If you have a minute, reply and tell us what you enjoyed and what we could do better. We read every answer.' },
    ],
  }),

  broadcast: (d) => ({
    subject: `${d.test ? '[Test] ' : ''}${d.subject ?? ''}`,
    blocks: String(d.body ?? '')
      .split(/\n\s*\n/)
      .map((para) => para.trim())
      .filter(Boolean)
      .map((para) => ({ p: para })),
  }),
};

export const TEMPLATE_NAMES = Object.keys(TEMPLATES);

const C = { ink: '#141413', soft: '#4f4a42', faint: '#6f695f', bg: '#efeae1', card: '#ffffff', copper: '#9a5a30', line: '#d9d2c5' };

function blockHtml(b) {
  if (b.p !== undefined)
    return `<p style="margin:0 0 16px;font-size:16px;line-height:1.55;color:${C.ink}">${esc(b.p).replace(/\n/g, '<br>')}</p>`;
  if (b.note !== undefined)
    return `<p style="margin:0 0 16px;font-size:14px;line-height:1.5;color:${C.soft}">${esc(b.note)}</p>`;
  if (b.rows)
    return `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 0 20px;width:100%;border-top:1px solid ${C.line}">${b.rows
      .map(
        ([k, v]) =>
          `<tr><td style="padding:8px 12px 8px 0;font-size:14px;color:${C.faint};vertical-align:top;white-space:nowrap">${esc(k)}</td><td style="padding:8px 0;font-size:15px;color:${C.ink}">${esc(v)}</td></tr>`,
      )
      .join('')}</table>`;
  if (b.button)
    return `<p style="margin:0 0 16px"><a href="${esc(b.button.url)}" style="display:inline-block;background:${C.copper};color:#ffffff;text-decoration:none;font-size:15px;font-weight:600;padding:12px 20px;border-radius:6px">${esc(b.button.label)}</a></p>`;
  return '';
}

function blockText(b) {
  if (b.p !== undefined) return b.p;
  if (b.note !== undefined) return b.note;
  if (b.rows) return b.rows.map(([k, v]) => `${k}: ${v}`).join('\n');
  if (b.button) return `${b.button.label}: ${b.button.url}`;
  return '';
}

/** @returns {{subject: string, html: string, text: string, headers: Record<string,string>}} */
export function render(job, settings, links) {
  const make = TEMPLATES[job.template];
  if (!make) throw new Error(`unknown template ${job.template}`);
  const site = String(settings.site_url ?? 'https://desertsocialaz.com').replace(/\/$/, '');
  const s = { ...settings, site_url: site };
  const { subject, blocks } = make(job.data ?? {}, s);
  if (!subject || !blocks.length) throw new Error(`empty ${job.template} email`);
  const news = job.template === 'broadcast';

  const footer = news
    ? [
        'You’re getting club news because you said yes to it.',
        `Unsubscribe: ${links.preferences}`,
        settings.postal_address ? `Desert Social Club · ${settings.postal_address}` : 'Desert Social Club · [mailing address needed before club news can go out]',
      ]
    : [`Desert Social Club · ${site.replace(/^https?:\/\//, '')}`, `Email preferences: ${links.preferences}`];

  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(subject)}</title></head>
<body style="margin:0;padding:0;background:${C.bg}">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:${C.bg}"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:${C.card};border-radius:10px">
<tr><td style="padding:28px 28px 8px;font-family:Georgia,'Times New Roman',serif;font-size:20px;color:${C.ink}">Desert Social Club</td></tr>
<tr><td style="padding:12px 28px 12px;font-family:Arial,Helvetica,sans-serif">${blocks.map(blockHtml).join('\n')}
<p style="margin:0 0 4px;font-size:16px;color:${C.ink}">Desert Social Club</p></td></tr>
<tr><td style="padding:16px 28px 28px;border-top:1px solid ${C.line};font-family:Arial,Helvetica,sans-serif;font-size:12px;line-height:1.5;color:${C.faint}">
${footer
  .map((line) => esc(line).replace(/(https:\/\/[^\s<]+)/g, (u) => `<a href="${u}" style="color:${C.faint}">${u.replace(/\?t=.*/, '')}</a>`))
  .join('<br>')}
</td></tr></table></td></tr></table></body></html>`;

  const text = [...blocks.map(blockText), 'Desert Social Club', '', '—', ...footer].join('\n\n');

  const headers = news && links.oneClick
    ? { 'List-Unsubscribe': `<${links.oneClick}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' }
    : {};

  return { subject: subject.slice(0, 200), html, text, headers };
}
