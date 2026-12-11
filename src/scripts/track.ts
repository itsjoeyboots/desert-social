// Visit counts without trackers (migration 009, public.track_event).
//
// Reports a page view, an experience view, the first touch of a sign-up form
// and a click on a Stripe checkout button. Nothing else, and nothing that
// says who you are: no cookies, no localStorage or sessionStorage, no visitor
// id, no form contents. Only the path (never the query string), a campaign
// tag (utm_source) and the referring website's host name are sent.
// Submissions and paid places are counted by the database itself.
//
// Sends only from the live domain, never from previews, tests or `astro dev`,
// and not at all when the browser asks not to be tracked (Global Privacy
// Control or Do Not Track).

import { site } from '../data/site';

type Name = 'page_viewed' | 'event_viewed' | 'waitlist_started' | 'membership_application_started' | 'checkout_started';
type Props = { event?: string; tier?: string; ref?: string };

const nav = navigator as Navigator & { globalPrivacyControl?: boolean };
const live = location.hostname === site.domain || location.hostname === `www.${site.domain}`;
const optedOut = nav.globalPrivacyControl === true || nav.doNotTrack === '1';
const enabled = live && !optedOut && !import.meta.env.DEV && !import.meta.env.PUBLIC_NOINDEX;

const clean = (v: string | null | undefined) => {
  const s = (v || '').toLowerCase().trim();
  return /^[a-z0-9._-]{1,80}$/.test(s) ? s : undefined;
};
const source = clean(new URLSearchParams(location.search).get('utm_source'));

export function track(name: Name, props: Props = {}): void {
  if (!enabled) return;
  try {
    void fetch(`${site.supabaseUrl}/rest/v1/rpc/track_event`, {
      method: 'POST',
      keepalive: true, // still sent when the click leaves the page
      credentials: 'omit',
      referrerPolicy: 'no-referrer',
      headers: { 'Content-Type': 'application/json', apikey: site.forms.publishableKey },
      body: JSON.stringify({ name, page: location.pathname, source: source ?? null, props }),
    }).catch(() => {});
  } catch {
    /* counting is optional; never let it break the page */
  }
}

function referrer(): string | undefined {
  try {
    const host = document.referrer ? new URL(document.referrer).hostname : '';
    return host && host !== location.hostname ? clean(host) : undefined;
  } catch {
    return undefined;
  }
}

if (enabled) {
  const ref = referrer();
  track('page_viewed', ref ? { ref } : {});

  const slug = clean(document.querySelector<HTMLElement>('[data-track-event-view]')?.dataset.trackEventView);
  if (slug) track('event_viewed', { event: slug });

  // The first touch of a sign-up form, once per page load.
  const started: Record<string, Name> = { waitlist: 'waitlist_started', membership: 'membership_application_started' };
  document.querySelectorAll<HTMLFormElement>('form[data-form]').forEach((form) => {
    const name = started[form.dataset.form || ''];
    if (!name) return;
    const once = () => {
      form.removeEventListener('input', once);
      form.removeEventListener('change', once);
      track(name);
    };
    form.addEventListener('input', once);
    form.addEventListener('change', once);
  });

  // Checkout buttons (Stripe Payment Links) carry data-track-checkout="<tier>".
  document.addEventListener('click', (e) => {
    const link = (e.target as Element | null)?.closest<HTMLAnchorElement>('a[data-track-checkout]');
    if (!link) return;
    const props: Props = {};
    const tier = clean(link.dataset.trackCheckout);
    const event = clean(link.dataset.trackEvent);
    if (tier) props.tier = tier;
    if (event) props.event = event;
    track('checkout_started', props);
  });
}
