/// A wallet read is accepted only by the authenticated customer and the exact
/// latest request that started it. This prevents stale balances flashing after
/// an account switch or a second refresh.
bool customerLoyaltyResponseIsCurrent({
  required String? requestedCustomerId,
  required String? activeCustomerId,
  required int requestedIdentityRevision,
  required int activeIdentityRevision,
  required int requestRevision,
  required int activeRequestRevision,
}) =>
    requestedCustomerId != null &&
    requestedCustomerId == activeCustomerId &&
    requestedIdentityRevision == activeIdentityRevision &&
    requestRevision == activeRequestRevision;

/// Parses the legacy customer point balance without manufacturing a value.
///
/// An absent row means no legacy balance has been recorded; an invalid row or
/// failed read remains unavailable so it cannot be presented as a real zero.
int? customerLoyaltyBalanceFromRows(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) return 0;
  final value = rows.first['points_balance'];
  if (value is! num ||
      !value.isFinite ||
      value < 0 ||
      value > 9007199254740991 ||
      value.truncateToDouble() != value) {
    return null;
  }
  return value.toInt();
}
