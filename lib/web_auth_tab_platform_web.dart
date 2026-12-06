import 'dart:async';
import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

import 'web_auth_tab_lease.dart';

const _webAuthTabStorageKey = 'sabiha-hub-auth-tab-id';
const _webAuthTabLockPrefix = 'sabiha-hub-auth-tab:';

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
      tryClaim: _tryClaimWebAuthTabLock,
      generate: generate,
    );
    storage.setItem(_webAuthTabStorageKey, claimed);
    return claimed;
  } catch (_) {
    // Do not reuse a copied sessionStorage id when the browser cannot provide
    // an exclusive tab lock. This isolates roles for the current page; sign-in
    // may need to be repeated after a reload in restricted browser contexts.
    return generate();
  }
}

Future<bool> _tryClaimWebAuthTabLock(String tabId) async {
  final locks = _webAuthTabLocks;
  if (locks == null) return false;
  final acquired = Completer<bool>();
  final holdForDocumentLifetime = Completer<void>();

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
          if (!acquired.isCompleted) acquired.complete(false);
        }),
  );
  return acquired.future;
}

void reloadSabihaWebAuthSurface(String route) {
  web.window.location.href = Uri.base.replace(fragment: route).toString();
}
