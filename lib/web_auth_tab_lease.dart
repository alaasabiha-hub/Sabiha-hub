/// Claims a browser tab's Auth storage namespace without allowing a duplicated
/// tab (which can inherit sessionStorage) to reuse an active tab's namespace.
///
/// [tryClaim] should be backed by an origin-wide exclusive browser lock held
/// until the tab is discarded. A copied candidate is rotated to a fresh ID.
Future<String> claimWebAuthTabId({
  required String? preferredId,
  required bool Function(String id) isValid,
  required Future<bool> Function(String id) tryClaim,
  required String Function() generate,
  int maxAttempts = 8,
}) async {
  final preferred = preferredId;
  if (preferred != null && isValid(preferred) && await tryClaim(preferred)) {
    return preferred;
  }

  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    final candidate = generate();
    if (isValid(candidate) && await tryClaim(candidate)) return candidate;
  }
  throw StateError(
    'Could not claim an isolated browser authentication session.',
  );
}
