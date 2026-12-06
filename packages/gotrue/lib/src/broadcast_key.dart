/// Builds a per-tab Auth event channel name.
///
/// GoTrue's default channel name is project-wide. In a multi-role app that
/// would synchronize a customer's Auth identity with a staff tab. Each web tab
/// must provide its own stable, collision-checked namespace.
String? scopedAuthBroadcastChannelName(String baseKey, String? tabId) {
  if (tabId == null || !RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(tabId)) {
    return null;
  }
  return '$baseKey-$tabId';
}
