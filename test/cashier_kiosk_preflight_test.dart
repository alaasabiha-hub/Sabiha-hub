import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_kiosk.dart';

void main() {
  test('cashier checks own shift state before opening the sales screen', () {
    expect(cashierShiftPreflightReason(0), 'open_shift_required');
    expect(cashierShiftPreflightReason(1), isNull);
    expect(cashierShiftPreflightReason(2), 'multiple_open_shifts');
    expect(cashierShiftPreflightReason(5), 'multiple_open_shifts');
  });
}
