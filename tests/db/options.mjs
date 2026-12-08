// The database checks form answers against fixed lists. They must match the
// lists the website offers (src/data/forms.ts), or valid answers get refused.
import { readFileSync } from 'node:fs';

const forms = readFileSync(new URL('../../src/data/forms.ts', import.meta.url), 'utf8');
const sql = readFileSync(new URL('../../supabase/migrations/20261208120300_submit_form_v2.sql', import.meta.url), 'utf8');
const core = readFileSync(new URL('../../supabase/migrations/20261208120000_crm_core.sql', import.meta.url), 'utf8');

function tsValues(name) {
  const block = forms.match(new RegExp(`export const ${name}[^=]*=\\s*([\\s\\S]*?\\n\\]);`));
  if (!block) throw new Error(`forms.ts: ${name} not found`);
  return [...block[1].matchAll(/(?:value|id): '([^']+)'/g)].map((m) => m[1]);
}
function sqlArray(name) {
  const m = sql.match(new RegExp(`\\b${name}\\s+constant text\\[\\] := array\\[([^\\]]*)\\]`));
  if (!m) throw new Error(`submit_form_v2: ${name} not found`);
  return [...m[1].matchAll(/'([^']+)'/g)].map((x) => x[1]);
}

const sponsorTiers = [...forms.match(/export const sponsorTiers = \[([\s\S]*?)\] as const;/)[1].matchAll(/id: '([^']+)'/g)].map((m) => m[1]);
const sponsorExtra = tsValues('sponsorInterest');
const pairs = [
  ['heardFrom', tsValues('heardFrom'), sqlArray('heard_from')],
  ['contactTopics', tsValues('contactTopics'), sqlArray('topics')],
  ['sponsorInterest', [...sponsorTiers, ...sponsorExtra], sqlArray('tier_interests')],
  ['sponsorScope', tsValues('sponsorScope'), sqlArray('scopes')],
  ['sponsorBudget', tsValues('sponsorBudget'), sqlArray('budgets')],
  ['industries', tsValues('industries'), sqlArray('industries')],
  ['contactMethods', tsValues('contactMethods'), sqlArray('contact_methods')],
  ['partySizes', [...forms.match(/partySizes[^=]*= \[([^\]]*)\]/)[1].matchAll(/'([^']+)'/g)].map((m) => m[1]), sqlArray('party_sizes')],
  ['interests', tsValues('interests'), [...core.matchAll(/^\s+\('([a-z-]+)',\s+'[^']+',\s+\d+\)/gm)].map((m) => m[1])],
];

let bad = 0;
for (const [name, site, db] of pairs) {
  const same = site.length === db.length && site.every((v) => db.includes(v));
  console.log(`${same ? 'ok ' : 'FAIL'} ${name}${same ? '' : `: site [${site}] vs database [${db}]`}`);
  if (!same) bad++;
}
if (bad) process.exit(1);
