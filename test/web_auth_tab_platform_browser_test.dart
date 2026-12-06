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
}
