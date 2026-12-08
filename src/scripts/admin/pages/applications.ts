import { boot } from '../guard';
import { rpc, adminPath } from '../client';
import { $, h, when, label, act, chip, mailto, exportControl } from '../ui';

interface App {
  id: string;
  status: string;
  answers: Record<string, unknown>;
  source: string | null;
  decision_reason: string | null;
  internal_notes: string | null;
  reviewed_at: string | null;
  reviewed_by: string | null;
  created_at: string;
  contact: { id: string; email: string; name: string | null; phone: string | null; city: string | null; occupation: string | null; company_name: string | null; instagram: string | null };
}

const tabs: [string, string][] = [
  ['open', 'To answer'],
  ['approved', 'Approved'],
  ['declined', 'Declined'],
  ['all', 'All'],
];
const OPEN = ['submitted', 'reviewing', 'more_info'];
const NEXT: Record<string, [string, string][]> = {
  submitted: [['reviewing', 'Start review'], ['more_info', 'Ask for more'], ['approved', 'Approve'], ['declined', 'Decline']],
  reviewing: [['more_info', 'Ask for more'], ['approved', 'Approve'], ['declined', 'Decline']],
  more_info: [['reviewing', 'Back to review'], ['approved', 'Approve'], ['declined', 'Decline']],
  approved: [['reviewing', 'Reopen']],
  declined: [['reviewing', 'Reopen']],
};
let current = new URLSearchParams(location.search).get('show') ?? 'open';

function first(name: string | null): string {
  return (name ?? '').split(' ')[0] || 'there';
}

function welcome(a: App, link: string): string {
  return mailto(
    a.contact.email,
    'Your Desert Social Club membership',
    `Hi ${first(a.contact.name)},\n\nThank you for applying to Desert Social Club. We’d love to have you as a founding member.\n\nYou can complete your membership here:\n${link}\n\nSee you soon,\nDesert Social Club`,
  );
}

function answers(a: App): HTMLElement {
  const rows = Object.entries(a.answers ?? {}).filter(([, v]) => v !== null && v !== '' && !(Array.isArray(v) && !v.length));
  return h('dl', { class: 'adm-dl' }, ...rows.flatMap(([k, v]) => [h('dt', {}, label(k)), h('dd', {}, Array.isArray(v) ? v.map((x) => label(String(x))).join(', ') : typeof v === 'boolean' ? (v ? 'Yes' : 'No') : String(v))]));
}

function item(a: App): HTMLElement {
  const status = h('span', { class: 'adm-status', role: 'status' });
  const after = h('div', { class: 'adm-actions' });
  const reason = h('textarea', { rows: 2 }) as HTMLTextAreaElement;
  reason.value = a.decision_reason ?? '';
  const notes = h('textarea', { rows: 3 }) as HTMLTextAreaElement;
  notes.value = a.internal_notes ?? '';

  const buttons = (NEXT[a.status] ?? []).map(([to, text]) => {
    const b = h('button', { class: `adm-btn ${to === 'approved' ? '' : 'adm-btn--ghost'}`, type: 'button' }, text);
    b.addEventListener('click', async () => {
      const out = await act(b, status, () =>
        rpc<{ status: string; membership_link: string | null }>('admin_review_application', {
          application_id: a.id,
          status: to,
          reason: reason.value,
          notes: notes.value,
        }),
      );
      if (!out) return;
      a.status = out.status;
      if (out.membership_link) {
        after.replaceChildren(
          h('span', {}, 'Approved. We’ve emailed them the membership link.'),
          h('a', { class: 'adm-btn adm-btn--ghost', href: welcome(a, out.membership_link) }, 'Write to them yourself'),
          h('a', { class: 'adm-link', href: out.membership_link, target: '_blank', rel: 'noopener' }, out.membership_link),
        );
      } else {
        void load();
      }
    });
    return b;
  });
  const save = h('button', { class: 'adm-btn adm-btn--ghost', type: 'button' }, 'Save notes');
  save.addEventListener('click', () => act(save, status, () => rpc('admin_review_application', { application_id: a.id, reason: reason.value, notes: notes.value })));

  const c = a.contact;
  return h(
    'article',
    { class: 'adm-item', id: `app-${a.id}` },
    h(
      'div',
      { class: 'adm-item__head' },
      h('h3', {}, h('a', { href: adminPath(`/admin/contacts/?id=${c.id}`) }, c.name ?? c.email)),
      h('span', {}, chip(label(a.status), a.status === 'approved' ? 'ok' : a.status === 'declined' ? 'warn' : 'accent'), h('span', { class: 'adm-muted' }, ` Applied ${when(a.created_at, false)}`)),
    ),
    h(
      'dl',
      { class: 'adm-dl' },
      h('dt', {}, 'Email'),
      h('dd', {}, h('a', { href: mailto(c.email, 'Your Desert Social Club application', `Hi ${first(c.name)},\n\n`) }, c.email)),
      ...(c.phone ? [h('dt', {}, 'Phone'), h('dd', {}, c.phone)] : []),
      ...(c.city ? [h('dt', {}, 'City'), h('dd', {}, c.city)] : []),
      ...(c.occupation || c.company_name ? [h('dt', {}, 'Work'), h('dd', {}, [c.occupation, c.company_name].filter(Boolean).join(', '))] : []),
      ...(c.instagram ? [h('dt', {}, 'Instagram'), h('dd', {}, c.instagram)] : []),
      ...(a.reviewed_by ? [h('dt', {}, 'Last reviewed'), h('dd', {}, `${when(a.reviewed_at)} by ${a.reviewed_by}`)] : []),
    ),
    answers(a),
    h('label', { class: 'adm-field' }, h('span', {}, 'Reason for the decision (staff only)'), reason),
    h('label', { class: 'adm-field' }, h('span', {}, 'Notes (staff only, left out of exports unless chosen)'), notes),
    h('div', { class: 'adm-actions', style: 'margin-top:0.8rem' }, ...buttons, save, status),
    after,
  );
}

async function load(): Promise<void> {
  const list = $('[data-items]');
  list.replaceChildren(h('p', { class: 'adm-loading', role: 'status' }, 'Loading…'));
  const all = await rpc<App[]>('admin_applications', current === 'open' || current === 'all' ? {} : { status: current });
  const shown = current === 'open' ? all.filter((a) => OPEN.includes(a.status)) : all;
  list.replaceChildren(...(shown.length ? shown.map(item) : [h('p', { class: 'adm-empty' }, 'Nothing here.')]));
}

void boot(['owner', 'admin', 'crm_manager']).then((me) => {
  const bar = $('[data-tabs]');
  for (const [key, text] of tabs) {
    const b = h('button', { type: 'button', 'aria-pressed': String(key === current) }, text);
    b.addEventListener('click', () => {
      current = key;
      bar.querySelectorAll('button').forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
      history.replaceState(null, '', key === 'open' ? location.pathname : `?show=${key}`);
      void load();
    });
    bar.append(b);
  }
  if (me.role === 'owner' || me.role === 'admin') $('[data-export]').append(exportControl('applications', 'Export applications (CSV)', { notes: true }));
  void load();
});
