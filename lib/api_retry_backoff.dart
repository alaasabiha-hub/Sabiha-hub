/// Bounded retry pacing for background Data API reads. A failed request should
/// not be retried again for every realtime hint or lifecycle callback.
class ApiRetryBackoff {
  ApiRetryBackoff({
    this.initialDelay = const Duration(seconds: 15),
    this.maximumDelay = const Duration(minutes: 4),
    this.maximumFailures = 5,
  });

  final Duration initialDelay;
  final Duration maximumDelay;
  final int maximumFailures;
  int failures = 0;
  DateTime? retryAfter;

  bool canAttempt(DateTime now) =>
      retryAfter == null || !now.isBefore(retryAfter!);

  Duration remaining(DateTime now) {
    final deadline = retryAfter;
    if (deadline == null || !now.isBefore(deadline)) return Duration.zero;
    return deadline.difference(now);
  }

  Duration recordFailure(DateTime now) {
    failures = (failures + 1).clamp(1, maximumFailures).toInt();
    final exponent = failures - 1;
    final scaledMs = initialDelay.inMilliseconds * (1 << exponent);
    final delay = Duration(
      milliseconds: scaledMs > maximumDelay.inMilliseconds
          ? maximumDelay.inMilliseconds
          : scaledMs,
    );
    retryAfter = now.add(delay);
    return delay;
  }

  void reset() {
    failures = 0;
    retryAfter = null;
  }
}
