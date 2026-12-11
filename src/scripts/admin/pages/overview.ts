import { boot } from '../guard';
import { rpc, adminPath } from '../client';
import { $, h, when, money, label } from '../ui';

interface EventCard {
  id: string;
  slug: string;
  title: string;
  status: string;
  starts_at: string | null;
  capacity: number;
  requests_new: number;
  invited: number;
  tickets: number;
  checked_in: number;
}

function card(title: string, value: string | number, note: string, path?: string): HTMLElement {
  const inner = [h('span', { class: 'adm-card__label' }, title), h('span', { class: 'adm-card__value' }, value), note ? h('span', { class: 'adm-card__note' }, note) : null];
  return path ? h('a', { class: 'adm-card', href: adminPath(path) }, ...inner) : h('div', { class: 'adm-card' }, ...inner);
}

void boot(['owner', 'admin', 'crm_manager', 'event_staff']).then(async () => {
  const o = await rpc<any>('admin_overview');
  const cards = $('[data-cards]');
  if (o.contacts) {
    const apps = o.applications ?? {};
    const waiting = (apps.submitted ?? 0) + (apps.reviewing ?? 0) + (apps.more_info ?? 0);
    const leads = o.sponsor_leads ?? {};
    const open = ['new', 'contacted', 'meeting', 'proposal'].reduce((n, k) => n + (leads[k] ?? 0), 0);
    cards.append(
      card('People', o.contacts.total, `${o.contacts.new_7d} new this week · ${o.contacts.email_opt_in} on the email list`, '/admin/contacts/'),
      card('Waitlist', o.waitlist, 'Tagged waitlist', '/admin/contacts/?tag=waitlist'),
      card('Applications to answer', waiting, `${apps.approved ?? 0} approved · ${apps.declined ?? 0} declined`, '/admin/applications/'),
      card('Active members', o.members_active, 'Founding membership'),
      card('Open partner leads', open, `${leads.won ?? 0} won`, '/admin/partners/'),
      card('New messages', o.inquiries_new, 'From the contact page', '/admin/messages/'),
      card('Paid through Stripe', money(o.paid_cents), 'Tickets and memberships, before refunds'),
    );
    if (o.payments_to_review > 0) {
      cards.append(card('Payments to check', o.payments_to_review, 'Flagged by the Stripe webhook in the last 30 days. The alert email has the details.'));
    }
  } else {
    cards.remove();
  }

  const list = $('[data-events]');
  const events: EventCard[] = o.events ?? [];
  if (!events.length) list.append(h('p', { class: 'adm-empty' }, 'No upcoming experiences.'));
  for (const e of events) {
    list.append(
      h(
        'a',
        { class: 'adm-item adm-card', href: adminPath(`/admin/events/?event=${encodeURIComponent(e.slug)}`) },
        h('div', { class: 'adm-item__head' }, h('h3', {}, e.title), h('span', { class: 'adm-chip' }, label(e.status))),
        h(
          'dl',
          { class: 'adm-dl' },
          h('dt', {}, 'When'),
          h('dd', {}, e.starts_at ? when(e.starts_at) : 'Date to be set'),
          h('dt', {}, 'Places'),
          h('dd', {}, `${e.tickets} paid of ${e.capacity}`),
          h('dt', {}, 'Requests'),
          h('dd', {}, `${e.requests_new} waiting · ${e.invited} invited`),
          h('dt', {}, 'Checked in'),
          h('dd', {}, String(e.checked_in)),
        ),
      ),
    );
  }

  // Last 30 days (migration 009). Counts only, nothing about anyone. Skipped
  // quietly for door staff and before the migration is on the database.
  if (o.contacts) {
    const a = await rpc<any>('admin_analytics').catch(() => null);
    const box = $('[data-analytics]');
    if (a) {
      const n = (k: string): number => Number(a.counts?.[k] ?? 0);
      const pages: { page: string; views: number }[] = a.top_pages ?? [];
      const sources: { source: string; views: number }[] = a.top_sources ?? [];
      box.append(
        h(
          'div',
          { class: 'adm-cards' },
          card('Page views', n('page_viewed'), pages.length ? `Most viewed: ${pages[0].page}` : 'No visits counted yet'),
          card('Waitlist', `${n('waitlist_submitted')} joined`, `${n('waitlist_started')} started the form`),
          card('Applications', `${n('membership_application_submitted')} sent`, `${n('membership_application_started')} started the form`),
          card('Checkouts', `${n('registration_confirmed')} confirmed`, `${n('checkout_started')} went to Stripe · ${n('event_viewed')} experience page views`),
          card('Messages and requests', n('contact_submitted') + n('access_request_submitted') + n('sponsor_inquiry_submitted'),
            `${n('contact_submitted')} messages · ${n('access_request_submitted')} access requests · ${n('sponsor_inquiry_submitted')} partner inquiries`),
        ),
        sources.length ? h('p', { class: 'adm-muted' }, `Top campaign tags: ${sources.map((s) => `${s.source} (${s.views})`).join(', ')}.`) : '',
        h('p', { class: 'adm-muted' }, 'Counted without cookies or visitor ids. Visitors whose browser asks not to be tracked aren’t counted, so these are a floor, not an exact total.'),
      );
      box.hidden = false;
    } else {
      box.remove();
    }
  }

});
