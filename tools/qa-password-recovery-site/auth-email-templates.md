# Sabiha Hub QA Auth email templates

Apply only to project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) in
Authentication → Emails → Templates. Keep the QA Site URL at
`https://sabiha-hub-qa-password-reset.pages.dev` and allow both the exact root
and `https://sabiha-hub-qa-password-reset.pages.dev/staff-invite.html` in the
Redirect URL allow list. These templates are intentionally different by Auth
flow: customer signup and password recovery deliver a one-time six-digit code;
staff invitations remain a one-time invitation link to the dedicated
`staff-invite.html` page. Replace each hosted template's entire subject and
body; do not append this HTML to Supabase's default content. Appending can show
the default message and markup together.

Use the corresponding subject and HTML for each Auth template. The hosted
official logo is the QA invoice site's static asset; it is public brand art and
contains no customer information.

For Reset password, replace the entire Body field with the HTML below. Do not
append it to Supabase's default link template. The QA dashboard previously had
the default recovery-link email plus the custom HTML appended as visible text;
that made the message contain both a link and an OTP and exposed markup. The
reset page is OTP-only and accepts the six-digit code.

Logo URL: `https://sabiha-hub-qa-invoices.pages.dev/sabiha-logo.png`

## Invite user (link; staff only)

Subject:

```text
Sabiha Hub | دعوة للانضمام إلى فريقنا / Staff invitation
```

HTML:

```html
<div style="margin:0;background:#f4f7fb;padding:28px 12px;font-family:Arial,sans-serif;color:#172b4d">
  <div style="max-width:560px;margin:auto;background:#fff;border:1px solid #e5ebf3;border-radius:16px;padding:28px;text-align:center">
    <img src="https://sabiha-hub-qa-invoices.pages.dev/sabiha-logo.png" alt="Sabiha Hub" width="168" style="display:block;width:168px;height:auto;max-width:100%;margin:0 auto 20px">
    <div lang="ar" dir="rtl" style="text-align:right">
      <h2 style="color:#123b70">دعوة للانضمام إلى فريق Sabiha Hub</h2>
      <p>دعاك مدير مخول لإنشاء حساب موظف. استخدم الزر أدناه لقبول الدعوة وإعداد حسابك.</p>
      <p style="text-align:center"><a href="{{ .ConfirmationURL }}" style="display:inline-block;background:#123b70;color:#fff;text-decoration:none;padding:13px 22px;border-radius:9px">قبول دعوة الموظف</a></p>
    </div>
    <hr style="border:0;border-top:1px solid #e5ebf3;margin:24px 0">
    <div lang="en" dir="ltr" style="text-align:left">
      <h2 style="color:#123b70">Join the Sabiha Hub team</h2>
      <p>An authorized manager invited you to create a staff account. Use the button below to accept and set up your account.</p>
      <p style="text-align:center"><a href="{{ .ConfirmationURL }}" style="display:inline-block;background:#123b70;color:#fff;text-decoration:none;padding:13px 22px;border-radius:9px">Accept staff invitation</a></p>
    </div>
    <p style="margin-top:24px;color:#68778d;font-size:12px">إذا لم تكن تتوقع هذه الدعوة، فتجاهل الرسالة. / If you were not expecting this invitation, you can ignore this email.</p>
  </div>
</div>
```

The owner-checked `staff-admin` function sends this invite with
`redirectTo=https://sabiha-hub-qa-password-reset.pages.dev/staff-invite.html`.
Supabase's `ConfirmationURL` verifies the single-use invite, then redirects to
that page with the invite session. The page accepts only `type=invite`, clears
the token from the address bar, and lets the invited person set a password.
Password reset and customer confirmation remain on their own routes.

## Confirm signup (six-digit OTP; customers)

Subject:

```text
Sabiha Hub | رمز تأكيد البريد / Email verification code
```

HTML:

```html
<div style="margin:0;background:#f4f7fb;padding:28px 12px;font-family:Arial,sans-serif;color:#172b4d">
  <div style="max-width:560px;margin:auto;background:#fff;border:1px solid #e5ebf3;border-radius:16px;padding:28px;text-align:center">
    <img src="https://sabiha-hub-qa-invoices.pages.dev/sabiha-logo.png" alt="Sabiha Hub" width="168" style="display:block;width:168px;height:auto;max-width:100%;margin:0 auto 20px">
    <div lang="ar" dir="rtl" style="text-align:right">
      <h2 style="color:#123b70">تأكيد البريد الإلكتروني</h2>
      <p>أدخل الرمز التالي في شاشة «التحقق من البريد» لإكمال إنشاء حسابك. لا تضغط رابطًا ولا تشارك الرمز مع أي شخص.</p>
      <p style="direction:ltr;text-align:center;font-size:32px;font-weight:700;letter-spacing:8px;color:#123b70;background:#f4f7fb;border-radius:10px;padding:16px">{{ .Token }}</p>
    </div>
    <hr style="border:0;border-top:1px solid #e5ebf3;margin:24px 0">
    <div lang="en" dir="ltr" style="text-align:left">
      <h2 style="color:#123b70">Confirm your email</h2>
      <p>Enter this code on the Verify Email screen to finish creating your account. Do not follow a link or share this code with anyone.</p>
      <p style="text-align:center;font-size:32px;font-weight:700;letter-spacing:8px;color:#123b70;background:#f4f7fb;border-radius:10px;padding:16px">{{ .Token }}</p>
    </div>
    <p style="margin-top:24px;color:#68778d;font-size:12px">إذا لم تبدأ إنشاء الحساب، فتجاهل الرسالة. / If you did not start signup, ignore this email.</p>
  </div>
</div>
```

## Reset password (six-digit recovery OTP)

Subject:

```text
Sabiha Hub | رمز استعادة كلمة المرور / Password reset code
```

HTML:

```html
<div style="margin:0;background:#f4f7fb;padding:28px 12px;font-family:Arial,sans-serif;color:#172b4d">
  <div style="max-width:560px;margin:auto;background:#fff;border:1px solid #e5ebf3;border-radius:16px;padding:28px;text-align:center">
    <img src="https://sabiha-hub-qa-invoices.pages.dev/sabiha-logo.png" alt="Sabiha Hub" width="168" style="display:block;width:168px;height:auto;max-width:100%;margin:0 auto 20px">
    <div lang="ar" dir="rtl" style="text-align:right">
      <h2 style="color:#123b70">استعادة كلمة المرور</h2>
      <p>أدخل رمز الاستعادة التالي في شاشة استعادة كلمة المرور. هذا الرمز مخصص لتغيير كلمة المرور فقط، ولا يؤكد بريدًا أو ينشئ حسابًا.</p>
      <p style="direction:ltr;text-align:center;font-size:32px;font-weight:700;letter-spacing:8px;color:#123b70;background:#f4f7fb;border-radius:10px;padding:16px">{{ .Token }}</p>
    </div>
    <hr style="border:0;border-top:1px solid #e5ebf3;margin:24px 0">
    <div lang="en" dir="ltr" style="text-align:left">
      <h2 style="color:#123b70">Reset your password</h2>
      <p>Enter this recovery code on the password reset screen. It is only for changing your password; it does not confirm an email or create an account.</p>
      <p style="text-align:center;font-size:32px;font-weight:700;letter-spacing:8px;color:#123b70;background:#f4f7fb;border-radius:10px;padding:16px">{{ .Token }}</p>
    </div>
    <p style="margin-top:24px;color:#68778d;font-size:12px">إذا لم تطلب الاستعادة، فتجاهل الرسالة. / If you did not request a reset, ignore this email.</p>
  </div>
</div>
```

Do not disable email confirmation. Do not use these QA templates in production
without separate review and approval.
