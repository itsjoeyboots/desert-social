import { boot, type Me } from '../guard';
import { rpc, adminPath } from '../client';
import { $, h, when, money, label, act, say, chip, mailto, exportControl } from '../ui';

interface Ticket { code: string; name: string; price_cents: number; capacity: number | null; link: string | null; sold: number }
interface Ev { id: string; slug: string; title: string; status: string; access_type: string; starts_at: string | null; venue_name: string | null; capacity: number; tickets: Ticket[] }
interface Reg {
  id: string; name: string; kind: string; status: string; party_size: number; tier: string | null; vip: boolean; checked_in_at: string | null;
  contact_id?: string; email?: string; phone?: string | null; vip_interest?: boolean; created_at?: string;
}

let me: Me;
let events: Ev[] = [];
let event: Ev | undefined;
let regs: Reg[] = [];

function summary(): void {
  const e = event!;
  $('[data-summary]').replaceChildren(
    h('h2', {}, e.title),
    h(
      'dl',
      { class: 'adm-dl' },
      h('dt', {}, 'When'),
      h('dd', {}, e.starts_at ? when(e.starts_at) : 'Date to be set'),
      h('dt', {}, 'Where'),
      h('dd', {}, e.venue_name ?? 'Venue to be confirmed'),
      h('dt', {}, 'Status'),
      h('dd', {}, label(e.status)),
      h('dt', {}, 'Capacity'),
      h('dd', {}, String(e.capacity)),
      ...e.tickets.flatMap((t) => [h('dt', {}, t.name), h('dd', {}, `${t.sold} sold${t.capacity ? ` of ${t.capacity}` : ''} · ${money(t.price_cents)}`)]),
    ),
  );
}

function door(): void {
  const q = ($('[data-find]') as HTMLInputElement).value.trim().toLowerCase();
  const coming = regs.filter((r) => r.status === 'paid' || r.status === 'invited');
  const shown = coming.filter((r) => !q || r.name.toLowerCase().includes(q));
  const people = coming.reduce((n, r) => n + r.party_size, 0);
  const inside = coming.filter((r) => r.checked_in_at).reduce((n, r) => n + r.party_size, 0);
  say($('[data-door-count]'), `${inside} of ${people} checked in`);
  $('[data-door]').replaceChildren(
    ...shown.map((r) => {
      const b = h('button', { class: `adm-btn adm-btn--big ${r.checked_in_at ? 'adm-btn--ghost' : ''}`, type: 'button' }, r.checked_in_at ? 'Undo' : 'Check in');
      const status = h('span', { class: 'adm-status', role: 'status' });
      b.addEventListener('click', async () => {
        const out = await act(b, status, () => rpc<{ checked_in_at: string | null }>('admin_check_in', { registration_id: r.id, checked_in: !r.checked_in_at }));
        if (!out) return;
        r.checked_in_at = out.checked_in_at;
        door();
      });
      return h(
        'li',
        { 'data-in': String(Boolean(r.checked_in_at)) },
        h(
          'div',
          {},
          h('span', { class: 'adm-door__name' }, r.name, r.vip ? ' ' : '', r.vip ? chip('VIP', 'accent') : ''),
          h('span', { class: 'adm-door__meta' }, `Party of ${r.party_size} · ${r.kind === 'request' ? 'invited' : (r.tier ?? r.kind).toUpperCase()}${r.checked_in_at ? ` · in at ${when(r.checked_in_at)}` : ''}`),
          status,
        ),
        b,
      );
    }),
  );
  if (!shown.length) $('[data-door]').append(h('li', { class: 'adm-empty' }, q ? 'No one by that name.' : 'No one on the list yet.'));
}

function inviteEmail(r: Reg, links: { name: string; price_cents: number; url: string }[]): string {
  const first = r.name.split(' ')[0] || 'there';
  const lines = links.map((l) => `${l.name} (${money(l.price_cents)}): ${l.url}`).join('\n');
  return mailto(r.email ?? '', `You’re invited: ${event!.title}`, `Hi ${first},\n\nYou’re invited to ${event!.title}. Reserve your place here:\n\n${lines}\n\nSee you there,\nDesert Social Club`);
}

function requests(): void {
  const box = document.querySelector<HTMLElement>('[data-requests]');
  if (!box) return;
  const list = regs.filter((r) => r.kind === 'request' && ['requested', 'invited', 'declined'].includes(r.status));
  box.replaceChildren(
    ...list.map((r) => {
      const status = h('span', { class: 'adm-status', role: 'status' });
      const after = h('div', { class: 'adm-actions' });
      const choices: [string, string][] = r.status === 'requested' ? [['invited', 'Invite'], ['declined', 'Decline']] : [['requested', 'Undo']];
      const buttons = choices.map(([to, text]) => {
        const b = h('button', { class: `adm-btn ${to === 'invited' ? '' : 'adm-btn--ghost'}`, type: 'button' }, text);
        b.addEventListener('click', async () => {
          const out = await act(b, status, () => rpc<{ status: string; links: any[] | null }>('admin_set_request', { registration_id: r.id, status: to }));
          if (!out) return;
          r.status = out.status;
          if (out.links?.length) {
            after.replaceChildren(h('span', {}, 'Invited. We’ve emailed them the ticket links.'), h('a', { class: 'adm-btn adm-btn--ghost', href: inviteEmail(r, out.links) }, 'Write to them yourself'));
            door();
          } else {
            requests();
            door();
          }
        });
        return b;
      });
      return h(
        'article',
        { class: 'adm-item' },
        h(
          'div',
          { class: 'adm-item__head' },
          h('h3', {}, h('a', { href: adminPath(`/admin/contacts/?id=${r.contact_id}`) }, r.name)),
          h('span', {}, chip(label(r.status), r.status === 'invited' ? 'ok' : r.status === 'declined' ? 'warn' : 'accent'), r.vip_interest ? chip('wants VIP') : ''),
        ),
        h('p', { class: 'adm-muted' }, `${r.email} · party of ${r.party_size} · asked ${when(r.created_at ?? null, false)}`),
        h('div', { class: 'adm-actions' }, ...buttons, status),
        after,
      );
    }),
  );
  if (!list.length) box.append(h('p', { class: 'adm-empty' }, 'No requests.'));
}

async function load(): Promise<void> {
  event = events.find((e) => e.id === ($('[data-event]') as HTMLSelectElement).value) ?? events[0];
  if (!event) {
    $('[data-summary]').replaceChildren(h('p', { class: 'adm-empty' }, 'No experiences yet.'));
    return;
  }
  summary();
  regs = await rpc<Reg[]>('admin_registrations', { event_id: event.id });
  door();
  requests();
}

void boot(['owner', 'admin', 'crm_manager', 'event_staff']).then(async (who) => {
  me = who;
  events = await rpc<Ev[]>('admin_events');
  const pick = $('[data-event]') as HTMLSelectElement;
  pick.append(...events.map((e) => h('option', { value: e.id }, `${e.title}${e.starts_at ? ` · ${when(e.starts_at, false)}` : ''}`)));
  const want = new URLSearchParams(location.search).get('event');
  const chosen = events.find((e) => e.slug === want) ?? events.find((e) => !['completed', 'cancelled'].includes(e.status)) ?? events[0];
  if (chosen) pick.value = chosen.id;
  $('[data-picker]').hidden = events.length < 2;
  pick.addEventListener('change', () => {
    const e = events.find((x) => x.id === pick.value);
    if (e) history.replaceState(null, '', `?event=${encodeURIComponent(e.slug)}`);
    void load();
  });
  $('[data-find]').addEventListener('input', door);
  if (me.role === 'owner' || me.role === 'admin') {
    $('[data-export]').append(exportControl('registrations', 'Export this experience’s list (CSV)', { args: () => ({ event_id: event?.id }) }));
  }
  await load();
});
