import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_profile_gateway.dart';

void main() {
  testWidgets('pending phone request shows limited status and can refresh', (
    tester,
  ) async {
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: CustomerPhoneChangeStatusCard(
            status: {
              'status': 'pending',
              'requested_phone_last4': '0951',
              'request_id': 'private-request-id',
            },
            loading: false,
            onRefresh: () => refreshes++,
          ),
        ),
      ),
    );

    expect(find.textContaining('awaiting owner review'), findsOneWidget);
    expect(find.textContaining('•••• 0951'), findsOneWidget);
    expect(find.textContaining('private-request-id'), findsNothing);
    await tester.tap(
      find.byKey(const Key('refresh-customer-phone-change-status')),
    );
    expect(refreshes, 1);
  });

  testWidgets(
    'Arabic expired status explains owner closure without exposing phone',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(
            body: CustomerPhoneChangeStatusCard(
              status: {'status': 'expired'},
              loading: false,
              onRefresh: _noop,
            ),
          ),
        ),
      );

      expect(find.textContaining('انتهت مهلة الطلب'), findsOneWidget);
      expect(find.textContaining('Phone-change status'), findsNothing);
    },
  );
}

void _noop() {}
