/// LAN printer transport through an explicitly configured local print bridge.
///
/// This is intentionally separate from OS/system printing: it never probes a
/// printer, opens raw ESC/POS sockets, or retries an uncertain submission.
/// The bridge is expected to run on the cashier network and own the vendor
/// driver/thermal protocol.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'invoice_printing.dart';

class LanPrinterBridgeConfig {
  LanPrinterBridgeConfig({required this.endpoint, required this.bridgeToken}) {
    if (!_allowedBridgeUri(endpoint) ||
        bridgeToken.trim().length < 24 ||
        bridgeToken.length > 512 ||
        RegExp(r'[\r\n]').hasMatch(bridgeToken)) {
      throw const FormatException('Invalid LAN print bridge configuration');
    }
  }

  final Uri endpoint;
  final String bridgeToken;
}

bool _allowedBridgeUri(Uri uri) {
  if (!uri.isAbsolute ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return false;
  }
  final host = uri.host.toLowerCase();
  final isLoopback =
      host == 'localhost' || host == '127.0.0.1' || host == '::1';
  final isPrivateIpv4 = RegExp(
    r'^(10\.(\d{1,3}\.){2}\d{1,3}|192\.168\.(\d{1,3}\.)\d{1,3}|172\.(1[6-9]|2\d|3[01])\.(\d{1,3}\.)\d{1,3})$',
  ).hasMatch(host);
  // Plain HTTP is accepted only for loopback development. On a LAN require TLS.
  return (uri.scheme == 'https' && (isLoopback || isPrivateIpv4)) ||
      (uri.scheme == 'http' && isLoopback);
}

bool isLoopbackPrintBridge(Uri uri) =>
    uri.host.toLowerCase() == 'localhost' ||
    uri.host == '127.0.0.1' ||
    uri.host == '::1';

final _printerHeaderControl = RegExp(r'[\x00-\x1f\x7f]');

class LanPrinterBridgeAdapter implements InvoicePrinterAdapter {
  LanPrinterBridgeAdapter({
    required this.config,
    http.Client? client,
    this.timeout = const Duration(seconds: 8),
    this.allowSystemPrinter = false,
  }) : _client = client ?? http.Client();

  final LanPrinterBridgeConfig config;
  final http.Client _client;
  final Duration timeout;
  final bool allowSystemPrinter;

  @override
  String get id => 'lan_bridge';

  @override
  Future<PrintDispatchResult> submit(
    Uint8List pdf,
    InvoicePrintTarget target, {
    required String documentName,
    required bool preferDirect,
  }) async {
    final normalizedName = documentName.trim();
    final supportedTransport =
        target.connection == PrinterConnection.lan ||
        (allowSystemPrinter &&
            target.connection != PrinterConnection.lan &&
            isLoopbackPrintBridge(config.endpoint));
    if (!supportedTransport ||
        target.deviceIdentifier.trim().isEmpty ||
        target.deviceIdentifier.length > 120 ||
        _printerHeaderControl.hasMatch(target.deviceIdentifier) ||
        normalizedName.isEmpty ||
        _printerHeaderControl.hasMatch(normalizedName) ||
        pdf.length < 5 ||
        pdf.length > 10 * 1024 * 1024 ||
        String.fromCharCodes(pdf.take(5)) != '%PDF-' ||
        target.printJobId == null ||
        !RegExp(r'^[A-Za-z0-9_-]{1,160}$').hasMatch(target.printJobId!)) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'invalid_lan_print_target_or_pdf',
        usedDialog: false,
      );
    }
    final uri = config.endpoint.replace(
      path:
          '${config.endpoint.path.replaceFirst(RegExp(r'/$'), '')}/v1/print-jobs',
    );
    try {
      final response = await _client
          .post(
            uri,
            headers: {
              'authorization': 'Bearer ${config.bridgeToken}',
              'content-type': 'application/json',
              'accept': 'application/json',
            },
            body: jsonEncode({
              'printer_id': target.deviceIdentifier,
              'paper': target.paper,
              // Truncate by Unicode scalar values so a long name cannot leave
              // a lone UTF-16 surrogate at the end of the JSON field.
              'document_name': String.fromCharCodes(
                normalizedName.runes.take(120),
              ),
              'job_id': target.printJobId,
              'pdf_base64': base64Encode(pdf),
            }),
          )
          .timeout(timeout);
      if (response.statusCode != 202 && response.statusCode != 200) {
        return PrintDispatchResult(
          response.statusCode >= 500
              ? PrintSubmission.unknown
              : PrintSubmission.unavailable,
          response.statusCode >= 500
              ? 'lan_bridge_submission_uncertain'
              : 'lan_bridge_rejected',
          usedDialog: false,
        );
      }
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic> ||
          body['accepted'] != true ||
          body['job_id'] is! String ||
          (body['job_id'] as String).trim().isEmpty ||
          (body['job_id'] as String).length > 160) {
        return const PrintDispatchResult(
          PrintSubmission.unknown,
          'lan_bridge_ack_invalid',
          usedDialog: false,
        );
      }
      // Acceptance means the bridge queued the PDF; it does not prove paper output.
      return const PrintDispatchResult(
        PrintSubmission.submitted,
        'lan_bridge_queued_output_unverified',
        usedDialog: false,
      );
    } on TimeoutException {
      // Never retry automatically: the bridge may already have accepted it.
      return const PrintDispatchResult(
        PrintSubmission.unknown,
        'lan_bridge_ack_timeout_check_queue_before_retry',
        usedDialog: false,
      );
    } catch (_) {
      return const PrintDispatchResult(
        PrintSubmission.unknown,
        'lan_bridge_submission_uncertain_check_queue_before_retry',
        usedDialog: false,
      );
    }
  }
}

/// Test adapter for QA. It validates the generated PDF and never uses a socket.
class SimulatedLanPrinterBridge implements InvoicePrinterAdapter {
  @override
  String get id => 'lan_bridge';

  String? lastPrinterId;
  String? lastPaper;
  int submissions = 0;

  @override
  Future<PrintDispatchResult> submit(
    Uint8List pdf,
    InvoicePrintTarget target, {
    required String documentName,
    required bool preferDirect,
  }) async {
    if (target.connection != PrinterConnection.lan ||
        String.fromCharCodes(pdf.take(5)) != '%PDF-' ||
        pdf.length < 1000) {
      return const PrintDispatchResult(
        PrintSubmission.unavailable,
        'qa_simulator_rejected_input',
        usedDialog: false,
      );
    }
    submissions++;
    lastPrinterId = target.deviceIdentifier;
    lastPaper = target.paper;
    return const PrintDispatchResult(
      PrintSubmission.submitted,
      'qa_simulated_bridge_ack_no_hardware',
      usedDialog: false,
    );
  }
}
