import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const source = fs.readFileSync(new URL('./qa-password-recovery-site/recovery.js', import.meta.url), 'utf8');
const html = fs.readFileSync(new URL('./qa-password-recovery-site/index.html', import.meta.url), 'utf8');
const styles = fs.readFileSync(new URL('./qa-password-recovery-site/styles.css', import.meta.url), 'utf8');
const build = fs.readFileSync(new URL('./qa-password-recovery-site/build.py', import.meta.url), 'utf8');
const emailTemplates = fs.readFileSync(new URL('./qa-password-recovery-site/auth-email-templates.md', import.meta.url), 'utf8');
const signupTemplate = emailTemplates.split('## Confirm signup')[1].split('## Reset password')[0];
const recoveryTemplate = emailTemplates.split('## Reset password')[1].split('Do not disable email confirmation')[0];
const inviteTemplate = emailTemplates.split('## Invite user')[1].split('## Confirm signup')[0];
for (const [name, template] of [['signup', signupTemplate], ['recovery', recoveryTemplate]]) {
  assert.ok(template.includes('{{ .Token }}'), `${name} email uses a one-time code`);
  assert.doesNotMatch(template, /ConfirmationURL|TokenHash|token_hash=/, `${name} message does not combine link and OTP`);
  assert.ok(template.includes('https://sabiha-hub-qa-invoices.pages.dev/sabiha-logo.png'), `${name} message uses approved brand art`);
  assert.ok(template.includes('lang="ar"') && template.includes('lang="en"'), `${name} message is bilingual`);
}
assert.ok(inviteTemplate.includes('{{ .ConfirmationURL }}'), 'staff invitation uses the Auth-generated invite link');
assert.doesNotMatch(inviteTemplate, /SiteURL.*TokenHash|token_hash=/, 'invite link is not hand-built for an incompatible recovery route');
assert.doesNotMatch(inviteTemplate, /reset password|استعادة كلمة المرور/i);
assert.match(emailTemplates, /Reset password \(six-digit recovery OTP\)/);
assert.match(html, /id="otp"[^>]*autocomplete="one-time-code"[^>]*maxlength="6"/);
assert.match(html, /id="mfa-panel"/);
assert.match(source, /errorCode === 'insufficient_aal'/, 'MFA-required password update is not misreported as an expired recovery session');
assert.match(html, /src="sabiha-logo\.svg"/);
assert.match(styles, /width: min\(100%, 460px\)/, 'layout adapts to phone and desktop widths');
assert.match(build, /sabiha_logo\.svg/);
assert.match(build, /Refusing build: provide the QA publishable key/);

const appSource = fs.readFileSync(new URL('../lib/main.dart', import.meta.url), 'utf8');
assert.ok(appSource.includes('type: OtpType.signup'), 'signup OTP remains separate');
assert.ok(appSource.includes('type: OtpType.recovery'), 'app recovery remains a recovery OTP');

class Element {
  value = '';
  textContent = '';
  hidden = false;
  disabled = false;
  focused = false;
  listeners = new Map();
  children = [];
  addEventListener(name, callback) { this.listeners.set(name, callback); }
  focus() { this.focused = true; }
  replaceChildren() { this.children = []; this.value = ''; }
  appendChild(child) { this.children.push(child); if (!this.value) this.value = child.value; }
}

function createPage({ fetchResponses = [], hash = '', origin = 'https://sabiha-hub-qa-password-reset.pages.dev', savedEmail = '' } = {}) {
  const ids = [
    'language', 'title', 'intro', 'email-label', 'request-button', 'otp-intro', 'recipient-label', 'recipient',
    'otp-label', 'verify-button', 'resend-button', 'password-intro', 'password-label', 'confirm-label',
    'save-button', 'footer', 'message', 'request-panel', 'otp-panel', 'password-panel', 'request-form',
    'otp-form', 'password-form', 'email', 'otp', 'password', 'confirm', 'mfa-panel', 'mfa-intro',
    'factor-label', 'factor', 'mfa-delivery-note', 'challenge-button', 'mfa-form', 'mfa-code-label',
    'mfa-code', 'mfa-verify-button',
  ];
  const elements = Object.fromEntries(ids.map((id) => [id, new Element()]));
  elements['otp-panel'].hidden = true;
  elements['mfa-panel'].hidden = true;
  elements['password-panel'].hidden = true;
  const location = { origin, pathname: '/', hash, search: '' };
  const calls = [];
  const storage = new Map(savedEmail ? [['sabiha-qa-recovery-email', savedEmail]] : []);
  const context = {
    window: {
      SABIHA_RECOVERY_CONFIG: {
        supabaseUrl: 'https://aspijgoujajgyfgvdcav.supabase.co',
        publishableKey: 'sb_publishable_synthetic_test_key',
      },
      setTimeout: () => 1,
    },
    document: {
      title: '', documentElement: { lang: '', dir: '' }, getElementById: (id) => elements[id],
      createElement: () => new Element(),
    },
    location,
    history: { replaceState: (_state, _title, next) => { location.pathname = next; location.hash = ''; location.search = ''; } },
    sessionStorage: {
      getItem: (key) => storage.get(key) || null,
      setItem: (key, value) => storage.set(key, value),
      removeItem: (key) => storage.delete(key),
    },
    URL, URLSearchParams,
    atob: (value) => Buffer.from(value, 'base64').toString('binary'),
    fetch: async (url, options) => {
      calls.push({ url: String(url), options });
      return fetchResponses.shift() || { ok: true, status: 200, json: async () => ({}) };
    },
  };
  vm.runInNewContext(source, context, { timeout: 1000 });
  return { elements, location, calls, storage };
}

const flow = createPage({ fetchResponses: [
  { ok: true, status: 200 },
  { ok: true, status: 200, json: async () => ({ access_token: 'synthetic-recovery-session-token', user: { id: 'synthetic-user', factors: [] } }) },
  { ok: true, status: 200, json: async () => ({ user: { id: 'synthetic-user' } }) },
] });
flow.elements.email.value = 'qa-owner@example.invalid';
await flow.elements['request-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(flow.calls.length, 1);
let call = flow.calls[0];
assert.equal(new URL(call.url).pathname, '/auth/v1/recover');
assert.deepEqual(JSON.parse(call.options.body), { email: 'qa-owner@example.invalid' });
assert.equal(call.options.credentials, 'omit');
assert.equal(flow.elements['request-panel'].hidden, true);
assert.equal(flow.elements['otp-panel'].hidden, false, 'request opens a six-digit code field');
assert.equal(flow.elements.recipient.textContent, 'qa-owner@example.invalid');
assert.equal(flow.storage.get('sabiha-qa-recovery-email'), 'qa-owner@example.invalid');

flow.elements.otp.value = '12-3456';
flow.elements.otp.listeners.get('input')();
assert.equal(flow.elements.otp.value, '123456', 'OTP accepts digits only');
await flow.elements['otp-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(flow.calls.length, 2);
call = flow.calls[1];
assert.equal(new URL(call.url).pathname, '/auth/v1/verify');
assert.deepEqual(JSON.parse(call.options.body), { email: 'qa-owner@example.invalid', token: '123456', type: 'recovery' });
assert.equal(flow.elements['password-panel'].hidden, false, 'password form follows successful OTP verification');
assert.equal(flow.elements['otp-panel'].hidden, true);

flow.elements.password.value = 'synthetic-password-only';
flow.elements.confirm.value = 'synthetic-password-only';
await flow.elements['password-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(flow.calls.length, 3);
call = flow.calls[2];
assert.equal(new URL(call.url).pathname, '/auth/v1/user');
assert.equal(call.options.method, 'PUT');
assert.equal(call.options.headers.Authorization, 'Bearer synthetic-recovery-session-token');
assert.equal(flow.elements.password.value, '');
assert.equal(flow.elements.confirm.value, '');
assert.equal(flow.elements['password-panel'].hidden, true);
assert.match(flow.elements.message.textContent, /تم تغيير كلمة المرور/);
assert.equal(flow.storage.has('sabiha-qa-recovery-email'), false);

const restored = createPage({ savedEmail: 'qa-owner@example.invalid' });
assert.equal(restored.elements.email.value, 'qa-owner@example.invalid');
assert.equal(restored.elements['otp-panel'].hidden, false, 'refresh restores email and OTP screen without storing the OTP');
assert.equal(restored.elements.otp.value, '', 'OTP is not persisted across reloads');

const transientSave = createPage({ fetchResponses: [
  { ok: true, status: 200 },
  { ok: true, status: 200, json: async () => ({ access_token: 'synthetic-recovery-session-token', user: { factors: [] } }) },
  { ok: false, status: 503, json: async () => ({ message: 'synthetic temporary error' }) },
] });
transientSave.elements.email.value = 'qa-owner@example.invalid';
await transientSave.elements['request-form'].listeners.get('submit')({ preventDefault() {} });
transientSave.elements.otp.value = '654321';
await transientSave.elements['otp-form'].listeners.get('submit')({ preventDefault() {} });
transientSave.elements.password.value = 'synthetic-password-only';
transientSave.elements.confirm.value = 'synthetic-password-only';
await transientSave.elements['password-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(transientSave.elements['password-panel'].hidden, false, 'transient save failure keeps the retry form open');
assert.equal(transientSave.elements.password.value, 'synthetic-password-only');
assert.match(transientSave.elements.message.textContent, /لم يصل تأكيد حفظ كلمة المرور/);

const mfaStepUp = createPage({ fetchResponses: [
  { ok: true, status: 200 },
  { ok: true, status: 200, json: async () => ({ access_token: 'synthetic-recovery-session-token', user: { factors: [] } }) },
  { ok: false, status: 401, json: async () => ({ error_code: 'insufficient_aal' }) },
  { ok: true, status: 200, json: async () => ({ factors: [{ id: 'synthetic-totp-factor', factor_type: 'totp', status: 'verified' }] }) },
  { ok: true, status: 200, json: async () => ({ id: 'synthetic-mfa-challenge' }) },
  { ok: true, status: 200, json: async () => ({ access_token: `header.${Buffer.from(JSON.stringify({ aal: 'aal2' })).toString('base64url')}.signature` }) },
  { ok: true, status: 200, json: async () => ({ user: { id: 'synthetic-user' } }) },
] });
mfaStepUp.elements.email.value = 'qa-owner@example.invalid';
await mfaStepUp.elements['request-form'].listeners.get('submit')({ preventDefault() {} });
mfaStepUp.elements.otp.value = '654321';
await mfaStepUp.elements['otp-form'].listeners.get('submit')({ preventDefault() {} });
mfaStepUp.elements.password.value = 'synthetic-password-only';
mfaStepUp.elements.confirm.value = 'synthetic-password-only';
await mfaStepUp.elements['password-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(mfaStepUp.elements['mfa-panel'].hidden, false, 'insufficient_aal triggers the enrolled MFA step instead of expiring recovery');
assert.equal(mfaStepUp.elements['password-panel'].hidden, true);
assert.equal(mfaStepUp.elements.password.value, 'synthetic-password-only', 'password remains in-page only while MFA is completed');
await mfaStepUp.elements['challenge-button'].listeners.get('click')();
assert.equal(new URL(mfaStepUp.calls[4].url).pathname, '/auth/v1/factors/synthetic-totp-factor/challenge');
mfaStepUp.elements['mfa-code'].value = '123456';
await mfaStepUp.elements['mfa-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(new URL(mfaStepUp.calls[5].url).pathname, '/auth/v1/factors/synthetic-totp-factor/verify');
assert.deepEqual(JSON.parse(mfaStepUp.calls[5].options.body), { challenge_id: 'synthetic-mfa-challenge', code: '123456' });
assert.equal(mfaStepUp.elements['mfa-panel'].hidden, true, 'successful aal2 verification opens password form');
assert.equal(mfaStepUp.elements['password-panel'].hidden, false);
const syntheticAal2Token = `header.${Buffer.from(JSON.stringify({ aal: 'aal2' })).toString('base64url')}.signature`;
await mfaStepUp.elements['password-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(mfaStepUp.calls.length, 7);
assert.equal(mfaStepUp.calls[6].options.headers.Authorization, `Bearer ${syntheticAal2Token}`);
assert.equal(new URL(mfaStepUp.calls[6].url).pathname, '/auth/v1/user');
assert.match(mfaStepUp.elements.message.textContent, /تم تغيير كلمة المرور/);

const invalidOtp = createPage({ fetchResponses: [
  { ok: true, status: 200 },
  { ok: false, status: 400, json: async () => ({ error_code: 'otp_expired' }) },
] });
invalidOtp.elements.email.value = 'qa-owner@example.invalid';
await invalidOtp.elements['request-form'].listeners.get('submit')({ preventDefault() {} });
invalidOtp.elements.otp.value = '123456';
await invalidOtp.elements['otp-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(invalidOtp.elements['otp-panel'].hidden, false);
assert.match(invalidOtp.elements.message.textContent, /الرمز غير صحيح أو انتهت صلاحيته/);

const wrongOrigin = createPage({ origin: 'https://attacker.invalid' });
wrongOrigin.elements.email.value = 'qa-owner@example.invalid';
await wrongOrigin.elements['request-form'].listeners.get('submit')({ preventDefault() {} });
assert.equal(wrongOrigin.calls.length, 0, 'unapproved host cannot call QA Auth');

const inviteLink = createPage({ hash: '#access_token=synthetic-session&type=invite' });
assert.equal(inviteLink.location.hash, '');
assert.equal(inviteLink.elements['password-panel'].hidden, true, 'password recovery refuses staff invitation links');
assert.match(inviteLink.elements.message.textContent, /دعوة موظف/);
assert.equal(inviteLink.calls.length, 0);

console.log('QA recovery flow simulation: PASS (synthetic tokens only; no Auth request or email sent)');
