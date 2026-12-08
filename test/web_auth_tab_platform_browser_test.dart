@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:sabiha_hub/web_auth_tab_platform_web.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a cloned live tab rotates its Auth namespace before initialization',
    () async {
      final first = await claimSabihaWebAuthTabId();
      final second = await claimSabihaWebAuthTabId();

      expect(first, isNot(second));
      expect(
        web.window.sessionStorage.getItem('sabiha-hub-auth-tab-id'),
        second,
      );
    },
  );

  test(
    'cashier PIN resume is tab and device scoped and can be cleared',
    () async {
      const terminal = '11111111-1111-4111-8111-111111111111';
      const branch = '22222222-2222-4222-8222-222222222222';
      final token = List.filled(48, 'x').join();
      final tabId = await claimSabihaWebAuthTabId();
      final lastActivity = DateTime.fromMillisecondsSinceEpoch(1730000000000);

      await writeCashierPinSession(terminal, branch, token, lastActivity);
      expect(readCashierPinSession(terminal, branch), {
        'token': token,
        'last_activity_ms': lastActivity.millisecondsSinceEpoch,
      });
      expect(
        readCashierPinSession(terminal, '33333333-3333-4333-8333-333333333333'),
        isNull,
      );

      final nextTabId = await claimSabihaWebAuthTabId();
      expect(nextTabId, isNot(tabId));
      expect(readCashierPinSession(terminal, branch), isNull);

      await clearCashierPinSession(terminal, branch);
      expect(readCashierPinSession(terminal, branch), isNull);
    },
  );
}
