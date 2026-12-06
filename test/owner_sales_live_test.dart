import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_sales_live.dart';

void main() {
  test('accepts only a content-free owner sales invalidation hint', () {
    expect(isOwnerSalesHint({'kind': 'sales_changed'}), isTrue);
    expect(
      isOwnerSalesHint({
        'payload': {'kind': 'sales_changed'},
      }),
      isTrue,
    );
    expect(isOwnerSalesHint({'kind': 'payment', 'amount': 100}), isFalse);
    expect(isOwnerSalesHint({'kind': 'sales_changed', 'amount': 100}), isFalse);
    expect(isOwnerSalesHint({'kind': 'sales_changed', 'invoice_id': 'x'}), isFalse);
    expect(isOwnerSalesHint({'kind': 'other'}), isFalse);
  });
}
