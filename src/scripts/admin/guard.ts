// Runs on every admin page except sign-in. Lets the page start only for a
// signed-in team member who has passed the second step. (The database checks
// all of this again on every call; this just keeps the screens tidy.)
import { sb, rpc, toSignIn, adminPath, AdminError } from './client';

export type Role = 'owner' | 'admin' | 'crm_manager' | 'event_staff';
export interface Me {
  role: Role;
  email: string;
}

const IDLE_MINUTES = 60;

function show(state: 'ready' | 'blocked', message = ''): void {
  const main = document.querySelector<HTMLElement>('[data-adm-main]');
  const status = document.querySelector<HTMLElement>('[data-adm-loading]');
  const content = document.querySelector<HTMLElement>('[data-adm-content]');
  if (status) {
    status.textContent = message;
    status.hidden = state === 'ready';
  }
  if (content) content.hidden = state !== 'ready';
  main?.setAttribute('aria-busy', 'false');
}

/** Hide anything marked data-roles="..." that this role may not use. */
export function applyRoles(role: Role, root: ParentNode = document): void {
  root.querySelectorAll<HTMLElement>('[data-roles]').forEach((el) => {
    const roles = (el.dataset.roles ?? '').split(/\s+/);
    if (!roles.includes(role)) el.remove();
  });
}

export async function signOut(): Promise<void> {
  await sb().auth.signOut().catch(() => undefined);
  sessionStorage.clear();
  location.replace(adminPath('/admin/sign-in/'));
}

function watchIdle(): void {
  let last = Date.now();
  const touch = () => (last = Date.now());
  ['pointerdown', 'keydown', 'scroll'].forEach((e) => addEventListener(e, touch, { passive: true }));
  setInterval(() => {
    if (Date.now() - last > IDLE_MINUTES * 60_000) void signOut();
  }, 60_000);
}

/** Resolves with who is signed in, or never (after redirecting or showing why not). */
export async function boot(pageRoles: Role[]): Promise<Me> {
  if (window.top !== window.self) {
    document.body.textContent = '';
    return new Promise(() => undefined);
  }
  const auth = sb().auth;
  const { data: sess } = await auth.getSession();
  if (!sess.session) {
    toSignIn();
    return new Promise(() => undefined);
  }
  const { data: aal } = await auth.mfa.getAuthenticatorAssuranceLevel();
  if (aal?.currentLevel !== 'aal2') {
    toSignIn();
    return new Promise(() => undefined);
  }

  document.querySelector('[data-adm-signout]')?.addEventListener('click', () => void signOut());
  let me: Me;
  try {
    me = await rpc<Me>('admin_me');
  } catch (e) {
    const notStaff = e instanceof AdminError && e.code === 'not_authorized';
    show('blocked', notStaff ? 'This login doesn’t have a team role yet. Ask the owner to add you.' : 'The admin couldn’t load. Please try again.');
    document.querySelector<HTMLElement>('[data-adm-bar-signout]')?.removeAttribute('hidden');
    return new Promise(() => undefined);
  }

  const who = document.querySelector<HTMLElement>('[data-adm-who]');
  if (who) who.textContent = `${me.email} · ${me.role.replace('_', ' ')}`;
  document.querySelector<HTMLElement>('[data-adm-nav]')?.removeAttribute('hidden');
  document.querySelector<HTMLElement>('[data-adm-bar-signout]')?.removeAttribute('hidden');
  applyRoles(me.role);
  if (!pageRoles.includes(me.role)) {
    show('blocked', 'This page isn’t part of your role.');
    return new Promise(() => undefined);
  }
  watchIdle();
  show('ready');
  return me;
}
