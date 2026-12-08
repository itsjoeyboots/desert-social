// /admin/news/: club news to a group (owner and admin). The database picks
// the people (opted in, not unsubscribed or bounced), queues one email each
// and logs the send; see admin_broadcast in supabase/migrations.
import { boot } from '../guard';
import { rpc } from '../client';
import { $, h, when, act, say, label } from '../ui';

type Segment = { segment: string; status: string | null; label: string; total: number; eligible: number };
type Segments = { segments: Segment[]; mode: string; postal_address: boolean; sender_ready: boolean };

const DAILY_LIMIT = 100; // Resend's free plan: 100 emails a day, 3,000 a month
let groups: Segment[] = [];

const form = $('[data-form]') as HTMLFormElement;
const select = $('[data-groups]') as HTMLSelectElement;
const count = $('[data-count]');
const status = $('[data-status]');
const send = $('[data-send]') as HTMLButtonElement;

const chosen = () => groups[Number(select.value)];
const fields = () => {
  const f = new FormData(form);
  const g = chosen();
  return { subject: String(f.get('subject') ?? ''), body: String(f.get('body') ?? ''), segment: g.segment, status: g.status };
};

function showCount(): void {
  const g = chosen();
  if (!g) return;
  const days = Math.ceil(g.eligible / DAILY_LIMIT);
  count.textContent =
    `${g.eligible} of ${g.total} ${g.total === 1 ? 'person' : 'people'} in this group said yes to club news.` +
    (days > 1 ? ` Our email plan sends ${DAILY_LIMIT} a day, so this takes about ${days} days to go out.` : '');
  send.textContent = `Send to ${g.eligible} ${g.eligible === 1 ? 'person' : 'people'}`;
  send.disabled = g.eligible === 0;
}

async function loadGroups(): Promise<void> {
  const out = await rpc<Segments>('admin_segments');
  groups = out.segments;
  const keep = select.value;
  select.replaceChildren(...groups.map((g, i) => h('option', { value: String(i) }, `${g.label} (${g.eligible})`)));
  if (keep) select.value = keep;
  showCount();
  const warn = $('[data-warn]');
  const problems = [
    out.mode !== 'live' && 'Email is in test mode until the site launches: only the team receives anything. Tests work now.',
    !out.postal_address && 'Add the club’s mailing address before sending club news (the law requires it). Ask your developer to set it.',
    !out.sender_ready && 'The club’s own sending address isn’t verified yet, so tests come from Resend’s sandbox address.',
  ].filter(Boolean) as string[];
  warn.hidden = !problems.length;
  warn.replaceChildren(...problems.flatMap((p, i) => (i ? [h('br'), p] : [p])));
}

async function loadSent(): Promise<void> {
  const rows = await rpc<any[]>('admin_broadcasts');
  $('[data-sent]').replaceChildren(
    ...(rows.length
      ? rows.map((b) => {
          const st = Object.entries(b.statuses ?? {}).map(([k, v]) => `${v} ${label(k).toLowerCase()}`).join(', ');
          const g = groups.find((x) => x.segment === b.segment && x.status === b.segment_status);
          return h('tr', {}, h('td', {}, when(b.created_at)), h('td', {}, b.subject), h('td', {}, `${g?.label ?? label(b.segment)} · ${b.recipients}`), h('td', {}, st), h('td', {}, b.sent_by ?? ''));
        })
      : [h('tr', {}, h('td', { colspan: '5', class: 'adm-muted' }, 'Nothing sent yet.'))]),
  );
}

void boot(['owner', 'admin']).then(async () => {
  select.addEventListener('change', showCount);

  $('[data-test]').addEventListener('click', async (e) => {
    if (!form.reportValidity()) return;
    const out = await act(e.currentTarget as HTMLButtonElement, status, () => rpc('admin_broadcast', { ...fields(), test: true }));
    if (out) say(status, 'Test queued to your own email. It arrives in a minute or two.', 'ok');
  });

  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = chosen();
    if (!confirm(`Send “${fields().subject}” to ${g.eligible} ${g.eligible === 1 ? 'person' : 'people'} (${g.label})? This can’t be undone.`)) return;
    const out = await act(send, status, () => rpc<{ recipients: number }>('admin_broadcast', { ...fields(), test: false }));
    if (!out) return;
    form.reset();
    await loadGroups();
    await loadSent();
    say(status, `Queued for ${out.recipients} ${out.recipients === 1 ? 'person' : 'people'}. It’s in the log.`, 'ok');
  });

  await loadGroups();
  await loadSent();
});
