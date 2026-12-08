import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart';

Future<void> downloadReportBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  final blob = Blob([bytes.toJS].toJS, BlobPropertyBag(type: mimeType));
  final objectUrl = URL.createObjectURL(blob);
  final anchor = HTMLAnchorElement()
    ..href = objectUrl
    ..download = fileName;
  document.body?.append(anchor);
  try {
    anchor.click();
  } finally {
    anchor.remove();
    // Keep the object URL alive until the browser has consumed the download.
    unawaited(
      Future<void>.delayed(const Duration(minutes: 1), () {
        URL.revokeObjectURL(objectUrl);
      }),
    );
  }
}
