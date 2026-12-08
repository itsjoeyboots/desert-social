// The admin's connection to Supabase. Uses only the publishable key: what a
// signed-in person may do is decided inside the database (admin_* functions
// check the role and the second sign-in step).
//
// The session is kept in sessionStorage, so closing the browser signs out.
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { site, href } from '../../data/site';

let client: SupabaseClient | null = null;

export function sb(): SupabaseClient {
  client ??= createClient(site.supabaseUrl, site.forms.publishableKey, {
    auth: {
      storage: window.sessionStorage,
      storageKey: 'dsc-admin',
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
      flowType: 'implicit',
    },
  });
  return client;
}

export class AdminError extends Error {
  code: string;
  constructor(message: string, code = '') {
    super(message);
    this.code = code;
  }
}

const friendly: Record<string, string> = {
  not_authorized: 'Your role doesn’t allow this.',
  not_found: 'That record no longer exists.',
};

/** Call an admin_* function. Throws AdminError with a message staff can read. */
export async function rpc<T = any>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await sb().rpc(name, args);
  if (error) {
    if (error.code === 'PGRST301' || /JWT/i.test(error.message)) {
      toSignIn();
      throw new AdminError('Your session ended. Please sign in again.', 'session');
    }
    throw new AdminError(friendly[error.message] ?? error.message, error.message === 'not_authorized' ? 'not_authorized' : error.code);
  }
  return data as T;
}

export function adminPath(path = '/admin/'): string {
  return href(path);
}

/** Go to sign-in, coming back here afterwards. */
export function toSignIn(): void {
  const here = location.pathname + location.search;
  location.replace(adminPath('/admin/sign-in/') + '?next=' + encodeURIComponent(here));
}

/** Only ever return to an admin page on this site. */
export function safeNext(raw: string | null): string {
  const base = adminPath('/admin/');
  if (raw && raw.startsWith(base) && !raw.startsWith('//') && !raw.includes('\\')) return raw;
  return base;
}
