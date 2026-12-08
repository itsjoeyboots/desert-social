// Validates each form in the browser, posts it to the database function, and shows
// what really happened: sending, received, or failed with a way to reach us.
// The server validates everything again; this is only for fast feedback.

type Control = HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement;

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
const loadedAt = Date.now();
const UTM_KEYS = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content'];

// Campaign tags from the landing URL, kept for this browser tab so a visitor
// who lands on one page and signs up on another is still attributed.
function campaign(): Record<string, string> {
  const params = new URLSearchParams(location.search);
  let utm: Record<string, string> = {};
  try {
    utm = JSON.parse(sessionStorage.getItem('dsc-utm') || '{}');
  } catch {
    utm = {};
  }
  const fresh = UTM_KEYS.filter((k) => params.get(k));
  if (fresh.length) {
    utm = {};
    for (const k of fresh) utm[k.slice(4)] = params.get(k)!.slice(0, 120);
    try {
      sessionStorage.setItem('dsc-utm', JSON.stringify(utm));
    } catch {
      /* storage can be blocked; attribution is a nice-to-have */
    }
  }
  return utm;
}

// One key per submission attempt: a retry after a network error reuses it, so
// the server can't store the same submission twice.
function newKey(): string {
  if (crypto.randomUUID) return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

function messageFor(el: Control): string {
  if (el instanceof HTMLInputElement && el.type === 'checkbox') {
    return el.required && !el.checked ? 'Please tick this box to continue.' : '';
  }
  const value = el.value.trim();
  if (el.required && !value) {
    return el.tagName === 'SELECT' ? 'Choose an option.' : 'This one is required.';
  }
  if (!value) return '';
  if (el.type === 'email' && !EMAIL.test(value)) return 'That email address doesn’t look right.';
  if (el.type === 'tel' && value.replace(/\D/g, '').length < 7) return 'Add a full phone number.';
  if (el.name === 'reason' && value.length < 20) return 'Tell us a little more: a sentence or two is plenty.';
  if (el.name === 'message' && value.length < 10) return 'Add a few more words so we can help.';
  if (el.name === 'goals' && value.length < 10) return 'A sentence or two is plenty.';
  return '';
}

function showError(el: Control, message: string) {
  const error = el.closest('[data-field]')?.querySelector<HTMLElement>('[data-error]');
  if (message) el.setAttribute('aria-invalid', 'true');
  else el.removeAttribute('aria-invalid');
  if (error) {
    error.textContent = message;
    error.hidden = !message;
  }
}

function validateGroup(group: HTMLFieldSetElement): boolean {
  const ok = group.querySelectorAll('input:checked').length > 0;
  const error = group.querySelector<HTMLElement>('[data-error]');
  if (error) {
    error.textContent = ok ? '' : 'Pick at least one.';
    error.hidden = ok;
  }
  return ok;
}

function setStatus(form: HTMLFormElement, html: string) {
  const status = form.querySelector<HTMLElement>('[data-status]');
  if (!status) return;
  status.innerHTML = html;
  status.hidden = !html;
}

function setBusy(form: HTMLFormElement, busy: boolean) {
  const button = form.querySelector<HTMLButtonElement>('[data-submit]');
  if (!button) return;
  button.disabled = busy;
  button.setAttribute('aria-busy', String(busy));
  button.textContent = busy ? 'Sending…' : button.dataset.label || 'Send';
}

// Checkbox groups (fieldset[data-group]) become arrays, single checkboxes
// become true/false, everything else a trimmed string.
function collect(form: HTMLFormElement): Record<string, string | string[] | boolean> {
  const data: Record<string, string | string[] | boolean> = {};
  const fd = new FormData(form);
  for (const key of new Set(fd.keys())) {
    if (key === 'nickname') continue;
    if (form.querySelector(`[data-group="${key}"]`)) continue;
    if (form.querySelector(`input[type="checkbox"][name="${key}"]`)) continue;
    data[key] = String(fd.get(key) ?? '').trim();
  }
  form.querySelectorAll<HTMLFieldSetElement>('fieldset[data-group]').forEach((g) => {
    const name = g.dataset.group!;
    data[name] = Array.from(g.querySelectorAll<HTMLInputElement>('input:checked')).map((i) => i.value);
  });
  form.querySelectorAll<HTMLInputElement>('input[type="checkbox"]').forEach((box) => {
    if (box.closest('fieldset[data-group]')) return;
    data[box.name] = box.checked;
  });
  return data;
}

function init(form: HTMLFormElement) {
  const controls = Array.from(form.querySelectorAll<Control>('[data-field] input, [data-field] select, [data-field] textarea'));
  let key = newKey();
  const groups = Array.from(form.querySelectorAll<HTMLFieldSetElement>('fieldset[data-required-group]'));
  const email = form.dataset.email || '';
  const mailLink = `<a href="mailto:${email}">${email}</a>`;
  let tried = false;

  controls.forEach((el) => {
    const isBox = el instanceof HTMLInputElement && el.type === 'checkbox';
    el.addEventListener('blur', () => {
      if (!isBox && (tried || el.value.trim())) showError(el, messageFor(el));
    });
    el.addEventListener(isBox ? 'change' : 'input', () => {
      if (el.getAttribute('aria-invalid') === 'true') showError(el, messageFor(el));
    });
  });
  groups.forEach((g) => g.addEventListener('change', () => tried && validateGroup(g)));

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    tried = true;
    setStatus(form, '');

    let firstBad: HTMLElement | null = null;
    for (const el of controls) {
      const message = messageFor(el);
      showError(el, message);
      if (message && !firstBad) firstBad = el;
    }
    for (const g of groups) {
      if (!validateGroup(g) && !firstBad) firstBad = g.querySelector('input');
    }
    if (firstBad) {
      firstBad.focus();
      return;
    }

    const endpoint = form.dataset.endpoint;
    const apikey = form.dataset.key || '';
    if (!endpoint) {
      setStatus(form, `This form isn’t connected yet. Email ${mailLink} and we’ll take it from there.`);
      return;
    }

    setBusy(form, true);
    const controller = new AbortController();
    const timer = window.setTimeout(() => controller.abort(), 20000);

    try {
      // supabase/migrations → public.submit_form_v2(). It always answers 200
      // with { ok } or { ok: false, error, fields }; anything else is a failure.
      const response = await fetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', apikey },
        signal: controller.signal,
        body: JSON.stringify({
          form_name: form.dataset.form,
          payload: collect(form),
          nickname: (form.elements.namedItem('nickname') as HTMLInputElement | null)?.value || '',
          elapsed_ms: Date.now() - loadedAt,
          page: location.pathname,
          source: form.dataset.source || null,
          utm: campaign(),
          consent_version: form.dataset.consentVersion || null,
          idempotency_key: key,
        }),
      });
      const result = await response.json().catch(() => ({}));

      if (response.ok && result.ok === true) {
        key = newKey();
        const shell = form.closest('[data-form-shell]');
        const done = shell?.querySelector<HTMLElement>('[data-done]');
        form.hidden = true;
        if (done) {
          done.hidden = false;
          done.focus();
          done.scrollIntoView({ block: 'center', behavior: 'smooth' });
        }
        return;
      }

      if (result.error === 'invalid' && result.fields) {
        let first: Control | null = null;
        for (const [name, message] of Object.entries(result.fields as Record<string, string>)) {
          const el = controls.find((c) => c.name === name);
          if (el) {
            showError(el, message);
            first ??= el;
          }
        }
        setStatus(form, 'A few details need another look.');
        first?.focus();
      } else if (result.error === 'rate_limited') {
        setStatus(form, `That’s a lot of attempts in a short time. Try again in a few minutes, or email ${mailLink}.`);
      } else {
        setStatus(form, `That didn’t go through, and it’s on our side. Try once more, or email ${mailLink}.`);
      }
    } catch {
      setStatus(form, `We couldn’t reach the server. Check your connection and try again, or email ${mailLink}.`);
    } finally {
      window.clearTimeout(timer);
      setBusy(form, false);
    }
  });
}

document.querySelectorAll<HTMLFormElement>('form[data-form]').forEach((form) => {
  if (form.dataset.ready) return;
  form.dataset.ready = 'true';
  init(form);
});
