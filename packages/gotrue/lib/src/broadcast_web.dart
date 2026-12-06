import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'broadcast_key.dart';

import 'package:gotrue/src/types/types.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

final _log = Logger('supabase.auth');
const _tabScopeStorageKey = 'sabiha-hub-auth-tab-id';

BroadcastChannel getBroadcastChannel(String broadcastKey) {
  String? tabId;
  try {
    tabId = web.window.sessionStorage.getItem(_tabScopeStorageKey);
  } catch (_) {
    // A restricted storage context must not fall back to the project-wide
    // channel: that would allow a different role's session to replace this.
  }
  final scopedKey = scopedAuthBroadcastChannelName(broadcastKey, tabId);
  if (scopedKey == null) {
    return (
      onMessage: const Stream<Map<String, dynamic>>.empty(),
      postMessage: (_) {},
      close: () {},
    );
  }

  final broadcast = web.BroadcastChannel(scopedKey);
  final controller = StreamController<Map<String, dynamic>>();

  void onMessage(web.MessageEvent event) {
    final dataMap = event.data.dartify();
    controller.add(json.decode(json.encode(dataMap)));
  }

  broadcast.onmessage = onMessage.toJS;

  return (
    onMessage: controller.stream,
    postMessage: (message) {
      _log.finest('Broadcasting message: $message');
      _log.fine('Broadcasting event: ${message['event']}');
      broadcast.postMessage(message.jsify()!);
    },
    close: () {
      broadcast.close();
      unawaited(controller.close());
    },
  );
}
