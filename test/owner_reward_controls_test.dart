import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_reward_controls.dart';

import 'visit_recovery_request_test.dart' as auth;

import 'package:supabase_flutter/supabase_flutter.dart';

class ReviewGateway implements OwnerRewardReviewGateway {
  @override
  String? actor = auth.actorId;
  final changes = StreamController<AuthState>.broadcast();
  final branches = <String?>[];
  final resolutions = <List<String>>[];
  final reads = <String?, Completer<List<Map<String, dynamic>>>>{};

  @override
  Stream<AuthState> get authChanges => changes.stream;

  @override
  Future<List<Map<String, dynamic>>> list(String? branch) {
    branches.add(branch);
    return (reads[branch] ??= Completer<List<Map<String, dynamic>>>()).future;
  }

  @override
  Future<void> resolve(String request, String review, String note) async {
    resolutions.add([request, review, note]);
  }

  void dispose() => changes.close();
}

Map<String, dynamic> row(String reference) => {
  'review_id': '22222222-2222-4222-8222-222222222222',
  'booking_number': reference,
  'mode': 'freeze_for_owner_review',
  'debt_outstanding': true,
  'acknowledged_at': null,
};

Future<void> pumpReview(
  WidgetTester tester, {
  required ReviewGateway gateway,
  required String? branch,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: OwnerRewardReviewPanel(
          client: await auth.client(tester),
          branch: branch,
          gateway: gateway,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('late refund-review response cannot cross branch selection', (
    tester,
  ) async {
    final gateway = ReviewGateway();
    addTearDown(gateway.dispose);
    await pumpReview(tester, gateway: gateway, branch: 'branch-a');
    await tester.tap(find.text('Visit refund-effect reviews'));
    await tester.pump();
    expect(gateway.branches, ['branch-a']);

    await pumpReview(tester, gateway: gateway, branch: 'branch-b');
    await tester.tap(find.text('Refresh reviews'));
    await tester.pump();
    expect(gateway.branches, ['branch-a', 'branch-b']);

    gateway.reads['branch-b']!.complete([row('BRANCH-B-REVIEW')]);
    await tester.pumpAndSettle();
    expect(find.textContaining('BRANCH-B-REVIEW'), findsOneWidget);
    gateway.reads['branch-a']!.complete([row('BRANCH-A-REVIEW')]);
    await tester.pumpAndSettle();
    expect(find.textContaining('BRANCH-B-REVIEW'), findsOneWidget);
    expect(find.textContaining('BRANCH-A-REVIEW'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'review opened for one branch cannot be acknowledged after switch',
    (tester) async {
      final gateway = ReviewGateway();
      addTearDown(gateway.dispose);
      await pumpReview(tester, gateway: gateway, branch: 'branch-a');
      await tester.tap(find.text('Visit refund-effect reviews'));
      await tester.pump();
      gateway.reads['branch-a']!.complete([row('BRANCH-A-REVIEW')]);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.text('Acknowledge refund review'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Reviewed with finance');
      await pumpReview(tester, gateway: gateway, branch: 'branch-b');
      expect(find.text('Acknowledge without waiver'), findsOneWidget);
      await tester.tap(find.text('Acknowledge without waiver'));
      await tester.pumpAndSettle();
      expect(gateway.resolutions, isEmpty);
      expect(find.textContaining('BRANCH-A-REVIEW'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
