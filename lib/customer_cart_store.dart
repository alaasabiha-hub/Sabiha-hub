import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Local customer cart persistence stores only catalog UUIDs and quantities.
/// Prices, customer data, address, coupon and checkout intent stay server-side
/// or in memory and are never written here.
abstract interface class CustomerCartStore {
  Future<Map<String, int>> load(String customerId);
  Future<void> save(String customerId, Map<String, int> items);
  Future<void> clear(String customerId);
  Future<Map<String, int>> loadGuest();
  Future<void> saveGuest(Map<String, int> items);
  Future<void> clearGuest();
}

class SharedPreferencesCustomerCartStore implements CustomerCartStore {
  const SharedPreferencesCustomerCartStore();

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static bool _validId(String value) => _uuid.hasMatch(value);
  static const guestPreferenceKey = 'customer_cart_v1_guest';

  static String preferenceKey(String customerId) {
    if (!_validId(customerId)) {
      throw ArgumentError.value(customerId, 'customerId');
    }
    return 'customer_cart_v1_$customerId';
  }

  static Map<String, int> sanitize(Object? raw) {
    if (raw is! Map) return <String, int>{};
    final result = <String, int>{};
    for (final entry in raw.entries) {
      final id = entry.key;
      final quantity = entry.value;
      if (id is! String || !_validId(id) || quantity is! int) continue;
      if (quantity < 1 || quantity > 2147483647) continue;
      result[id] = quantity;
      if (result.length >= 50) break;
    }
    return result;
  }

  static Map<String, int> merge(
    Map<String, int> accountCart,
    Map<String, int> guestCart,
  ) {
    final merged = sanitize(accountCart);
    for (final entry in sanitize(guestCart).entries) {
      if (!merged.containsKey(entry.key) && merged.length >= 50) continue;
      final previous = merged[entry.key] ?? 0;
      merged[entry.key] = previous > 2147483647 - entry.value
          ? 2147483647
          : previous + entry.value;
    }
    return merged;
  }

  @override
  Future<Map<String, int>> load(String customerId) async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = preferences.getString(preferenceKey(customerId));
    return _decode(encoded);
  }

  static Map<String, int> _decode(String? encoded) {
    if (encoded == null || encoded.length > 8 * 1024) return <String, int>{};
    try {
      return sanitize(jsonDecode(encoded));
    } on FormatException {
      return <String, int>{};
    }
  }

  @override
  Future<Map<String, int>> loadGuest() async {
    final preferences = await SharedPreferences.getInstance();
    return _decode(preferences.getString(guestPreferenceKey));
  }

  @override
  Future<void> save(String customerId, Map<String, int> items) async {
    final preferences = await SharedPreferences.getInstance();
    await _saveAt(preferences, preferenceKey(customerId), items);
  }

  @override
  Future<void> saveGuest(Map<String, int> items) async {
    final preferences = await SharedPreferences.getInstance();
    await _saveAt(preferences, guestPreferenceKey, items);
  }

  Future<void> _saveAt(
    SharedPreferences preferences,
    String key,
    Map<String, int> items,
  ) async {
    final safeItems = sanitize(items);
    if (safeItems.isEmpty) {
      await preferences.remove(key);
      return;
    }
    final saved = await preferences.setString(key, jsonEncode(safeItems));
    if (!saved) throw StateError('Customer cart was not saved');
  }

  @override
  Future<void> clear(String customerId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(preferenceKey(customerId));
  }

  @override
  Future<void> clearGuest() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(guestPreferenceKey);
  }
}
