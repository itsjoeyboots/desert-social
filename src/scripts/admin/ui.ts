// Small DOM helpers for the admin. Everything from the database is set as
// text (never as HTML), so a name like "<script>" shows as typed.
import { toCsv, csvName } from './csv.js';
import { rpc } from './client';

type Child = Node | string | number | null | undefined | false;
type Attrs = Record<string, string | number | boolean | null | undefined | ((e: Event) => void)>;

export function h<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Attrs = {}, ...children: Child[]): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === null || v === undefined || v === false) continue;
    if (typeof v === 'function') el.addEventListener(k.replace(/^on/, ''), v as EventListener);
    else if (k === 'class') el.className = String(v);
    else if (v === true) el.setAttribute(k, '');
    else el.setAttribute(k, String(v));
  }
  for (const c of children) {
    if (c === null || c === undefined || c === false) continue;
    el.append(c instanceof Node ? c : String(c));
  }
  return el;
}

export function $(sel: string, root: ParentNode = document): HTMLElement {
  const el = root.querySelector<HTMLElement>(sel);
  if (!el) throw new Error(`Missing ${sel}`);
  return el;
}

const tz = 'America/Phoenix';

export function when(iso: string | null | undefined, withTime = true): string {
  if (!iso) return '—';
  const d = new Date(iso);
  return d.toLocaleString('en-US', {
    timeZone: tz,
    month: 'short',
    day: 'numeric',
    year: d.getFullYear() === new Date().getFullYear() ? undefined : 'numeric',
    ...(withTime ? { hour: 'numeric', minute: '2-digit' } : {}),
  });
}

export function money(cents: number | null | undefined): string {
  return ((cents ?? 0) / 100).toLocaleString('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 });
}

/** "more_info" → "More info" */
export function label(s: string | null | undefined): string {
  if (!s) return '—';
  const t = s.replace(/[_-]+/g, ' ');
  return t.charAt(0).toUpperCase() + t.slice(1);
}

/** A status line for saving, errors and done messages, read out by screen readers. */
export function say(el: HTMLElement, text: string, tone: 'ok' | 'error' | '' = ''): void {
  el.textContent = text;
  el.dataset.tone = tone;
}

/** Run an action from a button: disables it, shows errors in `status`. */
export async function act<T>(button: HTMLButtonElement | null, status: HTMLElement, fn: () => Promise<T>): Promise<T | undefined> {
  if (button) button.disabled = true;
  say(status, 'Saving…');
  try {
    const out = await fn();
    say(status, 'Saved.', 'ok');
    return out;
  } catch (e) {
    say(status, e instanceof Error ? e.message : 'Something went wrong.', 'error');
    return undefined;
  } finally {
    if (button) button.disabled = false;
  }
}

/** A mailto: link with the subject and body filled in. */
export function mailto(to: string, subject: string, body: string): string {
  return `mailto:${encodeURIComponent(to)}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(body)}`;
}

export function chip(text: string, tone = ''): HTMLSpanElement {
  return h('span', { class: `adm-chip ${tone ? `adm-chip--${tone}` : ''}` }, text);
}

/** Ask the database for an export (logged there) and download it as CSV. */
export async function exportCsv(kind: string, args: Record<string, unknown> = {}): Promise<number> {
  const out = await rpc<{ columns: string[]; rows: unknown[][] }>('admin_export', { kind, ...args });
  const blob = new Blob([toCsv(out.columns, out.rows)], { type: 'text/csv;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = h('a', { href: url, download: csvName(kind) });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
  return out.rows.length;
}

/** An export button with an optional "include notes" box. Owner and admin only (checked again in the database). */
export function exportControl(kind: string, text: string, opts: { notes?: boolean; args?: () => Record<string, unknown> } = {}): HTMLElement {
  const status = h('span', { class: 'adm-status', role: 'status' });
  const notes = opts.notes ? h('input', { type: 'checkbox' }) : null;
  const btn = h('button', { class: 'adm-btn adm-btn--ghost', type: 'button' }, text);
  btn.addEventListener('click', async () => {
    btn.disabled = true;
    say(status, 'Preparing…');
    try {
      const n = await exportCsv(kind, { ...(opts.args?.() ?? {}), ...(notes ? { include_notes: notes.checked } : {}) });
      say(status, `${n} row${n === 1 ? '' : 's'} exported. The export is logged.`, 'ok');
    } catch (e) {
      say(status, e instanceof Error ? e.message : 'Export failed.', 'error');
    } finally {
      btn.disabled = false;
    }
  });
  return h(
    'div',
    { class: 'adm-export', 'data-roles': 'owner admin' },
    btn,
    notes ? h('label', { class: 'adm-check' }, notes, ' Include staff notes') : null,
    status,
  );
}
