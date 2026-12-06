/// Realtime messages are invalidation signals only. Financial values always
/// come from the authenticated owner report RPC after this hint is received.
bool isOwnerSalesHint(Map<String, dynamic> envelope) {
  final inner = envelope['payload'];
  final body = inner is Map ? inner : envelope;
  return body['kind'] == 'sales_changed' &&
      body.keys.every((key) => key == 'kind');
}
