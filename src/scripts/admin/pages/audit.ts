import { boot } from '../guard';
import { rpc, adminPath } from '../client';
import { $, h, when, label } from '../ui';

const PAGE = 100;
let oldest: number | null = null;

async function more(): Promise<void> {
  const rows = await rpc<any[]>('admin_audit', { before_id: oldest, lim: PAGE });
  const body = $('[data-rows]');
  for (const r of rows) {
    const record =
      r.entity_type === 'contacts' ? h('a', { href: adminPath(`/admin/contacts/?id=${r.entity_id}`) }, 'person') : `${label(r.entity_type)}${r.entity_id ? ` ${String(r.entity_id).slice(0, 8)}` : ''}`;
    const details = Object.entries(r.metadata ?? {})
      .map(([k, v]) => `${k}: ${typeof v === 'object' ? JSON.stringify(v) : v}`)
      .join(' · ');
    body.append(
      h('tr', {}, h('td', {}, when(r.at)), h('td', {}, r.by, r.role ? h('div', { class: 'adm-muted' }, label(r.role)) : ''), h('td', {}, r.action), h('td', {}, record), h('td', { class: 'adm-muted' }, details)),
    );
  }
  if (rows.length) oldest = rows[rows.length - 1].id;
  ($('[data-more]') as HTMLButtonElement).hidden = rows.length < PAGE;
  if (!body.children.length) body.append(h('tr', {}, h('td', { colspan: 5, class: 'adm-empty' }, 'Nothing logged yet.')));
}

void boot(['owner', 'admin']).then(() => {
  $('[data-more]').addEventListener('click', () => void more());
  void more();
});
