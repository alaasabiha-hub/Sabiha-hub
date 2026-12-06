// Device printing only. Invoice authority, leases and money remain on the server.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

enum PrinterConnection { system, usb, bluetooth, wifi, lan }

/// Standard receipt rolls include non-printable edges. Keep the page media
/// close to the printer's usable width so the OS driver does not scale a
/// 58/80 mm roll down to fit its actual print area.
double invoicePrintableWidthMillimeters(String paper) => switch (paper) {
  '58' => 48,
  '80' => 72,
  _ => throw const FormatException('Unsupported thermal paper'),
};

double invoiceRollMediaWidthMillimeters(String paper) => switch (paper) {
  // The Star PPD identifies the nominal 58 mm roll as a 50.8 mm imageable
  // media box; the invoice itself remains 48 mm wide within that roll.
  '58' => 50.8,
  '80' => 72,
  _ => throw const FormatException('Unsupported thermal paper'),
};

/// Reads the page media boxes from PDFs emitted by the invoice builder.
/// This prevents native print services from falling back to the driver's
/// default fixed 200 mm roll and scaling a longer receipt down to fit.
PdfPageFormat? invoicePdfMediaFormat(Uint8List pdf, String paper) {
  if (paper == 'A4') {
    final source = latin1.decode(pdf, allowInvalid: true);
    final boxes = RegExp(
      r'/MediaBox\s*\[\s*(-?[0-9]+(?:\.[0-9]+)?)\s+'
      r'(-?[0-9]+(?:\.[0-9]+)?)\s+(-?[0-9]+(?:\.[0-9]+)?)\s+'
      r'(-?[0-9]+(?:\.[0-9]+)?)\s*\]',
    ).allMatches(source).toList(growable: false);
    final pages = RegExp(r'/Type\s*/Page\b').allMatches(source).length;
    if (boxes.isEmpty || boxes.length != pages) return null;
    for (final box in boxes) {
      final values = [
        for (var i = 1; i <= 4; i++) double.tryParse(box.group(i) ?? ''),
      ];
      if (values.any((value) => value == null || !value.isFinite)) {
        return null;
      }
      final width = values[2]! - values[0]!;
      final height = values[3]! - values[1]!;
      if ((width - PdfPageFormat.a4.width).abs() > 1.5 ||
          (height - PdfPageFormat.a4.height).abs() > 1.5) {
        return null;
      }
    }
    return PdfPageFormat.a4;
  }
  if (!const ['58', '80'].contains(paper)) return null;
  final source = latin1.decode(pdf, allowInvalid: true);
  final boxes = RegExp(
    r'/MediaBox\s*\[\s*(-?[0-9]+(?:\.[0-9]+)?)\s+'
    r'(-?[0-9]+(?:\.[0-9]+)?)\s+(-?[0-9]+(?:\.[0-9]+)?)\s+'
    r'(-?[0-9]+(?:\.[0-9]+)?)\s*\]',
  ).allMatches(source).toList(growable: false);
  final pages = RegExp(r'/Type\s*/Page\b').allMatches(source).length;
  if (boxes.length != 1 || pages != 1) return null;
  final values = [
    for (var i = 1; i <= 4; i++) double.tryParse(boxes.single.group(i) ?? ''),
  ];
  if (values.any((value) => value == null || !value.isFinite)) return null;
  final width = values[2]! - values[0]!;
  final height = values[3]! - values[1]!;
  final expectedWidth =
      invoiceRollMediaWidthMillimeters(paper) * PdfPageFormat.mm;
  final heightMillimeters = height / PdfPageFormat.mm;
  if ((width - expectedWidth).abs() > 1.5 ||
      heightMillimeters < 45 ||
      heightMillimeters > 2000) {
    return null;
  }
  return PdfPageFormat(width, height);
}

enum PrintSubmission { submitted, cancelled, unavailable, unknown }

class PrintDispatchResult {
  const PrintDispatchResult(this.status, this.code, {required this.usedDialog});
  final PrintSubmission status;
  final String code;
  final bool usedDialog;
  // OS acceptance never proves that paper exited, a cutter worked, or a model is supported.
  bool get physicalOutputVerified => false;
}

class InvoicePrintTarget {
  InvoicePrintTarget({
    required this.profileId,
    required this.branchId,
    required this.name,
    required this.paper,
    required this.connection,
    required this.deviceIdentifier,
    this.adapter = 'system',
    this.printJobId,
    this.pdfFormat,
  }) {
    if (!const ['A4', '58', '80'].contains(paper) ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(profileId) ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(branchId) ||
        name.trim().isEmpty ||
        deviceIdentifier.length > 300 ||
        RegExp(r'[\r\n\x00]').hasMatch(deviceIdentifier)) {
      throw const FormatException('Invalid printer profile');
    }
  }
  factory InvoicePrintTarget.fromProfile(Map<String, dynamic> row) =>
      InvoicePrintTarget(
        profileId: row['printer_id'] as String,
        branchId: row['branch_id'] as String,
        name: row['name'] as String,
        paper: row['paper'] as String,
        connection: switch (row['transport']) {
          'system' => PrinterConnection.system,
          'usb' => PrinterConnection.usb,
          'bluetooth' => PrinterConnection.bluetooth,
          'wifi' => PrinterConnection.wifi,
          'network' => PrinterConnection.lan,
          _ => throw const FormatException('Unknown printer transport'),
        },
        deviceIdentifier: row['device_identifier'] as String? ?? '',
        adapter:
            row['adapter'] as String? ??
            (row['transport'] == 'network' ? 'lan_bridge' : 'system'),
      );
  final String profileId, branchId, name, paper, deviceIdentifier, adapter;
  final String? printJobId;
  final PdfPageFormat? pdfFormat;
  final PrinterConnection connection;
  String get transport =>
      connection == PrinterConnection.lan ? 'network' : connection.name;
  InvoicePrintTarget withAdapter(String value) => InvoicePrintTarget(
    profileId: profileId,
    branchId: branchId,
    name: name,
    paper: paper,
    connection: connection,
    deviceIdentifier: deviceIdentifier,
    adapter: value,
    printJobId: printJobId,
    pdfFormat: pdfFormat,
  );
  InvoicePrintTarget withPrintJob(String value) => InvoicePrintTarget(
    profileId: profileId,
    branchId: branchId,
    name: name,
    paper: paper,
    connection: connection,
    deviceIdentifier: deviceIdentifier,
    adapter: adapter,
    printJobId: value,
    pdfFormat: pdfFormat,
  );
  InvoicePrintTarget withPdfFormat(PdfPageFormat value) => InvoicePrintTarget(
    profileId: profileId,
    branchId: branchId,
    name: name,
    paper: paper,
    connection: connection,
    deviceIdentifier: deviceIdentifier,
    adapter: adapter,
    printJobId: printJobId,
    pdfFormat: value,
  );
  PdfPageFormat get format => paper == 'A4'
      ? (pdfFormat ?? PdfPageFormat.a4)
      : (pdfFormat ??
            PdfPageFormat(
              invoiceRollMediaWidthMillimeters(paper) * PdfPageFormat.mm,
              240 * PdfPageFormat.mm,
              marginAll: 1 * PdfPageFormat.mm,
            ));
  InvoicePrintTarget withClaim(Map<String, dynamic> claim) =>
      InvoicePrintTarget.fromProfile({
        'printer_id': profileId,
        'branch_id': branchId,
        'name': name,
        'paper': claim['paper'],
        'transport': claim['transport'],
        'device_identifier': claim['device_identifier'],
      });
}

abstract class InvoicePrinterAdapter {
  String get id;
  Future<PrintDispatchResult> submit(
    Uint8List pdf,
    InvoicePrintTarget target, {
    required String documentName,
    required bool preferDirect,
  });
}

abstract class SystemPrintDriver {
  Future<PrintingInfo> capabilities();
  Future<List<Printer>> printers();
  Future<bool> dialog(Uint8List pdf, InvoicePrintTarget target, String name);
  Future<bool> direct(
    Uint8List pdf,
    InvoicePrintTarget target,
    Printer printer,
    String name,
  );
}

class PluginSystemPrintDriver implements SystemPrintDriver {
  @override
  Future<PrintingInfo> capabilities() => Printing.info();
  @override
  Future<List<Printer>> printers() => Printing.listPrinters();
  @override
  Future<bool> dialog(Uint8List pdf, InvoicePrintTarget target, String name) =>
      Printing.layoutPdf(
        name: name,
        format: target.format,
        // Receipts are returned with a content-sized custom roll page. Allow
        // the platform preview/driver to honor that size rather than forcing
        // the profile's fallback 240 mm height (which can spill the QR onto a
        // second sheet).
        dynamicLayout: true,
        onLayout: (_) async => pdf,
      );
  @override
  Future<bool> direct(
    Uint8List pdf,
    InvoicePrintTarget target,
    Printer printer,
    String name,
  ) async => await Printing.directPrintPdf(
    printer: printer,
    name: name,
    format: target.format,
    dynamicLayout: true,
    onLayout: (_) async => pdf,
  );
}

/// USB/Bluetooth/Wi-Fi/LAN are physical connection metadata, not raw byte protocols.
/// This adapter uses installed OS drivers only; it never opens a socket or Bluetooth device.
class SystemInvoicePrinterAdapter implements InvoicePrinterAdapter {
  SystemInvoicePrinterAdapter({SystemPrintDriver? driver})
    : driver = driver ?? PluginSystemPrintDriver();
  final SystemPrintDriver driver;
  @override
  String get id => 'system';
  @override
  Future<PrintDispatchResult> submit(
    Uint8List pdf,
    InvoicePrintTarget target, {
    required String documentName,
    required bool preferDirect,
  }) async {
    if (!preferDirect) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'direct_print_not_configured_no_dialog_fallback',
        usedDialog: false,
      );
    }
    PrintingInfo info;
    try {
      info = await driver.capabilities();
    } catch (_) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'print_capabilities_unavailable',
        usedDialog: false,
      );
    }
    if (!info.canPrint) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'system_print_unavailable',
        usedDialog: false,
      );
    }
    // Printing actions are never allowed to fall back to a browser/OS dialog.
    // Web uses the authenticated loopback bridge; native targets use the exact
    // installed printer through directPrintPdf.
    if (!info.directPrint ||
        !info.canListPrinters ||
        target.deviceIdentifier.trim().isEmpty) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'direct_target_not_supported',
        usedDialog: false,
      );
    }
    List<Printer> available;
    try {
      available = (await driver.printers())
          .where((p) => p.isAvailable)
          .toList();
    } catch (_) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'printer_discovery_unavailable',
        usedDialog: false,
      );
    }
    final byUrl = available
        .where((p) => p.url == target.deviceIdentifier)
        .toList();
    final matches = byUrl.isNotEmpty
        ? byUrl
        : available.where((p) => p.name == target.deviceIdentifier).toList();
    if (matches.length != 1) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'printer_target_not_unique_or_available',
        usedDialog: false,
      );
    }
    try {
      final accepted = await driver.direct(
        pdf,
        target,
        matches.single,
        documentName,
      );
      return PrintDispatchResult(
        accepted ? PrintSubmission.submitted : PrintSubmission.unavailable,
        accepted ? 'os_submission_only' : 'direct_print_rejected',
        usedDialog: false,
      );
    } catch (_) {
      // Submission may already have reached the spooler. Never auto-fallback or resend.
      return PrintDispatchResult(
        PrintSubmission.unknown,
        'device_submission_unknown',
        usedDialog: false,
      );
    }
  }
}

class InvoicePrintingService {
  InvoicePrintingService({
    List<InvoicePrinterAdapter>? adapters,
    this.submissionTimeout = const Duration(seconds: 60),
  }) : adapters = {
         for (final a in adapters ?? [SystemInvoicePrinterAdapter()]) a.id: a,
       };
  final Map<String, InvoicePrinterAdapter> adapters;

  /// A broken browser/OS print bridge must not leave invoice controls locked
  /// indefinitely. A timeout is deliberately reported as unknown: the OS may
  /// still have accepted the job, so callers must never retry automatically.
  final Duration submissionTimeout;
  Future<PrintDispatchResult> submit(
    Uint8List pdf,
    InvoicePrintTarget target, {
    required String documentName,
    bool preferDirect = false,
  }) async {
    if (pdf.length < 5 ||
        pdf.length > 10 * 1024 * 1024 ||
        String.fromCharCodes(pdf.take(5)) != '%PDF-') {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'invalid_pdf',
        usedDialog: false,
      );
    }
    final adapter = adapters[target.adapter];
    if (adapter == null) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'printer_adapter_not_installed',
        usedDialog: false,
      );
    }
    final mediaFormat = invoicePdfMediaFormat(pdf, target.paper);
    if (mediaFormat == null) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'invoice_pdf_media_does_not_match_printer_profile',
        usedDialog: false,
      );
    }
    final printTarget = target.withPdfFormat(mediaFormat);
    return adapter
        .submit(
          pdf,
          printTarget,
          documentName: documentName,
          preferDirect: preferDirect,
        )
        .timeout(
          submissionTimeout,
          onTimeout: () => const PrintDispatchResult(
            PrintSubmission.unknown,
            'print_submission_timeout',
            usedDialog: false,
          ),
        );
  }
}
