// /preferences/?t=… : the link at the bottom of every club email.
// The token identifies the person (signed by the server, see
// supabase/functions/_shared/token.js); this page only shows their state and
// sends their choice to the unsubscribe Edge Function.

type Prefs = { found: boolean; email?: string; subscribed?: boolean; blocked?: boolean };
type Reply = { ok: boolean; error?: string; prefs?: Prefs };

const box = document.querySelector<HTMLElement>('[data-prefs]');
const config = document.querySelector<HTMLElement>('[data-prefs-config]');
const token = new URLSearchParams(location.search).get('t');

if (box && config && token) {
  // Keep the token out of the address bar (screenshots, shared links, history).
  history.replaceState(null, '', location.pathname);
  box.hidden = false;

  const status = box.querySelector<HTMLElement>('[data-prefs-status]')!;
  const off = box.querySelector<HTMLButtonElement>('[data-prefs-unsubscribe]')!;
  const on = box.querySelector<HTMLButtonElement>('[data-prefs-resubscribe]')!;
  const consent = box.querySelector<HTMLElement>('[data-prefs-consent]')!;
  const endpoint = config.dataset.endpoint!;
  const version = config.dataset.version!;

  const show = (text: string, prefs?: Prefs) => {
    status.textContent = text;
    off.hidden = !(prefs?.found && prefs.subscribed);
    on.hidden = !(prefs?.found && !prefs.subscribed && !prefs.blocked);
    consent.hidden = on.hidden;
  };

  const describe = (p: Prefs) =>
    p.blocked
      ? `We can’t send club news to ${p.email}: an earlier email bounced or was reported as spam. If that’s a mistake, email us.`
      : p.subscribed
        ? `${p.email} gets Desert Social Club news.`
        : `${p.email} is unsubscribed from club news.`;

  const send = async (action: string, busy?: HTMLButtonElement) => {
    if (busy) busy.disabled = true;
    try {
      const res = await fetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ t: token, action, version }),
      });
      const reply = (await res.json().catch(() => ({ ok: false }))) as Reply;
      if (reply.error === 'bad_link' || !reply.prefs) {
        show('This link doesn’t work. Use the link in your latest email from us, or email us to unsubscribe.');
        return;
      }
      const done = action === 'unsubscribe' ? 'Done. ' : action === 'resubscribe' && reply.ok ? 'Welcome back. ' : '';
      show(done + describe(reply.prefs), reply.prefs);
    } catch {
      show('We couldn’t reach our server. Please try again in a minute, or email us.');
    } finally {
      if (busy) busy.disabled = false;
    }
  };

  off.addEventListener('click', () => send('unsubscribe', off));
  on.addEventListener('click', () => send('resubscribe', on));
  send('status');
}
