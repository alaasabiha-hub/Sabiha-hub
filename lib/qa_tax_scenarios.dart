/// Tax arithmetic fixtures for the isolated QA simulation lane only.
///
/// These values are never legal attestations, invoice classifications, tender
/// instructions, or ETA submissions. They are deliberately detached from the
/// owner tax settings and cashier posting functions.
class QaTaxScenarioPreview {
  const QaTaxScenarioPreview({
    required this.taxableBase,
    required this.taxAmount,
    required this.total,
    required this.syntheticOnly,
    required this.affectsOrder,
    required this.recordsPayment,
    required this.etaSubmissionEnabled,
  });

  final num taxableBase;
  final num taxAmount;
  final num total;
  final bool syntheticOnly;
  final bool affectsOrder;
  final bool recordsPayment;
  final bool etaSubmissionEnabled;
}

QaTaxScenarioPreview calculateQaTaxScenarioPreview({
  required bool registeredScenario,
  required String priceMode,
  required num amountAfterDiscount,
  required num exampleRatePercent,
}) {
  final amount = amountAfterDiscount.isFinite
      ? amountAfterDiscount.clamp(0, double.infinity)
      : 0;
  final rate = exampleRatePercent.isFinite
      ? exampleRatePercent.clamp(0, 999)
      : 0;
  final validMode = priceMode == 'inclusive' || priceMode == 'exclusive';
  final validInput = validMode && rate > 0 && registeredScenario;
  final taxAmount = !validInput
      ? 0
      : priceMode == 'inclusive'
      ? amount * rate / (100 + rate)
      : amount * rate / 100;
  final taxableBase = priceMode == 'inclusive' ? amount - taxAmount : amount;
  final total = priceMode == 'exclusive' && validInput
      ? amount + taxAmount
      : amount;

  return QaTaxScenarioPreview(
    taxableBase: taxableBase,
    taxAmount: taxAmount,
    total: total,
    syntheticOnly: true,
    affectsOrder: false,
    recordsPayment: false,
    etaSubmissionEnabled: false,
  );
}
