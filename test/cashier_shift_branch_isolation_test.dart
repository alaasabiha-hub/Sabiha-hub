import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_shifts.dart';

void main() {
  group('cashier branch shift isolation', () {
    const shiftA = <String, dynamic>{
      'shift_id': 'shift-a',
      'branch_id': 'branch-a',
      'status': 'open',
    };
    const shiftB = <String, dynamic>{
      'shift_id': 'shift-b',
      'branch_id': 'branch-b',
      'status': 'open',
    };

    test('a branch switch cannot show actions for another branch shift', () {
      final selectedBranchRows = cashierShiftsForBranch([
        shiftA,
        shiftB,
      ], 'branch-b');

      expect(selectedBranchRows, [shiftB]);
      expect(
        selectedBranchRows.every((shift) => shift['branch_id'] == 'branch-b'),
        isTrue,
      );
    });

    test('no shift actions are available without a selected branch', () {
      expect(cashierShiftsForBranch([shiftA, shiftB], null), isEmpty);
      expect(cashierShiftsForBranch([shiftA, shiftB], ''), isEmpty);
    });
  });
}
