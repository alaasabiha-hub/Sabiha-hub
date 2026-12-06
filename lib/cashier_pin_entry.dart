import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cashier_branding.dart';
import 'cashier_pin_keypad.dart';

typedef CashierPinVerifier = Future<Map<String, dynamic>> Function(String pin);

/// Safe, localized PIN sign-in errors. These deliberately do not disclose
/// whether a particular employee/PIN exists or which employee is assigned.
String cashierPinLoginFailureMessage({
  required bool arabic,
  int? statusCode,
  bool deviceSessionError = false,
}) {
  String t(String ar, String en) => arabic ? ar : en;
  if (deviceSessionError) {
    return t(
      'تعذر تجديد جلسة الجهاز المحفوظة. لم يُلغَ اعتماد الجهاز؛ أعد المحاولة، وإذا استمر الخطأ اطلب من المالك مراجعة هذا الجهاز فقط.',
      'The saved device session could not be refreshed. Device approval was not revoked; retry, and if it persists ask the owner to review this device only.',
    );
  }
  if (statusCode == 429) {
    return t(
      'تم إيقاف محاولات PIN مؤقتًا لحماية الحساب. انتظر ثم حاول مرة أخرى أو تواصل مع المالك.',
      'PIN attempts are temporarily locked for security. Wait before retrying, or contact the owner.',
    );
  }
  if (statusCode == 403) {
    return t(
      'تعذر التحقق من اعتماد جهاز الكاشير لهذا الفرع. لم يتغير اعتماد الجهاز؛ اطلب من المالك مراجعة هذا الجهاز فقط.',
      'This cashier device could not be verified for its branch. Device approval was not changed; ask the owner to review this device only.',
    );
  }
  if (statusCode == 401) {
    return t(
      'لم يتم قبول الرمز. تحقق من PIN أو اطلب من المالك مراجعة صلاحية الدخول.',
      'The PIN was not accepted. Check the PIN or ask the owner to review sign-in access.',
    );
  }
  if (statusCode == 0) {
    return t(
      'تعذر الاتصال بخدمة تسجيل الدخول. بقي اعتماد الجهاز محفوظًا؛ تحقق من الاتصال ثم أعد المحاولة.',
      'Could not reach the sign-in service. Device approval remains saved; check the connection and retry.',
    );
  }
  if (statusCode != null && statusCode >= 500) {
    return t(
      'خدمة تسجيل الدخول غير متاحة مؤقتًا. لم يتغير اعتماد الجهاز؛ أعد المحاولة بعد قليل.',
      'The sign-in service is temporarily unavailable. Device approval was not changed; retry shortly.',
    );
  }
  return t(
    'تعذر إكمال تسجيل الدخول. اعتماد الجهاز لم يتغير؛ أعد المحاولة أو اطلب من المالك مراجعة هذا الجهاز.',
    'Sign-in could not be completed. Device approval was not changed; retry or ask the owner to review this device.',
  );
}

/// Some edge-function 401 responses mean the paired terminal Auth session is
/// missing/expired, while an actual PIN mismatch is also 401. Inspect only
/// the exact, non-sensitive server messages needed to separate those cases;
/// never surface the raw response to the cashier.
bool cashierPinFailureIsDeviceSession(Object error) {
  if (error is AuthException && error is! AuthRetryableFetchException) {
    return true;
  }
  if (error is! FunctionException || error.status != 401) return false;
  final details = error.details;
  final response = details is Map ? details : null;
  final code = response?['error_code']?.toString();
  if (code == 'device_session_missing' || code == 'device_session_expired') {
    return true;
  }
  final message = (response?['error'] ?? response?['message'])?.toString();
  final normalized = message?.trim().toLowerCase();
  return message == 'Sign in to the cashier first.' ||
      message == 'Your session expired. Sign in again.' ||
      normalized == 'invalid jwt' ||
      normalized == 'jwt expired' ||
      normalized == 'missing authorization header';
}

class CashierPinEntryScreen extends StatefulWidget {
  const CashierPinEntryScreen({
    super.key,
    required this.client,
    required this.onVerified,
    this.verifyPin,
    this.onLanguageChanged,
  });
  final SupabaseClient? client;
  final void Function(String token, String workerName) onVerified;
  final CashierPinVerifier? verifyPin;
  final Future<void> Function(String languageCode)? onLanguageChanged;

  @override
  State<CashierPinEntryScreen> createState() => _CashierPinEntryScreenState();
}

class _CashierPinEntryScreenState extends State<CashierPinEntryScreen> {
  String pin = '';
  bool busy = false;
  String? error;
  final FocusNode _keyboardFocus = FocusNode(debugLabel: 'cashier PIN input');
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleHardwareKeyboard);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKeyboard);
    _keyboardFocus.dispose();
    super.dispose();
  }

  bool _handleHardwareKeyboard(KeyEvent event) =>
      _handleKeyEvent(event) == KeyEventResult.handled;

  KeyEventResult _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final digitKeys = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.digit0: '0',
      LogicalKeyboardKey.digit1: '1',
      LogicalKeyboardKey.digit2: '2',
      LogicalKeyboardKey.digit3: '3',
      LogicalKeyboardKey.digit4: '4',
      LogicalKeyboardKey.digit5: '5',
      LogicalKeyboardKey.digit6: '6',
      LogicalKeyboardKey.digit7: '7',
      LogicalKeyboardKey.digit8: '8',
      LogicalKeyboardKey.digit9: '9',
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.numpad9: '9',
    };
    final digit = digitKeys[key];
    if (digit != null) {
      if (!busy) _digit(digit);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      if (!busy) _backspace();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (!busy) _clear();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (!busy && pin.length == 6) _submit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _digit(String digit) {
    if (!busy && pin.length < 6) {
      setState(() {
        pin += digit;
        error = null;
      });
    }
    _keyboardFocus.requestFocus();
  }

  void _clear() {
    if (!busy) {
      setState(() {
        pin = '';
        error = null;
      });
    }
    _keyboardFocus.requestFocus();
  }

  void _backspace() {
    if (!busy && pin.isNotEmpty) {
      setState(() {
        pin = pin.substring(0, pin.length - 1);
        error = null;
      });
    }
    _keyboardFocus.requestFocus();
  }

  Future<void> _submit() async {
    if (busy || pin.length != 6) {
      setState(
        () => error = t(
          'أدخل رمز الكاشير كاملًا من ٦ أرقام.',
          'Enter the complete six-digit cashier PIN.',
        ),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    _keyboardFocus.requestFocus();
    try {
      final result = widget.verifyPin == null
          ? await _verifyOnServer()
          : await widget.verifyPin!(pin);
      if (result['session_token'] is! String ||
          (result['worker_name'] is! String) ||
          (result['worker_name'] as String).trim().isEmpty) {
        throw StateError('${result['error'] ?? 'PIN verification failed.'}');
      }
      widget.onVerified(
        result['session_token'] as String,
        result['worker_name'] as String,
      );
    } catch (e) {
      if (!mounted) return;
      final statusCode = e is FunctionException ? e.status : null;
      final deviceSessionError = cashierPinFailureIsDeviceSession(e);
      setState(() {
        pin = '';
        // HTTP status comes from the server's safe error contract. Never show
        // raw exception details or identify whether a worker/PIN exists.
        error = cashierPinLoginFailureMessage(
          arabic: ar,
          statusCode: statusCode,
          deviceSessionError: deviceSessionError,
        );
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<Map<String, dynamic>> _verifyOnServer() async {
    final client = widget.client;
    if (client == null) throw StateError('Cashier sign-in is unavailable.');
    final session = client.auth.currentSession;
    if (session == null) throw AuthSessionMissingException();
    if (session.isExpired) await client.auth.refreshSession();
    Future<FunctionResponse> invokeVerification() => client.functions.invoke(
      'cashier-pin',
      body: {
        'action': 'verify',
        // The branch and employee identity are deliberately omitted. The
        // server resolves the branch from this paired terminal and maps the
        // PIN to an active worker within that branch.
        'data': {'pin': pin},
      },
    );
    late final FunctionResponse response;
    try {
      response = await invokeVerification();
    } catch (failure) {
      // A stale access JWT can be rejected before the function checks the PIN.
      // Retry exactly once only for an explicit session/JWT response; a real
      // PIN failure must never trigger a second verification attempt.
      if (!cashierPinFailureIsDeviceSession(failure)) rethrow;
      await client.auth.refreshSession();
      response = await invokeVerification();
    }
    final result = response.data;
    if (response.status < 200 || response.status >= 300 || result is! Map) {
      throw StateError('PIN verification failed.');
    }
    return Map<String, dynamic>.from(result);
  }

  @override
  Widget build(BuildContext context) {
    // Keep the entire lock-up visible on compact kiosk windows. Centering a
    // taller scroll view inside the app bar's remaining height can let its
    // initial viewport start above the visible body (the logo then appears
    // as a thin white strip beneath the app bar). Anchor the scroll content
    // at the top and compact the brand/spacings when vertical room is tight.
    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      child: Scaffold(
        backgroundColor: const Color(0xff071a36),
        appBar: AppBar(
          backgroundColor: const Color(0xff071a36),
          foregroundColor: Colors.white,
          title: Text(t('دخول الكاشير', 'Cashier sign-in')),
          actions: [
            CashierLanguageToggle(
              arabic: ar,
              onLanguageChanged: widget.onLanguageChanged,
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxHeight < 640;
              final logoHeight = compact ? 82.0 : 112.0;
              final horizontalPadding = constraints.maxWidth < 360
                  ? 16.0
                  : 24.0;
              return SingleChildScrollView(
                key: const ValueKey('cashier-pin-scroll-view'),
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  compact ? 8 : 16,
                  horizontalPadding,
                  compact ? 12 : 24,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 410),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Center(
                          child: CashierBrandLogo(
                            width: compact ? 136 : 150,
                            height: logoHeight,
                            padding: compact ? 4 : 6,
                          ),
                        ),
                        SizedBox(height: compact ? 6 : 10),
                        Text(
                          t(
                            'أدخل PIN الموظف · ٦ أرقام',
                            'Enter employee PIN · 6 digits',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                        SizedBox(height: compact ? 10 : 18),
                        Center(
                          child: Text(
                            '● ' * pin.length + '○ ' * (6 - pin.length),
                            key: const ValueKey('cashier_pin_length_indicator'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 25,
                              letterSpacing: 3,
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 10 : 16),
                        CashierPinKeypad(
                          busy: busy,
                          pinLength: pin.length,
                          compact: compact,
                          clearLabel: t('مسح', 'Clear'),
                          onDigit: _digit,
                          onClear: _clear,
                          onBackspace: _backspace,
                        ),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xffffb4ab)),
                            ),
                          ),
                        SizedBox(height: compact ? 8 : 12),
                        FilledButton.icon(
                          onPressed: busy || pin.length != 6 ? null : _submit,
                          icon: busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.login),
                          label: Text(
                            busy
                                ? t('جارٍ التحقق…', 'Verifying…')
                                : t('دخول', 'Sign in'),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xffd4b35b),
                            foregroundColor: const Color(0xff071a36),
                            minimumSize: const Size.fromHeight(52),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
