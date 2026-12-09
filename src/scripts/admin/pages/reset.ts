// The page a password-reset email links to (?token_hash=…&type=recovery).
// The token signs the person in for this one purpose; if they already use an
// authenticator app, its code is asked for first, then the new password is
// saved. The token leaves the address bar straight away.
import { sb, adminPath } from '../client';
import { $, say } from '../ui';

const auth = sb().auth;
const codeForm = $('[data-form="code"]') as HTMLFormElement;
const passwordForm = $('[data-form="password"]') as HTMLFormElement;

function askPassword(): void {
  codeForm.hidden = true;
  passwordForm.hidden = false;
  (passwordForm.elements.namedItem('password') as HTMLInputElement).focus();
}

// true: the link worked · false: it was used, expired or damaged · null: no link
async function useLink(): Promise<boolean | null> {
  const q = new URLSearchParams(location.search);
  const tokenHash = q.get('token_hash');
  if (!tokenHash) return null;
  history.replaceState(null, '', location.pathname);
  if (q.get('type') !== 'recovery') return false;
  const { error } = await auth.verifyOtp({ token_hash: tokenHash, type: 'recovery' });
  return !error;
}

void (async () => {
  const link = await useLink();
  const { data } = await auth.getSession();
  $('[data-reset-wait]').hidden = true;
  if (link === false || !data.session) {
    $('[data-reset-expired]').hidden = false;
    return;
  }
  const { data: factors } = await auth.mfa.listFactors();
  const factor = factors?.totp[0];
  const { data: aal } = await auth.mfa.getAuthenticatorAssuranceLevel();
  if (!factor || aal?.currentLevel === 'aal2') return askPassword();

  codeForm.hidden = false;
  (codeForm.elements.namedItem('code') as HTMLInputElement).focus();
  codeForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    const status = $('[data-status]', codeForm);
    const code = String(new FormData(codeForm).get('code') ?? '').replace(/\D/g, '');
    const { error } = await auth.mfa.challengeAndVerify({ factorId: factor.id, code });
    if (error) return say(status, 'That code didn’t work. Use the newest code in the app.', 'error');
    askPassword();
  });
})();

passwordForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const status = $('[data-status]', passwordForm);
  const form = new FormData(passwordForm);
  const password = String(form.get('password') ?? '');
  if (password.length < 12) return say(status, 'Use at least 12 characters.', 'error');
  if (password !== form.get('again')) return say(status, 'The two passwords don’t match.', 'error');
  const button = passwordForm.querySelector('button') as HTMLButtonElement;
  button.disabled = true;
  const { error } = await auth.updateUser({ password });
  button.disabled = false;
  if (error) return say(status, error.message, 'error');
  say(status, 'Password saved. Taking you to the admin…', 'ok');
  setTimeout(() => location.replace(adminPath('/admin/')), 1200);
});
