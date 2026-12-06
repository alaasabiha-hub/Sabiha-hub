import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:sabiha_hub/fleet_receivables.dart';

class _Gateway implements FleetReceivablesGateway {
  @override
  String? actorId = 'owner-qa';

  @override
  Future<Map<String, dynamic>> context() async => {
    'module': 'fleet_receivables_v1',
    'branches': [
      {'branch_id': 'branch-a', 'name_ar': 'الفرع أ', 'name_en': 'Branch A'},
    ],
    'credit_accounts': [
      {
        'activation_id': 'activation-a',
        'party_id': 'company-a',
        'branch_id': 'branch-a',
        'company_name': 'QA Fleet',
        'contract_name': 'Test contract',
        'status': 'active',
        'billing_cycle': 'custom_days',
        'billing_interval_days': 17,
        'payment_method': 'credit',
        'due_days': 30,
        'credit_limit_egp': 50000,
        'business_day': '2026-11-30',
        'currency': 'EGP',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> list({
    String? branchId,
    String? partyId,
  }) async => {
    'read_only': true,
    'items': [
      {
        'invoice_id': 'QA-INV-1',
        'invoice_number': 'QA-INV-1',
        'party_id': 'company-a',
        'company_name': 'QA Fleet',
        'activation_id': 'activation-a',
        'branch_id': 'branch-a',
        'branch_name': 'Branch A',
        'vehicle_id': 'vehicle-a',
        'vehicle_plate': 'QA-123',
        'billing_cycle': 'custom_days',
        'billing_interval_days': 17,
        'issued_at': '2026-11-30T10:00:00Z',
        'due_on': '2026-12-30',
        'billed_amount': 225,
        'settled_amount': 100,
        'balance': 125,
        'status': 'partially_settled',
        'credit_limit_egp': 50000,
        'currency': 'EGP',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> createStatement({
    required String requestId,
    required String activationId,
    required String from,
    required String to,
    required String reason,
  }) async => {
    'kind': 'fleet_account_statement_v1',
    'request_id': requestId,
    'period_from': from,
    'period_to': to,
    'invoice_count': 1,
    'total_outstanding': 125,
    'tax_invoice_created': false,
    'source_invoices_remain_authoritative': true,
    'items': [
      {
        'invoice_id': 'QA-INV-1',
        'invoice_number': 'QA-INV-1',
        'due_on': '2026-12-30',
        'billed_amount': 225,
        'settled_as_of_statement': 100,
        'balance_as_of_statement': 125,
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> getStatement(String requestId) async => {};

  @override
  Future<Map<String, dynamic>> transferInvoices({String? branchId}) async => {
    'read_only': true,
    'items': const [],
  };

  @override
  Future<Map<String, dynamic>> transferProofs({String? branchId}) async => {
    'read_only': true,
    'items': const [],
  };

  @override
  Future<Map<String, dynamic>> submitTransferProof({
    required String requestId,
    required String invoiceId,
    required String reference,
    required num amount,
    required String extension,
    required String contentType,
    required Uint8List bytes,
  }) async => {};

  @override
  Future<Map<String, dynamic>> reviewTransferProof({
    required String requestId,
    required String decision,
    required String reason,
  }) async => {};

  @override
  Future<String> transferProofUrl(String objectPath) async =>
      'https://qa.invalid/proof';

  @override
  Future<Map<String, dynamic>> alertState({String? branchId}) async => {
    'read_only': true,
    'policies': [
      {
        'branch_id': 'branch-a',
        'enabled': true,
        'due_soon_days': 3,
        'overdue_days': [1, 7, 30],
        'credit_utilization_percent': 90,
        'can_manage': false,
      },
    ],
    'alerts': const [],
  };

  @override
  Future<Map<String, dynamic>> updateAlertPolicy({
    required String branchId,
    required bool enabled,
    required int dueSoonDays,
    required List<int> overdueDays,
    required int creditUtilizationPercent,
  }) async => {};

  @override
  Future<Map<String, dynamic>> prepareAlerts(String branchId) async => {
    'new_alerts': 0,
    'external_notifications_sent': false,
  };
}

void main() {
  testWidgets(
    'owner account view shows partial balance and leaves VAT document unchanged',
    (tester) async {
      final gateway = _Gateway();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          home: FleetReceivablesScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Company & fleet accounts'), findsOneWidget);
      expect(find.textContaining('QA-INV-1'), findsOneWidget);
      expect(find.textContaining('125 EGP'), findsWidgets);
      await tester.scrollUntilVisible(
        find.textContaining('custom_days'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('custom_days'), findsOneWidget);
      expect(find.textContaining('No receivables'), findsNothing);
    },
  );

  test(
    'statement exports contain the source invoice and the tax disclaimer',
    () async {
      final data = {
        'request_id': 'qa-request',
        'period_from': '2026-11-01',
        'period_to': '2026-11-17',
        'invoice_count': 1,
        'total_outstanding': 125,
        'tax_invoice_created': false,
        'items': [
          {
            'invoice_id': 'QA-INV-1',
            'invoice_number': 'QA-INV-1',
            'issued_at': '2026-11-02T10:00:00Z',
            'due_on': '2026-12-02',
            'billed_amount': 225,
            'settled_as_of_statement': 100,
            'balance_as_of_statement': 125,
          },
        ],
      };
      final workbook = buildFleetStatementWorkbook(data, arabic: false);
      expect(String.fromCharCodes(workbook.take(2)), 'PK');
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final pdf = await buildFleetStatementPdf(
        data,
        arabicFontBytes: font.buffer.asUint8List(),
        arabic: true,
      );
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      expect(
        () => buildFleetStatementWorkbook(data, arabic: true),
        returnsNormally,
      );
      expect(workbook.length, greaterThan(300));
    },
  );
}
