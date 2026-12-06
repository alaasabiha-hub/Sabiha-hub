import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/invoices.dart';

void main() {
  final documents = <Map<String, dynamic>>[
    {'invoice_id': 'A', 'order_id': 'order-a', 'document_token': 'token-a'},
    {'invoice_id': 'B', 'order_id': 'order-b', 'document_token': 'token-b'},
    {'invoice_id': 'C', 'order_id': null, 'document_token': 'token-c'},
  ];

  test('order receipt route shows only its matching invoice', () {
    final rows = invoiceDocumentsForOrder(documents, 'order-b');

    expect(rows, hasLength(1));
    expect(rows.single['invoice_id'], 'B');
    expect(rows.single['document_token'], 'token-b');
  });

  test('missing order receipt stays empty and never falls back to history', () {
    expect(invoiceDocumentsForOrder(documents, 'missing-order'), isEmpty);
  });

  test('general invoice history is unchanged outside an order route', () {
    expect(invoiceDocumentsForOrder(documents, null), hasLength(3));
  });
}
