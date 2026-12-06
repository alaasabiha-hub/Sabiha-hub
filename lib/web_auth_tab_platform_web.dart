import 'dart:async';
import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

import 'web_auth_tab_lease.dart';

const _webAuthTabStorageKey = 'sabiha-hub-auth-tab-id';
const _webAuthTabLockPrefix = 'sabiha-hub-auth-tab:';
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
