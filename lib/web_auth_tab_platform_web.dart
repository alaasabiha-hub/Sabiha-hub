import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

import 'app_config.dart';
import 'web_auth_tab_lease.dart';

const _webAuthTabStorageKey = 'sabiha-hub-auth-tab-id';
const _webAuthTabLockPrefix = 'sabiha-hub-auth-tab:';
const _webAuthSurfaceStoragePrefix = 'sabiha-hub-auth-surface:';
const _webAuthTabFallbackProbeWindow = Duration(milliseconds: 120);
final Map<String, web.BroadcastChannel> _fallbackTabClaims = {};

@JS('navigator.locks')
external JSObject? get _webAuthTabLocks;

extension type _WebAuthTabLockManager(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(
    String name,
    web.LockOptions options,
    JSFunction callback,
  );
}

Future<String?> claimSabihaWebAuthTabId() async {
  final random = Random.secure();
  String generate() =>
      List.generate(32, (_) => random.nextInt(36).toRadixString(36)).join();
  bool isValid(String value) =>
      RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(value);
  try {
    final storage = web.window.sessionStorage;
    final existing = storage.getItem(_webAuthTabStorageKey);
    final claimed = await claimWebAuthTabId(
      preferredId: existing,
      isValid: isValid,
      tryClaim: _tryClaimWebAuthTabNamespace,
      generate: generate,
    );
    storage.setItem(_webAuthTabStorageKey, claimed);
    return claimed;
  } catch (_) {
    // If neither the browser lock nor BroadcastChannel can reserve this tab's
    // namespace, use a memory-only id. This fails closed: it may require a
    // fresh sign-in after reload, but can never share another tab's Auth slot.
    return generate();
  }
}

/// Selects the Auth surface for this tab. A QR link opened in an existing tab
/// reuses that tab's last surface; a new/duplicated tab receives a fresh tab
/// id and therefore defaults to the customer surface without inheriting the
/// prior tab's authenticated identity.
String resolveSabihaWebAuthSurface(Uri pageUri, String tabId) {
  final storageKey = '$_webAuthSurfaceStoragePrefix$tabId';
  try {
    final storage = web.window.sessionStorage;
    final previous = storage.getItem(storageKey);
    final explicitRoute = Uri.tryParse(pageUri.fragment)?.path ?? '';
    var invoiceFallback = previous;
    if (pageUri.queryParameters.containsKey('invoice') &&
        (explicitRoute.isEmpty || explicitRoute == '/') &&
        !const {'customer', 'staff'}.contains(invoiceFallback)) {
      // Migrate tabs already authenticated on a previous build before the
      // per-tab surface marker existed. Only choose a role if exactly one of
      // this tab's isolated slots is present; never merge the two sessions.
      final project = Uri.parse(AppConfig.supabaseUrl).host.split('.').first;
      final authStorage = web.window.localStorage;
      final hasCustomer =
          authStorage.getItem('sb-v2-$project-customer-$tabId-auth-token') !=
          null;
      final hasStaff =
          authStorage.getItem('sb-v2-$project-staff-$tabId-auth-token') != null;
      if (hasStaff != hasCustomer) {
        invoiceFallback = hasStaff ? 'staff' : 'customer';
      }
    }
    final surface = AppConfig.authSurfaceForUri(
      pageUri,
      invoiceFallbackSurface: invoiceFallback ?? 'customer',
    );
    storage.setItem(storageKey, surface);
    return surface;
  } catch (_) {
    return AppConfig.authSurfaceForUri(pageUri);
  }
}

Future<bool> _tryClaimWebAuthTabNamespace(String tabId) async {
  final lockResult = await _tryClaimWebAuthTabLock(tabId);
  if (lockResult != null) return lockResult;
  return _tryClaimWebAuthTabBroadcast(tabId);
}

/// Returns null only when Web Locks is unavailable or unusable. A false result
/// means another live tab owns the id, so the caller must rotate it.
Future<bool?> _tryClaimWebAuthTabLock(String tabId) async {
  final locks = _webAuthTabLocks;
  if (locks == null) return null;
  final acquired = Completer<bool>();
  final holdForDocumentLifetime = Completer<void>();
  var apiFailed = false;

  JSPromise<JSAny?> holdLock(JSAny? lock) {
    if (lock == null) {
      if (!acquired.isCompleted) acquired.complete(false);
      return Future<JSAny?>.value(null).toJS;
    }
    if (!acquired.isCompleted) acquired.complete(true);
    // Keep the Web Lock for the document lifetime. The browser releases it
    // when the tab is discarded; not releasing on `pagehide` also protects a
    // back-forward-cached page from sharing its Auth slot while frozen.
    return holdForDocumentLifetime.future.then<JSAny?>((_) => null).toJS;
  }

  final request = _WebAuthTabLockManager(locks).request(
    '$_webAuthTabLockPrefix$tabId',
    web.LockOptions(ifAvailable: true),
    holdLock.toJS,
  );
  unawaited(
    request.toDart
        .then<void>((_) {
          if (!acquired.isCompleted) acquired.complete(false);
        })
        .catchError((Object _) {
          apiFailed = true;
          if (!acquired.isCompleted) acquired.complete(false);
        }),
  );
  final result = await acquired.future;
  return apiFailed ? null : result;
}

/// Fallback for secure browser contexts without Web Locks. The channel is
/// retained for this document's lifetime. A duplicated tab with a cloned
/// sessionStorage id sees the active tab's probe response and rotates before
/// Supabase initializes its storage key.
Future<bool> _tryClaimWebAuthTabBroadcast(String tabId) async {
  web.BroadcastChannel channel;
  try {
    channel = web.BroadcastChannel('$_webAuthTabLockPrefix$tabId');
  } catch (_) {
    return false;
  }

  var conflict = false;
  channel.onmessage = ((web.MessageEvent event) {
    final message = event.data?.dartify();
    if (message == 'probe') {
      conflict = true;
      channel.postMessage('busy'.toJS);
    } else if (message == 'busy') {
      conflict = true;
    }
  }).toJS;
  channel.postMessage('probe'.toJS);
  await Future<void>.delayed(_webAuthTabFallbackProbeWindow);
  if (conflict) {
    channel.close();
    return false;
  }
  _fallbackTabClaims[tabId] = channel;
  return true;
}

void reloadSabihaWebAuthSurface(String route) {
  web.window.location.href = Uri.base.replace(fragment: route).toString();
}

String? _cashierPinSessionKey(String terminalId, String branchId) {
  try {
    final tabId = web.window.sessionStorage.getItem(_webAuthTabStorageKey);
    if (tabId == null || !RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(tabId)) {
      return null;
    }
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(terminalId) ||
        !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(branchId)) {
      return null;
    }
    // sessionStorage is tab-scoped; including the claimed Auth tab id also
    // prevents a duplicated browser tab from inheriting the PIN capability.
    return 'sabiha-cashier-pin-v1-$terminalId-$branchId-$tabId';
  } catch (_) {
    return null;
  }
}

Map<String, Object?>? readCashierPinSession(
  String terminalId,
  String branchId,
) {
  final key = _cashierPinSessionKey(terminalId, branchId);
  if (key == null) return null;
  try {
    final raw = web.window.sessionStorage.getItem(key);
    if (raw == null || raw.length > 1024) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final token = decoded['token'];
    final activity = decoded['last_activity_ms'];
    if (token is! String || token.length < 40 || token.length > 200) {
      return null;
    }
    if (activity is! int || activity <= 0) return null;
    return {'token': token, 'last_activity_ms': activity};
  } catch (_) {
    return null;
  }
}

Future<void> writeCashierPinSession(
  String terminalId,
  String branchId,
  String token,
  DateTime lastActivity,
) async {
  final key = _cashierPinSessionKey(terminalId, branchId);
  if (key == null || token.length < 40 || token.length > 200) return;
  try {
    web.window.sessionStorage.setItem(
      key,
      jsonEncode({
        'token': token,
        'last_activity_ms': lastActivity.millisecondsSinceEpoch,
      }),
    );
  } catch (_) {
    // The server-side PIN session remains authoritative. Storage failure only
    // means a refresh will require the employee to enter PIN again.
  }
}

Future<void> clearCashierPinSession(String terminalId, String branchId) async {
  final key = _cashierPinSessionKey(terminalId, branchId);
  if (key == null) return;
  try {
    web.window.sessionStorage.removeItem(key);
  } catch (_) {
    // A stale browser storage entry is harmless: the server validates expiry,
    // revocation, user, branch, and device session before restoring it.
  }
}
