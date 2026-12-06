import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/web_auth_tab_lease.dart';

void main() {
  group('claimWebAuthTabId', () {
    const valid = _validTabId;

    test('reuses the tab id when no other tab owns it', () async {
      final held = <String>{};

      final id = await claimWebAuthTabId(
        preferredId: 'customer-tab-00000001',
        isValid: valid,
        tryClaim: (candidate) async => held.add(candidate),
        generate: () => 'fresh-tab-00000002',
      );

      expect(id, 'customer-tab-00000001');
      expect(held, {'customer-tab-00000001'});
    });

    test(
      'rotates a cloned sessionStorage id when another tab owns it',
      () async {
        final held = {'cloned-tab-00000001'};

        final id = await claimWebAuthTabId(
          preferredId: 'cloned-tab-00000001',
          isValid: valid,
          tryClaim: (candidate) async => held.add(candidate),
          generate: () => 'rotated-tab-00000002',
        );

        expect(id, 'rotated-tab-00000002');
        expect(held, {'cloned-tab-00000001', 'rotated-tab-00000002'});
      },
    );

    test(
      'keeps generating if a generated id is also already claimed',
      () async {
        final candidates = <String>['busy-tab-00000001', 'free-tab-00000002'];
        final held = {'copied-tab-00000000', 'busy-tab-00000001'};

        final id = await claimWebAuthTabId(
          preferredId: 'copied-tab-00000000',
          isValid: valid,
          tryClaim: (candidate) async => held.add(candidate),
          generate: () => candidates.removeAt(0),
        );

        expect(id, 'free-tab-00000002');
      },
    );

    test('fails closed after bounded claim attempts', () async {
      await expectLater(
        claimWebAuthTabId(
          preferredId: 'copied-tab-00000000',
          isValid: valid,
          tryClaim: (_) async => false,
          generate: () => 'busy-tab-00000001',
          maxAttempts: 2,
        ),
        throwsStateError,
      );
    });
  });
}

bool _validTabId(String id) => RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(id);
