import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sabiha_hub/cashier_kiosk.dart';

void main() {
  const terminalA = '11111111-1111-4111-8111-111111111111';
  const terminalB = '22222222-2222-4222-8222-222222222222';
  const branch = '33333333-3333-4333-8333-333333333333';
  const draftA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const draftB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'keeps only the active server draft reference per device and branch',
    () async {
      final storeA = CashierActiveDraftReferenceStore(
        terminalId: terminalA,
        branchId: branch,
      );
      final storeB = CashierActiveDraftReferenceStore(
        terminalId: terminalB,
        branchId: branch,
      );

      await storeA.write(draftA);
      await storeB.write(draftB);

      expect(await storeA.read(), draftA);
      expect(await storeB.read(), draftB);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getKeys(), {
        storeA.preferenceKey,
        storeB.preferenceKey,
      });
    },
  );

  test(
    'clears the active reference when the cashier starts a new ticket',
    () async {
      final store = CashierActiveDraftReferenceStore(
        terminalId: terminalA,
        branchId: branch,
      );
      await store.write(draftA);
      await store.write(null);

      expect(await store.read(), isNull);
      // Even if a stale writer leaves the former UUID behind, the clear
      // tombstone keeps it from being reactivated after a restart.
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(store.preferenceKey, draftA);
      expect(await store.read(), isNull);
    },
  );

  test('rejects malformed terminal, branch and draft references', () async {
    expect(
      () => CashierActiveDraftReferenceStore(
        terminalId: 'not-a-uuid',
        branchId: branch,
      ),
      throwsArgumentError,
    );
    expect(
      () => CashierActiveDraftReferenceStore(
        terminalId: terminalA,
        branchId: 'not-a-uuid',
      ),
      throwsArgumentError,
    );
    final store = CashierActiveDraftReferenceStore(
      terminalId: terminalA,
      branchId: branch,
    );
    await expectLater(store.write('not-a-uuid'), throwsArgumentError);
  });

  test(
    'cleans an invalid stored reference without exposing it to recovery',
    () async {
      final store = CashierActiveDraftReferenceStore(
        terminalId: terminalA,
        branchId: branch,
      );
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(store.preferenceKey, 'malformed');

      expect(await store.read(), isNull);
      expect(preferences.containsKey(store.preferenceKey), isFalse);
    },
  );
}
