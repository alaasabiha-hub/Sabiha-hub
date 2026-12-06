(() => {
  'use strict';

  const config = window.SABIHA_INVOICE_CONFIG || {};
  const expectedSupabaseUrl = 'https://aspijgoujajgyfgvdcav.supabase.co';
  const $ = (id) => document.getElementById(id);
  const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  let token = null;
  let accessToken = null;
  let english = false;
  const copy = {
    ar: {
      title: 'الفاتورة', intro: 'يعرض هذا الرابط الفاتورة بعد تسجيل الدخول والتحقق من صلاحية حسابك.',
      email: 'البريد الإلكتروني', password: 'كلمة المرور', login: 'تسجيل الدخول وعرض الفاتورة',
      logout: 'تسجيل الخروج', footer: 'لا تُعرض تفاصيل الفاتورة قبل تحقق الخادم من صلاحية الحساب.',
      invalidLink: 'رابط الفاتورة غير صالح أو غير متاح.', missingConfig: 'إعداد صفحة QA غير مكتمل.',
      signInFailed: 'تعذر تسجيل الدخول. تحقق من بيانات الحساب ثم أعد المحاولة.',
      unavailable: 'تعذر تحميل الفاتورة الآن. تحقق من الاتصال وحاول مرة أخرى.',
      unauthorized: 'هذه الفاتورة غير متاحة لهذا الحساب أو أن الرابط أُلغي.',
      invoice: 'رقم الفاتورة', issued: 'التاريخ والوقت', branch: 'الفرع',
      total: 'الإجمالي', discount: 'الخصم', tax: 'الضريبة المسجلة',
      paid: 'مدفوع', unpaid: 'غير مدفوع', refunded: 'مسترد', cancelled: 'ملغي',
      openApp: 'فتح في تطبيق Sabiha Hub', empty: 'لا توجد بنود لعرضها',
    },
    en: {
      title: 'Invoice', intro: 'Sign in to view this invoice. The server checks your account permission before showing any details.',
      email: 'Email address', password: 'Password', login: 'Sign in and view invoice',
      logout: 'Sign out', footer: 'Invoice details remain hidden until the server authorizes this account.',
      invalidLink: 'This invoice link is invalid or unavailable.', missingConfig: 'QA page configuration is incomplete.',
      signInFailed: 'Sign-in failed. Check your account details and try again.',
      unavailable: 'The invoice could not be loaded. Check the connection and try again.',
      unauthorized: 'This invoice is unavailable to this account or the link was revoked.',
      invoice: 'Invoice', issued: 'Issued', branch: 'Branch',
      total: 'Total', discount: 'Discount', tax: 'Recorded tax',
      paid: 'Paid', unpaid: 'Unpaid', refunded: 'Refunded', cancelled: 'Cancelled',
      openApp: 'Open in Sabiha Hub app', empty: 'No line items to display',
    },
  };
  const tr = (key) => copy[english ? 'en' : 'ar'][key];
  const safeConfig = () => config.supabaseUrl === expectedSupabaseUrl &&
    typeof config.publishableKey === 'string' && config.publishableKey.startsWith('sb_publishable_');
  const message = (text) => { $('message').textContent = text; $('message').hidden = false; };
  const clearMessage = () => { $('message').textContent = ''; $('message').hidden = true; };
  const element = (tag, className, text) => {
    const node = document.createElement(tag);
    if (className) node.className = className;
    node.textContent = text;
    return node;
  };
  const amount = (value) => {
    const number = Number(value);
    return Number.isFinite(number) ? new Intl.NumberFormat(english ? 'en-EG' : 'ar-EG', { maximumFractionDigits: 2 }).format(number) + ' EGP' : '—';
  };

  function renderLanguage() {
    document.documentElement.lang = english ? 'en' : 'ar';
    document.documentElement.dir = english ? 'ltr' : 'rtl';
    $('language').textContent = english ? 'العربية' : 'English';
    $('title').textContent = tr('title');
    document.title = 'Sabiha Hub | ' + tr('title');
    $('intro').textContent = tr('intro');
    $('email-label').textContent = tr('email');
    $('password-label').textContent = tr('password');
    $('login-button').textContent = tr('login');
    $('logout').textContent = tr('logout');
    $('footer').textContent = tr('footer');
    $('open-app').textContent = tr('openApp');
  }

  function clearInvoice() {
    $('invoice-number').textContent = '';
    $('payment-status').textContent = '';
    $('issued-at').textContent = '';
    $('branch-name').textContent = '';
    $('branch-address').textContent = '';
    $('lines').replaceChildren();
    $('totals').replaceChildren();
    $('invoice-panel').hidden = true;
  }

  function renderInvoice(documentData) {
    const snapshot = documentData && documentData.snapshot;
    if (!snapshot || typeof snapshot !== 'object' || !Array.isArray(snapshot.lines)) throw new Error('invalid_invoice');
    const branch = snapshot.branch || {};
    const lines = snapshot.lines;
    const nameKey = english ? 'name_en' : 'name_ar';
    $('invoice-number').textContent = `${tr('invoice')} ${documentData.invoice_id || ''}`;
    const status = String(documentData.payment_status || 'unpaid');
    $('payment-status').textContent = status === 'paid' ? tr('paid') :
      status === 'refunded' || status === 'partially_refunded' ? tr('refunded') :
      status === 'cancelled' ? tr('cancelled') : tr('unpaid');
    const dateValue = documentData.issued_at ? new Date(documentData.issued_at) : null;
    $('issued-at').textContent = `${tr('issued')}: ${dateValue && !Number.isNaN(dateValue.valueOf()) ? dateValue.toLocaleString(english ? 'en-EG' : 'ar-EG') : '—'}`;
    $('branch-name').textContent = `${tr('branch')}: ${branch[nameKey] || branch.name || ''}`;
    $('branch-address').textContent = english ? (branch.address_en || '') : (branch.address_ar || '');
    const linesNode = $('lines');
    for (const line of lines) {
      const row = element('div', 'line', '');
      const name = line[nameKey] || line.name || line.name_en || line.name_ar || '';
      row.append(element('span', 'line-name', `${name} × ${line.quantity ?? 1}`));
      row.append(element('span', 'line-total', amount(line.subtotal ?? line.total ?? 0)));
      linesNode.append(row);
    }
    if (lines.length === 0) linesNode.append(element('p', '', tr('empty')));
    const totals = $('totals');
    if (Number(snapshot.discount) > 0) {
      const discount = element('div', 'line', '');
      discount.append(element('span', '', tr('discount')));
      discount.append(element('span', 'line-total', '-' + amount(snapshot.discount)));
      totals.append(discount);
    }
    if (Number(snapshot.tax_amount) > 0) {
      const tax = element('div', 'line', '');
      tax.append(element('span', '', tr('tax')));
      tax.append(element('span', 'line-total', amount(snapshot.tax_amount)));
      totals.append(tax);
    }
    const total = element('div', 'total', '');
    total.append(element('span', '', tr('total')));
    total.append(element('span', '', amount(snapshot.total)));
    totals.append(total);
    $('login-panel').hidden = true;
    $('invoice-panel').hidden = false;
  }

  async function loadInvoice() {
    if (!accessToken || !token || !safeConfig()) return;
    clearMessage();
    try {
      const response = await fetch(new URL('/rest/v1/rpc/resolve_invoice_document', config.supabaseUrl), {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          apikey: config.publishableKey,
          Authorization: 'Bearer ' + accessToken,
        },
        body: JSON.stringify({ p_token: token }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      if (!response.ok) {
        let code = '';
        try { const result = await response.json(); code = String(result.code || result.error || ''); } catch (_) {}
        clearInvoice();
        message(response.status === 401 || response.status === 403 || code === '42501' ? tr('unauthorized') : tr('unavailable'));
        return;
      }
      renderInvoice(await response.json());
    } catch (_) {
      clearInvoice();
      message(tr('unavailable'));
    }
  }

  $('language').addEventListener('click', () => { english = !english; renderLanguage(); });
  $('open-app').addEventListener('click', (event) => {
    if (!token) event.preventDefault();
  });
  $('login-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    clearMessage();
    if (!safeConfig() || !token) { message(tr('missingConfig')); return; }
    const email = $('email').value.trim();
    const password = $('password').value;
    if (!email || !password) { message(tr('signInFailed')); return; }
    $('login-button').disabled = true;
    try {
      const response = await fetch(new URL('/auth/v1/token?grant_type=password', config.supabaseUrl), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', apikey: config.publishableKey },
        body: JSON.stringify({ email, password }),
        cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
      });
      $('password').value = '';
      if (!response.ok) throw new Error('sign_in_failed');
      const session = await response.json();
      if (typeof session.access_token !== 'string' || !session.user?.id) throw new Error('sign_in_failed');
      accessToken = session.access_token;
      await loadInvoice();
      if (!$('invoice-panel').hidden) $('login-panel').hidden = true;
      else { accessToken = null; $('login-panel').hidden = false; }
    } catch (_) {
      accessToken = null;
      $('login-panel').hidden = false;
      message(tr('signInFailed'));
    } finally {
      $('login-button').disabled = false;
    }
  });
  $('logout').addEventListener('click', () => {
    accessToken = null;
    $('email').value = '';
    $('password').value = '';
    clearInvoice();
    $('login-panel').hidden = false;
    clearMessage();
  });

  renderLanguage();
  const params = new URLSearchParams(location.search);
  token = params.get('invoice');
  // Remove the bearer-like locator from browser history and referrer sources;
  // the UUID remains in page memory only until navigation or sign-out.
  history.replaceState(null, '', location.pathname);
  if (!safeConfig()) message(tr('missingConfig'));
  else if (!token || !UUID.test(token)) message(tr('invalidLink'));
  else {
    token = token.toLowerCase();
    $('open-app').href = `sabiha-invoice://invoice/${token}`;
    $('open-app').hidden = false;
    $('login-panel').hidden = false;
  }
})();
