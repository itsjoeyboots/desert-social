// The database stores consentText.version with every consent. If the wording
// in src/data/forms.ts changes but the version doesn't, old records would
// point at words people never saw. This fails until the version is bumped
// and the new wording's fingerprint is recorded below.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';

const RECORDED = {
  '2026-12-08': '23c1bd3f1726b3d540cffe815b6e1d736d9f549ba208d42d03f11b65bb781132',
};

test('consent wording only changes with a new version', () => {
  const forms = readFileSync(new URL('../../src/data/forms.ts', import.meta.url), 'utf8');
  const block = forms.match(/export const consentText = \{([\s\S]*?)\n\};/)?.[1];
  assert.ok(block, 'consentText not found');
  const version = block.match(/version: '([^']+)'/)?.[1];
  const fingerprint = createHash('sha256').update(block.replace(/^\s*version:.*\n/m, '')).digest('hex');
  assert.equal(RECORDED[version], fingerprint,
    `consentText changed: set a new version and add '${version}': '${fingerprint}' (with the new version) to RECORDED`);
});

test('every consent label on the site comes from consentText', () => {
  for (const f of ['ApplyForm', 'ContactForm', 'RsvpForm', 'SponsorForm', 'WaitlistForm']) {
    const src = readFileSync(new URL(`../../src/components/${f}.astro`, import.meta.url), 'utf8');
    for (const [, body] of src.matchAll(/<Consent[^>]*>([\s\S]*?)<\/Consent>/g)) {
      const words = body.replace(/\{[^}]*\}/g, '').replace(/<[^>]+>/g, '').replace(/[\s.]/g, '');
      assert.equal(words, '', `${f}: consent wording typed inline: ${body.trim().slice(0, 60)}`);
    }
  }
});
