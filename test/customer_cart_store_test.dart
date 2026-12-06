import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sabiha_hub/customer_cart_store.dart';

void main() {
  const store = SharedPreferencesCustomerCartStore();
  const customerA = '11111111-1111-4111-8111-111111111111';
  const customerB = '22222222-2222-4222-8222-222222222222';
  const productA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const productB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('stores only item UUIDs and integer quantities per customer', () async {
    await store.save(customerA, {productA: 2, productB: 1});
    expect(await store.load(customerA), {productA: 2, productB: 1});
    expect(await store.load(customerB), isEmpty);
    final preferences = await SharedPreferences.getInstance();
    expect(jsonDecode(preferences.getString('customer_cart_v1_$customerA')!), {
      productA: 2,
      productB: 1,
    });
  });

  test(
    'guest cart survives leaving and reopening the shop on this device',
    () async {
      await store.saveGuest({productA: 2, productB: 1});
      expect(await store.loadGuest(), {productA: 2, productB: 1});
      final preferences = await SharedPreferences.getInstance();
      expect(
        jsonDecode(
          preferences.getString(
            SharedPreferencesCustomerCartStore.guestPreferenceKey,
          )!,
        ),
        {productA: 2, productB: 1},
      );
      await store.clearGuest();
      expect(await store.loadGuest(), isEmpty);
    },
  );

  test('rejects malformed ids, quantities and oversized carts', () async {
    final input = <String, Object?>{
      productA: 2,
      'not-a-uuid': 1,
      productB: 0,
      'cccccccc-cccc-4ccc-8ccc-cccccccccccc': 1.5,
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd': 2147483648,
    };
    expect(SharedPreferencesCustomerCartStore.sanitize(input), {productA: 2});
    expect(
      SharedPreferencesCustomerCartStore.sanitize({
        'ffffffff-ffff-4fff-8fff-ffffffffffff': 1,
      }),
      {'ffffffff-ffff-4fff-8fff-ffffffffffff': 1},
    );
    expect(
      () => SharedPreferencesCustomerCartStore.preferenceKey('owner'),
      throwsArgumentError,
    );
    final tooMany = <String, int>{
      for (var i = 0; i < 51; i++)
        '${i.toRadixString(16).padLeft(8, '0')}-1111-4111-8111-111111111111': 1,
    };
    expect(SharedPreferencesCustomerCartStore.sanitize(tooMany), hasLength(50));
  });

  test('first sign in merges the guest cart into only that account', () {
    expect(
      SharedPreferencesCustomerCartStore.merge(
        {productA: 2},
        {productA: 1, productB: 3},
      ),
      {productA: 3, productB: 3},
    );
    expect(
      SharedPreferencesCustomerCartStore.merge(
        {productA: 2147483647},
        {productA: 1},
      ),
      {productA: 2147483647},
    );
  });

  test('clear removes only the selected customer cart', () async {
    await store.save(customerA, {productA: 1});
    await store.save(customerB, {productB: 3});
    await store.clear(customerA);
    expect(await store.load(customerA), isEmpty);
    expect(await store.load(customerB), {productB: 3});
  });
}
