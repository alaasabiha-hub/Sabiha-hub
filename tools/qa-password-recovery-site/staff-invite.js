import { isApprovedStaffInvitePage, readStaffInvitation, validPasswordPair } from './staff-invite-flow.mjs';

(() => {
  const config = window.SABIHA_RECOVERY_CONFIG || {};
  const qaUrl = 'https://aspijgoujajgyfgvdcav.supabase.co';
  const $ = (id) => document.getElementById(id);
  const copy = {
    ar: {
      title: 'إعداد حساب الموظف',
      intro: 'أنشئ كلمة مرور لقبول دعوة الموظف. هذا المسار مخصص لدعوات الفريق فقط.',
      identity: 'رابط الدعوة صالح لمرة واحدة. لا تشارك هذا الرابط مع أي شخص.',
      password: 'كلمة المرور',
      confirm: 'تأكيد كلمة المرور',
      save: 'تفعيل حساب الموظف',
      busy: 'جارٍ تفعيل الحساب…',
      success: 'تم إعداد كلمة المرور. يمكنك الآن تسجيل الدخول من بوابة الموظفين.',
      invalid: 'رابط الدعوة غير صالح أو انتهت صلاحيته. اطلب من المالك دعوة جديدة.',
      wrongOrigin: 'هذه الصفحة تعمل على بوابة قبول الدعوات المعتمدة فقط.',
      config: 'تعذر تحميل إعدادات QA الآمنة.',
      mismatch: 'تأكد من تطابق كلمتي المرور وأن تحتوي كلمة المرور على 8 أحرف على الأقل.',
      failed: 'تعذر حفظ كلمة المرور. قد يكون الرابط مستخدمًا أو منتهي الصلاحية؛ اطلب دعوة جديدة من المالك.',
      footer: 'إذا لم تكن تتوقع هذه الدعوة، أغلق الصفحة وأبلغ إدارة Sabiha Hub.',
      toggle: 'English',
    },
    en: {
      title: 'Set up your staff account',
      intro: 'Create a password to accept your staff invitation. This page is only for team invitations.',
      identity: 'This invitation link can be used once. Do not share it with anyone.',
      password: 'Password',
      confirm: 'Confirm password',
      save: 'Activate staff account',
      busy: 'Activating account…',
      success: 'Password set. You can now sign in through the staff portal.',
      invalid: 'This invitation link is invalid or expired. Ask the owner to send a new invitation.',
      wrongOrigin: 'This page only accepts invitations on the approved QA invitation portal.',
      config: 'Secure QA configuration could not be loaded.',
      mismatch: 'Passwords must match and contain at least 8 characters.',
      failed: 'Could not save the password. The invitation may be used or expired; ask the owner for a new invite.',
      footer: 'If you were not expecting this invitation, close this page and contact Sabiha Hub.',
      toggle: 'العربية',
    },
  };
  let language = 'ar';
  let invitation = null;
  let messageKey = null;
  let messageIsSuccess = false;

  function renderLanguage() {
    const text = copy[language];
    document.documentElement.lang = language;
    document.documentElement.dir = language === 'ar' ? 'rtl' : 'ltr';
    document.title = `Sabiha Hub | ${text.title}`;
    for (const [id, key] of [
      ['title', 'title'], ['intro', 'intro'], ['identity-note', 'identity'],
      ['password-label', 'password'], ['confirm-label', 'confirm'], ['save-button', 'save'],
      ['footer', 'footer'], ['language', 'toggle'],
    ]) $(id).textContent = text[key];
  }

  function showMessage(message, success = false) {
    const node = $('message');
    messageKey = message;
    messageIsSuccess = success;
    node.textContent = copy[language][message] || message;
    node.dataset.state = success ? 'success' : 'error';
    node.hidden = false;
  }

  $('language').addEventListener('click', () => {
    language = language === 'ar' ? 'en' : 'ar';
    renderLanguage();
    if (messageKey) showMessage(messageKey, messageIsSuccess);
  });

  renderLanguage();
  if (!isApprovedStaffInvitePage(location.origin, location.pathname)) {
    showMessage('wrongOrigin');
    return;
  }
  if (config.supabaseUrl !== qaUrl || !String(config.publishableKey || '').startsWith('sb_publishable_')) {
    showMessage('config');
    return;
  }

  invitation = readStaffInvitation(location, history);
  if (!invitation) {
    showMessage('invalid');
    return;
  }
  $('password-panel').hidden = false;

  $('password-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    const button = $('save-button');
    const password = $('password').value;
    const confirmation = $('confirm').value;
    if (!validPasswordPair(password, confirmation)) {
      showMessage('mismatch');
      return;
    }
    button.disabled = true;
    button.textContent = copy[language].busy;
    try {
      const result = await fetch(`${qaUrl}/auth/v1/user`, {
        method: 'PUT',
        headers: {
          apikey: config.publishableKey,
          Authorization: `Bearer ${invitation.accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ password }),
        cache: 'no-store',
      });
      if (!result.ok) throw new Error('invitation password update rejected');
      invitation = null;
      $('password').value = '';
      $('confirm').value = '';
      $('password-panel').hidden = true;
      showMessage('success', true);
    } catch (_) {
      showMessage('failed');
    } finally {
      button.disabled = false;
      button.textContent = copy[language].save;
    }
  });
})();
