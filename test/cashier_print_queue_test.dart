import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/invoices.dart';

void main() {
  test(
    'uncertain printer submission requires a physical check before retry',
    () {
      expect(
        cashierPrintRetryRequiresPhysicalCheck('device_submission_unknown'),
        isTrue,
      );
      expect(
        cashierPrintRetryRequiresPhysicalCheck('submission_outcome_uncertain'),
        isTrue,
      );
      expect(
        cashierPrintRetryRequiresPhysicalCheck('printer_offline'),
        isFalse,
      );
    },
  );

  test(
    'printer errors do not claim paper or cover status without evidence',
    () {
      final offline = cashierPrintErrorDescription(
        'printer_offline',
        arabic: false,
      );
      final paper = cashierPrintErrorDescription('out_of_paper', arabic: false);
      final cover = cashierPrintErrorDescription('cover_open', arabic: false);
      expect(offline, contains('Paper and cover status are not available'));
      expect(paper, contains('could not be sent'));
      expect(cover, contains('could not be sent'));
      expect(paper, isNot(contains('out of paper')));
      expect(cover, isNot(contains('cover is open')));
    },
  );
}
