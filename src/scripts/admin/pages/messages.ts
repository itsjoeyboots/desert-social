import { boot } from '../guard';
import { rpc, adminPath } from '../client';
import { $, h, when, label, act, chip, mailto } from '../ui';

let current = 'new';

function item(i: any): HTMLElement {
  const status = h('span', { class: 'adm-status', role: 'status' });
  const c = i.contact;
  const moves: [string, string][] = i.status === 'new' ? [['replied', 'Mark replied'], ['closed', 'Close']] : [['new', 'Reopen']];
  const buttons = moves.map(([to, text]) => {
    const b = h('button', { class: 'adm-btn adm-btn--ghost', type: 'button' }, text);
    b.addEventListener('click', async () => {
      if (await act(b, status, () => rpc('admin_update_inquiry', { inquiry_id: i.id, status: to }))) void load();
    });
    return b;
  });
  const reply = mailto(c.email, `Re: ${label(i.topic)}`, `Hi ${(c.name ?? '').split(' ')[0] || 'there'},\n\n\n\n> ${String(i.message).replace(/\n/g, '\n> ')}`);
  return h(
    'article',
    { class: 'adm-item' },
    h(
      'div',
      { class: 'adm-item__head' },
      h('h3', {}, label(i.topic), ' · ', h('a', { href: adminPath(`/admin/contacts/?id=${c.id}`) }, c.name ?? c.email)),
      h('span', {}, chip(label(i.status), i.status === 'new' ? 'accent' : ''), h('span', { class: 'adm-muted' }, ` ${when(i.created_at)}`)),
    ),
    h('p', { style: 'white-space:pre-line' }, i.message),
    h('div', { class: 'adm-actions' }, h('a', { class: 'adm-btn', href: reply }, 'Reply by email'), ...buttons, status),
  );
}

async function load(): Promise<void> {
  const list = $('[data-items]');
  list.replaceChildren(h('p', { class: 'adm-loading', role: 'status' }, 'Loading…'));
  const rows = await rpc<any[]>('admin_inquiries', current === 'all' ? {} : { status: current });
  list.replaceChildren(...(rows.length ? rows.map(item) : [h('p', { class: 'adm-empty' }, 'Nothing here.')]));
}

void boot(['owner', 'admin', 'crm_manager']).then(() => {
  const bar = $('[data-tabs]');
  for (const [key, text] of [['new', 'New'], ['replied', 'Replied'], ['closed', 'Closed'], ['all', 'All']]) {
    const b = h('button', { type: 'button', 'aria-pressed': String(key === current) }, text);
    b.addEventListener('click', () => {
      current = key;
      bar.querySelectorAll('button').forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
      void load();
    });
    bar.append(b);
  }
  void load();
});
