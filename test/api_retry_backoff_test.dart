import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/api_retry_backoff.dart';

void main() {
  test(
    'API read failures use bounded exponential delay and reset on success',
    () {
      final now = DateTime.utc(2026, 11, 30, 12);
      final gate = ApiRetryBackoff();
      expect(gate.canAttempt(now), isTrue);
      expect(gate.recordFailure(now), const Duration(seconds: 15));
      expect(gate.canAttempt(now), isFalse);
      expect(gate.remaining(now), const Duration(seconds: 15));
      expect(
        gate.recordFailure(now.add(const Duration(seconds: 15))),
        const Duration(seconds: 30),
      );
      expect(
        gate.recordFailure(now.add(const Duration(seconds: 45))),
        const Duration(minutes: 1),
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        gate.recordFailure(now);
      }
      expect(gate.remaining(now), const Duration(minutes: 4));
      gate.reset();
      expect(gate.failures, 0);
      expect(gate.retryAfter, isNull);
      expect(gate.canAttempt(now), isTrue);
    },
  );
}
