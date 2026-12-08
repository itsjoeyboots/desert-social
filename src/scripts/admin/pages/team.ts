import { boot, type Me } from '../guard';
import { rpc } from '../client';
import { $, h, when, act } from '../ui';

const ROLES: [string, string][] = [
  ['owner', 'Owner'],
  ['admin', 'Admin'],
  ['crm_manager', 'CRM manager'],
  ['event_staff', 'Event staff'],
];
let me: Me;

async function load(): Promise<void> {
  const staff = await rpc<any[]>('admin_staff');
  $('[data-rows]').replaceChildren(
    ...staff.map((s) => {
      const status = h('span', { class: 'adm-status', role: 'status' });
      const role = h('select', { 'aria-label': `Role for ${s.email}` }, ...ROLES.map(([v, t]) => h('option', { value: v }, t))) as HTMLSelectElement;
      role.value = s.role;
      role.addEventListener('change', () => act(null, status, () => rpc('admin_set_staff', { email: s.email, role: role.value })).then((ok) => (ok ? load() : (role.value = s.role))));
      const remove = h('button', { class: 'adm-btn adm-btn--danger', type: 'button' }, 'Remove');
      remove.addEventListener('click', async () => {
        if (!confirm(`Remove ${s.email} from the team? They lose access at once.`)) return;
        if (await act(remove, status, () => rpc('admin_set_staff', { email: s.email, role: null }))) void load();
      });
      return h('tr', {}, h('td', {}, s.email, s.email === me.email ? h('span', { class: 'adm-muted' }, ' (you)') : ''), h('td', {}, role), h('td', {}, when(s.since, false)), h('td', {}, remove, status));
    }),
  );
}

void boot(['owner']).then((who) => {
  me = who;
  const form = $('[data-add]') as HTMLFormElement;
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = new FormData(form);
    const ok = await act(form.querySelector('button'), $('[data-status]', form), () => rpc('admin_set_staff', { email: String(f.get('email')).trim(), role: f.get('role') }));
    if (ok) {
      form.reset();
      void load();
    }
  });
  void load();
});
