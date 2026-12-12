/// Native/test fallback for browser-only authentication isolation.
Future<String?> claimSabihaWebAuthTabId() async => null;

String resolveSabihaWebAuthSurface(Uri pageUri, String tabId) => 'customer';

void reloadSabihaWebAuthSurface(String route) {}

Map<String, Object?>? readCashierPinSession(
  String terminalId,
  String branchId,
) => null;

Future<void> writeCashierPinSession(
  String terminalId,
  String branchId,
  String token,
  DateTime lastActivity,
) async {}

Future<void> clearCashierPinSession(String terminalId, String branchId) async {}
