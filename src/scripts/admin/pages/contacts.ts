import { boot, type Me } from '../guard';
import { rpc } from '../client';
import { $, h, when, money, label, say, act, chip, mailto, exportControl } from '../ui';

interface Row {
  id: string;
  email: string;
  name: string | null;
  city: string | null;
  source: string | null;
  email_opt_in: boolean;
  suppressed: boolean;
  tags: string[];
  last_activity_at: string;
}
interface Lookups {
  tags: { slug: string; name: string; system: boolean; count: number }[];
  interests: { slug: string; name: string }[];
  sources: string[];
}

const PAGE = 50;
const filters = $('[data-filters]') as HTMLFormElement;
const listView = $('[data-list]');
const detailView = $('[data-detail]');
const selected = new Set<string>();
let lookups: Lookups;
let page = 0;
let total = 0;
let me: Me;

function params(): URLSearchParams {
  return new URLSearchParams(location.search);
}

function fillSelect(name: string, items: { value: string; text: string }[]): void {
  const sel = filters.elements.namedItem(name) as HTMLSelectElement;
  for (const i of items) sel.append(h('option', { value: i.value }, i.text));
}

function tagOptions(sel: HTMLSelectElement): void {
  sel.replaceChildren(...lookups.tags.map((t) => h('option', { value: t.slug }, `${t.name} (${t.count})`)));
}

async function loadLookups(): Promise<void> {
  lookups = await rpc<Lookups>('admin_lookups');
}

function fromUrl(): void {
  const p = params();
  for (const k of ['q', 'tag', 'interest', 'source', 'consent']) {
    const el = filters.elements.namedItem(k) as HTMLInputElement | HTMLSelectElement;
    el.value = p.get(k) ?? '';
  }
  page = Math.max(0, Number(p.get('page') ?? 0) || 0);
}

function filterArgs(): Record<string, unknown> {
  const f = new FormData(filters);
  const out: Record<string, unknown> = {};
  for (const k of ['q', 'tag', 'interest', 'source', 'consent']) {
    const v = String(f.get(k) ?? '').trim();
    if (v) out[k] = v;
  }
  return out;
}

function updateBulk(): void {
  $('[data-bulk]').hidden = selected.size === 0;
  $('[data-selected]').textContent = `${selected.size} selected`;
}

async function loadList(): Promise<void> {
  const count = $('[data-count]');
  say(count, 'Loading…');
  const out = await rpc<{ total: number; rows: Row[] }>('admin_contacts', { ...filterArgs(), lim: PAGE, off: page * PAGE });
  total = out.total;
  const from = total ? page * PAGE + 1 : 0;
  say(count, `${total} ${total === 1 ? 'person' : 'people'}${total > PAGE ? ` · showing ${from}–${Math.min(total, from + PAGE - 1)}` : ''}`);
  ($('[data-prev]') as HTMLButtonElement).disabled = page === 0;
  ($('[data-next]') as HTMLButtonElement).disabled = (page + 1) * PAGE >= total;
  ($('[data-all]') as HTMLInputElement).checked = false;
  const body = $('[data-rows]');
  body.replaceChildren(
    ...out.rows.map((r) => {
      const box = h('input', { type: 'checkbox', 'aria-label': `Select ${r.name ?? r.email}` });
      box.checked = selected.has(r.id);
      box.addEventListener('change', () => {
        box.checked ? selected.add(r.id) : selected.delete(r.id);
        updateBulk();
      });
      return h(
        'tr',
        { 'data-id': r.id },
        h('td', {}, box),
        h('td', {}, h('a', { href: `?id=${r.id}`, 'data-open': r.id }, r.name ?? '(no name)')),
        h('td', {}, r.email),
        h('td', {}, r.city ?? ''),
        h('td', {}, ...r.tags.map((t) => chip(t))),
        h('td', {}, r.suppressed ? chip('suppressed', 'warn') : r.email_opt_in ? chip('opted in', 'ok') : ''),
        h('td', {}, when(r.last_activity_at, false)),
      );
    }),
  );
  if (!out.rows.length) body.append(h('tr', {}, h('td', { colspan: 7, class: 'adm-empty' }, 'Nobody matches.')));
}

function search(push = true): void {
  if (push) {
    const p = new URLSearchParams(filterArgs() as Record<string, string>);
    if (page) p.set('page', String(page));
    history.pushState(null, '', `?${p}`);
  }
  void loadList();
}

// ── one person ───────────────────────────────────────────────────────────

const STAFF_ACTIONS: Record<string, string> = {
  'tag.add': 'Tag added',
  'tag.remove': 'Tag removed',
  'registration.check_in': 'Checked in',
  'registration.undo_check_in': 'Check-in undone',
  'registration.invited': 'Invited',
  'registration.declined': 'Request declined',
  'registration.cancelled': 'Request cancelled',
  'registration.requested': 'Request reopened',
  'sponsor_lead.update': 'Partner lead updated',
  'inquiry.replied': 'Message marked replied',
  'inquiry.closed': 'Message closed',
  'inquiry.new': 'Message reopened',
  'contact.unsubscribe': 'Unsubscribed from club news',
};

const EMAILS: Record<string, string> = {
  waitlist_welcome: 'welcome to the list',
  application_received: 'application received',
  application_approved: 'application approved',
  application_declined: 'application declined',
  sponsor_received: 'partner inquiry received',
  request_invited: 'invitation to book',
  ticket_confirmed: 'ticket confirmation',
  membership_welcome: 'membership welcome',
  event_reminder: 'reminder the day before',
  event_thanks: 'thank-you the day after',
  broadcast: 'club news',
};

function describe(t: any): [string, string] {
  const d = t.detail ?? {};
  switch (t.kind) {
    case 'form':
      return [`Form: ${label(t.title)}`, [d.source, d.page].filter(Boolean).join(' · ')];
    case 'application':
      return ['Membership application', label(d.status)];
    case 'registration':
      return [t.title, `${label(d.kind)}${d.tier ? ` (${d.tier.toUpperCase()})` : ''} · ${label(d.status)} · party of ${d.party_size}${d.checked_in_at ? ` · checked in ${when(d.checked_in_at)}` : ''}`];
    case 'payment':
      return [`Payment: ${label(t.title)}`, `${money(d.amount_cents)} · ${label(d.status)}`];
    case 'membership':
      return [`Membership: ${label(t.title)}`, `${label(d.status)}${d.current_period_end ? ` · until ${when(d.current_period_end, false)}` : ''}`];
    case 'sponsor_lead':
      return [`Partner lead: ${t.title}`, label(d.stage)];
    case 'inquiry':
      return [`Message: ${label(t.title)}`, `${label(d.status)} · “${d.message ?? ''}”`];
    case 'consent':
      return [`${label(t.title)} consent ${d.granted ? 'given' : 'withdrawn'}`, `Wording of ${d.version}${d.source ? ` · ${d.source}` : ''}`];
    case 'email':
      return [`Email: ${EMAILS[t.title] ?? label(t.title)}`, [label(d.status), d.subject].filter(Boolean).join(' · ')];
    case 'staff': {
      const { by, ...rest } = d;
      const extra = Object.entries(rest)
        .filter(([k]) => !k.endsWith('_id'))
        .map(([k, v]) => `${k}: ${v}`)
        .join(' · ');
      return [`${STAFF_ACTIONS[t.title] ?? label(t.title.replace('.', ' '))} by ${by ?? 'system'}`, extra];
    }
    default:
      return [label(t.kind), ''];
  }
}

async function openPerson(id: string): Promise<void> {
  listView.hidden = true;
  detailView.hidden = false;
  detailView.replaceChildren(h('p', { class: 'adm-loading', role: 'status' }, 'Loading…'));
  let p: any;
  try {
    p = await rpc('admin_contact', { contact_id: id });
  } catch (e) {
    detailView.replaceChildren(h('p', { class: 'adm-status', 'data-tone': 'error' }, e instanceof Error ? e.message : 'Not found.'));
    return;
  }
  const c = p.contact;
  const status = h('span', { class: 'adm-status', role: 'status' });
  const tagSel = h('select', { 'aria-label': 'Tag to add' });
  tagOptions(tagSel);
  const addBtn = h('button', { class: 'adm-btn adm-btn--ghost', type: 'button' }, 'Add tag');
  addBtn.addEventListener('click', () =>
    act(addBtn, status, async () => {
      await rpc('admin_tag', { contact_ids: [c.id], tag: tagSel.value, assign: true });
      await openPerson(c.id);
    }),
  );
  const tags = p.tags.map((t: any) => {
    const x = h('button', { class: 'adm-link', type: 'button', 'aria-label': `Remove tag ${t.name}` }, '×');
    x.addEventListener('click', () =>
      act(x, status, async () => {
        await rpc('admin_tag', { contact_ids: [c.id], tag: t.slug, assign: false });
        await openPerson(c.id);
      }),
    );
    return h('span', { class: 'adm-chip' }, `${t.name} `, x);
  });

  // They asked us (by email or in person) to stop club news.
  let unsubBtn: HTMLElement | null = null;
  if (c.email_opt_in && !p.suppressed) {
    unsubBtn = h('button', { class: 'adm-link', type: 'button' }, 'Unsubscribe them');
    unsubBtn.addEventListener('click', () => {
      if (!confirm(`Stop club news to ${c.email}? Confirmations about things they book still go.`)) return;
      void act(unsubBtn as HTMLButtonElement, status, async () => {
        await rpc('admin_unsubscribe', { contact_id: c.id });
        await openPerson(c.id);
      });
    });
  }
  const field = (k: string, v: unknown) => (v ? [h('dt', {}, k), h('dd', {}, String(v))] : []);
  detailView.replaceChildren(
    h('p', {}, h('a', { href: location.pathname, 'data-back': '' }, '← All people')),
    h('h2', {}, c.name ?? c.email),
    h(
      'div',
      { class: 'adm-two' },
      h(
        'div',
        {},
        h(
          'dl',
          { class: 'adm-dl' },
          h('dt', {}, 'Email'),
          h('dd', {}, h('a', { href: mailto(c.email, '', '') }, c.email)),
          ...field('Phone', c.phone),
          ...field('City', c.city),
          ...field('Work', [c.occupation, c.company_name].filter(Boolean).join(', ')),
          ...field('Instagram', c.instagram),
          ...field('First came from', c.source),
          h('dt', {}, 'Club news'),
          h('dd', {}, p.suppressed ? `No: ${p.suppressed}` : c.email_opt_in ? `Yes, since ${when(c.email_opt_in_at, false)} ` : 'Not opted in', unsubBtn ?? ''),
          ...field('Interests', p.interests.join(', ')),
          h('dt', {}, 'First seen'),
          h('dd', {}, when(c.first_seen_at)),
        ),
        h('h3', {}, 'Tags'),
        h('p', {}, ...(tags.length ? tags : [h('span', { class: 'adm-muted' }, 'No tags yet.')])),
        h('div', { class: 'adm-actions' }, tagSel, addBtn, status),
      ),
      h(
        'div',
        {},
        h('h3', {}, 'Timeline'),
        p.timeline.length
          ? h(
              'ol',
              { class: 'adm-timeline' },
              ...p.timeline.map((t: any) => {
                const [title, text] = describe(t);
                return h('li', {}, h('time', { datetime: t.at }, when(t.at)), h('strong', {}, title), text ? h('div', { class: 'adm-muted' }, text) : null);
              }),
            )
          : h('p', { class: 'adm-empty' }, 'Nothing yet.'),
      ),
    ),
    h('p', { class: 'adm-muted' }, 'Opening a record is noted in the audit log.'),
  );
  (detailView.querySelector('h2') as HTMLElement).tabIndex = -1;
  (detailView.querySelector('h2') as HTMLElement).focus();
}

function route(): void {
  const id = params().get('id');
  if (id) {
    void openPerson(id);
  } else {
    detailView.hidden = true;
    listView.hidden = false;
    fromUrl();
    void loadList();
  }
}

void boot(['owner', 'admin', 'crm_manager']).then(async (who) => {
  me = who;
  await loadLookups();
  fillSelect('tag', lookups.tags.map((t) => ({ value: t.slug, text: t.name })));
  fillSelect('interest', lookups.interests.map((i) => ({ value: i.slug, text: i.name })));
  fillSelect('source', lookups.sources.map((s) => ({ value: s, text: label(s) })));
  tagOptions($('[data-bulk-tag]') as HTMLSelectElement);

  if (me.role === 'owner' || me.role === 'admin') {
    $('[data-export]').append(
      exportControl('contacts', 'Export everyone (CSV)'),
      exportControl('marketing', 'Export the email list (opted in only)'),
    );
  }

  filters.addEventListener('submit', (e) => {
    e.preventDefault();
    page = 0;
    search();
  });
  $('[data-prev]').addEventListener('click', () => {
    page = Math.max(0, page - 1);
    search();
  });
  $('[data-next]').addEventListener('click', () => {
    page += 1;
    search();
  });
  $('[data-all]').addEventListener('change', (e) => {
    const on = (e.target as HTMLInputElement).checked;
    document.querySelectorAll<HTMLTableRowElement>('[data-rows] tr[data-id]').forEach((tr) => {
      const box = tr.querySelector('input') as HTMLInputElement;
      box.checked = on;
      on ? selected.add(tr.dataset.id!) : selected.delete(tr.dataset.id!);
    });
    updateBulk();
  });
  document.addEventListener('click', (e) => {
    const a = (e.target as HTMLElement).closest<HTMLAnchorElement>('a[data-open], a[data-back]');
    if (!a || e.metaKey || e.ctrlKey) return;
    e.preventDefault();
    history.pushState(null, '', a.dataset.open ? `?id=${a.dataset.open}` : location.pathname);
    route();
  });
  addEventListener('popstate', route);

  const bulkStatus = $('[data-bulk-status]');
  const bulkTag = $('[data-bulk-tag]') as HTMLSelectElement;
  const bulk = (assign: boolean) => async (e: Event) => {
    const n = await act(e.currentTarget as HTMLButtonElement, bulkStatus, () =>
      rpc<number>('admin_tag', { contact_ids: [...selected], tag: bulkTag.value, assign }),
    );
    if (n === undefined) return;
    say(bulkStatus, `${n} ${n === 1 ? 'person' : 'people'} ${assign ? 'tagged' : 'untagged'}.`, 'ok');
    await loadLookups();
    tagOptions(bulkTag);
    await loadList();
  };
  $('[data-bulk-add]').addEventListener('click', bulk(true));
  $('[data-bulk-remove]').addEventListener('click', bulk(false));
  $('[data-new-tag]').addEventListener('click', async () => {
    const name = prompt('Name of the new tag (for example “Rooftop regulars”):')?.trim();
    if (!name) return;
    const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);
    const made = await act(null, bulkStatus, () => rpc('admin_create_tag', { slug, name }));
    if (!made) return;
    await loadLookups();
    tagOptions(bulkTag);
    bulkTag.value = slug;
    say(bulkStatus, `Tag “${name}” created. Choose Add tag to apply it.`, 'ok');
  });

  route();
});
