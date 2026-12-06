import assert from 'node:assert/strict';
import fs from 'node:fs';
import { isApprovedStaffInvitePage, readStaffInvitation, validPasswordPair } from './qa-password-recovery-site/staff-invite-flow.mjs';

const path = '/staff-invite.html';
function read(hash, search = '') {
  const location = { pathname: path, hash, search };
  let cleanPath = '';
  const result = readStaffInvitation(location, { replaceState: (_state, _title, value) => { cleanPath = value; } });
  assert.equal(cleanPath, path, 'token-bearing URL is cleaned immediately');
  return result;
}

assert.deepEqual(read('#access_token=synthetic-invite-session&type=invite'), { accessToken: 'synthetic-invite-session' });
assert.equal(read('#access_token=synthetic-recovery-session&type=recovery'), null, 'recovery tokens cannot enter the invite flow');
assert.equal(read('#access_token=synthetic-signup-session&type=signup'), null, 'customer signup tokens cannot enter the invite flow');
assert.equal(read('#type=invite'), null, 'missing session token is rejected');
assert.equal(read('#access_token=synthetic-invite-session&type=invite', '?error_code=access_denied'), null, 'Auth errors are rejected');
assert.equal(validPasswordPair('correct-horse-qa', 'correct-horse-qa'), true);
assert.equal(validPasswordPair('short', 'short'), false);
assert.equal(validPasswordPair('correct-horse-qa', 'different-password'), false);
assert.equal(isApprovedStaffInvitePage('https://sabiha-hub-qa-password-reset.pages.dev', '/staff-invite'), true);
assert.equal(isApprovedStaffInvitePage('https://sabiha-hub-qa-password-reset.pages.dev', '/staff-invite.html'), true);
assert.equal(isApprovedStaffInvitePage('https://sabiha-hub-qa-password-reset.pages.dev', '/'), false);
assert.equal(isApprovedStaffInvitePage('https://sabiha-hub-qa-invoices.pages.dev', '/staff-invite'), false);

const page = fs.readFileSync(new URL('./qa-password-recovery-site/staff-invite.html', import.meta.url), 'utf8');
const script = fs.readFileSync(new URL('./qa-password-recovery-site/staff-invite.js', import.meta.url), 'utf8');
const template = fs.readFileSync(new URL('../supabase/templates/invite.html', import.meta.url), 'utf8');
assert.match(page, /id="password-form"/);
assert.doesNotMatch(page, /otp-form|email-label|request-form/i);
assert.match(fs.readFileSync(new URL('./qa-password-recovery-site/staff-invite-flow.mjs', import.meta.url), 'utf8'), /type === 'invite'/);
assert.match(script, /\/auth\/v1\/user/);
assert.match(script, /Authorization: `Bearer \$\{invitation\.accessToken\}`/);
assert.match(template, /\{\{ \.ConfirmationURL \}\}/);
assert.equal((template.match(/ConfirmationURL/g) || []).length, 2, 'both languages link to the same single-use Auth invite');
assert.match(template, /sabiha-hub-qa-invoices\.pages\.dev\/sabiha-logo\.png/);
assert.match(template, /lang="ar" dir="rtl"/);
assert.match(template, /lang="en" dir="ltr"/);

console.log('QA staff invitation flow: PASS (synthetic links only; no Auth request or email sent)');
