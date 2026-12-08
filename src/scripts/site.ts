// Header state, mobile menu, scroll reveal, campaign tags. Forms live in forms.ts.

// Keep utm_* tags from the landing URL for this tab, so a sign-up on a later
// page is still attributed (read by forms.ts). No cookies, nothing personal.
try {
  const params = new URLSearchParams(location.search);
  const keys = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content'].filter((k) => params.get(k));
  if (keys.length) {
    const utm: Record<string, string> = {};
    for (const k of keys) utm[k.slice(4)] = params.get(k)!.slice(0, 120);
    sessionStorage.setItem('dsc-utm', JSON.stringify(utm));
  }
} catch {
  /* storage can be blocked; attribution is optional */
}

const header = document.querySelector<HTMLElement>('[data-header]');
const toggle = document.querySelector<HTMLButtonElement>('[data-menu-toggle]');
const menu = document.querySelector<HTMLElement>('[data-menu]');
const label = document.querySelector<HTMLElement>('[data-menu-label]');

function onScroll() {
  header?.classList.toggle('is-stuck', window.scrollY > 24);
}
onScroll();
window.addEventListener('scroll', onScroll, { passive: true });

function setMenu(open: boolean) {
  if (!header || !toggle || !menu) return;
  menu.hidden = !open;
  header.classList.toggle('is-open', open);
  toggle.setAttribute('aria-expanded', String(open));
  if (label) label.textContent = open ? 'Close' : 'Menu';
  document.documentElement.style.overflow = open ? 'hidden' : '';
  if (open) menu.querySelector<HTMLAnchorElement>('a')?.focus();
}

toggle?.addEventListener('click', () => setMenu(toggle.getAttribute('aria-expanded') !== 'true'));
menu?.addEventListener('click', (e) => {
  if ((e.target as HTMLElement).closest('a')) setMenu(false);
});
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && toggle?.getAttribute('aria-expanded') === 'true') {
    setMenu(false);
    toggle.focus();
  }
});
// Leaving the phone layout with the menu open would strand the scroll lock.
window.matchMedia('(min-width: 64.01rem)').addEventListener('change', (e) => {
  if (e.matches) setMenu(false);
});

const revealed = document.querySelectorAll<HTMLElement>('[data-reveal]');
if ('IntersectionObserver' in window) {
  const io = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-in');
          io.unobserve(entry.target);
        }
      }
    },
    { rootMargin: '0px 0px -8% 0px', threshold: 0.05 },
  );
  revealed.forEach((el) => io.observe(el));
} else {
  revealed.forEach((el) => el.classList.add('is-in'));
}
