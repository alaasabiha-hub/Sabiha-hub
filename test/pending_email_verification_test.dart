import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sabiha_hub/pending_email_verification.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('restores only signup identity across a reload', () async {
    const pending = PendingEmailVerification(
      email: ' Customer@example.test ',
      customerName: 'Test Customer',
      expectedUserId: 'customer-user-id',
    );

    expect(await PendingEmailVerification.save(pending), isTrue);
    final restored = await PendingEmailVerification.load();
    expect(restored?.email, 'customer@example.test');
    expect(restored?.customerName, 'Test Customer');
    expect(restored?.expectedUserId, 'customer-user-id');
    final raw = (await SharedPreferences.getInstance()).getString(
      PendingEmailVerification.preferenceKey,
    )!;
    expect(raw, isNot(contains('password')));
    expect(raw, isNot(contains('token')));
  });

  test('rejects invalid addresses and clears after verified signup', () async {
    expect(PendingEmailVerification.isValidAddress('customer@'), isFalse);
    expect(
      PendingEmailVerification.isValidAddress('customer@example.test'),
      isTrue,
    );
    expect(
      await PendingEmailVerification.save(
        const PendingEmailVerification(email: 'not-an-email'),
      ),
      isFalse,
    );
    await PendingEmailVerification.save(
      const PendingEmailVerification(email: 'customer@example.test'),
    );
    await PendingEmailVerification.clear();
    expect(await PendingEmailVerification.load(), isNull);
  });
}
