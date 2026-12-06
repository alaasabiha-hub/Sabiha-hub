import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabiha_hub/invoice_printing.dart';
import 'package:sabiha_hub/lan_printer_bridge.dart';

const profile = '11111111-1111-4111-8111-111111111111';
const branch = '22222222-2222-4222-8222-222222222222';
const _pdf58 =
    '%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 144 814.25] >> endobj\n';
const _pdf80 =
    '%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 204.09449 814.25] >> endobj\n';
const _pdfA4 =
    '%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 595.276 841.89] >> endobj\n';

Uint8List _pdfForPaper(String paper) => Uint8List.fromList(
  switch (paper) {
    '58' => _pdf58,
    '80' => _pdf80,
    'A4' => _pdfA4,
    _ => throw ArgumentError.value(paper, 'paper'),
  }.replaceFirst('\n', '\n%${'x' * 1500}\n').codeUnits,
);

InvoicePrintTarget target({
  String paper = '80',
  String adapter = 'lan_bridge',
}) => InvoicePrintTarget(
  profileId: profile,
  branchId: branch,
  name: 'QA thermal',
  paper: paper,
  connection: PrinterConnection.lan,
  deviceIdentifier: 'front-counter',
  adapter: adapter,
  printJobId: 'qa-print-job-001',
);

void main() {
  final pdf = Uint8List.fromList('%PDF-1.7\n${'x' * 1500}'.codeUnits);

  test(
    'LAN bridge uses one bounded request and never claims physical output',
    () async {
      http.Request? received;
      final bridge = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('https://192.168.1.20'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        client: MockClient((request) async {
          received = request;
          return http.Response(
            jsonEncode({'accepted': true, 'job_id': 'qa-7'}),
            202,
          );
        }),
      );
      final result = await bridge.submit(
        pdf,
        target(paper: '58'),
        documentName: 'QA receipt',
        preferDirect: true,
      );
      expect(result.status, PrintSubmission.submitted);
      expect(result.physicalOutputVerified, isFalse);
      expect(result.usedDialog, isFalse);
      expect(received!.url.path, '/v1/print-jobs');
      expect(received!.headers['authorization'], startsWith('Bearer '));
      final body = jsonDecode(received!.body) as Map<String, dynamic>;
      expect(body['printer_id'], 'front-counter');
      expect(body['paper'], '58');
      expect(body['job_id'], 'qa-print-job-001');
      expect(base64Decode(body['pdf_base64'] as String), pdf);
    },
  );

  test('invalid bridge addresses and short secrets fail closed', () {
    expect(
      () => LanPrinterBridgeConfig(
        endpoint: Uri.parse('http://192.168.1.20'),
        bridgeToken: 'a-test-only-bridge-token-with-32-chars',
      ),
      throwsFormatException,
    );
    expect(
      () => LanPrinterBridgeConfig(
        endpoint: Uri.parse('https://example.com'),
        bridgeToken: 'a-test-only-bridge-token-with-32-chars',
      ),
      throwsFormatException,
    );
    expect(
      () => LanPrinterBridgeConfig(
        endpoint: Uri.parse('https://192.168.1.20'),
        bridgeToken: 'short',
      ),
      throwsFormatException,
    );
  });

  test(
    'timeout and invalid acknowledgement are uncertain and not retried',
    () async {
      var calls = 0;
      final timeout = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('https://192.168.1.20'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        timeout: const Duration(milliseconds: 1),
        client: MockClient((_) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return http.Response('', 202);
        }),
      );
      final result = await timeout.submit(
        pdf,
        target(),
        documentName: 'QA',
        preferDirect: false,
      );
      expect(result.status, PrintSubmission.unknown);
      expect(calls, 1);

      final invalidAck = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('https://192.168.1.20'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(
        (await invalidAck.submit(
          pdf,
          target(),
          documentName: 'QA',
          preferDirect: false,
        )).status,
        PrintSubmission.unknown,
      );
    },
  );

  test(
    'empty or control-filled document names are rejected before bridge send',
    () async {
      var calls = 0;
      final bridge = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('https://192.168.1.20'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        client: MockClient((_) async {
          calls++;
          return http.Response(
            jsonEncode({'accepted': true, 'job_id': 'qa-8'}),
            202,
          );
        }),
      );

      for (final name in [
        '',
        '   ',
        'receipt\nforged',
        'receipt\u0001forged',
      ]) {
        final result = await bridge.submit(
          pdf,
          target(),
          documentName: name,
          preferDirect: true,
        );
        expect(result.status, PrintSubmission.unavailable);
      }
      expect(calls, 0);
    },
  );

  test(
    'long Unicode document names are capped without splitting a character',
    () async {
      String? submittedName;
      final bridge = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('https://192.168.1.20'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        client: MockClient((request) async {
          submittedName =
              (jsonDecode(request.body)
                      as Map<String, dynamic>)['document_name']
                  as String;
          return http.Response(
            jsonEncode({'accepted': true, 'job_id': 'qa-unicode'}),
            202,
          );
        }),
      );
      final result = await bridge.submit(
        pdf,
        target(),
        documentName: '${'a' * 119}🚗trailing',
        preferDirect: true,
      );
      expect(result.status, PrintSubmission.submitted);
      expect(submittedName, '${'a' * 119}🚗');
      expect(submittedName!.runes.length, 120);
    },
  );

  test('QA printer bridge reports simulated acknowledgement only', () async {
    final simulator = SimulatedLanPrinterBridge();
    final service = InvoicePrintingService(adapters: [simulator]);
    for (final paper in ['58', '80', 'A4']) {
      final result = await service.submit(
        _pdfForPaper(paper),
        target(paper: paper),
        documentName: 'QA printer diagnostic',
      );
      expect(result.status, PrintSubmission.submitted);
      expect(result.physicalOutputVerified, isFalse);
      expect(result.code, 'qa_simulated_bridge_ack_no_hardware');
      expect(simulator.lastPaper, paper);
    }
    expect(simulator.submissions, 3);
  });

  test(
    'loopback service supports one-time direct submission for the system queue',
    () async {
      http.Request? request;
      final bridge = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('http://127.0.0.1:49321'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        allowSystemPrinter: true,
        client: MockClient((value) async {
          request = value;
          return http.Response(
            jsonEncode({'accepted': true, 'job_id': 'server-claim-42'}),
            202,
          );
        }),
      );
      final systemTarget = InvoicePrintTarget(
        profileId: profile,
        branchId: branch,
        name: 'Star TSP100III',
        paper: '80',
        connection: PrinterConnection.system,
        deviceIdentifier: 'Star_TSP100III',
        adapter: 'lan_bridge',
        printJobId: 'server-claim-42',
      );
      final result = await bridge.submit(
        pdf,
        systemTarget,
        documentName: 'QA invoice',
        preferDirect: true,
      );
      expect(result.status, PrintSubmission.submitted);
      expect(request!.url.host, '127.0.0.1');
      expect((jsonDecode(request!.body) as Map)['job_id'], 'server-claim-42');
    },
  );

  test(
    'loopback mode cannot route a system printer through a LAN endpoint',
    () async {
      var calls = 0;
      final bridge = LanPrinterBridgeAdapter(
        config: LanPrinterBridgeConfig(
          endpoint: Uri.parse('https://192.168.1.20'),
          bridgeToken: 'a-test-only-bridge-token-with-32-chars',
        ),
        allowSystemPrinter: true,
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 202);
        }),
      );
      final result = await bridge.submit(
        pdf,
        InvoicePrintTarget(
          profileId: profile,
          branchId: branch,
          name: 'System queue',
          paper: '80',
          connection: PrinterConnection.system,
          deviceIdentifier: 'Star_TSP100III',
          adapter: 'lan_bridge',
          printJobId: 'server-claim-43',
        ),
        documentName: 'QA invoice',
        preferDirect: true,
      );
      expect(result.status, PrintSubmission.unavailable);
      expect(calls, 0);
    },
  );

  test('network printer profiles route to LAN bridge and fail closed without configuration', () async {
    final network = InvoicePrintTarget.fromProfile({
      'printer_id': profile,
      'branch_id': branch,
      'name': 'QA network printer',
      'paper': '80',
      'transport': 'network',
      'device_identifier': 'front-counter',
    });
    expect(network.adapter, 'lan_bridge');
    final result = await InvoicePrintingService().submit(
      pdf,
      network,
      documentName: 'QA only',
    );
    expect(result.status, PrintSubmission.unavailable);
    expect(result.code, 'printer_adapter_not_installed');
  });
}
