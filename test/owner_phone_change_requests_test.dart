import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_phone_change_requests.dart';

class _PhoneChangeGateway implements OwnerPhoneChangeGateway {
  List<Map<String, dynamic>> pending = [
    {
      'request_id': 'request-1',
      'customer_name': 'QA Customer',
      'email': 'qa@example.test',
      'previous_phone': '+201000000000',
      'requested_phone': '+201000000111',
    },
  ];
  final decisions = <Map<String, Object?>>[];

  @override
  Future<List<Map<String, dynamic>>> listPending() async => pending;

  @override
  Future<Map<String, dynamic>> decide({
    required String requestId,
    required bool approve,
    required String reason,
    required bool independentlyCheckedNumberControl,
  }) async {
    decisions.add({
      'request': requestId,
      'approve': approve,
      'reason': reason,
      'checked': independentlyCheckedNumberControl,
    });
    pending = [];
    return {'status': approve ? 'approve' : 'reject'};
  }
}

void main() {
  testWidgets('owner approval requires independent in-person check and reason', (
    tester,
  ) async {
    final gateway = _PhoneChangeGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        home: OwnerPhoneChangeRequestsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('not ownership of the number'), findsOneWidget);
    await tester.tap(find.text('Approve after in-person check'));
    await tester.pumpAndSettle();
    final approveButton = find.widgetWithText(FilledButton, 'Approve');
    expect(tester.widget<FilledButton>(approveButton).onPressed, isNull);

    await tester.enterText(
      find.byKey(const Key('phone-change-review-reason')),
      'Customer verified in person and demonstrated use of new contact number.',
    );
    await tester.pump();
    expect(tester.widget<FilledButton>(approveButton).onPressed, isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(tester.widget<FilledButton>(approveButton).onPressed, isNotNull);
    await tester.tap(approveButton);
    await tester.pumpAndSettle();

    expect(gateway.decisions, [
      {
        'request': 'request-1',
        'approve': true,
        'reason': 'Customer verified in person and demonstrated use of new contact number.',
        'checked': true,
      },
    ]);
    expect(find.text('No pending requests.'), findsOneWidget);
  });
}
