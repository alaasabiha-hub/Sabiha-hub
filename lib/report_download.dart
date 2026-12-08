import 'dart:typed_data';

import 'report_download_stub.dart'
    if (dart.library.js_interop) 'report_download_web.dart'
    as platform;

/// Starts a browser download on web. The native implementation is intentionally
/// unsupported so callers use the platform file picker on mobile/desktop.
Future<void> downloadReportBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) => platform.downloadReportBytes(
  bytes: bytes,
  fileName: fileName,
  mimeType: mimeType,
);
