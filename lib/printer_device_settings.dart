import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart' show PdfColor;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'invoice_printing.dart';
import 'pdf_font_assets.dart';
import 'lan_printer_bridge.dart';

String _t(BuildContext c, String ar, String en) =>
    Localizations.localeOf(c).languageCode == 'en' ? en : ar;
String printerConnectionLabel(BuildContext c, PrinterConnection connection) =>
    switch (connection) {
      PrinterConnection.system => _t(
        c,
        'خدمة طباعة النظام',
        'System print service',
      ),
      PrinterConnection.usb => _t(
        c,
        'USB عبر تعريف النظام',
        'USB through OS driver',
      ),
      PrinterConnection.bluetooth => _t(
        c,
        'Bluetooth عبر تعريف متوافق',
        'Bluetooth through compatible driver',
      ),
      PrinterConnection.wifi => _t(
        c,
        'Wi-Fi عبر خدمة النظام',
        'Wi-Fi through OS service',
      ),
      PrinterConnection.lan => _t(
        c,
        'LAN عبر تعريف الشبكة',
        'LAN through network driver',
      ),
    };

class PrinterDevicePreference {
  const PrinterDevicePreference(
    this.profileId,
    this.direct, {
    this.bridgeEndpoint,
    this.bridgeToken,
    this.deviceIdentifier,
    this.paper,
    this.autoPrint = false,
  });
  final String? profileId;
  final bool direct;
  final String? bridgeEndpoint, bridgeToken;
  final String? deviceIdentifier, paper;
  final bool autoPrint;
  LanPrinterBridgeConfig? get bridgeConfig {
    final endpoint = bridgeEndpoint?.trim() ?? '';
    final token = bridgeToken?.trim() ?? '';
    if (endpoint.isEmpty || token.isEmpty) return null;
    try {
      final config = LanPrinterBridgeConfig(
        endpoint: Uri.parse(endpoint),
        bridgeToken: token,
      );
      return isLoopbackPrintBridge(config.endpoint) ? config : null;
    } catch (_) {
      return null;
    }
  }
}

class PrinterDeviceStore {
  // Shared local storage is per app/device and branch, not per employee. This
  // keeps the selected printer after logout and PIN/account changes.
  String key(String actor, String branch) => 'invoice_printer_device_$branch';
  String _legacyKey(String actor, String branch) =>
      'invoice_printer_${actor}_$branch';
  String _autoKey(String branch) => 'invoice_device_auto_print_$branch';

  Future<PrinterDevicePreference?> read(String actor, String branch) async {
    final prefs = await SharedPreferences.getInstance();
    final storageKey = key(actor, branch);
    var raw = prefs.getString(storageKey);
    var legacyStorageKey = false;
    if (raw == null) {
      raw = prefs.getString(_legacyKey(actor, branch));
      legacyStorageKey = raw != null;
    }
    PrinterDevicePreference? local;
    try {
      final value = raw == null || raw.length > 1200 ? null : jsonDecode(raw);
      final profileId = value is Map ? value['profile_id'] : null;
      final direct = value is Map ? value['direct'] : null;
      final version = value is Map ? value['version'] : null;
      if (value is Map &&
          ((version == 1 && value.length == 3) ||
              (version == 2 && value.length == 6)) &&
          profileId is String &&
          direct is bool &&
          RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(profileId)) {
        final deviceIdentifier = value['device_identifier'];
        final paper = value['paper'];
        local = PrinterDevicePreference(
          profileId,
          direct,
          deviceIdentifier: deviceIdentifier is String
              ? deviceIdentifier
              : null,
          paper: paper is String && const ['58', '80', 'A4'].contains(paper)
              ? paper
              : null,
          autoPrint: value['auto_print'] == true,
        );
      }
    } catch (_) {}

    final bridgeRaw =
        prefs.getString('${storageKey}_bridge') ??
        (legacyStorageKey
            ? prefs.getString('${_legacyKey(actor, branch)}_bridge')
            : null);
    String? endpoint, token;
    if (bridgeRaw != null && bridgeRaw.length <= 1400) {
      try {
        final bridge = jsonDecode(bridgeRaw);
        if (bridge is Map &&
            bridge.length == 2 &&
            bridge['endpoint'] is String &&
            bridge['token'] is String) {
          endpoint = (bridge['endpoint'] as String).trim();
          token = (bridge['token'] as String).trim();
        }
      } catch (_) {}
    }
    if (kIsWeb) {
      final remote = await _readLocalBridge(branch, prefs);
      if (remote != null) {
        // The local bridge is the cross-port device store. Its token is
        // released only to exact configured loopback QA origins by CORS.
        if (remote.profileId != null) {
          local = remote;
        } else if (local == null) {
          local = remote;
        } else if (local.profileId != null &&
            local.deviceIdentifier != null &&
            local.paper != null &&
            remote.bridgeConfig != null) {
          // Migrate an existing browser-origin preference into the local
          // machine store once. That keeps a printer saved on 8769 available
          // on 8768 without asking the cashier to pair it again.
          final migrated = PrinterDevicePreference(
            local.profileId,
            local.direct,
            bridgeEndpoint: remote.bridgeEndpoint,
            bridgeToken: remote.bridgeToken,
            deviceIdentifier: local.deviceIdentifier,
            paper: local.paper,
            autoPrint: prefs.getBool(_autoKey(branch)) ?? local.autoPrint,
          );
          try {
            await _writeBridgeDeviceSettings(branch, migrated);
            local = migrated;
          } catch (_) {
            // Local preferences remain usable on this origin; no printer job
            // is started during preference migration.
          }
        }
        endpoint = remote.bridgeEndpoint ?? endpoint;
        token = remote.bridgeToken ?? token;
      }
    }
    if (legacyStorageKey && local?.profileId != null) {
      await prefs.setString(storageKey, _encodePreference(local!));
      final legacyBridge = prefs.getString(
        '${_legacyKey(actor, branch)}_bridge',
      );
      if (legacyBridge != null &&
          prefs.getString('${storageKey}_bridge') == null) {
        await prefs.setString('${storageKey}_bridge', legacyBridge);
      }
    }
    if (local == null && endpoint == null && token == null) return null;
    final autoValue =
        prefs.getBool(_autoKey(branch)) ??
        (local?.autoPrint == true ||
            (local?.profileId != null &&
                prefs.getBool('invoice_device_auto_print') == true));
    final result = PrinterDevicePreference(
      local?.profileId,
      local?.direct ?? false,
      bridgeEndpoint: endpoint ?? local?.bridgeEndpoint,
      bridgeToken: token ?? local?.bridgeToken,
      deviceIdentifier: local?.deviceIdentifier,
      paper: local?.paper,
      autoPrint: autoValue,
    );
    return result.bridgeConfig == null && !kIsWeb
        ? PrinterDevicePreference(
            result.profileId,
            result.direct,
            deviceIdentifier: result.deviceIdentifier,
            paper: result.paper,
            autoPrint: result.autoPrint,
          )
        : result;
  }

  String _encodePreference(PrinterDevicePreference value) => jsonEncode({
    'version': 2,
    'profile_id': value.profileId,
    'device_identifier': value.deviceIdentifier,
    'paper': value.paper,
    'direct': value.direct,
    'auto_print': value.autoPrint,
  });

  Future<PrinterDevicePreference?> _readLocalBridge(
    String branch,
    SharedPreferences prefs,
  ) async {
    try {
      final uri = Uri.http('127.0.0.1:49321', '/v1/device-settings', {
        'branch_id': branch,
      });
      final response = await http.get(uri).timeout(const Duration(seconds: 2));
      if (response.statusCode != 200) return null;
      final value = jsonDecode(response.body);
      if (value is! Map<String, dynamic> ||
          value['version'] != 1 ||
          value['branch_id'] != branch ||
          value['bridge_token'] is! String ||
          value['endpoint'] != 'http://127.0.0.1:49321') {
        return null;
      }
      final profileId = value['profile_id'];
      final deviceIdentifier = value['device_identifier'];
      final paper = value['paper'];
      final direct = value['direct'];
      final autoPrint = value['auto_print'];
      if (profileId != null &&
          (profileId is! String ||
              !RegExp(
                r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
              ).hasMatch(profileId))) {
        return null;
      }
      if (deviceIdentifier is! String ||
          direct is! bool ||
          autoPrint is! bool ||
          (paper != null && !const ['58', '80', 'A4'].contains(paper))) {
        return null;
      }
      final token = (value['bridge_token'] as String).trim();
      if (token.length < 24 || token.length > 512) return null;
      final endpoint = value['endpoint'] as String;
      await prefs.setString(
        '${key('', branch)}_bridge',
        jsonEncode({'endpoint': endpoint, 'token': token}),
      );
      return PrinterDevicePreference(
        profileId as String?,
        direct,
        bridgeEndpoint: endpoint,
        bridgeToken: token,
        deviceIdentifier: deviceIdentifier,
        paper: paper as String?,
        autoPrint: autoPrint,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(
    String actor,
    InvoicePrintTarget target,
    bool direct,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final old = await read(actor, target.branchId);
    final autoPrint =
        prefs.getBool(_autoKey(target.branchId)) ??
        (old?.profileId == target.profileId && old?.autoPrint == true);
    final value = PrinterDevicePreference(
      target.profileId,
      direct,
      deviceIdentifier: target.deviceIdentifier,
      paper: target.paper,
      autoPrint: autoPrint,
    );
    if (!await prefs.setString(
      key(actor, target.branchId),
      _encodePreference(value),
    )) {
      throw StateError('Printer preference not saved');
    }
  }

  Future<void> saveBridge(
    String actor,
    String branch,
    String endpoint,
    String token,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final keyName = '${key(actor, branch)}_bridge';
    if (endpoint.trim().isEmpty && token.trim().isEmpty) {
      await prefs.remove(keyName);
      return;
    }
    final config = LanPrinterBridgeConfig(
      endpoint: Uri.parse(endpoint.trim()),
      bridgeToken: token.trim(),
    );
    if (!isLoopbackPrintBridge(config.endpoint)) {
      throw const FormatException('Local bridge must use loopback');
    }
    if (!await prefs.setString(
      keyName,
      jsonEncode({
        'endpoint': config.endpoint.toString(),
        'token': token.trim(),
      }),
    )) {
      throw StateError('Local print bridge configuration not saved');
    }
  }

  Future<void> saveDeviceSettingsToBridge(
    String actor,
    String branch, {
    PrinterDevicePreference? preference,
  }) async {
    if (!kIsWeb) return;
    final selected = preference ?? await read(actor, branch);
    await _writeBridgeDeviceSettings(branch, selected);
  }

  Future<void> _writeBridgeDeviceSettings(
    String branch,
    PrinterDevicePreference? selected,
  ) async {
    final config = selected?.bridgeConfig;
    final profileId = selected?.profileId;
    final deviceIdentifier = selected?.deviceIdentifier;
    final paper = selected?.paper;
    if (config == null ||
        profileId == null ||
        deviceIdentifier == null ||
        paper == null) {
      throw StateError('Direct printer pairing is incomplete');
    }
    final response = await http
        .post(
          config.endpoint.replace(path: '/v1/device-settings'),
          headers: {
            'authorization': 'Bearer ${config.bridgeToken}',
            'content-type': 'application/json',
            'accept': 'application/json',
          },
          body: jsonEncode({
            'branch_id': branch,
            'profile_id': profileId,
            'device_identifier': deviceIdentifier,
            'paper': paper,
            'direct': selected!.direct,
            'auto_print': selected.autoPrint,
          }),
        )
        .timeout(const Duration(seconds: 3));
    if (response.statusCode != 200) {
      throw StateError('Device preferences could not sync to QA bridge');
    }
  }

  Future<void> setAutoPrint(String actor, String branch, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_autoKey(branch), enabled)) {
      throw StateError('Auto print preference not saved');
    }
    final current = await read(actor, branch);
    if (current?.profileId != null) {
      final updated = PrinterDevicePreference(
        current!.profileId,
        current.direct,
        bridgeEndpoint: current.bridgeEndpoint,
        bridgeToken: current.bridgeToken,
        deviceIdentifier: current.deviceIdentifier,
        paper: current.paper,
        autoPrint: enabled,
      );
      await prefs.setString(key(actor, branch), _encodePreference(updated));
      await saveDeviceSettingsToBridge(actor, branch, preference: updated);
    }
  }
}

InvoicePrintTarget invoiceTargetForDevice(
  InvoicePrintTarget target,
  PrinterDevicePreference? preference,
) => kIsWeb && preference?.direct == true && preference?.bridgeConfig != null
    ? target.withAdapter('lan_bridge')
    : target;

InvoicePrintingService invoicePrintingServiceForDevice(
  PrinterDevicePreference? preference, {
  SystemPrintDriver? driver,
}) {
  final adapters = <InvoicePrinterAdapter>[
    SystemInvoicePrinterAdapter(driver: driver),
  ];
  final bridge = preference?.bridgeConfig;
  if (bridge != null) {
    adapters.add(
      LanPrinterBridgeAdapter(config: bridge, allowSystemPrinter: true),
    );
  }
  return InvoicePrintingService(adapters: adapters);
}

Future<InvoicePrintTarget?> chooseInvoicePrinter(
  BuildContext context,
  List<InvoicePrintTarget> targets, {
  String? preferred,
  String? branchDefault,
}) async {
  if (targets.isEmpty) return null;
  var selected =
      targets.where((t) => t.profileId == preferred).firstOrNull ??
      targets.where((t) => t.profileId == branchDefault).firstOrNull;
  return showDialog<InvoicePrintTarget>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, set) => AlertDialog(
        title: Text(
          _t(dialog, 'اختيار الطابعة والورق', 'Choose printer and paper'),
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: selected?.profileId,
                  decoration: InputDecoration(
                    labelText: _t(dialog, 'ملف الطابعة', 'Printer profile'),
                  ),
                  items: targets
                      .map(
                        (t) => DropdownMenuItem(
                          value: t.profileId,
                          child: Text('${t.name} · ${t.paper}'),
                        ),
                      )
                      .toList(),
                  onChanged: (id) => set(
                    () => selected = targets
                        .where((t) => t.profileId == id)
                        .firstOrNull,
                  ),
                ),
                if (selected != null) ...[
                  const SizedBox(height: 12),
                  Text(printerConnectionLabel(dialog, selected!.connection)),
                ],
                const SizedBox(height: 12),
                Text(
                  _t(
                    dialog,
                    'يحدد ملف الطابعة مقاس PDF. قد يطلب النظام اختيار الطابعة والورق مجددًا. الاتصال والطباعة الفعلية يعتمدان على الجهاز والتعريف؛ لا يُفترض دعم Bluetooth أو USB المباشر من المتصفح.',
                    'The profile sets PDF paper size. The system may ask you to choose printer and paper again. Actual connection/output depends on the device and driver; direct browser Bluetooth or USB is not assumed.',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(_t(dialog, 'إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: selected == null
                ? null
                : () => Navigator.pop(dialog, selected),
            child: Text(_t(dialog, 'متابعة للطباعة', 'Continue to print')),
          ),
        ],
      ),
    ),
  );
}

/// Clearly labelled diagnostic page, not an invoice and not an ETA document.
Future<Uint8List> buildPrinterDiagnosticPage(
  InvoicePrintTarget target, {
  Future<ByteData> Function(String)? loadAsset,
}) async {
  final load = loadAsset ?? rootBundle.load;
  final font = await load('assets/NotoNaskhArabic-Regular.ttf');
  final latin = await loadSabihaLatinPdfFont(loadAsset: load);
  final logo = await load('assets/sabiha_brand_approved.png');
  final doc = pw.Document();
  final arabic = pw.Font.ttf(font);
  doc.addPage(
    pw.Page(
      pageFormat: target.format,
      theme: pw.ThemeData.withFont(base: arabic, fontFallback: [latin]),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Image(
            pw.MemoryImage(logo.buffer.asUint8List()),
            width: 64,
            height: 64,
            fit: pw.BoxFit.contain,
          ),
          pw.Text(
            'Sabiha Hub',
            style: pw.TextStyle(
              font: latin,
              fontSize: 15,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Text(
              'اختبار الطابعة - ليس فاتورة',
              style: const pw.TextStyle(fontSize: 12),
            ),
          ),
          pw.Text(
            'PRINTER TEST - NOT AN INVOICE',
            style: pw.TextStyle(font: latin, fontSize: 8),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'A4 / 58 / 80 mm · ${target.paper}',
            style: pw.TextStyle(font: latin, fontSize: 9),
          ),
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Text(
              'وضوح العربية والأرقام: ١٢٣٤٥٦٧٨٩٠',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ),
          pw.Text(
            'English and digits: 0123456789',
            style: pw.TextStyle(font: latin, fontSize: 9),
          ),
          pw.SizedBox(height: 8),
          pw.SvgImage(
            svg: buildSabihaQrSvg(
              'sabiha-hub:printer-test:v1:paper=${target.paper}',
            ),
            width: 64,
            height: 64,
          ),
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Text(
              'رمز اختبار داخلي فقط',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ),
          pw.Text(
            'Internal test QR only',
            style: pw.TextStyle(font: latin, fontSize: 8),
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            width: 113.3858,
            height: 1,
            color: const PdfColor.fromInt(0xff101820),
          ),
          pw.Text(
            '40 mm - verify physical scale and cutter manually',
            style: pw.TextStyle(font: latin, fontSize: 7),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}

abstract class DevicePrinterGateway {
  String get actor;
  Future<String> branch();
  Future<List<Map<String, dynamic>>> profiles(String branch);
}

class SupabaseDevicePrinterGateway implements DevicePrinterGateway {
  SupabaseDevicePrinterGateway(this.client)
    : actor = client.auth.currentUser?.id ?? '',
      token = client.auth.currentSession?.accessToken;
  final SupabaseClient client;
  @override
  final String actor;
  final String? token;
  bool get valid =>
      actor.isNotEmpty &&
      token != null &&
      client.auth.currentUser?.id == actor &&
      client.auth.currentSession?.accessToken == token;
  void check() {
    if (!valid) throw StateError('Printer authorization changed');
  }

  @override
  Future<String> branch() async {
    check();
    final value = await client.rpc('default_branch_id');
    check();
    return value as String;
  }

  @override
  Future<List<Map<String, dynamic>>> profiles(String branch) async {
    check();
    final value = await client
        .from('business_printers')
        .select()
        .eq('branch_id', branch)
        .eq('is_active', true)
        .order('is_default', ascending: false);
    check();
    return List<Map<String, dynamic>>.from(value);
  }
}

class DevicePrinterSettingsScreen extends StatefulWidget {
  const DevicePrinterSettingsScreen({
    super.key,
    required this.gateway,
    this.driver,
    this.printingService,
    this.store,
    this.diagnosticBuilder,
  });
  final DevicePrinterGateway gateway;
  final SystemPrintDriver? driver;
  final InvoicePrintingService? printingService;
  final PrinterDeviceStore? store;
  final Future<Uint8List> Function(InvoicePrintTarget)? diagnosticBuilder;
  @override
  State<DevicePrinterSettingsScreen> createState() =>
      _DevicePrinterSettingsScreenState();
}

class _DevicePrinterSettingsScreenState
    extends State<DevicePrinterSettingsScreen> {
  late final SystemPrintDriver driver =
      widget.driver ?? PluginSystemPrintDriver();
  late final PrinterDeviceStore store = widget.store ?? PrinterDeviceStore();
  List<InvoicePrintTarget> targets = [];
  InvoicePrintTarget? selected;
  PrintingInfo? capabilities;
  String? branch, paper, transport, error, message;
  bool direct = false, autoPrint = false, busy = true;
  late final TextEditingController bridgeEndpointController;
  late final TextEditingController bridgeTokenController;
  int epoch = 0;
  StreamSubscription<AuthState>? auth;
  @override
  void initState() {
    super.initState();
    bridgeEndpointController = TextEditingController();
    bridgeTokenController = TextEditingController();
    watch();
    unawaited(load());
  }

  void watch() {
    auth?.cancel();
    final g = widget.gateway;
    if (g is SupabaseDevicePrinterGateway) {
      auth = g.client.auth.onAuthStateChange.listen((_) {
        if (!g.valid && mounted) {
          epoch++;
          setState(() {
            targets = [];
            selected = null;
            busy = false;
            error = 'authorization';
          });
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DevicePrinterSettingsScreen old) {
    super.didUpdateWidget(old);
    if (old.gateway != widget.gateway) {
      epoch++;
      watch();
      unawaited(load());
    }
  }

  @override
  void dispose() {
    epoch++;
    auth?.cancel();
    bridgeEndpointController.dispose();
    bridgeTokenController.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final scope = ++epoch;
    final gateway = widget.gateway;
    setState(() {
      busy = true;
      error = null;
      message = null;
      targets = [];
      selected = null;
    });
    try {
      final b = await gateway.branch();
      final rows = await gateway.profiles(b);
      final actual = rows.map(InvoicePrintTarget.fromProfile).toList();
      if (actual.any((t) => t.branchId != b)) {
        throw StateError('Wrong printer branch');
      }
      PrintingInfo info;
      try {
        info = await driver.capabilities();
      } catch (_) {
        info = PrintingInfo.unavailable;
      }
      final pref = await store.read(gateway.actor, b);
      final pick =
          actual
              .where(
                (t) =>
                    t.profileId == pref?.profileId &&
                    (pref?.deviceIdentifier == null ||
                        t.deviceIdentifier == pref?.deviceIdentifier) &&
                    (pref?.paper == null || t.paper == pref?.paper),
              )
              .firstOrNull ??
          actual
              .where(
                (t) =>
                    t.deviceIdentifier == pref?.deviceIdentifier &&
                    t.paper == pref?.paper,
              )
              .firstOrNull ??
          actual
              .where(
                (t) => rows.any(
                  (r) =>
                      r['printer_id'] == t.profileId && r['is_default'] == true,
                ),
              )
              .firstOrNull;
      if (!mounted || scope != epoch) return;
      setState(() {
        branch = b;
        targets = actual;
        selected = pick;
        paper = pick?.paper;
        transport = pick?.transport;
        capabilities = info;
        bridgeEndpointController.text = pref?.bridgeEndpoint ?? '';
        bridgeTokenController.text = pref?.bridgeToken ?? '';
        direct =
            pref?.direct == true &&
            (kIsWeb
                ? pref?.bridgeConfig != null
                : info.directPrint && info.canListPrinters);
        autoPrint = pref?.autoPrint == true;
        busy = false;
      });
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          error = 'load';
        });
      }
    }
  }

  Future<void> save() async {
    if (busy || selected == null || branch == null) return;
    final scope = epoch, gateway = widget.gateway;
    final chosen = selected!, requestedDirect = direct;
    final candidatePreference = PrinterDevicePreference(
      chosen.profileId,
      requestedDirect,
      bridgeEndpoint: bridgeEndpointController.text,
      bridgeToken: bridgeTokenController.text,
      deviceIdentifier: chosen.deviceIdentifier,
      paper: chosen.paper,
    );
    if (requestedDirect &&
        (kIsWeb
            ? candidatePreference.bridgeConfig == null
            : capabilities?.directPrint != true ||
                  capabilities?.canListPrinters != true)) {
      setState(() => error = 'bridge_configuration');
      return;
    }
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      final fresh = await gateway.profiles(chosen.branchId);
      if (!mounted || scope != epoch || gateway != widget.gateway) return;
      if (!fresh.any(
        (r) =>
            r['printer_id'] == chosen.profileId &&
            r['paper'] == chosen.paper &&
            r['transport'] == chosen.transport,
      )) {
        throw StateError('Printer profile changed');
      }
      await store.save(gateway.actor, chosen, requestedDirect);
      await store.saveBridge(
        gateway.actor,
        chosen.branchId,
        bridgeEndpointController.text,
        bridgeTokenController.text,
      );
      await store.setAutoPrint(gateway.actor, chosen.branchId, autoPrint);
      if (kIsWeb && candidatePreference.bridgeConfig != null) {
        final stored = PrinterDevicePreference(
          chosen.profileId,
          requestedDirect,
          bridgeEndpoint: bridgeEndpointController.text,
          bridgeToken: bridgeTokenController.text,
          deviceIdentifier: chosen.deviceIdentifier,
          paper: chosen.paper,
          autoPrint: autoPrint,
        );
        await store.saveDeviceSettingsToBridge(
          gateway.actor,
          chosen.branchId,
          preference: stored,
        );
      }
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          message = 'saved';
        });
      }
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          error = 'save';
          targets = [];
          selected = null;
        });
      }
    }
  }

  Future<void> test() async {
    if (busy || selected == null) return;
    final chosen = selected!;
    final scope = epoch, gateway = widget.gateway;
    final requestedDirect = direct;
    final bridgePreference = PrinterDevicePreference(
      chosen.profileId,
      requestedDirect,
      bridgeEndpoint: bridgeEndpointController.text,
      bridgeToken: bridgeTokenController.text,
      deviceIdentifier: chosen.deviceIdentifier,
      paper: chosen.paper,
    );
    if (requestedDirect &&
        (kIsWeb
            ? bridgePreference.bridgeConfig == null
            : capabilities?.directPrint != true ||
                  capabilities?.canListPrinters != true)) {
      setState(() => error = 'bridge_configuration');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(_t(c, 'تأكيد اختبار الطابعة', 'Confirm printer test')),
        content: Text(
          '${chosen.name} · ${chosen.paper}\n${_t(c, 'سيتم إرسال صفحة اختبار فقط، دون فاتورة أو تحصيل. اختبر المقاس والقص ووضوح العربية وQR على الطابعة الفعلية.', 'Sends a diagnostic page only, with no invoice or payment. Check actual paper, cutting, Arabic and QR on the physical printer.')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(_t(c, 'إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(_t(c, 'طباعة الاختبار', 'Print test')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        scope != epoch ||
        gateway != widget.gateway) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      final fresh = await gateway.profiles(chosen.branchId);
      final profile = fresh
          .where((r) => r['printer_id'] == chosen.profileId)
          .firstOrNull;
      if (profile == null) throw StateError('Printer unavailable');
      final actual = InvoicePrintTarget.fromProfile(profile);
      final printTarget = invoiceTargetForDevice(actual, bridgePreference);
      final bytes =
          await (widget.diagnosticBuilder ?? buildPrinterDiagnosticPage)(
            actual,
          );
      if (!mounted || scope != epoch) return;
      final result =
          await (widget.printingService ??
                  invoicePrintingServiceForDevice(
                    bridgePreference,
                    driver: driver,
                  ))
              .submit(
                bytes,
                printTarget.withPrintJob(
                  'qa-printer-test-${DateTime.now().millisecondsSinceEpoch}',
                ),
                documentName: 'Sabiha Hub printer test',
                preferDirect: requestedDirect,
              );
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          message = result.status.name;
        });
      }
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          error = 'test';
          targets = [];
          selected = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_t(context, 'طباعة هذا الجهاز', 'Printing on this device')),
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(
            _t(
              context,
              error == 'bridge_configuration'
                  ? 'أدخل عنوان خدمة الطباعة المحلية والرمز السري الصحيحين قبل تفعيل الإرسال المباشر.'
                  : 'تعذر إكمال إعداد الطباعة. راجع الجلسة والصلاحيات والطابعة المتاحة.',
              error == 'bridge_configuration'
                  ? 'Enter a valid local print service address and secret before enabling direct submission.'
                  : 'Could not complete print setup. Check session, permissions and available printer.',
            ),
          ),
        if (message != null)
          Text(switch (message) {
            'saved' => _t(
              context,
              'حُفظ الاختيار لهذا الجهاز والفرع، وسيبقى بعد تبديل مستخدم PIN.',
              'Choice saved for this device and branch; it remains after a PIN user changes.',
            ),
            'bridge_configuration' => _t(
              context,
              'أدخل عنوان خدمة الطباعة المحلية والرمز السري الصحيحين قبل تفعيل الإرسال المباشر.',
              'Enter a valid local print service address and secret before enabling direct submission.',
            ),
            'submitted' => _t(
              context,
              'أُرسلت الصفحة إلى خدمة النظام؛ لم يُتحقق من خروج الورق.',
              'Page submitted to OS service; physical output is not verified.',
            ),
            'cancelled' => _t(
              context,
              'أُلغي الاختبار دون فاتورة أو دفع.',
              'Test cancelled; no invoice or payment.',
            ),
            'unknown' => _t(
              context,
              'نتيجة الإرسال غير مؤكدة. افحص الطابعة قبل إعادة الطباعة.',
              'Submission outcome is uncertain. Check the printer before reprinting.',
            ),
            _ => _t(
              context,
              'خدمة الطباعة أو الاتصال المحدد غير متاحين على هذا الجهاز.',
              'Print service or selected connection is unavailable on this device.',
            ),
          }),
        Text(
          _t(
            context,
            'اختر من ملفات الطابعات النشطة التي أعدها المالك. هذا الإعداد محلي؛ لا يغير الطابعة الافتراضية العامة.',
            'Choose an active printer profile configured by the owner. This local setting does not change the branch default.',
          ),
        ),
        if (targets.isEmpty && !busy)
          Text(
            _t(
              context,
              'لا توجد طابعات نشطة مصرح بها. يضيف المالك ملفات الطابعات أولًا.',
              'No authorized active printers. The owner must configure profiles first.',
            ),
          ),
        if (targets.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            key: ValueKey('paper-$paper'),
            initialValue: paper,
            decoration: InputDecoration(
              labelText: _t(
                context,
                'مقاس الورق المتاح',
                'Available paper size',
              ),
            ),
            items: targets
                .map((t) => t.paper)
                .toSet()
                .map(
                  (v) => DropdownMenuItem(
                    value: v,
                    child: Text(v == 'A4' ? 'A4' : '$v mm'),
                  ),
                )
                .toList(),
            onChanged: busy
                ? null
                : (v) => setState(() {
                    paper = v;
                    transport = null;
                    selected = null;
                  }),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey('transport-$paper-$transport'),
            isExpanded: true,
            initialValue: transport,
            decoration: InputDecoration(
              labelText: _t(
                context,
                'طريقة الاتصال المتاحة',
                'Available connection',
              ),
            ),
            items: targets
                .where((t) => paper == null || t.paper == paper)
                .map((t) => t.transport)
                .toSet()
                .map(
                  (value) => DropdownMenuItem(
                    value: value,
                    child: Text(
                      printerConnectionLabel(
                        context,
                        targets
                            .firstWhere((t) => t.transport == value)
                            .connection,
                      ),
                    ),
                  ),
                )
                .toList(),
            onChanged: busy
                ? null
                : (value) => setState(() {
                    transport = value;
                    selected = null;
                  }),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey('printer-$paper-$transport-${selected?.profileId}'),
            isExpanded: true,
            initialValue: selected?.profileId,
            decoration: InputDecoration(
              labelText: _t(
                context,
                'الطابعة الافتراضية لهذا الجهاز',
                'Default printer for this device',
              ),
            ),
            items: targets
                .where(
                  (t) =>
                      (paper == null || t.paper == paper) &&
                      (transport == null || t.transport == transport),
                )
                .map(
                  (t) =>
                      DropdownMenuItem(value: t.profileId, child: Text(t.name)),
                )
                .toList(),
            onChanged: busy
                ? null
                : (id) => setState(
                    () => selected = targets
                        .where((t) => t.profileId == id)
                        .firstOrNull,
                  ),
          ),
          if (selected != null)
            Text(printerConnectionLabel(context, selected!.connection)),
          SwitchListTile(
            value: direct,
            title: Text(
              _t(
                context,
                'إرسال مباشر عبر تعريف النظام أو الخدمة المحلية الآمنة',
                'Direct submission through the OS driver or secure local service',
              ),
            ),
            onChanged: busy ? null : (v) => setState(() => direct = v),
          ),
          SwitchListTile(
            key: const ValueKey('invoice_device_auto_print'),
            value: autoPrint,
            title: Text(
              _t(
                context,
                'طباعة الفاتورة تلقائيًا بعد نجاح التحصيل',
                'Print automatically after successful payment',
              ),
            ),
            subtitle: Text(
              _t(
                context,
                'لا تُرسل مهمة الطباعة إلا إذا كانت الطابعة الافتراضية المفعلة في إعدادات المالك تسمح بذلك.',
                'A print job is queued only when the active owner printer profile also enables auto-print.',
              ),
            ),
            onChanged: busy ? null : (v) => setState(() => autoPrint = v),
          ),
          TextFormField(
            controller: bridgeEndpointController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: _t(
                context,
                'خدمة الطباعة المحلية',
                'Local print service',
              ),
              hintText: 'http://127.0.0.1:49321',
            ),
            enabled: !busy,
          ),
          TextFormField(
            controller: bridgeTokenController,
            obscureText: true,
            decoration: InputDecoration(
              labelText: _t(
                context,
                'رمز الاقتران لهذا الجهاز',
                'Pairing secret for this device',
              ),
            ),
            enabled: !busy,
          ),
          FilledButton(
            onPressed: busy || selected == null ? null : save,
            child: Text(
              _t(context, 'حفظ اختيار هذا الجهاز', 'Save device choice'),
            ),
          ),
          OutlinedButton.icon(
            onPressed:
                busy || selected == null || capabilities?.canPrint != true
                ? null
                : test,
            icon: const Icon(Icons.print_outlined),
            label: Text(_t(context, 'اختبار الطباعة', 'Test printing')),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          _t(
            context,
            'USB وBluetooth وWi-Fi وLAN تعمل فقط إذا وفر النظام أو تعريف الشركة وسيلة متوافقة. المتصفح قد يحتاج وسيط الطباعة المحلي الموجود؛ لا يوجد دعم raw عام أو قطع ورق مضمون. لا يُعتمد أي موديل أو اتصال قبل اختبار الطابعة الحقيقية.',
            'USB, Bluetooth, Wi-Fi and LAN require a compatible OS service or vendor driver. Browsers may need the existing local bridge; generic raw access and paper cutting are not guaranteed. No model or connection is verified before physical testing.',
          ),
        ),
        OutlinedButton(
          onPressed: busy ? null : load,
          child: Text(
            _t(
              context,
              'تحديث الطابعات والصلاحيات',
              'Refresh printers and permissions',
            ),
          ),
        ),
      ],
    ),
  );
}
