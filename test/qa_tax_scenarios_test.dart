import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/qa_tax_scenarios.dart';

void main() {
  group('isolated QA tax scenarios', () {
    test('synthetic unregistered scenario never adds VAT', () {
      final preview = calculateQaTaxScenarioPreview(
        registeredScenario: false,
        priceMode: 'exclusive',
        amountAfterDiscount: 180,
        exampleRatePercent: 14,
      );

      expect(preview.taxableBase, 180);
      expect(preview.taxAmount, 0);
      expect(preview.total, 180);
      expect(preview.syntheticOnly, isTrue);
      expect(preview.affectsOrder, isFalse);
      expect(preview.recordsPayment, isFalse);
      expect(preview.etaSubmissionEnabled, isFalse);
    });

    test('synthetic registered scenario previews exclusive tax only', () {
      final preview = calculateQaTaxScenarioPreview(
        registeredScenario: true,
        priceMode: 'exclusive',
        amountAfterDiscount: 180,
        exampleRatePercent: 14,
      );

      expect(preview.taxableBase, 180);
      expect(preview.taxAmount, closeTo(25.2, 0.000001));
      expect(preview.total, closeTo(205.2, 0.000001));
      expect(preview.syntheticOnly, isTrue);
      expect(preview.affectsOrder, isFalse);
      expect(preview.recordsPayment, isFalse);
      expect(preview.etaSubmissionEnabled, isFalse);
    });

    test('synthetic registered inclusive scenario preserves shown total', () {
      final preview = calculateQaTaxScenarioPreview(
        registeredScenario: true,
        priceMode: 'inclusive',
        amountAfterDiscount: 180,
        exampleRatePercent: 14,
      );

      expect(preview.taxableBase, closeTo(157.8947368421, 0.000001));
      expect(preview.taxAmount, closeTo(22.1052631579, 0.000001));
      expect(preview.total, 180);
      expect(preview.affectsOrder, isFalse);
      expect(preview.recordsPayment, isFalse);
      expect(preview.etaSubmissionEnabled, isFalse);
    });

    test('zero, invalid and non-finite rates do not invent tax', () {
      for (final rate in <num>[0, -1, double.nan, double.infinity]) {
        final preview = calculateQaTaxScenarioPreview(
          registeredScenario: true,
          priceMode: 'exclusive',
          amountAfterDiscount: 180,
          exampleRatePercent: rate,
        );
        expect(preview.taxAmount, 0);
        expect(preview.total, 180);
      }
    });
  });
}
