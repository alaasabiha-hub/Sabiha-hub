import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/cashier_open_drafts.dart';
import 'package:sabiha_hub/cashier_invoice_draft.dart';

class Gateway implements CashierCartGateway {
  bool cancelled = false;
  Map<String, dynamic>? cancellationParams;
  @override
  bool get current => true;
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (name == 'cancel_cashier_draft') {
      cancellationParams = params;
      cancelled = true;
      return {
        'draft_id': params['p_draft'],
        'state': 'cancelled',
        'financial_operation': false,
      };
    }
    return {
      'scope': 'own_cashier_branch',
      'loyalty_authorized': false,
      'drafts': List.generate(
        5,
        (i) => {
          'draft_id': 'draft-$i',
          'version': 1,
          'customer_name': 'QA customer $i',
          'car': {'plate_number': 'QA-$i'},
          'total': 100 + i,
          'currency': 'EGP',
          'state': 'open',
          'line_count': i + 1,
        },
      ).where((_) => !cancelled).toList(),
      'has_more': false,
    };
  }
}

class EmptyDraftGateway extends Gateway {
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async => {
    'scope': 'own_cashier_branch',
    'loyalty_authorized': false,
    'drafts': [
      {
        'draft_id': 'empty-shell',
        'version': 1,
        'customer_name': null,
        'car': null,
        'total': null,
        'currency': 'EGP',
        'state': 'open',
        'line_count': 0,
      },
    ],
    'has_more': false,
  };
}

class PaymentStatusGateway extends Gateway {
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async => {
    'scope': 'own_cashier_branch',
    'loyalty_authorized': false,
    'drafts': [
      {
        'draft_id': 'unpaid',
        'version': 1,
        'customer_name': 'QA unpaid',
        'state': 'issued',
        'payment_status': 'unpaid',
        'amount_outstanding': 325,
        'line_count': 3,
      },
      {
        'draft_id': 'partial',
        'version': 1,
        'customer_name': 'QA partial',
        'state': 'issued',
        'payment_status': 'partially_paid',
        'amount_outstanding': 125,
        'line_count': 2,
      },
      {
        'draft_id': 'unknown',
        'version': 1,
        'customer_name': 'QA review',
        'state': 'issued',
        'payment_status': 'verification_required',
        'amount_outstanding': null,
        'line_count': 1,
      },
      {
        'draft_id': 'paid',
        'version': 1,
        'customer_name': 'QA paid',
        'state': 'issued',
        'payment_status': 'paid',
        'amount_outstanding': 0,
        'line_count': 1,
      },
    ],
    'has_more': false,
  };
}

class ExpiredPinGateway extends Gateway {
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async => throw const PostgrestException(
    message: 'Cashier PIN required',
    code: '42501',
  );
}

class RejectedCancellationGateway extends Gateway {
  RejectedCancellationGateway(this.code);
  final String code;

  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (name == 'cancel_cashier_draft') {
      throw PostgrestException(message: 'synthetic QA rejection', code: code);
    }
    return super.call(name, params);
  }
}

void main() {
  testWidgets('owned unpaid draft cancels directly and records safely', (
    t,
  ) async {
    final g = Gateway();
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierOpenDraftsScreen(gateway: g, branch: 'qa'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cancel_draft_draft-0')));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(g.cancellationParams?['p_draft'], 'draft-0');
    expect(g.cancellationParams?['p_reason'], 'Cashier cancelled unpaid draft');
    expect(find.text('QA customer 0'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('draft cancellation reports session or branch rejection', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierOpenDraftsScreen(
          gateway: RejectedCancellationGateway('42501'),
          branch: 'qa',
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cancel_draft_draft-0')));
    await t.pumpAndSettle();
    expect(
      find.text(
        'This draft cannot be cancelled from the current cashier session or branch. It remains saved and unpaid.',
      ),
      findsOneWidget,
    );
    expect(find.text('QA customer 0'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('Session change rejects late customer draft data', (t) async {
    final g = SessionGateway();
    await t.pumpWidget(
      MaterialApp(
        home: CashierOpenDraftsScreen(gateway: g, branch: 'qa'),
      ),
    );
    g.controller.add(null);
    await t.pump();
    g.pending.complete({
      'scope': 'own_cashier_branch',
      'loyalty_authorized': false,
      'drafts': [
        {'customer_name': 'PRIVATE PREVIOUS CUSTOMER'},
      ],
      'has_more': false,
    });
    await t.pumpAndSettle();
    expect(find.text('Sign in again.'), findsOneWidget);
    expect(find.text('PRIVATE PREVIOUS CUSTOMER'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await g.controller.close();
  });
  testWidgets('expired PIN returns to sign-in instead of claiming no drafts', (
    t,
  ) async {
    var requestedPinRenewal = false;
    await t.pumpWidget(
      MaterialApp(
        home: CashierOpenDraftsScreen(
          gateway: ExpiredPinGateway(),
          branch: 'qa',
          onPinSessionRejected: () => requestedPinRenewal = true,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(requestedPinRenewal, isTrue);
    expect(find.text('Sign in again.'), findsOneWidget);
    expect(find.text('No saved drafts.'), findsNothing);
    expect(find.text('Unable to load open invoices.'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('open list keeps unpaid and partial invoices, hides paid ones', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierOpenDraftsScreen(
          gateway: PaymentStatusGateway(),
          branch: 'qa',
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('QA unpaid'), findsOneWidget);
    expect(find.text('QA partial'), findsOneWidget);
    expect(find.text('QA review'), findsOneWidget);
    expect(find.text('QA paid'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'empty quote draft shows setup state rather than a zero invoice',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierOpenDraftsScreen(
            gateway: EmptyDraftGateway(),
            branch: 'qa',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.textContaining('Select the customer and vehicle to begin'),
        findsOneWidget,
      );
      expect(find.textContaining('EGP'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  navigationTests();
  for (final lang in ['ar', 'en']) {
    testWidgets('Five saved drafts are distinct $lang', (t) async {
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierOpenDraftsScreen(gateway: Gateway(), branch: 'qa'),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('QA customer 0'), findsOneWidget);
      expect(find.text('QA customer 4'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}

void navigationTests() {
  testWidgets('Opening each of five drafts returns only its own identifier', (
    t,
  ) async {
    final selected = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final id = await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => CashierOpenDraftsScreen(
                      gateway: Gateway(),
                      branch: 'qa',
                    ),
                  ),
                );
                if (id != null) selected.add(id);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('QA customer $i'));
      await t.pumpAndSettle();
      await t.tap(find.text('QA customer $i'));
      await t.pumpAndSettle();
      expect(selected.last, 'draft-$i');
    }
    expect(selected.toSet().length, 5);
  });
}

class SessionGateway extends Gateway {
  final controller = StreamController<void>.broadcast();
  final pending = Completer<Map<String, dynamic>>();
  @override
  Stream<void> get changes => controller.stream;
  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> params) =>
      pending.future;
}
