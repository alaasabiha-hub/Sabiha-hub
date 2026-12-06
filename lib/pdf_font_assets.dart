import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

/// Loads Sabiha Hub's embedded Latin font for PDF exports. Built-in PDF Type 1
/// fonts are not Unicode fonts and emit warnings when used next to Arabic text.
Future<pw.Font> loadSabihaLatinPdfFont({
  Future<ByteData> Function(String)? loadAsset,
}) async {
  final data = await (loadAsset ?? rootBundle.load)(
    'assets/Roboto-Regular.ttf',
  );
  return pw.Font.ttf(data.buffer.asByteData());
}

/// Creates a QR SVG with vector rectangles only. `pdf`'s BarcodeWidget
/// creates a built-in Courier font even when QR text is hidden, producing
/// misleading Unicode warnings in Arabic PDF exports.
String buildSabihaQrSvg(String data) {
  const side = 256.0;
  // Keep at least a four-module quiet zone on the white canvas around the
  // symbol. The SVG stays square and vector-based for native-scale printing.
  const quiet = 32.0;
  const canvas = side + quiet * 2;
  final elements = Barcode.qrCode(
    errorCorrectLevel: BarcodeQRCorrectionLevel.high,
  ).make(data, width: side, height: side, drawText: false);
  final path = StringBuffer();
  for (final element in elements) {
    if (element is! BarcodeBar || !element.black) continue;
    path
      ..write('M${element.left + quiet} ${element.top + quiet}')
      ..write('h${element.width}v${element.height}h-${element.width}z');
  }
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $canvas $canvas">'
      '<rect width="$canvas" height="$canvas" fill="#fff"/>'
      '<path d="$path" fill="#000"/></svg>';
}
