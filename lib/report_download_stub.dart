import 'dart:typed_data';

Future<void> downloadReportBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) => throw UnsupportedError('Browser report download is web-only.');
