import { boot } from '../guard';
import { rpc, adminPath } from '../client';
import { $, h, when, label, act, chip, mailto, exportControl } from '../ui';

const STAGES = ['new', 'contacted', 'meeting', 'proposal', 'won', 'lost', 'closed'];
const OPEN = STAGES.slice(0, 4);
let current = 'open';

function item(s: any): HTMLElement {
  const status = h('span', { class: 'adm-status', role: 'status' });
  const stage = h('select', { 'aria-label': 'Stage' }, ...STAGES.map((x) => h('option', { value: x }, label(x)))) as HTMLSelectElement;
  stage.value = s.stage;
  const next = h('input', { type: 'text', 'aria-label': 'Next step' }) as HTMLInputElement;
  next.value = s.next_action ?? '';
  const nextAt = h('input', { type: 'date', 'aria-label': 'Next step date' }) as HTMLInputElement;
  nextAt.value = s.next_action_at ? new Date(s.next_action_at).toLocaleDateString('en-CA', { timeZone: 'America/Phoenix' }) : '';
  const notes = h('textarea', { rows: 3, 'aria-label': 'Notes' }) as HTMLTextAreaElement;
  notes.value = s.notes ?? '';
  const save = h('button', { class: 'adm-btn', type: 'button' }, 'Save');
  save.addEventListener('click', () =>
    act(save, status, async () => {
      await rpc('admin_update_sponsor_lead', {
        lead_id: s.id,
        patch: {
          stage: stage.value,
          next_action: next.value,
          next_action_at: nextAt.value ? `${nextAt.value}T09:00:00-07:00` : null,
          notes: notes.value,
        },
      });
      s.stage = stage.value;
    }),
  );
  const c = s.contact;
  const facts: [string, unknown][] = [
    ['Contact', c.name],
    ['Industry', s.industry],
    ['Interested in', label(s.tier_interest)],
    ['Budget', s.budget],
    ['Scope', s.scope],
    ['Goals', s.goals],
    ['Website', s.website],
    ['Instagram', s.instagram],
    ['Prefers', s.contact_method],
    ['Phone', c.phone],
  ];
  return h(
    'article',
    { class: 'adm-item' },
    h(
      'div',
      { class: 'adm-item__head' },
      h('h3', {}, s.organization),
      h('span', {}, chip(label(s.stage), s.stage === 'won' ? 'ok' : s.stage === 'lost' ? 'warn' : 'accent'), h('span', { class: 'adm-muted' }, ` Since ${when(s.created_at, false)}`)),
    ),
    h(
      'dl',
      { class: 'adm-dl' },
      h('dt', {}, 'Email'),
      h('dd', {}, h('a', { href: mailto(c.email, `Desert Social Club × ${s.organization}`, `Hi ${(c.name ?? '').split(' ')[0] || 'there'},\n\n`) }, c.email), ' · ', h('a', { href: adminPath(`/admin/contacts/?id=${c.id}`) }, 'timeline')),
      ...facts.filter(([, v]) => v && v !== '—').flatMap(([k, v]) => [h('dt', {}, k), h('dd', {}, String(v))]),
    ),
    h(
      'div',
      { class: 'adm-filters' },
      h('label', { class: 'adm-field' }, h('span', {}, 'Stage'), stage),
      h('label', { class: 'adm-field', style: 'flex:1 1 14rem' }, h('span', {}, 'Next step'), next),
      h('label', { class: 'adm-field' }, h('span', {}, 'By'), nextAt),
    ),
    h('label', { class: 'adm-field' }, h('span', {}, 'Notes (staff only)'), notes),
    h('div', { class: 'adm-actions', style: 'margin-top:0.8rem' }, save, status),
  );
}

async function load(): Promise<void> {
  const list = $('[data-items]');
  list.replaceChildren(h('p', { class: 'adm-loading', role: 'status' }, 'Loading…'));
  const all = await rpc<any[]>('admin_sponsor_leads');
  const shown = current === 'open' ? all.filter((s) => OPEN.includes(s.stage)) : current === 'all' ? all : all.filter((s) => s.stage === current);
  list.replaceChildren(...(shown.length ? shown.map(item) : [h('p', { class: 'adm-empty' }, 'Nothing here.')]));
}

void boot(['owner', 'admin', 'crm_manager']).then((me) => {
  const bar = $('[data-tabs]');
  for (const [key, text] of [['open', 'Open'], ['won', 'Won'], ['lost', 'Lost'], ['all', 'All']]) {
    const b = h('button', { type: 'button', 'aria-pressed': String(key === current) }, text);
    b.addEventListener('click', () => {
      current = key;
      bar.querySelectorAll('button').forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
      void load();
    });
    bar.append(b);
  }
  if (me.role === 'owner' || me.role === 'admin') $('[data-export]').append(exportControl('sponsors', 'Export partners (CSV)', { notes: true }));
  void load();
});
