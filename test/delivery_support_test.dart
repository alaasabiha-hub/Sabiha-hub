import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/delivery_support.dart';

void main() {
  test('WhatsApp only accepts international phone and official hosts', () {
    expect(validInternationalPhone('+201000000001'), isTrue);
    for (final phone in [
      '012345',
      '+0201',
      'https://evil.test',
      '+20123?text=secret',
    ]) {
      expect(validInternationalPhone(phone), isFalse);
    }
    final link = whatsappSupportUri('+201000000001', 'طلب SHOP-TEST');
    expect(link.host, 'wa.me');
    expect(link.path, '/201000000001');
    expect(link.queryParameters['text'], 'طلب SHOP-TEST');
    expect(
      whatsappSupportUri('+201000000001', 'Test', web: true).host,
      'web.whatsapp.com',
    );
    expect(() => whatsappSupportUri('01234', 'Test'), throwsArgumentError);
  });
  test('pickup skips delivery dispatch and terminal orders stay terminal', () {
    expect(fulfillmentNext('preparing', 'pickup'), ['delivered', 'cancelled']);
    expect(fulfillmentNext('preparing', 'delivery'), [
      'out_for_delivery',
      'cancelled',
    ]);
    expect(fulfillmentNext('delivered', 'delivery'), isEmpty);
    expect(fulfillmentNext('cancelled', 'pickup'), isEmpty);
  });
  test('courier choices use the branch-scoped assignment RPC', () async {
    final requests = <http.Request>[];
    final client = SupabaseClient(
      'http://localhost:54321',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      accessToken: () async => 'test-access-token',
      httpClient: MockClient((request) async {
        requests.add(request);
        expect(request.method, 'POST');
        expect(request.url.path, '/rest/v1/rpc/fulfillment_assignment_staff');
        expect(request.body, contains('branch-a'));
        return http.Response(
          '[{"user_id":"courier-a","full_name":"Branch A courier"}]',
          200,
          request: request,
          headers: {'Content-Type': 'application/json'},
        );
      }),
    );
    try {
      final rows = await loadFulfillmentAssignmentStaff(client, 'branch-a');
      expect(requests, hasLength(1));
      expect(rows, [
        {'user_id': 'courier-a', 'full_name': 'Branch A courier'},
      ]);
    } finally {
      await client.dispose();
    }
  });

  testWidgets('customer cancellation asks first and does not imply refund', (
    tester,
  ) async {
    var approved = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                approved = await confirmCustomerProductOrderCancellation(
                  context,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel this order?'), findsOneWidget);
    expect(
      find.textContaining('does not issue a payment refund'),
      findsOneWidget,
    );
    await tester.tap(find.text('Keep order'));
    await tester.pumpAndSettle();
    expect(approved, isFalse);

    approved = false;
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel order'));
    await tester.pumpAndSettle();
    expect(approved, isTrue);
  });
  testWidgets('customer cancellation confirmation is localized in Arabic', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => confirmCustomerProductOrderCancellation(context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('تأكيد إلغاء الطلب'), findsOneWidget);
    expect(
      find.textContaining('لا ينفذ استردادًا ماليًا تلقائيًا'),
      findsOneWidget,
    );
    expect(find.text('الاحتفاظ بالطلب'), findsOneWidget);
    expect(find.text('إلغاء الطلب'), findsOneWidget);
  });
  test(
    'fulfillment progress labels are localized and preserve unknown states',
    () {
      expect(fulfillmentLabel('out_for_delivery', arabic: true), 'خرج للتوصيل');
      expect(
        fulfillmentLabel('out_for_delivery', arabic: false),
        'Out for delivery',
      );
      expect(fulfillmentLabel('future_state', arabic: false), 'future_state');
    },
  );
  test('saved delivery address input requires a useful label, full address and international phone', () {
    expect(
      validSavedDeliveryAddress(
        label: 'Home',
        address: 'Cairo, Nasr City, Building 12',
        phone: '+201000000001',
        note: 'Call at gate',
      ),
      isTrue,
    );
    expect(
      validSavedDeliveryAddress(
        label: 'H',
        address: 'Cairo, Nasr City, Building 12',
        phone: '+201000000001',
        note: '',
      ),
      isFalse,
    );
    expect(
      validSavedDeliveryAddress(
        label: 'Home',
        address: 'Short',
        phone: '+201000000001',
        note: '',
      ),
      isFalse,
    );
    expect(
      validSavedDeliveryAddress(
        label: 'Home',
        address: 'Cairo, Nasr City, Building 12',
        phone: '01000000001',
        note: '',
      ),
      isFalse,
    );
    expect(
      validSavedDeliveryAddress(
        label: 'Home',
        address: 'Cairo, Nasr City, Building 12',
        phone: '+201000000001',
        note: List.filled(501, 'x').join(),
      ),
      isFalse,
    );
  });
  test('request ids are unique UUIDs', () {
    final ids = List.generate(100, (_) => newOrderRequestId());
    expect(ids.toSet().length, 100);
    expect(ids.first, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });
}
