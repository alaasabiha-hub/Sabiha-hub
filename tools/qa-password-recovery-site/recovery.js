(() => {
  'use strict';

  const config = window.SABIHA_RECOVERY_CONFIG || {};
  const expectedSupabaseUrl = 'https://aspijgoujajgyfgvdcav.supabase.co';
  const recoveryOrigin = 'https://sabiha-hub-qa-password-reset.pages.dev';
  const $ = (id) => document.getElementById(id);
  const emailStorageKey = 'sabiha-qa-recovery-email';
  let recoveryAccessToken = null;
  let recoveryEmail = '';
  let recoveryFactors = [];
  let mfaChallengeId = null;
  let isEnglish = false;
  const strings = {
    ar: {
      title: 'استعادة كلمة المرور',
      intro: 'أدخل بريد حسابك. سنرسل رمز استعادة لمرة واحدة من 6 أرقام.',
      email: 'البريد الإلكتروني', send: 'إرسال رمز الاستعادة',
      otpIntro: 'أدخل رمز الاستعادة المكوّن من 6 أرقام المرسل إلى بريدك.',
      recipientLabel: 'أرسلنا الرمز إلى',
      otpLabel: 'رمز الاستعادة', verify: 'التحقق والمتابعة', resend: 'إعادة إرسال الرمز',
      passwordIntro: 'اختر كلمة مرور جديدة لحسابك.', password: 'كلمة المرور الجديدة',
      confirm: 'تأكيد كلمة المرور', save: 'حفظ كلمة المرور',
      footer: 'لن نطلب كلمة مرورك عبر البريد أو الدعم. لا تشارك رمز الاستعادة مع أحد.',
      sent: 'إذا كان البريد مسجلًا، فسيصلك رمز استعادة. أدخله هنا لإكمال التحقق.',
      invalidEmail: 'أدخل بريدًا إلكترونيًا صحيحًا.',
      invalidOtp: 'أدخل رمزًا مكوّنًا من 6 أرقام.',
      requestError: 'تعذر إرسال الرمز الآن. تحقق من الاتصال ثم حاول مرة أخرى.',
      rateLimited: 'وصل المشروع إلى حد إرسال البريد الحالي. انتظر قبل طلب رمز آخر.',
      senderNotAllowed: 'تعذر إرسال البريد من إعدادات QA الحالية. يلزم ضبط مزود البريد المعتمد.',
      invalidOtpResponse: 'الرمز غير صحيح أو انتهت صلاحيته. اطلب رمزًا جديدًا.',
      verifyError: 'تعذر التحقق الآن. تحقق من الاتصال وحاول مجددًا.',
      tooShort: 'يجب ألا تقل كلمة المرور عن 8 أحرف.',
      mismatch: 'كلمتا المرور غير متطابقتين.',
      saveError: 'لم يصل تأكيد حفظ كلمة المرور بسبب الاتصال أو الخادم. بقيت جلسة الاستعادة؛ حاول مرة أخرى.',
      saveExpired: 'انتهت جلسة الاستعادة. اطلب رمزًا جديدًا ثم تحقق منه مرة أخرى.',
      saved: 'تم تغيير كلمة المرور. يمكنك الآن العودة إلى Sabiha Hub وتسجيل الدخول.',
      missingConfig: 'تعذر بدء الاستعادة. إعدادات QA غير مكتملة.',
      wrongOrigin: 'افتح صفحة الاستعادة من رابط Sabiha Hub QA المعتمد.',
      staffInviteSeparate: 'هذه دعوة موظف. افتح صفحة قبول الدعوة المخصصة بدلًا من صفحة استعادة كلمة المرور.',
      resendSent: 'إذا كان البريد مسجلًا، فسيصلك رمز جديد.',
      mfaIntro: 'تم التحقق من البريد. يتطلب هذا الحساب خطوة تحقق إضافية قبل تغيير كلمة المرور.',
      factorLabel: 'طريقة التحقق', factorTotp: 'تطبيق المصادقة', factorPhone: 'الهاتف المسجل',
      mfaDeliveryTotp: 'أدخل الرمز الحالي من تطبيق المصادقة المرتبط بحسابك.',
      mfaDeliveryPhone: 'سيُرسل رمز إلى وسيلة الهاتف المسجلة عند بدء التحقق.',
      mfaStart: 'بدء التحقق', mfaCodeLabel: 'رمز التحقق', mfaVerify: 'التحقق والمتابعة',
      mfaChallengeReady: 'أدخل الرمز الحالي من تطبيق المصادقة.',
      mfaChallengeSent: 'أُرسل رمز إلى وسيلة الهاتف المسجلة. أدخله للمتابعة.',
      mfaVerified: 'اكتمل التحقق الإضافي. احفظ كلمة المرور للمتابعة.',
      mfaRequiredNoFactor: 'يتطلب الحساب تحققًا إضافيًا، لكن تعذر تحميل وسيلة التحقق المسجلة. لم نغيّر إعدادات الأمان. أعد فتح الصفحة واطلب رمز استعادة جديدًا، ثم حاول مجددًا.',
      mfaError: 'تعذر إكمال التحقق الإضافي. تأكد من الرمز وحاول مرة أخرى.',
      mfaExpired: 'انتهت جلسة التحقق. اطلب رمز استعادة جديدًا وأعد التحقق.',
    },
    en: {
      title: 'Reset your password',
      intro: 'Enter your account email. We will send a one-time six-digit recovery code.',
      email: 'Email address', send: 'Send recovery code',
      otpIntro: 'Enter the six-digit recovery code sent to your email.',
      recipientLabel: 'We sent a code to',
      otpLabel: 'Recovery code', verify: 'Verify and continue', resend: 'Resend code',
      passwordIntro: 'Choose a new password for your account.', password: 'New password',
      confirm: 'Confirm password', save: 'Save password',
      footer: 'We will never ask for your password by email or support. Never share your recovery code.',
      sent: 'If the email is registered, a recovery code will arrive. Enter it here to continue.',
      invalidEmail: 'Enter a valid email address.',
      invalidOtp: 'Enter a six-digit code.',
      requestError: 'The code could not be sent. Check your connection and try again.',
      rateLimited: 'This project reached its email sending limit. Wait before requesting another code.',
      senderNotAllowed: 'QA email could not be sent with the current sender settings. Configure the approved mail provider.',
      invalidOtpResponse: 'The code is invalid or expired. Request a new code.',
      verifyError: 'Verification could not complete. Check your connection and try again.',
      tooShort: 'Use at least 8 characters for the password.',
      mismatch: 'The passwords do not match.',
      saveError: 'The server did not confirm the password update. Your recovery session is retained; try again.',
      saveExpired: 'The recovery session expired. Request and verify a new code.',
      saved: 'Your password has been changed. Return to Sabiha Hub and sign in.',
      missingConfig: 'Recovery is unavailable. QA configuration is incomplete.',
      wrongOrigin: 'Open the approved Sabiha Hub QA recovery page.',
      staffInviteSeparate: 'This is a staff invitation. Use the dedicated invitation acceptance page, not password recovery.',
      resendSent: 'If the email is registered, a new code will arrive.',
      mfaIntro: 'Your email is verified. This account requires an additional verification step before its password can be changed.',
      factorLabel: 'Verification method', factorTotp: 'Authenticator app', factorPhone: 'Registered phone',
      mfaDeliveryTotp: 'Enter the current code from the authenticator app linked to your account.',
      mfaDeliveryPhone: 'A code will be sent to the registered phone method when you begin verification.',
      mfaStart: 'Begin verification', mfaCodeLabel: 'Verification code', mfaVerify: 'Verify and continue',
      mfaChallengeReady: 'Enter the current code from your authenticator app.',
      mfaChallengeSent: 'A code was sent to the registered phone method. Enter it to continue.',
      mfaVerified: 'Additional verification succeeded. Save your password to continue.',
      mfaRequiredNoFactor: 'This account requires additional verification, but its enrolled factor could not be loaded. Security settings were not changed. Reopen the page, request a fresh recovery code, and try again.',
      mfaError: 'Additional verification could not complete. Check the code and try again.',
      mfaExpired: 'The verification session expired. Request a fresh recovery code and verify again.',
    },
  };

  const tr = (key) => strings[isEnglish ? 'en' : 'ar'][key];
  const hasQaConfig = () => config.supabaseUrl === expectedSupabaseUrl &&
    typeof config.publishableKey === 'string' && config.publishableKey.startsWith('sb_publishable_');
  const isApprovedPage = () => location.origin === recoveryOrigin && location.pathname === '/';
  const showMessage = (text) => {
    $('message').textContent = text;
    $('message').hidden = false;
  };
  const clearMessage = () => {
    $('message').textContent = '';
    $('message').hidden = true;
  };
  const authHeaders = (extra = {}) => ({
    apikey: config.publishableKey,
    ...extra,
  });

  async function authErrorCode(response) {
    try {
      const body = await response.json();
      return String(body.error_code || body.code || '');
    } catch (_) {
      return '';
    }
  }

  function getVerifiedFactors(user) {
    if (!Array.isArray(user?.factors)) return null;
    return user.factors.filter((factor) => factor && factor.status === 'verified' &&
      ['totp', 'phone'].includes(String(factor.factor_type || '').toLowerCase()) &&
      typeof factor.id === 'string' && factor.id.length > 0);
  }

  function jwtAssuranceLevel(token) {
    try {
      const part = token.split('.')[1];
      if (!part) return null;
      const base64 = part.replace(/-/g, '+').replace(/_/g, '/');
      const json = atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '='));
      return JSON.parse(json).aal || null;
    } catch (_) { return null; }
  }

  async function loadVerifiedFactors(token, knownUser) {
    const known = getVerifiedFactors(knownUser);
    if (known !== null) return known;
    try {
      const response = await fetch(new URL('/auth/v1/user', config.supabaseUrl), {
        method: 'GET',
        headers: authHeaders({ Authorization: 'Bearer ' + token }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      if (!response.ok) return null;
      return getVerifiedFactors(await response.json());
    } catch (_) { return null; }
  }

  function renderFactorChoices() {
    const select = $('factor');
    const selected = select.value;
    select.replaceChildren();
    recoveryFactors.forEach((factor, index) => {
      const option = document.createElement('option');
      option.value = factor.id;
      const factorType = String(factor.factor_type || '').toLowerCase();
      const sameTypeIndex = recoveryFactors.slice(0, index).filter((item) => item.factor_type === factor.factor_type).length;
      option.textContent = `${tr(factorType === 'phone' ? 'factorPhone' : 'factorTotp')}${sameTypeIndex ? ` ${sameTypeIndex + 1}` : ''}`;
      select.appendChild(option);
    });
    if (recoveryFactors.some((factor) => factor.id === selected)) select.value = selected;
    updateFactorDeliveryNote();
  }

  function updateFactorDeliveryNote() {
    const factor = recoveryFactors.find((item) => item.id === $('factor').value);
    const factorType = String(factor?.factor_type || '').toLowerCase();
    $('mfa-delivery-note').textContent = tr(factorType === 'phone' ? 'mfaDeliveryPhone' : 'mfaDeliveryTotp');
  }

  async function showMfaStepUp(token, knownUser) {
    recoveryFactors = await loadVerifiedFactors(token, knownUser);
    if (!Array.isArray(recoveryFactors)) recoveryFactors = [];
    $('password-panel').hidden = true;
    $('otp-panel').hidden = true;
    $('request-panel').hidden = true;
    $('mfa-panel').hidden = false;
    $('mfa-intro').textContent = tr('mfaIntro');
    $('factor-label').textContent = tr('factorLabel');
    $('challenge-button').textContent = tr('mfaStart');
    $('mfa-code-label').textContent = tr('mfaCodeLabel');
    $('mfa-verify-button').textContent = tr('mfaVerify');
    $('mfa-form').hidden = true;
    $('mfa-code').value = '';
    mfaChallengeId = null;
    renderFactorChoices();
    if (recoveryFactors.length === 0) {
      renderFactorChoices();
      $('challenge-button').disabled = true;
      showMessage(tr('mfaRequiredNoFactor'));
      return;
    }
    $('challenge-button').disabled = false;
    showMessage(tr('mfaIntro'));
  }

  function renderLanguage() {
    document.documentElement.lang = isEnglish ? 'en' : 'ar';
    document.documentElement.dir = isEnglish ? 'ltr' : 'rtl';
    $('language').textContent = isEnglish ? 'العربية' : 'English';
    $('title').textContent = tr('title');
    document.title = 'Sabiha Hub | ' + tr('title');
    $('intro').textContent = tr('intro');
    $('email-label').textContent = tr('email');
    $('request-button').textContent = tr('send');
    $('otp-intro').textContent = tr('otpIntro');
    $('recipient-label').textContent = tr('recipientLabel');
    $('otp-label').textContent = tr('otpLabel');
    $('verify-button').textContent = tr('verify');
    $('resend-button').textContent = tr('resend');
    $('mfa-intro').textContent = tr('mfaIntro');
    $('factor-label').textContent = tr('factorLabel');
    $('challenge-button').textContent = tr('mfaStart');
    $('mfa-code-label').textContent = tr('mfaCodeLabel');
    $('mfa-verify-button').textContent = tr('mfaVerify');
    renderFactorChoices();
    $('password-intro').textContent = tr('passwordIntro');
    $('password-label').textContent = tr('password');
    $('confirm-label').textContent = tr('confirm');
    $('save-button').textContent = tr('save');
    $('footer').textContent = tr('footer');
  }

  $('language').addEventListener('click', () => {
    isEnglish = !isEnglish;
    renderLanguage();
  });

  async function sendRecoveryCode(isResend) {
    clearMessage();
    if (!hasQaConfig() || !isApprovedPage()) {
      showMessage(hasQaConfig() ? tr('wrongOrigin') : tr('missingConfig'));
      return;
    }
    if (!recoveryEmail || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(recoveryEmail)) {
      showMessage(tr('invalidEmail'));
      return;
    }

    const button = $(isResend ? 'resend-button' : 'request-button');
    button.disabled = true;
    let rateLimited = false;
    try {
      const endpoint = new URL('/auth/v1/recover', config.supabaseUrl);
      const response = await fetch(endpoint, {
        method: 'POST',
        headers: authHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({ email: recoveryEmail }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      const errorCode = response.ok ? '' : await authErrorCode(response);
      if (response.status === 429 || errorCode === 'over_email_send_rate_limit') {
        rateLimited = true;
        showMessage(tr('rateLimited'));
        window.setTimeout(() => { button.disabled = false; }, 60 * 60 * 1000);
        return;
      }
      if (!response.ok && errorCode === 'email_address_not_authorized') {
        showMessage(tr('senderNotAllowed'));
        return;
      }
      if (!response.ok) throw new Error('recovery_request_failed');
      try { sessionStorage.setItem(emailStorageKey, recoveryEmail); } catch (_) {}
      $('request-panel').hidden = true;
      $('otp-panel').hidden = false;
      $('password-panel').hidden = true;
      $('otp').value = '';
      $('recipient').textContent = recoveryEmail;
      showMessage(tr(isResend ? 'resendSent' : 'sent'));
      if (!isResend) $('otp').focus();
    } catch (_) {
      showMessage(tr('requestError'));
    } finally {
      if (!rateLimited) button.disabled = false;
    }
  }

  $('request-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    clearMessage();
    recoveryEmail = $('email').value.trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(recoveryEmail)) {
      showMessage(tr('invalidEmail'));
      return;
    }
    await sendRecoveryCode(false);
  });

  $('otp').addEventListener('input', () => {
    $('otp').value = $('otp').value.replace(/\D/g, '').slice(0, 6);
  });

  $('resend-button').addEventListener('click', () => sendRecoveryCode(true));

  $('otp-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    clearMessage();
    const code = $('otp').value.trim();
    if (!/^\d{6}$/.test(code)) {
      showMessage(tr('invalidOtp'));
      return;
    }
    if (!hasQaConfig() || !isApprovedPage()) {
      showMessage(hasQaConfig() ? tr('wrongOrigin') : tr('missingConfig'));
      return;
    }
    const button = $('verify-button');
    button.disabled = true;
    try {
      const response = await fetch(new URL('/auth/v1/verify', config.supabaseUrl), {
        method: 'POST',
        headers: authHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({ email: recoveryEmail, token: code, type: 'recovery' }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      if (!response.ok) {
        const errorCode = await authErrorCode(response);
        if (response.status === 400 || response.status === 401 || /otp_expired|otp_disabled|invalid_credentials/.test(errorCode)) {
          $('otp').value = '';
          showMessage(tr('invalidOtpResponse'));
        } else {
          showMessage(tr('verifyError'));
        }
        return;
      }
      const session = await response.json();
      if (typeof session.access_token !== 'string' || session.access_token.length < 20) {
        showMessage(tr('verifyError'));
        return;
      }
      recoveryAccessToken = session.access_token;
      $('otp').value = '';
      $('recipient').textContent = recoveryEmail;
      const factors = await loadVerifiedFactors(recoveryAccessToken, session.user);
      if (factors && factors.length > 0) {
        recoveryFactors = factors;
        await showMfaStepUp(recoveryAccessToken, session.user);
      } else {
        $('otp-panel').hidden = true;
        $('mfa-panel').hidden = true;
        $('password-panel').hidden = false;
        $('request-panel').hidden = true;
        $('password').focus();
        showMessage(tr('passwordIntro'));
      }
    } catch (_) {
      showMessage(tr('verifyError'));
    } finally {
      button.disabled = false;
    }
  });

  $('factor').addEventListener('change', () => {
    mfaChallengeId = null;
    $('mfa-form').hidden = true;
    $('mfa-code').value = '';
    updateFactorDeliveryNote();
  });

  $('challenge-button').addEventListener('click', async () => {
    clearMessage();
    const factor = recoveryFactors.find((item) => item.id === $('factor').value);
    if (!factor || !recoveryAccessToken) { showMessage(tr('mfaExpired')); return; }
    const button = $('challenge-button');
    button.disabled = true;
    try {
      const response = await fetch(new URL(`/auth/v1/factors/${encodeURIComponent(factor.id)}/challenge`, config.supabaseUrl), {
        method: 'POST',
        headers: authHeaders({ Authorization: 'Bearer ' + recoveryAccessToken, 'Content-Type': 'application/json' }),
        body: JSON.stringify({}),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      if (!response.ok) {
        const errorCode = await authErrorCode(response);
        if (/session_not_found|session_expired|invalid_jwt|insufficient_aal/.test(errorCode)) {
          recoveryAccessToken = null;
          $('mfa-panel').hidden = true;
          $('otp-panel').hidden = false;
          showMessage(tr('mfaExpired'));
        } else {
          showMessage(tr('mfaError'));
        }
        return;
      }
      const challenge = await response.json();
      if (typeof challenge.id !== 'string' || !challenge.id) { showMessage(tr('mfaError')); return; }
      mfaChallengeId = challenge.id;
      $('mfa-form').hidden = false;
      $('mfa-code').value = '';
      $('mfa-code').focus();
      const factorType = String(factor.factor_type || '').toLowerCase();
      showMessage(tr(factorType === 'phone' ? 'mfaChallengeSent' : 'mfaChallengeReady'));
    } catch (_) {
      showMessage(tr('mfaError'));
    } finally {
      button.disabled = false;
    }
  });

  $('mfa-code').addEventListener('input', () => {
    $('mfa-code').value = $('mfa-code').value.replace(/\D/g, '').slice(0, 6);
  });

  $('mfa-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    clearMessage();
    const factor = recoveryFactors.find((item) => item.id === $('factor').value);
    const code = $('mfa-code').value.trim();
    if (!/^\d{6}$/.test(code) || !mfaChallengeId || !factor || !recoveryAccessToken) {
      showMessage(tr('mfaError'));
      return;
    }
    const button = $('mfa-verify-button');
    button.disabled = true;
    try {
      const response = await fetch(new URL(`/auth/v1/factors/${encodeURIComponent(factor.id)}/verify`, config.supabaseUrl), {
        method: 'POST',
        headers: authHeaders({ Authorization: 'Bearer ' + recoveryAccessToken, 'Content-Type': 'application/json' }),
        body: JSON.stringify({ challenge_id: mfaChallengeId, code }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      if (!response.ok) {
        const errorCode = await authErrorCode(response);
        if (/session_not_found|session_expired|invalid_jwt/.test(errorCode)) {
          recoveryAccessToken = null;
          $('mfa-code').value = '';
          $('mfa-panel').hidden = true;
          $('otp-panel').hidden = false;
          showMessage(tr('mfaExpired'));
        } else {
          showMessage(tr('mfaError'));
        }
        return;
      }
      const session = await response.json();
      if (typeof session.access_token !== 'string' || jwtAssuranceLevel(session.access_token) !== 'aal2') {
        showMessage(tr('mfaError'));
        return;
      }
      recoveryAccessToken = session.access_token;
      mfaChallengeId = null;
      $('mfa-code').value = '';
      $('mfa-panel').hidden = true;
      $('password-panel').hidden = false;
      $('password').focus();
      showMessage(tr('mfaVerified'));
    } catch (_) {
      showMessage(tr('mfaError'));
    } finally {
      button.disabled = false;
    }
  });

  $('password-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    clearMessage();
    const password = $('password').value;
    if (!recoveryAccessToken) { showMessage(tr('saveExpired')); return; }
    if (password.length < 8) { showMessage(tr('tooShort')); return; }
    if (password !== $('confirm').value) { showMessage(tr('mismatch')); return; }

    const button = $('save-button');
    button.disabled = true;
    try {
      const response = await fetch(new URL('/auth/v1/user', config.supabaseUrl), {
        method: 'PUT',
        headers: authHeaders({
          'Content-Type': 'application/json',
          Authorization: 'Bearer ' + recoveryAccessToken,
        }),
        body: JSON.stringify({ password }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      if (!response.ok) {
        const errorCode = await authErrorCode(response);
        if (errorCode === 'insufficient_aal') {
          await showMfaStepUp(recoveryAccessToken, null);
        } else if (/session_not_found|session_expired|invalid_jwt/.test(errorCode)) {
          recoveryAccessToken = null;
          $('mfa-panel').hidden = true;
          $('password-panel').hidden = true;
          $('otp-panel').hidden = false;
          showMessage(tr('saveExpired'));
        } else {
          // Keep the verified session and form intact for transient and policy errors.
          showMessage(tr('saveError'));
        }
        return;
      }

      recoveryAccessToken = null;
      $('password').value = '';
      $('confirm').value = '';
      $('password-panel').hidden = true;
      $('otp-panel').hidden = true;
      $('request-panel').hidden = true;
      try { sessionStorage.removeItem(emailStorageKey); } catch (_) {}
      recoveryEmail = '';
      showMessage(tr('saved'));
    } catch (_) {
      // Network failures do not invalidate a token that the server may still accept.
      showMessage(tr('saveError'));
    } finally {
      button.disabled = false;
    }
  });

  function handleRecoveryLink() {
    const hasFragment = Boolean(location.hash);
    const fragment = new URLSearchParams(hasFragment ? location.hash.slice(1) : '');
    const flowType = fragment.get('type');
    // Remove token material from the address bar before rendering or network activity.
    if (hasFragment) history.replaceState(null, '', location.pathname);
    if (!isApprovedPage()) {
      showMessage(tr('wrongOrigin'));
    } else if (!hasQaConfig()) {
      showMessage(tr('missingConfig'));
    } else if (flowType === 'invite') {
      showMessage(tr('staffInviteSeparate'));
    } else if (hasFragment || new URLSearchParams(location.search).has('error_code')) {
      showMessage(tr('invalidOtpResponse'));
    }
  }

  renderLanguage();
  try {
    recoveryEmail = sessionStorage.getItem(emailStorageKey) || '';
  } catch (_) {}
  if (recoveryEmail) {
    $('email').value = recoveryEmail;
    $('request-panel').hidden = true;
    $('otp-panel').hidden = false;
    $('recipient').textContent = recoveryEmail;
  }
  handleRecoveryLink();
})();
