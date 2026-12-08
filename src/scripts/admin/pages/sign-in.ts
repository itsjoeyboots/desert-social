// Team sign-in: email and password, then a 6-digit code from an authenticator
// app. The first time, the person scans a QR code to set the app up.
import { sb, safeNext, adminPath } from '../client';
import { $, say } from '../ui';

const auth = sb().auth;
const next = safeNext(new URLSearchParams(location.search).get('next'));
const steps = { password: $('[data-step="password"]'), code: $('[data-step="code"]') };
const passwordForm = $('[data-form="password"]') as HTMLFormElement;
const codeForm = $('[data-form="code"]') as HTMLFormElement;
const passwordStatus = $('[data-status]', passwordForm);
const codeStatus = $('[data-status]', codeForm);
let factorId = '';

function show(step: keyof typeof steps, enrolling = false): void {
  steps.password.hidden = step !== 'password';
  steps.code.hidden = step !== 'code';
  $('[data-enroll]').hidden = !enrolling;
  const field = (step === 'password' ? passwordForm.elements.namedItem('email') : codeForm.elements.namedItem('code')) as HTMLInputElement;
  field.focus();
}

function done(): void {
  location.replace(next);
}

// After the password: ask for the code, or set the app up the first time.
async function secondStep(): Promise<void> {
  const { data: aal } = await auth.mfa.getAuthenticatorAssuranceLevel();
  if (aal?.currentLevel === 'aal2') return done();
  const { data: factors, error } = await auth.mfa.listFactors();
  if (error) throw error;
  const ready = factors.totp[0];
  if (ready) {
    factorId = ready.id;
    show('code');
    return;
  }
  // Clear any setup that was started and not finished, then start again.
  for (const f of factors.all.filter((f) => f.factor_type === 'totp' && f.status === 'unverified')) {
    await auth.mfa.unenroll({ factorId: f.id });
  }
  const { data: enrolled, error: enrollError } = await auth.mfa.enroll({
    factorType: 'totp',
    friendlyName: `Authenticator ${new Date().toISOString().slice(0, 16)}`,
  });
  if (enrollError) throw enrollError;
  factorId = enrolled.id;
  ($('[data-qr]') as HTMLImageElement).src = enrolled.totp.qr_code;
  $('[data-secret]').textContent = enrolled.totp.secret;
  $('[data-enter]').textContent = 'Then enter the 6-digit code from the app.';
  show('code', true);
}

passwordForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const data = new FormData(passwordForm);
  const email = String(data.get('email') ?? '').trim();
  const password = String(data.get('password') ?? '');
  if (!email || !password) return say(passwordStatus, 'Enter your email and password.', 'error');
  const button = passwordForm.querySelector('button[type="submit"]') as HTMLButtonElement;
  button.disabled = true;
  say(passwordStatus, 'Checking…');
  try {
    const { error } = await auth.signInWithPassword({ email, password });
    if (error) {
      say(
        passwordStatus,
        /invalid login/i.test(error.message) ? 'That email and password don’t match a team login.' : error.message,
        'error',
      );
      return;
    }
    say(passwordStatus, '');
    await secondStep();
  } catch (err) {
    say(passwordStatus, err instanceof Error ? err.message : 'Sign-in failed. Please try again.', 'error');
  } finally {
    button.disabled = false;
  }
});

codeForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const code = String(new FormData(codeForm).get('code') ?? '').replace(/\D/g, '');
  if (code.length !== 6) return say(codeStatus, 'The code has 6 digits.', 'error');
  const button = codeForm.querySelector('button[type="submit"]') as HTMLButtonElement;
  button.disabled = true;
  say(codeStatus, 'Checking…');
  const { error } = await auth.mfa.challengeAndVerify({ factorId, code });
  button.disabled = false;
  if (error) {
    say(codeStatus, 'That code didn’t work. Use the newest code in the app, and check your phone’s clock is set automatically.', 'error');
    (codeForm.elements.namedItem('code') as HTMLInputElement).select();
    return;
  }
  say(codeStatus, 'Signed in.', 'ok');
  done();
});

$('[data-restart]').addEventListener('click', async () => {
  await auth.signOut().catch(() => undefined);
  codeForm.reset();
  say(codeStatus, '');
  show('password');
});

$('[data-forgot]').addEventListener('click', async () => {
  const email = String(new FormData(passwordForm).get('email') ?? '').trim();
  if (!email) {
    say(passwordStatus, 'Type your email above first, then choose “Forgot your password?”.', 'error');
    (passwordForm.elements.namedItem('email') as HTMLInputElement).focus();
    return;
  }
  say(passwordStatus, 'Sending…');
  const { error } = await auth.resetPasswordForEmail(email, { redirectTo: location.origin + adminPath('/admin/reset/') });
  if (error && !/rate|seconds/i.test(error.message)) {
    say(passwordStatus, error.message, 'error');
    return;
  }
  say(passwordStatus, error ? error.message : 'If that’s a team login, a reset link is on its way. It can take a few minutes.', error ? 'error' : 'ok');
});

// Coming back with a session that still needs its code (or already has it).
void (async () => {
  if (window.top !== window.self) return;
  const { data } = await auth.getSession();
  if (data.session) {
    try {
      await secondStep();
    } catch {
      await auth.signOut().catch(() => undefined);
      show('password');
    }
  }
})();
