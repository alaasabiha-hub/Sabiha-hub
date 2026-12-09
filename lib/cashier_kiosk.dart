import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';
import 'cashier_branding.dart';
import 'cashier_invoice_draft.dart';
import 'cashier_pin_entry.dart';
import 'cashier_shifts.dart';
import 'web_auth_tab_platform_stub.dart'
    if (dart.library.js_interop) 'web_auth_tab_platform_web.dart'
    as web_auth_tab;

String cashierPairingFailureMessage({required bool arabic, Object? errorCode}) {
  String t(String a, String e) => arabic ? a : e;
  switch (errorCode) {
    case 'pairing_code_invalid':
      return t(
        'رمز الربط غير صالح أو منتهي أو سبق استخدامه. اطلب رمزًا جديدًا من المالك.',
        'The pairing code is invalid, expired, or already used. Ask the owner for a new code.',
      );
    case 'device_setup_failed':
      return t(
        'تم قبول رمز الربط واستهلاكه، لكن تعذر إكمال اعتماد الجهاز. اطلب من المالك إصدار رمز جديد بعد إصلاح المشكلة.',
        'The pairing code was accepted and consumed, but device setup did not finish. Ask the owner to issue a new code after the issue is fixed.',
      );
    case 'terminal_request_failed':
      return t(
        'تعذر إكمال اعتماد جهاز الكاشير. تحقق من جلسة المالك والاتصال ببيئة QA، ثم اطلب رمزًا جديدًا إذا استُهلك الرمز الحالي.',
        'Could not complete cashier terminal approval. Check the owner session and QA connection; request a new code if this one was consumed.',
      );
    case 'session_invalid':
      return t(
        'انتهت جلسة الكاشير السابقة أو لم تعد صالحة. أعد تحميل صفحة الجهاز ثم استخدم رمز ربط جديدًا إذا لم ينتقل إلى شاشة PIN.',
        'The previous terminal session expired or is invalid. Reload this kiosk page, then use a new pairing code if it does not reach the PIN screen.',
      );
    case 'pairing_session_establishment_failed':
      return t(
        'تم قبول رمز الربط، لكن تعذر حفظ جلسة الجهاز. أعد تحميل الصفحة. إذا بقي الجهاز عند شاشة الربط، اطلب من المالك رمزًا جديدًا.',
        'The pairing code was accepted, but this device could not save its session. Reload the page. If it remains on pairing, ask the owner for a new code.',
      );
    case 'pairing_network_failed':
      return t(
        'تعذر الاتصال بخدمة اعتماد الجهاز في QA. تحقق من اتصال الإنترنت ثم حاول مرة أخرى؛ لم نعرض تفاصيل تقنية أو بيانات اعتماد.',
        'Could not reach the QA device approval service. Check the connection and retry; credentials and technical details were not exposed.',
      );
    default:
      // Never place an untranslated server exception (or sensitive details)
      // directly into the bilingual cashier UI.
      return t(
        'تعذر اعتماد جهاز الكاشير.',
        'Cashier terminal approval failed.',
      );
  }
}

bool cashierTerminalRequiresOwnerRePair(Object error) {
  return cashierTerminalFailureKind(error) ==
      CashierTerminalFailureKind.terminalDenied;
}

/// A zero timeout explicitly disables only the local inactivity lock. The
/// server-issued PIN session still expires and every protected action remains
/// authorized by the server. Missing/invalid values retain the safe default.
int cashierIdleTimeoutSeconds(Object? value, {int fallback = 300}) {
  final seconds = value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '');
  if (seconds == 0) return 0;
  return (seconds ?? fallback).clamp(60, 3600);
}

Duration? cashierIdleTimeout(Object? value, {int fallback = 300}) {
  final seconds = cashierIdleTimeoutSeconds(value, fallback: fallback);
  return seconds == 0 ? null : Duration(seconds: seconds);
}

/// Limits background terminal-context traffic while the QA Data API is
/// degraded. Sensitive actions still perform their own server authorization;
/// this delay only controls the informational device-health probe.
Duration cashierTerminalAccessCheckDelay(int consecutiveFailures) {
  if (consecutiveFailures <= 0) return const Duration(minutes: 1);
  final minutes = switch (consecutiveFailures) {
    1 => 2,
    2 => 4,
    3 => 8,
    _ => 15,
  };
  return Duration(minutes: minutes);
}

/// Refresh the server-validated PIN session well before its eight-hour
/// boundary. A configured idle lock still locks the UI first; when the owner
/// selects Never, the server session can continue rolling while the approved
/// terminal remains authenticated and the worker PIN remains active.
Duration cashierPinSessionRenewalDelay(int consecutiveFailures) {
  // PIN sessions expire after eight hours. Renew well before the midpoint so
  // a delayed timer still leaves a margin; resume handling covers OS sleep.
  if (consecutiveFailures <= 0) return const Duration(hours: 2);
  final minutes = switch (consecutiveFailures) {
    1 => 2,
    2 => 4,
    3 => 8,
    _ => 15,
  };
  return Duration(minutes: minutes);
}

bool cashierPinRenewalRequiresLock(Object failure) {
  if (failure is AuthRetryableFetchException || failure is TimeoutException) {
    return false;
  }
  if (failure is PostgrestException) {
    return failure.code == '42501' || failure.code == '401';
  }
  return failure is AuthException;
}

String? cashierShiftPreflightReason(int openShiftCount) {
  if (openShiftCount == 1) return null;
  if (openShiftCount == 0) return 'open_shift_required';
  return 'multiple_open_shifts';
}

enum CashierTerminalFailureKind {
  terminalDenied,
  deviceSessionExpired,
  transient,
}

CashierTerminalFailureKind cashierTerminalFailureKind(Object error) {
  if (error is _CashierTerminalContextInvalid) {
    return CashierTerminalFailureKind.terminalDenied;
  }
  if (error is PostgrestException) {
    // 42501 is the explicit error raised by cashier_terminal_context when
    // the authenticated principal is not an active approved terminal.
    if (error.code == '42501') {
      return CashierTerminalFailureKind.terminalDenied;
    }
    // PostgREST/JWT authentication failures are not device revocations. A
    // refreshable/expired Auth session must not destroy the saved pairing.
    if (error.code == 'PGRST301' || error.code == '401') {
      return CashierTerminalFailureKind.deviceSessionExpired;
    }
  }
  if (error is AuthRetryableFetchException) {
    return CashierTerminalFailureKind.transient;
  }
  if (error is AuthException) {
    return CashierTerminalFailureKind.deviceSessionExpired;
  }
  return CashierTerminalFailureKind.transient;
}

enum CashierTerminalCheckDisposition {
  preserveSession,
  deviceSessionNeedsRefresh,
  ownerRePairRequired,
}

CashierTerminalCheckDisposition cashierTerminalCheckDisposition(
  Object failure,
) {
  switch (cashierTerminalFailureKind(failure)) {
    case CashierTerminalFailureKind.terminalDenied:
      return CashierTerminalCheckDisposition.ownerRePairRequired;
    case CashierTerminalFailureKind.deviceSessionExpired:
      return CashierTerminalCheckDisposition.deviceSessionNeedsRefresh;
    case CashierTerminalFailureKind.transient:
      return CashierTerminalCheckDisposition.preserveSession;
  }
}

class _CashierTerminalContextInvalid implements Exception {
  const _CashierTerminalContextInvalid();
}

Future<dynamic> readCashierTerminalContext(SupabaseClient client) async {
  final session = client.auth.currentSession;
  if (session == null) throw AuthSessionMissingException();
  if (session.isExpired) await client.auth.refreshSession();
  try {
    return await client
        .rpc('cashier_terminal_context')
        .timeout(const Duration(seconds: 20));
  } catch (failure) {
    if (cashierTerminalFailureKind(failure) !=
        CashierTerminalFailureKind.deviceSessionExpired) {
      rethrow;
    }
    // A stale access JWT can fail the first RPC even when its persisted
    // refresh token is still valid. Refresh once and retry against the same
    // server-resolved device identity; never sign out or create a new pair.
    await client.auth.refreshSession();
    return await client
        .rpc('cashier_terminal_context')
        .timeout(const Duration(seconds: 20));
  }
}

/// Root of the dedicated terminal build. Pairing establishes a branch-scoped
/// device Auth identity; every shift still starts with an employee PIN.
class CashierKioskStartup extends StatefulWidget {
  const CashierKioskStartup({
    super.key,
    required this.client,
    this.onLanguageChanged,
  });
  final SupabaseClient client;
  final Future<void> Function(String languageCode)? onLanguageChanged;

  @override
  State<CashierKioskStartup> createState() => _CashierKioskStartupState();
}

class _CashierKioskStartupState extends State<CashierKioskStartup> {
  Map<String, dynamic>? terminal;
  bool loading = true;
  bool retryableVerificationFailure = false;
  String? notice;

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    // _restoreTerminal may need localized messages when the saved device
    // session is absent or rejected. Defer it until the first frame so
    // Localizations is available from this State's context.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_restoreTerminal());
    });
  }

  Future<void> _restoreTerminal() async {
    if (widget.client.auth.currentSession == null) {
      if (mounted) {
        setState(() {
          loading = false;
          notice = t(
            'لا توجد جلسة معتمدة لهذا الجهاز. أدخل رمز ربط مؤقتًا يصدره المالك بعد التحقق من هويته.',
            'This device has no approved session. Enter a temporary pairing code issued by the owner after authentication.',
          );
        });
      }
      return;
    }
    await _loadTerminal();
  }

  Future<bool> _loadTerminal() async {
    try {
      final value = await readCashierTerminalContext(widget.client);
      if (value is! Map || value['branch_id'] is! String) {
        throw const _CashierTerminalContextInvalid();
      }
      if (!mounted) return false;
      setState(() {
        terminal = Map<String, dynamic>.from(value);
        loading = false;
        retryableVerificationFailure = false;
        notice = null;
      });
      return true;
    } catch (failure) {
      final disposition = cashierTerminalCheckDisposition(failure);
      final requiresOwnerRePair =
          disposition == CashierTerminalCheckDisposition.ownerRePairRequired;
      if (requiresOwnerRePair) {
        await widget.client.auth.signOut(scope: SignOutScope.local);
      }
      if (mounted) {
        setState(() {
          terminal = null;
          loading = false;
          retryableVerificationFailure = !requiresOwnerRePair;
          notice = requiresOwnerRePair
              ? t(
                  'تعذر التحقق من اعتماد هذا الجهاز. اطلب من المالك مراجعة هذا الجهاز ثم إصدار رمز ربط مؤقت.',
                  'This device approval could not be verified. Ask the owner to review this device and issue a temporary pairing code.',
                )
              : disposition ==
                    CashierTerminalCheckDisposition.deviceSessionNeedsRefresh
              ? t(
                  'تعذر تجديد جلسة الجهاز. لم يُلغَ اعتماد الجهاز ولم تُمسح بيانات ربطه. أعد المحاولة؛ وإذا استمر الخطأ اطلب من المالك مراجعة هذا الجهاز وحده.',
                  'The device session could not be refreshed. Device approval and saved pairing were not removed. Retry; if it persists, ask the owner to review this device only.',
                )
              : t(
                  'تعذر الاتصال للتحقق من الجهاز. لم يتغير اعتماده. أعد المحاولة.',
                  'The device could not be verified because the connection failed. Its approval was not changed. Retry.',
                );
        });
      }
      return false;
    }
  }

  Future<void> _paired() async {
    if (mounted) setState(() => loading = true);
    await _loadTerminal();
  }

  Future<void> _openOwnerApprovedPairing(String deviceLabel) async {
    if (!mounted) return;
    setState(() {
      terminal = null;
      loading = false;
      retryableVerificationFailure = false;
      notice = t(
        'تعذر التحقق من جلسة جهاز «$deviceLabel». راجع هذا الجهاز وحده في إدارة الموظفين، وألغِ اعتماده إن كان ما زال ظاهرًا كنشط، ثم أصدر له رمز ربط جديدًا بموافقة المالك. الأجهزة الأخرى لن تتأثر.',
        'The session for “$deviceLabel” could not be verified. Review only this device in Employee management, revoke it if it still appears active, then issue a new owner-approved pairing code. Other devices are unchanged.',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final contextData = terminal;
    if (contextData == null) {
      if (retryableVerificationFailure) {
        return CashierTerminalRetryScreen(
          notice: notice,
          onLanguageChanged: widget.onLanguageChanged,
          onRetry: () async {
            if (mounted) setState(() => loading = true);
            await _loadTerminal();
          },
        );
      }
      return CashierTerminalPairScreen(
        client: widget.client,
        initialNotice: notice,
        onLanguageChanged: widget.onLanguageChanged,
        onPaired: _paired,
      );
    }
    final branch = contextData['branch_id'].toString();
    return CashierKioskSession(
      key: ValueKey('${contextData['terminal_id']}:$branch'),
      client: widget.client,
      terminalId: contextData['terminal_id'].toString(),
      branch: branch,
      deviceLabel:
          contextData['device_label']?.toString() ?? 'Cashier terminal',
      idleTimeout: cashierIdleTimeout(contextData['idle_timeout_seconds']),
      onLanguageChanged: widget.onLanguageChanged,
      onOwnerApprovedRePair: () => _openOwnerApprovedPairing(
        contextData['device_label']?.toString() ?? 'Cashier terminal',
      ),
    );
  }
}

class CashierTerminalRetryScreen extends StatelessWidget {
  const CashierTerminalRetryScreen({
    super.key,
    required this.onRetry,
    this.notice,
    this.onLanguageChanged,
  });

  final Future<void> Function() onRetry;
  final String? notice;
  final Future<void> Function(String languageCode)? onLanguageChanged;

  @override
  Widget build(BuildContext context) {
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    final retryLabel = arabic ? 'إعادة المحاولة' : 'Retry';
    return Scaffold(
      backgroundColor: const Color(0xff071a36),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: CashierLanguageToggle(
                  arabic: arabic,
                  onLanguageChanged: onLanguageChanged,
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CashierBrandLogo(),
                        const SizedBox(height: 20),
                        Text(
                          notice ??
                              (arabic
                                  ? 'تعذر الاتصال للتحقق من الجهاز. لم يتغير اعتماده.'
                                  : 'The device could not be verified because the connection failed. Its approval was not changed.'),
                          key: const Key('cashier-terminal-retry-notice'),
                          style: const TextStyle(color: Colors.white),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          key: const Key('cashier-terminal-startup-retry'),
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh),
                          label: Text(retryLabel),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CashierTerminalPairScreen extends StatefulWidget {
  const CashierTerminalPairScreen({
    super.key,
    required this.client,
    required this.onPaired,
    this.initialNotice,
    this.onLanguageChanged,
  });
  final SupabaseClient client;
  final Future<void> Function() onPaired;
  final String? initialNotice;
  final Future<void> Function(String languageCode)? onLanguageChanged;

  @override
  State<CashierTerminalPairScreen> createState() =>
      _CashierTerminalPairScreenState();
}

class _CashierTerminalPairScreenState extends State<CashierTerminalPairScreen> {
  final code = TextEditingController();
  bool busy = false;
  String? error;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    if (busy) return;
    final value = code.text.trim();
    if (value.length < 40 || value.length > 50) {
      setState(
        () =>
            error = t('أدخل رمز الربط كاملًا.', 'Enter the full pairing code.'),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    // Pairing is deliberately a public-key, one-time-code exchange. Do not
    // attach or refresh an old terminal session to this request.
    final pairingClient = SupabaseClient(
      AppConfig.supabaseUrl,
      AppConfig.supabasePublishableKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    try {
      final response = await pairingClient.functions.invoke(
        'cashier-terminal',
        body: {
          'action': 'pair',
          'data': {'pairing_code': value},
        },
      );
      final result = response.data;
      if (response.status < 200 || response.status >= 300 || result is! Map) {
        throw _CashierPairingRequestException(
          cashierPairingFailureMessage(
            arabic: ar,
            errorCode: result is Map ? result['error_code'] : null,
          ),
        );
      }
      final session = result['session'];
      final accessToken = session is Map ? session['access_token'] : null;
      final refreshToken = session is Map ? session['refresh_token'] : null;
      if (result['paired'] != true ||
          accessToken is! String ||
          accessToken.isEmpty ||
          refreshToken is! String ||
          refreshToken.isEmpty) {
        throw StateError('The server did not confirm device pairing.');
      }
      // Restore the session from both freshly-issued tokens. Supplying the
      // access token avoids an unnecessary refresh-token exchange at the exact
      // moment a one-use pairing code has already been consumed.
      try {
        await widget.client.auth.signOut(scope: SignOutScope.local);
      } catch (_) {
        // Local sign-out clears stale kiosk state before saving the new pair.
      }
      final auth = await widget.client.auth.setSession(
        refreshToken,
        accessToken: accessToken,
      );
      if (auth.session == null) {
        throw const _CashierPairingSessionException();
      }
      code.clear();
      await widget.onPaired();
    } catch (e) {
      if (!mounted) return;
      final invalidRefresh =
          e is AuthException &&
          (e.message.toLowerCase().contains('invalid refresh token') ||
              e.code == 'refresh_token_not_found' ||
              e.code == 'invalid_grant');
      final invalidPairingSession =
          e is AuthException &&
          (e.message.toLowerCase().contains('session not found') ||
              e.code == 'session_not_found');
      final functionDetails = e is FunctionException ? e.details : null;
      final functionErrorCode = functionDetails is Map
          ? functionDetails['error_code']?.toString()
          : null;
      final functionFailureMessage = e is FunctionException
          ? cashierPairingFailureMessage(
              arabic: ar,
              errorCode:
                  functionErrorCode ??
                  (e.status == 401
                      ? 'pairing_code_invalid'
                      : e.status == 502
                      ? 'device_setup_failed'
                      : e.status == 0
                      ? 'pairing_network_failed'
                      : 'terminal_request_failed'),
            )
          : null;
      final fallbackMessage =
          functionFailureMessage ??
          cashierPairingFailureMessage(
            arabic: ar,
            errorCode: 'terminal_request_failed',
          );
      setState(() {
        error = e is _CashierPairingRequestException
            ? e.message
            : e is _CashierPairingSessionException
            ? cashierPairingFailureMessage(
                arabic: ar,
                errorCode: 'pairing_session_establishment_failed',
              )
            : invalidPairingSession
            ? cashierPairingFailureMessage(
                arabic: ar,
                errorCode: 'pairing_session_establishment_failed',
              )
            : invalidRefresh
            ? cashierPairingFailureMessage(
                arabic: ar,
                errorCode: 'session_invalid',
              )
            : fallbackMessage;
      });
    } finally {
      await pairingClient.dispose();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff071a36),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: CashierLanguageToggle(
                arabic: ar,
                onLanguageChanged: widget.onLanguageChanged,
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Card(
                  margin: const EdgeInsets.all(24),
                  color: const Color(0xff10294c),
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CashierBrandLogo(width: 156, height: 128),
                        const SizedBox(height: 8),
                        Text(
                          t('اعتماد جهاز الكاشير', 'Approve cashier terminal'),
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 20),
                        if (widget.initialNotice != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              widget.initialNotice!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ),
                        TextField(
                          key: const Key('cashier-terminal-pairing-code'),
                          controller: code,
                          enabled: !busy,
                          textAlign: TextAlign.center,
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[A-Za-z0-9_-]'),
                            ),
                          ],
                          decoration: InputDecoration(
                            labelText: t(
                              'رمز الربط المؤقت',
                              'Temporary pairing code',
                            ),
                            errorText: error,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: busy ? null : _pair,
                            icon: busy
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.link),
                            label: Text(
                              t('اعتماد هذا الجهاز', 'Approve this device'),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          t(
                            'الرمز صالح مرة واحدة ولمدة قصيرة. بعد الاعتماد سيطلب الجهاز PIN الموظف عند كل بدء وردية.',
                            'The code expires quickly and works once. After pairing, employees enter their PIN to start each shift.',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _CashierPairingSessionException implements Exception {
  const _CashierPairingSessionException();
}

class _CashierPairingRequestException implements Exception {
  const _CashierPairingRequestException(this.message);
  final String message;
}

/// Stores only the reference to a server-side cashier draft. Draft contents,
/// prices, identity and payment state are never stored on this device. The
/// server's reviewed-draft RPC rechecks branch, PIN session and permissions
/// before any saved order is restored.
class CashierActiveDraftReferenceStore {
  CashierActiveDraftReferenceStore({
    required this.terminalId,
    required this.branchId,
  }) {
    if (!_uuid.hasMatch(terminalId) || !_uuid.hasMatch(branchId)) {
      throw ArgumentError('Invalid cashier terminal context');
    }
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  final String terminalId;
  final String branchId;

  String get preferenceKey =>
      'cashier_active_draft_v1_${terminalId.toLowerCase()}_${branchId.toLowerCase()}';
  String get clearedKey =>
      'cashier_active_draft_cleared_v1_${terminalId.toLowerCase()}_${branchId.toLowerCase()}';

  Future<String?> read() async {
    final preferences = await SharedPreferences.getInstance();
    // Keep an explicit tombstone for "start a new ticket". If an older
    // callback or another tab races with removal of the UUID, the tombstone
    // still prevents a stale order from becoming the active ticket at restart.
    if (preferences.getBool(clearedKey) == true) return null;
    final value = preferences.getString(preferenceKey);
    if (value == null) return null;
    if (_uuid.hasMatch(value)) return value;
    await preferences.remove(preferenceKey);
    return null;
  }

  Future<void> write(String? draftId) async {
    final preferences = await SharedPreferences.getInstance();
    if (draftId == null) {
      if (!await preferences.setBool(clearedKey, true)) {
        throw StateError('Cashier active draft clear could not be saved');
      }
      await preferences.remove(preferenceKey);
      return;
    }
    if (!_uuid.hasMatch(draftId)) {
      throw ArgumentError('Invalid cashier draft reference');
    }
    if (!await preferences.setString(preferenceKey, draftId)) {
      throw StateError('Cashier draft reference could not be saved');
    }
    await preferences.remove(clearedKey);
  }
}

class CashierKioskSession extends StatefulWidget {
  const CashierKioskSession({
    super.key,
    required this.client,
    required this.terminalId,
    required this.branch,
    required this.deviceLabel,
    required this.idleTimeout,
    required this.onOwnerApprovedRePair,
    this.onLanguageChanged,
  });
  final SupabaseClient client;
  final String terminalId;
  final String branch;
  final String deviceLabel;
  final Duration? idleTimeout;
  final Future<void> Function() onOwnerApprovedRePair;
  final Future<void> Function(String languageCode)? onLanguageChanged;

  @override
  State<CashierKioskSession> createState() => _CashierKioskSessionState();
}

class _CashierKioskSessionState extends State<CashierKioskSession>
    with WidgetsBindingObserver {
  late final SupabaseCashierCartGateway gateway = SupabaseCashierCartGateway(
    widget.client,
  );
  Timer? idleTimer, accessTimer, pinSessionRenewalTimer;
  bool locked = true, terminalUnavailable = false, checkingAccess = false;
  bool restoringPinSession = true;
  bool pinSessionVerificationUnavailable = false;
  bool checkingShift = false;
  int _accessCheckFailures = 0;
  int _pinSessionRenewalFailures = 0;
  bool _pinSessionRenewalInFlight = false;
  DateTime? _lastPinActivity;
  Duration? _effectiveIdleTimeout;
  String? cashierName;
  String? activeDraftId;
  late Future<void> _activeDraftReferenceReady;
  Future<void> _activeDraftReferenceWrites = Future<void>.value();
  String? error;
  String? shiftGateReason;

  CashierActiveDraftReferenceStore get _activeDraftReferenceStore =>
      CashierActiveDraftReferenceStore(
        terminalId: widget.terminalId,
        branchId: widget.branch,
      );

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  Widget _terminalMessage(Widget content) => Scaffold(
    backgroundColor: const Color(0xff071a36),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: CashierLanguageToggle(
                arabic: ar,
                onLanguageChanged: widget.onLanguageChanged,
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CashierBrandLogo(),
                      const SizedBox(height: 18),
                      content,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _effectiveIdleTimeout = widget.idleTimeout;
    _activeDraftReferenceReady = _loadActiveDraftReference();
    _resetIdleTimer();
    _scheduleAccessCheck();
    unawaited(_restoreCashierPinSession());
  }

  Future<void> _restoreCashierPinSession() async {
    final saved = web_auth_tab.readCashierPinSession(
      widget.terminalId,
      widget.branch,
    );
    if (saved == null) {
      if (mounted) {
        setState(() {
          restoringPinSession = false;
          pinSessionVerificationUnavailable = false;
        });
      }
      return;
    }
    final token = saved['token'];
    final activity = saved['last_activity_ms'];
    if (token is! String || activity is! int) {
      await web_auth_tab.clearCashierPinSession(
        widget.terminalId,
        widget.branch,
      );
      if (mounted) setState(() => restoringPinSession = false);
      return;
    }
    final lastActivity = DateTime.fromMillisecondsSinceEpoch(activity);
    final now = DateTime.now();
    _lastPinActivity = lastActivity;
    final timeout = _effectiveIdleTimeout;
    if (lastActivity.isAfter(now.add(const Duration(seconds: 30))) ||
        (timeout != null && now.difference(lastActivity) >= timeout)) {
      await web_auth_tab.clearCashierPinSession(
        widget.terminalId,
        widget.branch,
      );
      if (mounted) setState(() => restoringPinSession = false);
      return;
    }

    widget.client.headers = {
      ...widget.client.headers,
      'x-cashier-pin-session': token,
    };
    try {
      final value = await widget.client
          .rpc(
            'cashier_pin_resume_context',
            params: {'p_branch': widget.branch},
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted || value is! Map || value['worker_name'] is! String) {
        throw StateError('Cashier PIN session could not be restored');
      }
      setState(() {
        restoringPinSession = false;
        pinSessionVerificationUnavailable = false;
        locked = false;
        checkingShift = true;
        cashierName = value['worker_name'].toString();
        error = null;
      });
      _resetIdleTimer();
      _schedulePinSessionRenewal();
      await _checkShiftBeforeSale();
    } catch (failure) {
      final rejected = cashierPinRenewalRequiresLock(failure);
      final headers = Map<String, String>.from(widget.client.headers)
        ..remove('x-cashier-pin-session');
      widget.client.headers = headers;
      if (rejected) {
        await web_auth_tab.clearCashierPinSession(
          widget.terminalId,
          widget.branch,
        );
      }
      if (mounted) {
        setState(() {
          restoringPinSession = false;
          // A network failure is not a logout signal. Keep the tab-scoped PIN
          // token and offer server revalidation without asking for the PIN.
          locked = true;
          pinSessionVerificationUnavailable = !rejected;
          error = rejected
              ? t(
                  'انتهت جلسة PIN أو أُلغي اعتمادها. أدخل PIN مجددًا للمتابعة.',
                  'The PIN session expired or was revoked. Enter PIN again to continue.',
                )
              : t(
                  'تعذر التحقق من جلسة PIN مؤقتًا. بقي اعتماد الجهاز محفوظًا؛ تحقق من الاتصال ثم أعد المحاولة.',
                  'Could not verify the PIN session temporarily. Device approval remains intact; check the connection and retry.',
                );
        });
      }
    }
  }

  Future<void> _retryCashierPinRestore() async {
    if (!mounted) return;
    setState(() {
      restoringPinSession = true;
      pinSessionVerificationUnavailable = false;
      error = null;
    });
    await _restoreCashierPinSession();
  }

  Future<void> _loadActiveDraftReference() async {
    try {
      activeDraftId = await _activeDraftReferenceStore.read();
    } catch (_) {
      // Local storage contains only a draft UUID. If it is unavailable, the
      // server-side open-drafts list remains the recovery path.
      activeDraftId = null;
    }
  }

  Future<void> _rememberActiveDraftReference(String? draftId) async {
    if (!mounted) return;
    if (activeDraftId != draftId) setState(() => activeDraftId = draftId);
    _activeDraftReferenceWrites = _activeDraftReferenceWrites.then((_) async {
      try {
        await _activeDraftReferenceStore.write(draftId);
      } catch (_) {
        // Never block checkout or erase the server-side draft when device
        // storage is temporarily unavailable.
      }
    });
    await _activeDraftReferenceWrites;
  }

  void _scheduleAccessCheck() {
    accessTimer?.cancel();
    if (!mounted || terminalUnavailable) return;
    accessTimer = Timer(
      cashierTerminalAccessCheckDelay(_accessCheckFailures),
      _checkDevice,
    );
  }

  Future<void> _checkDevice() async {
    if (checkingAccess || terminalUnavailable) return;
    checkingAccess = true;
    try {
      final contextData = await readCashierTerminalContext(widget.client)
          .timeout(const Duration(seconds: 12));
      _accessCheckFailures = 0;
      if (contextData is Map) {
        final updatedTimeout = cashierIdleTimeout(
          contextData['idle_timeout_seconds'],
        );
        if (mounted && updatedTimeout != _effectiveIdleTimeout) {
          setState(() => _effectiveIdleTimeout = updatedTimeout);
          _resetIdleTimer();
        }
      }
      if (mounted && error != null && !terminalUnavailable) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'عاد الاتصال بالخادم. يمكنك المتابعة.',
                'Server connection restored. You can continue.',
              ),
            ),
          ),
        );
        setState(() {
          error = null;
        });
      }
    } catch (failure) {
      if (!mounted) return;
      _accessCheckFailures++;
      final disposition = cashierTerminalCheckDisposition(failure);
      final requiresOwnerRePair =
          disposition == CashierTerminalCheckDisposition.ownerRePairRequired;
      final deviceSessionExpired =
          disposition ==
          CashierTerminalCheckDisposition.deviceSessionNeedsRefresh;
      final priorError = error;
      if (requiresOwnerRePair || deviceSessionExpired) {
        pinSessionRenewalTimer?.cancel();
      }
      setState(() {
        if (requiresOwnerRePair) {
          locked = true;
          cashierName = null;
          terminalUnavailable = true;
          error = t(
            'رفض الخادم اعتماد هذا الجهاز أو انتهت جلسته. يلزم اعتماد المالك قبل المتابعة.',
            'The server rejected this device approval or its session expired. Owner approval is required before continuing.',
          );
        } else if (deviceSessionExpired) {
          // End only the employee's PIN session when the device Auth session
          // cannot be refreshed. Keep the paired terminal Auth state intact.
          locked = true;
          cashierName = null;
          error = t(
            'انتهت جلسة موظف الكاشير بسبب تعذر تجديد جلسة الجهاز. بقي اعتماد الجهاز محفوظًا؛ أعد التحقق قبل إدخال PIN جديد.',
            'The cashier PIN session was locked because the device session could not be refreshed. Device approval remains saved; verify the device before entering a new PIN.',
          );
        } else {
          // A transport failure does not revoke a terminal or cashier PIN
          // session. Keep the order visible; collection remains server-gated.
          error = t(
            'الاتصال بالخادم غير متاح مؤقتًا. بقي الطلب وجلسة الكاشير كما هما؛ أعد المحاولة عند عودة الاتصال.',
            'The server is temporarily unreachable. Your order and cashier session are preserved; retry when the connection returns.',
          );
        }
      });
      if (terminalUnavailable) {
        final headers = Map<String, String>.from(widget.client.headers)
          ..remove('x-cashier-pin-session');
        widget.client.headers = headers;
        await web_auth_tab.clearCashierPinSession(
          widget.terminalId,
          widget.branch,
        );
        await widget.client.auth.signOut(scope: SignOutScope.local);
      } else if (deviceSessionExpired) {
        pinSessionRenewalTimer?.cancel();
        final headers = Map<String, String>.from(widget.client.headers)
          ..remove('x-cashier-pin-session');
        widget.client.headers = headers;
        await web_auth_tab.clearCashierPinSession(
          widget.terminalId,
          widget.branch,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(error!),
              action: SnackBarAction(
                label: t('إعادة التحقق', 'Retry verification'),
                onPressed: () => unawaited(_checkDevice()),
              ),
              duration: const Duration(seconds: 10),
            ),
          );
      } else if (priorError == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(error!),
              action: SnackBarAction(
                label: t('إعادة المحاولة', 'Retry'),
                onPressed: () => unawaited(_checkDevice()),
              ),
              duration: const Duration(seconds: 8),
            ),
          );
      }
    } finally {
      checkingAccess = false;
      _scheduleAccessCheck();
    }
  }

  Future<void> _openRePairForm() async {
    pinSessionRenewalTimer?.cancel();
    final headers = Map<String, String>.from(widget.client.headers)
      ..remove('x-cashier-pin-session');
    widget.client.headers = headers;
    await web_auth_tab.clearCashierPinSession(widget.terminalId, widget.branch);
    try {
      await widget.client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {
      // The local session may already have expired; pairing still requires a
      // fresh one-use code issued by the owner.
    }
    if (mounted) await widget.onOwnerApprovedRePair();
  }

  void _resetIdleTimer() {
    idleTimer?.cancel();
    final token = widget.client.headers['x-cashier-pin-session'];
    if (!locked && token != null) {
      _lastPinActivity = DateTime.now();
      unawaited(
        web_auth_tab.writeCashierPinSession(
          widget.terminalId,
          widget.branch,
          token,
          DateTime.now(),
        ),
      );
    }
    final timeout = _effectiveIdleTimeout;
    if (timeout != null) idleTimer = Timer(timeout, _lock);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed ||
        locked ||
        terminalUnavailable ||
        widget.client.headers['x-cashier-pin-session'] == null) {
      return;
    }
    final timeout = _effectiveIdleTimeout;
    final lastActivity = _lastPinActivity;
    if (timeout != null &&
        lastActivity != null &&
        DateTime.now().difference(lastActivity) >= timeout) {
      _lock();
      return;
    }
    // A backgrounded/suspended page may miss timer delivery. Revalidate the
    // existing PIN session immediately on resume; never create or restore an
    // expired/revoked session without a new employee PIN.
    unawaited(_renewCashierPinSession());
  }

  void _lock() {
    if (!mounted || terminalUnavailable) return;
    pinSessionRenewalTimer?.cancel();
    final headers = Map<String, String>.from(widget.client.headers)
      ..remove('x-cashier-pin-session');
    widget.client.headers = headers;
    unawaited(
      web_auth_tab.clearCashierPinSession(widget.terminalId, widget.branch),
    );
    setState(() {
      locked = true;
      cashierName = null;
      error = null;
    });
    _resetIdleTimer();
  }

  void _unlock(String token, String workerName) {
    widget.client.headers = {
      ...widget.client.headers,
      'x-cashier-pin-session': token,
    };
    unawaited(
      web_auth_tab.writeCashierPinSession(
        widget.terminalId,
        widget.branch,
        token,
        DateTime.now(),
      ),
    );
    setState(() {
      locked = false;
      checkingShift = true;
      cashierName = workerName;
      error = null;
      shiftGateReason = null;
    });
    _resetIdleTimer();
    _schedulePinSessionRenewal();
    unawaited(_checkShiftBeforeSale());
  }

  void _schedulePinSessionRenewal() {
    pinSessionRenewalTimer?.cancel();
    if (!mounted ||
        locked ||
        widget.client.headers['x-cashier-pin-session'] == null) {
      return;
    }
    pinSessionRenewalTimer = Timer(
      cashierPinSessionRenewalDelay(_pinSessionRenewalFailures),
      _renewCashierPinSession,
    );
  }

  Future<void> _renewCashierPinSession() async {
    if (!mounted ||
        locked ||
        widget.client.headers['x-cashier-pin-session'] == null ||
        _pinSessionRenewalInFlight) {
      return;
    }
    _pinSessionRenewalInFlight = true;
    try {
      final value = await widget.client
          .rpc(
            'cashier_pin_resume_context',
            params: {'p_branch': widget.branch},
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted || locked) return;
      if (value is! Map || value['worker_name'] is! String) {
        throw StateError('Cashier PIN session could not be renewed');
      }
      _pinSessionRenewalFailures = 0;
      _schedulePinSessionRenewal();
    } catch (failure) {
      if (!mounted || locked) return;
      if (cashierPinRenewalRequiresLock(failure)) {
        // Device approval and the server-side draft remain intact. A rejected
        // PIN session requires a fresh employee PIN before more mutations.
        _lock();
        return;
      }
      // A temporary network failure is not a logout signal. Keep the existing
      // PIN token and open order; retry with bounded backoff before expiry.
      _pinSessionRenewalFailures++;
      _schedulePinSessionRenewal();
    } finally {
      _pinSessionRenewalInFlight = false;
    }
  }

  Future<bool> _checkShiftBeforeSale() async {
    if (!mounted || locked) return false;
    final actor = widget.client.auth.currentUser?.id;
    if (actor == null) {
      if (mounted) {
        setState(() {
          checkingShift = false;
          shiftGateReason = 'session_unavailable';
        });
      }
      return false;
    }
    try {
      // Run the same server-side branch permission check used by cashier
      // workflows immediately after PIN verification, before the cashier can
      // build a cart or reach the payment dialog.
      await widget.client.rpc(
        'cashier_pin_context',
        params: {'p_branch': widget.branch},
      );
      final openShifts = await widget.client
          .from('business_cashier_shifts')
          .select('shift_id')
          .eq('branch_id', widget.branch)
          .eq('cashier_id', actor)
          .eq('status', 'open')
          .limit(2);
      await _activeDraftReferenceReady;
      if (!mounted || locked || widget.client.auth.currentUser?.id != actor) {
        return false;
      }
      final count = (openShifts as List).length;
      setState(() {
        checkingShift = false;
        shiftGateReason = cashierShiftPreflightReason(count);
        error = null;
      });
      return count == 1;
    } on PostgrestException catch (failure) {
      if (!mounted || locked) return false;
      setState(() {
        checkingShift = false;
        shiftGateReason = failure.code == '42501'
            ? 'cashier_permission_required'
            : 'shift_status_unavailable';
      });
      return false;
    } catch (_) {
      if (!mounted || locked) return false;
      setState(() {
        checkingShift = false;
        shiftGateReason = 'shift_status_unavailable';
      });
      return false;
    }
  }

  Future<void> _openShiftSetup() async {
    if (!mounted || locked) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            CashierShiftsScreen(client: widget.client, role: 'employee'),
      ),
    );
    if (mounted && !locked) await _checkShiftBeforeSale();
  }

  Widget _shiftGate() {
    final reason = shiftGateReason;
    final message = switch (reason) {
      'open_shift_required' => t(
        'لا توجد وردية مفتوحة لهذا الموظف في الفرع. افتح الوردية الآن؛ سيبقى الطلب المحفوظ كما هو.',
        'This cashier has no open shift at this branch. Open one now; the saved order will remain intact.',
      ),
      'multiple_open_shifts' => t(
        'توجد أكثر من وردية مفتوحة لهذا الموظف. راجع الورديات قبل بدء البيع لتجنب تسجيل العملية على صندوق غير صحيح.',
        'More than one shift is open for this cashier. Review shifts before selling so the payment is not assigned to the wrong till.',
      ),
      'cashier_permission_required' => t(
        'لا يملك هذا الحساب صلاحية الكاشير لهذا الفرع. اطلب من المالك ضبط الصلاحية المعتمدة؛ لم يتغير الطلب.',
        'This account does not have cashier permission for this branch. Ask the owner to grant the approved permission; the order is unchanged.',
      ),
      _ => t(
        'تعذر التحقق من الوردية مؤقتًا. لم يتغير الطلب أو اعتماد الجهاز؛ أعد المحاولة قبل البيع.',
        'Shift status could not be verified. The order and device approval are unchanged; retry before selling.',
      ),
    };
    final canOpen =
        reason == 'open_shift_required' || reason == 'multiple_open_shifts';
    return Scaffold(
      key: const ValueKey('cashier_shift_preflight_gate'),
      backgroundColor: const Color(0xff071a36),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Card(
              margin: const EdgeInsets.all(20),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      reason == 'cashier_permission_required'
                          ? Icons.lock_outline
                          : Icons.point_of_sale_outlined,
                      size: 42,
                      color: const Color(0xff174b83),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      t(
                        'التحقق من الوردية قبل البيع',
                        'Shift check before sale',
                      ),
                      style: Theme.of(context).textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text(message, textAlign: TextAlign.center),
                    const SizedBox(height: 18),
                    if (canOpen)
                      FilledButton.icon(
                        key: const ValueKey('cashier_shift_preflight_open'),
                        onPressed: checkingShift ? null : _openShiftSetup,
                        icon: const Icon(Icons.lock_open_outlined),
                        label: Text(
                          reason == 'multiple_open_shifts'
                              ? t('مراجعة الورديات', 'Review shifts')
                              : t('فتح الوردية', 'Open shift'),
                        ),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_shift_preflight_retry'),
                      onPressed: checkingShift
                          ? null
                          : () => unawaited(_checkShiftBeforeSale()),
                      icon: const Icon(Icons.refresh),
                      label: Text(t('إعادة التحقق', 'Check again')),
                    ),
                    TextButton.icon(
                      onPressed: _lock,
                      icon: const Icon(Icons.lock_outline),
                      label: Text(t('قفل الكاشير', 'Lock cashier')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _pinSessionRenewed(String workerName) {
    if (!mounted) return;
    setState(() => cashierName = workerName);
    _resetIdleTimer();
    _schedulePinSessionRenewal();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    idleTimer?.cancel();
    accessTimer?.cancel();
    pinSessionRenewalTimer?.cancel();
    final headers = Map<String, String>.from(widget.client.headers)
      ..remove('x-cashier-pin-session');
    widget.client.headers = headers;
    gateway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        _resetIdleTimer();
      }
      return KeyEventResult.ignored;
    },
    child: Listener(
      onPointerDown: (_) => _resetIdleTimer(),
      onPointerSignal: (_) => _resetIdleTimer(),
      child: terminalUnavailable
          ? _terminalMessage(
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    error ??
                        t(
                          'تعذر التحقق من اعتماد هذا الجهاز.',
                          'Could not verify this device approval.',
                        ),
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    t(
                      'الجهاز: ${widget.deviceLabel}',
                      'Device: ${widget.deviceLabel}',
                    ),
                    style: const TextStyle(color: Colors.white70),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    key: const Key('cashier-owner-approved-repair'),
                    onPressed: _openRePairForm,
                    icon: const Icon(Icons.link),
                    label: Text(
                      t(
                        'إعادة الربط بموافقة المالك',
                        'Re-pair with owner approval',
                      ),
                    ),
                  ),
                ],
              ),
            )
          : restoringPinSession
          ? const Scaffold(
              key: ValueKey('cashier_pin_session_restore'),
              body: Center(child: CircularProgressIndicator()),
            )
          : pinSessionVerificationUnavailable
          ? CashierTerminalRetryScreen(
              notice: error,
              onLanguageChanged: widget.onLanguageChanged,
              onRetry: _retryCashierPinRestore,
            )
          : locked
          ? CashierPinEntryScreen(
              key: const ValueKey('cashier-pin-screen'),
              client: widget.client,
              onVerified: _unlock,
              onLanguageChanged: widget.onLanguageChanged,
            )
          : checkingShift
          ? const Scaffold(
              key: ValueKey('cashier_shift_preflight_loading'),
              body: Center(child: CircularProgressIndicator()),
            )
          : shiftGateReason != null
          ? _shiftGate()
          : CashierInvoiceDraftScreen(
              gateway: gateway,
              branch: widget.branch,
              onLock: _lock,
              initialDraftId: activeDraftId,
              onPersistedDraftChanged: _rememberActiveDraftReference,
              onPinSessionRejected: _lock,
              cashierName: cashierName,
              onLanguageChanged: widget.onLanguageChanged,
              onPinSessionRenewed: _pinSessionRenewed,
            ),
    ),
  );
}
