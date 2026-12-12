import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'report_download.dart';

/// Saves generated documents using the browser's stable blob-download path on
/// web and the native save dialog on other platforms. The web path retains its
/// object URL until the browser has consumed it instead of revoking it as soon
/// as the download click is dispatched.
Future<void> saveGeneratedFile({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? dialogTitle,
}) async {
  if (kIsWeb) {
    await downloadReportBytes(
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
    );
    return;
  }
  await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
    dialogTitle: dialogTitle,
  );
}
