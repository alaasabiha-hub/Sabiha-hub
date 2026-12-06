import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/qa_pos_simulation.dart';
import 'package:sabiha_hub/qa_pos_tender_math.dart';

void main() {
  test('cash tender applies due and calculates change', () {
    const tender = QaPosTenderPreview(
      cashTendered: 100,
      cardAmount: 0,
      balanceDue: 72.5,
    );
    expect(tender.valid, isTrue);
    expect(tender.cashApplied, 72.5);
    expect(tender.change, 27.5);
    expect(tender.remaining, 0);
  });

  test('split tender calculates cash applied and a partial balance', () {
    const tender = QaPosTenderPreview(
      cashTendered: 20,
      cardAmount: 30,
      balanceDue: 80,
    );
    expect(tender.amountApplied, 50);
    expect(tender.change, 0);
    expect(tender.remaining, 30);
  });

  test('card amount above balance is rejected', () {
    const tender = QaPosTenderPreview(
      cashTendered: 0,
      cardAmount: 101,
      balanceDue: 100,
    );
    expect(tender.valid, isFalse);
  });

  test('zero tender is rejected', () {
    const tender = QaPosTenderPreview(
      cashTendered: 0,
      cardAmount: 0,
      balanceDue: 10,
    );
    expect(tender.valid, isFalse);
  });

  test('historical receipt preserves its test customer for reprint', () {
    final receipt = qaReceiptFromHistoryRow({
      'snapshot': {'invoice_number': 'QA-SIM-000009', 'paid_amount': 50},
      'test_customer': {
        'customer_id': 'qa-customer-1',
        'test_lookup': 'QA-TEST-0001',
      },
    });

    expect(receipt['invoice_number'], 'QA-SIM-000009');
    expect(receipt['test_customer'], {
      'customer_id': 'qa-customer-1',
      'test_lookup': 'QA-TEST-0001',
    });
    expect(receipt['paid_amount'], 50);
  });
}
