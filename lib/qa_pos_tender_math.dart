import 'dart:math' as math;

/// Local preview for the isolated QA tender screen. The database RPC remains
/// authoritative and independently validates every amount.
class QaPosTenderPreview {
  const QaPosTenderPreview({
    required this.cashTendered,
    required this.cardAmount,
    required this.balanceDue,
  });

  final num cashTendered;
  final num cardAmount;
  final num balanceDue;

  num get cashApplied =>
      math.min(math.max(0, cashTendered), math.max(0, balanceDue - cardAmount));
  num get amountApplied => cashApplied + cardAmount;
  num get change => math.max(0, cashTendered - cashApplied);
  num get remaining => math.max(0, balanceDue - amountApplied);
  bool get valid =>
      cashTendered >= 0 &&
      cardAmount >= 0 &&
      balanceDue > 0 &&
      cardAmount <= balanceDue &&
      amountApplied > 0;
}
