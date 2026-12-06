import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api_retry_backoff.dart';

/// Customers re-fetch the existing published-only API. They never subscribe to
/// staff-only catalogue revisions or receive private catalogue definitions.
class CatalogRefresh extends WidgetsBindingObserver {
  CatalogRefresh({
    required this.refresh,
    required this.allowed,
    this.interval = const Duration(minutes: 2),
    DateTime Function()? now,
  }) {
    _now = now ?? DateTime.now;
    WidgetsBinding.instance.addObserver(this);
    _start();
  }
  final Future<void> Function() refresh;
  final bool Function() allowed;
  final Duration interval;
  late final DateTime Function() _now;
  Timer? _timer;
  Timer? _retryTimer;
  bool _disposed = false, _running = false;
  final ApiRetryBackoff _backoff = ApiRetryBackoff();
  void _start() {
    _timer?.cancel();
    if (!_disposed) _timer = Timer.periodic(interval, (_) => request());
  }

  Future<void> request() async {
    if (_disposed || _running || !allowed()) return;
    final now = _now();
    if (!_backoff.canAttempt(now)) {
      _scheduleRetry(_backoff.remaining(now));
      return;
    }
    _running = true;
    try {
      await refresh();
      _backoff.reset();
      _retryTimer?.cancel();
      _retryTimer = null;
    } catch (_) {
      /* The reader owns its error state. */
      _scheduleRetry(_backoff.recordFailure(_now()));
    } finally {
      _running = false;
    }
  }

  void _scheduleRetry(Duration delay) {
    if (_retryTimer?.isActive == true) return;
    if (_disposed || _timer?.isActive != true) return;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(request());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
      unawaited(request());
    } else {
      _timer?.cancel();
      _retryTimer?.cancel();
      _retryTimer = null;
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _retryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }
}
