import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Parses the fragment-based invite link used by the production email
/// template. Auth credentials remain in the URL fragment, never in a request
/// path or query sent to Cloudflare.
class StaffInviteLink {
  const StaffInviteLink._();

  static const route = '/staff-invite';
  static const actionQueryKey = 'auth';
  static const actionQueryValue = 'staff-invite';

  static String? tokenHashFromLocation(Uri location, {String? routeName}) {
    final candidates = <Uri?>[
      if (routeName != null) Uri.tryParse(routeName),
      Uri.tryParse(location.fragment),
      location,
    ];
    for (final candidate in candidates) {
      final value = candidate?.queryParameters['token_hash']?.trim();
      if (value != null && value.isNotEmpty && value.length <= 512) {
        return value;
      }
    }
    return null;
  }

  static bool isInviteRoute(Uri location, {String? routeName}) {
    final route = Uri.tryParse(routeName ?? '')?.path;
    if (route == StaffInviteLink.route) return true;
    final hashRoute = Uri.tryParse(location.fragment)?.path;
    if (hashRoute == StaffInviteLink.route) return true;
    return location.queryParameters[actionQueryKey] == actionQueryValue;
  }

  static bool isPasswordRecoveryRoute(Uri location, {String? routeName}) {
    final route = Uri.tryParse(routeName ?? '')?.path;
    if (route == '/password-recovery') return true;
    if (location.queryParameters['auth'] == 'password-recovery') return true;
    return Uri.tryParse(location.fragment)?.path == '/password-recovery';
  }
}

class StaffInviteAcceptanceScreen extends StatefulWidget {
  const StaffInviteAcceptanceScreen({
    super.key,
    required this.client,
    this.tokenHash,
  });

  final SupabaseClient client;
  final String? tokenHash;

  @override
  State<StaffInviteAcceptanceScreen> createState() =>
      _StaffInviteAcceptanceScreenState();
}

class _StaffInviteAcceptanceScreenState
    extends State<StaffInviteAcceptanceScreen> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _busy = false;
  bool _hidePassword = true;
  bool _hideConfirmation = true;
  String? _error;
  String? _verifiedUserId;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  String _message(String arabic, String english) =>
      Localizations.localeOf(context).languageCode == 'ar' ? arabic : english;

  Future<String> _verifyInvite() async {
    final previous = _verifiedUserId;
    if (previous != null && widget.client.auth.currentUser?.id == previous) {
      return previous;
    }
    final tokenHash = widget.tokenHash;
    if (tokenHash == null || tokenHash.isEmpty) {
      // The fallback redirect used by the staff-admin function is a Supabase
      // confirmation callback. Supabase Flutter has already exchanged that
      // callback for a session before this screen is built.
      final session = widget.client.auth.currentSession;
      final user = widget.client.auth.currentUser;
      if (session == null || user == null || session.user.id != user.id) {
        throw const _StaffInviteStateError('invalid');
      }
      _verifiedUserId = user.id;
      return user.id;
    }

    final verified = await widget.client.auth.verifyOTP(
      tokenHash: tokenHash,
      type: OtpType.invite,
    );
    final user = verified.user;
    if (user == null || widget.client.auth.currentUser?.id != user.id) {
      throw const _StaffInviteStateError('invalid');
    }
    _verifiedUserId = user.id;
    return user.id;
  }

  Future<void> _setPassword() async {
    final password = _password.text;
    if (password.length < 8) {
      setState(
        () => _error = _message(
          'يجب ألا تقل كلمة المرور عن 8 أحرف.',
          'Use at least 8 characters for the password.',
        ),
      );
      return;
    }
    if (password != _confirmation.text) {
      setState(
        () => _error = _message(
          'كلمتا المرور غير متطابقتين.',
          'The passwords do not match.',
        ),
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final userId = await _verifyInvite();
      final profile = await widget.client
          .from('staff_profiles')
          .select('role,is_active')
          .eq('user_id', userId)
          .maybeSingle();

      if (profile == null) {
        // The invite email can arrive just before the staff profile RPC
        // finishes. Keep the verified session so the recipient can retry.
        throw const _StaffInviteStateError('profile-pending');
      }
      final role = profile['role']?.toString();
      if (profile['is_active'] != true ||
          !const {'owner', 'manager', 'employee'}.contains(role)) {
        await widget.client.auth.signOut(scope: SignOutScope.local);
        _verifiedUserId = null;
        throw const _StaffInviteStateError('not-authorized');
      }

      if (widget.client.auth.currentUser?.id != userId) {
        _verifiedUserId = null;
        throw const _StaffInviteStateError('session-changed');
      }
      await widget.client.auth.updateUser(UserAttributes(password: password));
      await widget.client.auth.signOut(scope: SignOutScope.local);
      if (!mounted) return;
      _password.clear();
      _confirmation.clear();
      Navigator.of(context)
          .pushNamedAndRemoveUntil('/staff-login', (_) => false);
    } on _StaffInviteStateError catch (error) {
      if (mounted) {
        setState(
          () => _error = switch (error.reason) {
            'profile-pending' => _message(
              'تم التحقق من الدعوة، وجاري تجهيز ملف الموظف. أعد المحاولة بعد لحظات.',
              'The invitation is verified and the staff profile is still being prepared. Retry in a moment.',
            ),
            'not-authorized' => _message(
              'الدعوة غير مرتبطة بملف موظف نشط. تواصل مع مالك النظام.',
              'This invitation is not linked to an active staff profile. Contact the system owner.',
            ),
            'session-changed' => _message(
              'تغيرت جلسة الدخول أثناء التحقق. افتح رابط الدعوة مرة أخرى.',
              'The sign-in session changed during verification. Reopen the invitation link.',
            ),
            _ => _message(
              'رابط الدعوة غير صالح أو انتهت صلاحيته. اطلب من المالك إرسال دعوة جديدة.',
              'This invitation link is invalid or expired. Ask the owner for a new invitation.',
            ),
          },
        );
      }
    } on AuthException catch (error) {
      if (mounted) {
        // Do not expose tokens, email addresses, or raw Auth error details.
        setState(
          () => _error = error.statusCode == '429'
              ? _message(
                  'توجد محاولات كثيرة. انتظر قليلًا ثم أعد المحاولة.',
                  'Too many attempts. Wait briefly, then try again.',
                )
              : _message(
                  'تعذر إكمال الدعوة. تحقق من الاتصال أو اطلب رابطًا جديدًا من المالك.',
                  'The invitation could not be completed. Check the connection or ask the owner for a new link.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _message(
            'تعذر التحقق من الدعوة الآن. بقيت بياناتك دون تغيير؛ أعد المحاولة.',
            'The invitation could not be verified. Your account was not changed; retry.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    final ready =
        widget.tokenHash != null || widget.client.auth.currentSession != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(arabic ? 'إعداد حساب الموظف' : 'Set up staff account'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Card(
                elevation: 1,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.verified_user_outlined,
                        size: 52,
                        color: Color(0xFF123B70),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        arabic
                            ? 'مرحبًا بك في Sabiha Hub'
                            : 'Welcome to Sabiha Hub',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: const Color(0xFF123B70),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        arabic
                            ? 'أنشئ كلمة مرور لحساب الموظف. بعد الحفظ ستنتقل إلى دخول الموظفين.'
                            : 'Create a password for your staff account. After saving, you will continue to staff sign in.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      if (!ready)
                        Text(
                          arabic
                              ? 'افتح رابط الدعوة الكامل من البريد على هذا الجهاز والمتصفح.'
                              : 'Open the full invitation link from your email on this device and browser.',
                          textAlign: TextAlign.center,
                        )
                      else ...[
                        TextField(
                          key: const ValueKey('staff-invite-password'),
                          controller: _password,
                          obscureText: _hidePassword,
                          textDirection: TextDirection.ltr,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            labelText: arabic
                                ? 'كلمة المرور الجديدة'
                                : 'New password',
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _hidePassword = !_hidePassword,
                              ),
                              icon: Icon(
                                _hidePassword
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          key: const ValueKey('staff-invite-password-confirm'),
                          controller: _confirmation,
                          obscureText: _hideConfirmation,
                          textDirection: TextDirection.ltr,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            labelText: arabic
                                ? 'تأكيد كلمة المرور'
                                : 'Confirm password',
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _hideConfirmation = !_hideConfirmation,
                              ),
                              icon: Icon(
                                _hideConfirmation
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                              ),
                            ),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            key: const ValueKey('staff-invite-error'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                        const SizedBox(height: 22),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            key: const ValueKey('staff-invite-submit'),
                            onPressed: _busy ? null : _setPassword,
                            child: _busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    arabic
                                        ? 'حفظ كلمة المرور والمتابعة'
                                        : 'Save password and continue',
                                  ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context)
                                  .pushNamedAndRemoveUntil(
                                    '/staff-login',
                                    (_) => false,
                                  ),
                        child: Text(
                          arabic
                              ? 'العودة إلى دخول الموظفين'
                              : 'Return to staff sign in',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StaffInviteStateError implements Exception {
  const _StaffInviteStateError(this.reason);
  final String reason;
}
