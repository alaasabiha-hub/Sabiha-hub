import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api_retry_backoff.dart';
import 'owner_sales_live.dart';

import 'report_exports.dart';
import 'inventory_purchasing.dart';
import 'owner_resource_maintenance.dart';
import 'app_config.dart';
import 'welcome_ui.dart' show approvedBrandAsset;

const adminNavy = Color(0xff071a36),
    adminRoyal = Color(0xff174b83),
    adminSilver = Color(0xffc5cbd5),
    adminAccent = Color(0xffd4af37),
    adminInk = Color(0xff101820);
String adminText(BuildContext c, String ar, String en) =>
    Localizations.localeOf(c).languageCode == 'ar' ? ar : en;
ThemeData sabihaAdminTheme({required bool compactDesktop}) => ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(
    seedColor: adminRoyal,
    brightness: Brightness.light,
  ).copyWith(primary: adminRoyal, secondary: adminAccent, onSurface: adminInk),
  scaffoldBackgroundColor: const Color(0xfff1f3f5),
  fontFamily: 'Arial',
  visualDensity: compactDesktop
      ? VisualDensity.compact
      : VisualDensity.standard,
  inputDecorationTheme: const InputDecorationTheme(
    border: OutlineInputBorder(),
    isDense: true,
    filled: true,
    fillColor: Colors.white,
    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      minimumSize: Size(compactDesktop ? 36 : 44, compactDesktop ? 34 : 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      visualDensity: compactDesktop
          ? VisualDensity.compact
          : VisualDensity.standard,
      side: const BorderSide(color: Color(0xffb9c3cf)),
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      minimumSize: Size(compactDesktop ? 36 : 44, compactDesktop ? 34 : 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      visualDensity: compactDesktop
          ? VisualDensity.compact
          : VisualDensity.standard,
    ),
  ),
  dataTableTheme: const DataTableThemeData(
    headingRowHeight: 44,
    dataRowMinHeight: 42,
    dataRowMaxHeight: 56,
    horizontalMargin: 12,
    columnSpacing: 20,
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 1,
    margin: const EdgeInsets.only(bottom: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  ),
);
const adminSections = [
  ('overview', 'نظرة عامة', 'Overview', Icons.speed),
  ('cashier', 'الكاشير', 'Cashier POS', Icons.point_of_sale),
  ('finance', 'المالية', 'Finance', Icons.account_balance_wallet_outlined),
  ('intelligence', 'Sabiha AI', 'Sabiha AI', Icons.auto_awesome),
  (
    'promotions',
    'العروض والولاء',
    'Offers & Loyalty',
    Icons.local_offer_outlined,
  ),
  ('reports', 'التقارير', 'Reports', Icons.analytics_outlined),
  ('products', 'المنتجات والخدمات', 'Products', Icons.shopping_cart_outlined),
  ('inventory', 'المخزون', 'Inventory', Icons.inventory_outlined),
  ('employees', 'الموظفون', 'Employees', Icons.groups_outlined),
  (
    'schedules',
    'الجداول والمواعيد',
    'Schedules',
    Icons.event_available_outlined,
  ),
  ('crm', 'إدارة العملاء', 'CRM', Icons.handshake_outlined),
  (
    'establishment',
    'الفروع والمنشآت',
    'Establishment',
    Icons.storefront_outlined,
  ),
  ('security', 'الأمان والصلاحيات', 'Security', Icons.shield_outlined),
  ('settings', 'الإعدادات', 'Settings', Icons.settings_outlined),
];
const adminNavigationGroups = <(String, String, List<String>)>[
  ('العمل اليومي', 'Workspace', ['overview']),
  (
    'التشغيل والعملاء',
    'Operations & customers',
    ['cashier', 'schedules', 'crm'],
  ),
  (
    'الكتالوج والمبيعات',
    'Catalogue & sales',
    ['products', 'inventory', 'promotions'],
  ),
  ('الموظفون', 'People', ['employees']),
  ('المالية والتقارير', 'Finance & reports', ['finance', 'reports']),
  ('التحليلات', 'Intelligence', ['intelligence']),
  (
    'المنشأة والإعدادات',
    'Organization & settings',
    ['establishment', 'security', 'settings'],
  ),
];
const adminReportTabs = [
  ('summary', 'ملخص المبيعات', 'Sales Summary'),
  ('operations', 'التشغيل', 'Operations'),
  ('hourly', 'المبيعات بالساعة', 'Hourly Sales'),
  ('mix', 'مزيج المبيعات', 'Product Mix'),
  ('history', 'سجل الطلبات', 'Order History'),
  ('payments', 'ملخص المدفوعات', 'Payment Summary'),
  ('other', 'تقارير أخرى', 'Other Reports'),
];

class AdminAction {
  final String section, ar, en;
  final IconData icon;
  final VoidCallback onTap;
  const AdminAction(this.section, this.ar, this.en, this.icon, this.onTap);
}

class AdminConsole extends StatefulWidget {
  final SupabaseClient client;
  final String initialSection, fullName;
  final String? profileAvatarUrl;
  final List<AdminAction> actions;
  final VoidCallback? onLogout;
  final Widget? notificationAction;
  final ValueChanged<String>? onLanguageChanged;
  const AdminConsole({
    super.key,
    required this.client,
    this.initialSection = 'overview',
    this.fullName = '',
    this.profileAvatarUrl,
    this.actions = const [],
    this.onLogout,
    this.notificationAction,
    this.onLanguageChanged,
  });
  @override
  State<AdminConsole> createState() => _AdminConsoleState();
}

class _AdminConsoleState extends State<AdminConsole> {
  Map<String, dynamic>? data;
  Map<String, dynamic>? previousPeriodData;
  Map<String, dynamic>? salesWindow;
  Map<String, dynamic>? previousSalesWindow;
  Map<String, dynamic>? paymentAnalytics;
  String? error, branch, employee, service, method;
  String section = 'overview', tab = 'summary';
  bool busy = true,
      exporting = false,
      filters = false,
      expanded = false,
      comparing = false;
  String chartGranularity = 'day';
  String? language;
  bool _initialWindowChecked = false;
  Timer? _reportRefreshTimer;
  Timer? _salesHintDebounce;
  RealtimeChannel? _salesHintsChannel;
  StreamSubscription<AuthState>? _salesAuthSubscription;
  String? _salesHintsTopic;
  int _salesHintsEpoch = 0;
  bool _quietLoadInFlight = false;
  final ApiRetryBackoff _reportReadBackoff = ApiRetryBackoff();
  bool _salesRefreshPending = false;
  int _reportLoadGeneration = 0;
  late DateTime start, end;
  final search = TextEditingController();
  List<Map<String, dynamic>> branchOptions = [], staffOptions = [];
  List<String> serviceOptions = [];
  List<Map<String, dynamic>> rows(String key) =>
      List<Map<String, dynamic>>.from(data?[key] ?? []);
  Map<String, dynamic> get report =>
      Map<String, dynamic>.from(data?['report'] ?? {});
  String t(String ar, String en) => language == 'ar' ? ar : en;
  String day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  String money(dynamic v) {
    final number = num.tryParse('$v');
    if (number == null || !number.isFinite) {
      return t('غير مسجل / غير مكتمل', 'Not recorded / incomplete');
    }
    return '${number.toStringAsFixed(2)} EGP';
  }

  @override
  void initState() {
    super.initState();
    section = widget.initialSection;
    final now = DateTime.now();
    start = DateTime(now.year, now.month, 1);
    end = DateTime(now.year, now.month, now.day + 1);
    load();
    try {
      _salesAuthSubscription = widget.client.auth.onAuthStateChange.listen((
        event,
      ) {
        if (event.session == null) {
          unawaited(_removeSalesHints());
        } else {
          unawaited(_syncOwnerSalesHints());
        }
      });
    } on AuthException {
      // Mocked report-only clients may not have Auth enabled. They continue
      // using the normal refresh path without opening a Realtime channel.
    }
    _reportRefreshTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (mounted &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          const {'overview', 'reports'}.contains(section)) {
        unawaited(load(quiet: true));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    language ??= Localizations.localeOf(context).languageCode;
  }

  @override
  void dispose() {
    _reportRefreshTimer?.cancel();
    _salesHintDebounce?.cancel();
    _salesAuthSubscription?.cancel();
    unawaited(_removeSalesHints());
    search.dispose();
    super.dispose();
  }

  Future<void> load({bool quiet = false}) async {
    if (quiet && (busy || _quietLoadInFlight)) return;
    if (!_reportReadBackoff.canAttempt(DateTime.now())) return;
    final generation = ++_reportLoadGeneration;
    if (quiet) _quietLoadInFlight = true;
    if (!quiet) _quietLoadInFlight = false;
    setState(() {
      if (!quiet) {
        busy = true;
        data = null;
        previousPeriodData = null;
        salesWindow = null;
        previousSalesWindow = null;
        paymentAnalytics = null;
      }
      error = null;
    });
    try {
      if (!AppConfig.multiBranchEnabled && branch == null) {
        branch = await widget.client.rpc('default_branch_id') as String?;
        if (branch == null) throw StateError('Default branch unavailable');
      }
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'get_admin_console',
          params: {
            'p_from_local': '${day(start)}T00:00:00',
            'p_to_local': '${day(end)}T00:00:00',
            'p_branch': branch,
            'p_employee': employee,
            'p_service': service,
            'p_method': method,
            'p_search': search.text.trim(),
          },
        ),
      );
      _reportReadBackoff.reset();
      if (!mounted || generation != _reportLoadGeneration) return;
      if (result['financial'] == true) {
        try {
          final mix = Map<String, dynamic>.from(
            await widget.client.rpc(
              'get_admin_console_itemized_sales_mix',
              params: {
                'p_from_local': '${day(start)}T00:00:00',
                'p_to_local': '${day(end)}T00:00:00',
                'p_branch': branch,
                'p_employee': employee,
                'p_service': service,
                'p_method': method,
                'p_search': search.text.trim(),
              },
            ),
          );
          result['report'] = {
            ...Map<String, dynamic>.from(result['report'] ?? const {}),
            'itemized_sales_mix': mix,
          };
        } catch (_) {
          result['report'] = {
            ...Map<String, dynamic>.from(result['report'] ?? const {}),
            'itemized_sales_mix': {'kind': 'unavailable'},
          };
        }
      }
      if (!mounted || generation != _reportLoadGeneration) return;
      Map<String, dynamic>? windowResult;
      Map<String, dynamic>? analyticsResult;
      if (result['role'] == 'owner' && result['financial'] == true) {
        try {
          windowResult = Map<String, dynamic>.from(
            await widget.client.rpc(
              'get_branch_owner_report',
              params: {
                'p_from': day(start),
                'p_to': day(end.subtract(const Duration(days: 1))),
                'p_branch': branch,
                'p_zone': 'Africa/Cairo',
              },
            ),
          );
        } catch (_) {
          // Keep the rest of the admin console usable if the optional owner
          // series cannot be fetched. The chart will state that it is missing.
        }
        if (!mounted || generation != _reportLoadGeneration) return;
        final isDefaultBranch =
            branch != null &&
            List<Map<String, dynamic>>.from(result['branches'] ?? const []).any(
              (item) =>
                  item['is_default'] == true &&
                  '${item['branch_id']}' == branch,
            );
        if (isDefaultBranch &&
            employee == null &&
            service == null &&
            method == null &&
            search.text.trim().isEmpty) {
          try {
            analyticsResult = Map<String, dynamic>.from(
              await widget.client.rpc(
                'get_ai_payment_analytics',
                params: {
                  'p_from': day(start),
                  'p_to': day(end.subtract(const Duration(days: 1))),
                },
              ),
            );
          } catch (_) {
            // Keep card terminal amounts explicitly unknown if reconciliation
            // data is not available for this branch and window.
          }
          if (!mounted || generation != _reportLoadGeneration) return;
        }
      }
      if (!mounted || generation != _reportLoadGeneration) return;
      final accountingDay = DateTime.tryParse('${result['today_cairo']}');
      if (!_initialWindowChecked && accountingDay != null) {
        _initialWindowChecked = true;
        final first = DateTime(accountingDay.year, accountingDay.month, 1);
        final until = DateTime(
          accountingDay.year,
          accountingDay.month,
          accountingDay.day + 1,
        );
        if (start != first || end != until) {
          setState(() {
            start = first;
            end = until;
          });
          await load();
          return;
        }
      }
      setState(() {
        data = result;
        salesWindow = windowResult;
        paymentAnalytics = analyticsResult;
        if (branch == null) {
          branchOptions = List<Map<String, dynamic>>.from(result['branches']);
        }
        staffOptions = List<Map<String, dynamic>>.from(result['staff']);
        if (service == null) {
          serviceOptions = List<Map<String, dynamic>>.from(result['catalog'])
              .map((s) => '${s['name']}')
              .toSet()
              .toList();
        }
      });
      unawaited(_syncOwnerSalesHints());
    } catch (_) {
      _reportReadBackoff.recordFailure(DateTime.now());
      if (mounted && generation == _reportLoadGeneration) {
        setState(() {
          data = null;
          error = 'denied';
        });
      }
    } finally {
      if (generation == _reportLoadGeneration) {
        _quietLoadInFlight = false;
        if (mounted && !quiet) setState(() => busy = false);
        if (mounted && _salesRefreshPending) {
          _salesRefreshPending = false;
          scheduleMicrotask(() => unawaited(load(quiet: true)));
        }
      }
    }
  }

  Future<void> _syncOwnerSalesHints() async {
    final GoTrueClient auth;
    try {
      auth = widget.client.auth;
    } on AuthException {
      await _removeSalesHints();
      return;
    }
    final session = auth.currentSession;
    final isAuthorizedOwner =
        data?['role'] == 'owner' &&
        session != null &&
        auth.currentUser?.id == session.user.id;
    if (!isAuthorizedOwner) {
      await _removeSalesHints();
      return;
    }
    final topic = 'owner-sales:${branch ?? 'all'}';
    if (_salesHintsTopic == topic && _salesHintsChannel != null) return;
    final epoch = ++_salesHintsEpoch;
    final old = _salesHintsChannel;
    _salesHintsChannel = null;
    _salesHintsTopic = null;
    if (old != null) {
      try {
        await widget.client.removeChannel(old);
      } catch (_) {}
    }
    if (!mounted || epoch != _salesHintsEpoch) return;
    final current = auth.currentSession;
    if (current == null || current.user.id != session.user.id) return;
    await widget.client.realtime.setAuth(current.accessToken);
    if (!mounted || epoch != _salesHintsEpoch) return;
    final next = widget.client.channel(
      topic,
      opts: const RealtimeChannelConfig(private: true),
    );
    _salesHintsChannel = next;
    _salesHintsTopic = topic;
    next
        .onBroadcast(
          event: 'sales_changed',
          callback: (payload) {
            if (!mounted ||
                !identical(_salesHintsChannel, next) ||
                !isOwnerSalesHint(payload) ||
                !const {'overview', 'reports'}.contains(section)) {
              return;
            }
            _requestOwnerSalesRefresh();
          },
        )
        .subscribe((status, error) {
          if (mounted &&
              identical(_salesHintsChannel, next) &&
              status == RealtimeSubscribeStatus.subscribed &&
              const {'overview', 'reports'}.contains(section)) {
            _requestOwnerSalesRefresh();
          }
        });
  }

  void _requestOwnerSalesRefresh() {
    if (!mounted || !const {'overview', 'reports'}.contains(section)) return;
    _salesHintDebounce ??= Timer(const Duration(milliseconds: 250), () {
      _salesHintDebounce = null;
      if (!mounted || !const {'overview', 'reports'}.contains(section)) return;
      if (busy || _quietLoadInFlight) {
        _salesRefreshPending = true;
        return;
      }
      unawaited(load(quiet: true));
    });
  }

  Future<void> _removeSalesHints() async {
    _salesHintsEpoch++;
    _salesHintDebounce?.cancel();
    _salesHintDebounce = null;
    _salesHintsTopic = null;
    final old = _salesHintsChannel;
    _salesHintsChannel = null;
    if (old != null) {
      try {
        await widget.client.removeChannel(old);
      } catch (_) {}
    }
  }

  Future<void> dates() async {
    final range = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: start, end: end),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (range == null || !mounted) return;
    if (range.end.difference(range.start).inDays > 366 ||
        !range.end.isAfter(range.start)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'اختر فترة من يوم إلى 366 يومًا؛ تاريخ النهاية غير مشمول.',
              'Choose 1–366 days; end date is exclusive.',
            ),
          ),
        ),
      );
      return;
    }
    setState(() {
      start = range.start;
      end = range.end;
    });
    await load();
  }

  Future<void> preset(int offset) async {
    final now = DateTime.tryParse('${data?['today_cairo']}');
    if (now == null) return;
    setState(() {
      start = DateTime(now.year, now.month, now.day + offset);
      end = start.add(const Duration(days: 1));
    });
    await load();
  }

  Future<void> presetPeriod(String period) async {
    final now = DateTime.tryParse('${data?['today_cairo']}');
    if (now == null) return;
    final today = DateTime(now.year, now.month, now.day);
    final from = switch (period) {
      'week' => today.subtract(Duration(days: today.weekday - 1)),
      'month' => DateTime(today.year, today.month),
      'year' => DateTime(today.year),
      _ => today,
    };
    setState(() {
      start = from;
      end = today.add(const Duration(days: 1));
    });
    await load();
  }

  Future<void> comparePreviousPeriod() async {
    if (busy || comparing || data?['financial'] != true) return;
    final spanDays = end.difference(start).inDays;
    if (spanDays < 1 || spanDays > 366) return;
    setState(() => comparing = true);
    try {
      final previousStart = start.subtract(Duration(days: spanDays));
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'get_admin_console',
          params: {
            'p_from_local': '${day(previousStart)}T00:00:00',
            'p_to_local': '${day(start)}T00:00:00',
            'p_branch': branch,
            'p_employee': employee,
            'p_service': service,
            'p_method': method,
            'p_search': search.text.trim(),
          },
        ),
      );
      Map<String, dynamic>? priorWindow;
      if (data?['role'] == 'owner' && data?['financial'] == true) {
        try {
          priorWindow = Map<String, dynamic>.from(
            await widget.client.rpc(
              'get_branch_owner_report',
              params: {
                'p_from': day(previousStart),
                'p_to': day(start.subtract(const Duration(days: 1))),
                'p_branch': branch,
                'p_zone': 'Africa/Cairo',
              },
            ),
          );
        } catch (_) {}
      }
      if (mounted && result['financial'] == true) {
        setState(() {
          previousPeriodData = result;
          previousSalesWindow = priorWindow;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذرت مقارنة الفترة السابقة.',
                'Could not load the previous period for comparison.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => comparing = false);
    }
  }

  Future<void> export(String kind) async {
    if (data == null || data!['financial'] != true || busy || exporting) return;
    setState(() => exporting = true);
    try {
      final snapshot = {
        ...report,
        ...{
          for (final k in [
            'from_local',
            'to_local',
            'branch_id',
            'as_of',
            'currency',
            'time_zone',
          ])
            k: data![k],
        },
        'filters': {
          'employee': employee,
          'service': service,
          'method': method,
          'search': search.text.trim(),
        },
        'invoices': rows('invoices'),
        'itemized_sales_mix': report['itemized_sales_mix'],
        'payment_events': rows('payments'),
        'shifts': rows('shifts'),
        'bookings': rows('bookings'),
        if (previousPeriodData != null && data?['role'] == 'owner')
          'period_comparison': {
            'from_local': previousPeriodData!['from_local'],
            'to_local': previousPeriodData!['to_local'],
            'metrics': [
              for (final metric in ownerPeriodComparison(
                data!,
                previousPeriodData!,
              ))
                {
                  'key': metric.key,
                  'current': metric.current,
                  'previous': metric.previous,
                  'change': metric.change,
                  'change_percent': metric.changePercent,
                },
            ],
          },
      };
      if (kind == 'xlsx') {
        final bytes = buildSalesReportWorkbook(snapshot, rtl: language == 'ar');
        await FilePicker.saveFile(
          fileName: 'sabiha_admin_${day(start)}.xlsx',
          bytes: bytes,
          mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        );
      } else {
        final bytes = await buildSalesReportPdf(
          snapshot,
          (await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf')).buffer
              .asUint8List(),
          (await rootBundle.load('assets/sabiha_brand_approved.png')).buffer
              .asUint8List(),
        );
        if (kind == 'print') {
          await Printing.layoutPdf(onLayout: (_) => bytes);
        } else {
          await FilePicker.saveFile(
            fileName: 'sabiha_admin_${day(start)}.pdf',
            bytes: bytes,
            mimeType: 'application/pdf',
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('تعذر التصدير. حاول مجددًا.', 'Export failed. Please retry.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  Widget choice(
    String label,
    String? value,
    List<(String, String)> options,
    ValueChanged<String?> change,
  ) => SizedBox(
    width: 220,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem<String>(value: null, child: Text(t('الكل', 'All'))),
        for (final o in options)
          DropdownMenuItem(
            value: o.$1,
            child: Text(o.$2, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: busy ? null : change,
    ),
  );
  Widget languageControl(bool compact) => TextButton(
    style: compact
        ? TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          )
        : null,
    onPressed: () {
      setState(() => language = language == 'ar' ? 'en' : 'ar');
      widget.onLanguageChanged?.call(language!);
    },
    child: Text(
      language == 'ar' ? 'English' : 'العربية',
      style: const TextStyle(color: Colors.white),
    ),
  );
  Widget logoutControl() => IconButton(
    tooltip: t('تسجيل الخروج', 'Log out'),
    onPressed: widget.onLogout,
    icon: const Icon(Icons.logout, color: Colors.white),
  );
  Widget header() => LayoutBuilder(
    builder: (c, box) => Column(
      children: [
        Container(
          color: adminNavy,
          padding: EdgeInsets.symmetric(
            horizontal: box.maxWidth < 600 ? 12 : 24,
            vertical: box.maxWidth >= 1000 ? 7 : 12,
          ),
          child: Row(
            textDirection: TextDirection.ltr,
            children: [
              Container(
                key: const ValueKey('admin-full-original-logo'),
                width: box.maxWidth < 600
                    ? 110
                    : box.maxWidth >= 1000
                    ? 88
                    : 160,
                height: box.maxWidth < 600
                    ? 94
                    : box.maxWidth >= 1000
                    ? 68
                    : 136,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: adminSilver),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Image.asset(
                  approvedBrandAsset,
                  fit: BoxFit.contain,
                  semanticLabel: 'Sabiha Hub original complete logo',
                  errorBuilder: (context, error, stackTrace) {
                    debugPrint(
                      'Approved Sabiha Hub logo could not be decoded: $error',
                    );
                    return Image.asset(
                      'assets/sabiha_brand_original.jpg',
                      fit: BoxFit.contain,
                      semanticLabel: 'Sabiha Hub metallic logo fallback',
                      errorBuilder: (context, fallbackError, fallbackStack) {
                        debugPrint(
                          'Sabiha Hub logo fallback failed: $fallbackError',
                        );
                        return const Icon(
                          Icons.directions_car_filled_outlined,
                          color: adminRoyal,
                          size: 42,
                          semanticLabel: 'Sabiha Hub',
                        );
                      },
                    );
                  },
                ),
              ),
              SizedBox(width: box.maxWidth < 600 ? 8 : 12),
              Expanded(
                child: Column(
                  textDirection: TextDirection.ltr,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      key: const ValueKey('admin-brand-name-fit'),
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Sabiha Hub',
                        key: const ValueKey('admin-brand-name'),
                        maxLines: 1,
                        softWrap: false,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontSize: box.maxWidth < 600
                              ? 20
                              : box.maxWidth >= 1000
                              ? 22
                              : 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (box.maxWidth >= 600)
                      const Text(
                        'A New Concept in Total Care',
                        style: TextStyle(fontSize: 11, color: Colors.white),
                      ),
                    if (box.maxWidth < 600)
                      Wrap(
                        textDirection: TextDirection.ltr,
                        children: [
                          languageControl(true),
                          if (widget.notificationAction != null)
                            widget.notificationAction!,
                          if (widget.onLogout != null) logoutControl(),
                        ],
                      ),
                  ],
                ),
              ),
              if (box.maxWidth >
                  (widget.notificationAction == null ? 650 : 820))
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.profileAvatarUrl != null) ...[
                      CircleAvatar(
                        radius: 19,
                        backgroundColor: adminRoyal,
                        foregroundImage: NetworkImage(widget.profileAvatarUrl!),
                        child: const Icon(
                          Icons.person_outline,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Tooltip(
                        message: widget.fullName,
                        child: Text(
                          '${widget.fullName}\n${data?['role'] ?? ''}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              if (box.maxWidth >= 600) ...[
                const SizedBox(width: 16),
                languageControl(false),
                if (widget.notificationAction != null)
                  widget.notificationAction!,
                if (widget.onLogout != null) logoutControl(),
              ],
            ],
          ),
        ),
        Container(
          color: adminInk,
          child: LayoutBuilder(
            builder: (c, b) {
              if (b.maxWidth < 600) {
                final selected = adminSections.firstWhere(
                  (s) => s.$1 == section,
                );
                return SizedBox(
                  height: 64,
                  child: Builder(
                    builder: (navContext) => Row(
                      children: [
                        IconButton(
                          key: const ValueKey('admin-mobile-menu'),
                          tooltip: t(
                            'فتح أقسام لوحة المالك',
                            'Open owner menu',
                          ),
                          onPressed: () => Scaffold.of(navContext).openDrawer(),
                          icon: const Icon(Icons.menu, color: Colors.white),
                        ),
                        Icon(selected.$4, color: adminAccent),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            t(selected.$2, selected.$3),
                            key: const ValueKey('admin-mobile-current-section'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                    ),
                  ),
                );
              }
              if (b.maxWidth >= 1000) return desktopNavigation();
              return SizedBox(
                height: 54,
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: SingleChildScrollView(
                    key: const ValueKey('admin-section-scroll'),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in adminSections)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 5,
                            ),
                            child: ChoiceChip(
                              key: ValueKey('admin-nav-${s.$1}'),
                              avatar: Icon(s.$4, size: 18),
                              label: Text(t(s.$2, s.$3)),
                              selected: section == s.$1,
                              onSelected: (_) => setState(() => section = s.$1),
                              selectedColor: adminAccent,
                              labelStyle: TextStyle(
                                color: section == s.$1 ? adminNavy : adminInk,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Container(
          color: Colors.white,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 18,
            runSpacing: 8,
            children: [
              if (AppConfig.multiBranchEnabled)
                choice(
                  t('الفرع', 'Establishment'),
                  branch,
                  [
                    for (final b in branchOptions)
                      (
                        '${b['branch_id']}',
                        '${b[language == 'ar' ? 'name_ar' : 'name_en']}',
                      ),
                  ],
                  (v) {
                    setState(() {
                      branch = v;
                      employee = null;
                      service = null;
                    });
                    load();
                  },
                ),
              Text(
                t(
                  'EGP · توقيت القاهرة · بيانات حسب الصلاحيات',
                  'EGP · Cairo time · Authorized data only',
                ),
                style: const TextStyle(color: Colors.blueGrey),
              ),
              IconButton(
                tooltip: t('تحديث', 'Refresh'),
                onPressed: busy ? null : load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if ({
          'localhost',
          '127.0.0.1',
          '10.0.2.2',
          '::1',
        }.contains(Uri.parse(AppConfig.supabaseUrl).host))
          Container(
            width: double.infinity,
            color: const Color(0xfffff2cc),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
            child: Text(
              t(
                'بيئة تطوير محلية — السجلات للاختبار وليست تقارير أعمال معتمدة.',
                'Local development — test records, not approved business reports.',
              ),
              style: const TextStyle(fontSize: 12, color: Color(0xff725514)),
            ),
          ),
      ],
    ),
  );
  Widget desktopNavigation() {
    final activeGroup = adminNavigationGroups.firstWhere(
      (group) => group.$3.contains(section),
    );
    return ColoredBox(
      key: const ValueKey('admin-desktop-top-navigation'),
      color: adminInk,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 56,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final group in adminNavigationGroups)
                      _desktopNavigationButton(
                        key: 'admin-primary-${group.$3.first}',
                        icon: adminSections
                            .firstWhere((item) => item.$1 == group.$3.first)
                            .$4,
                        label: language == 'ar' ? group.$1 : group.$2,
                        selected: group == activeGroup,
                        onTap: () => setState(() => section = group.$3.first),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            height: 42,
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Color(0xfff8fafc),
              border: Border(bottom: BorderSide(color: Color(0xffd8e0e7))),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final id in activeGroup.$3)
                      Builder(
                        builder: (context) {
                          final item = adminSections.firstWhere(
                            (section) => section.$1 == id,
                          );
                          return _desktopSubNavigationButton(
                            key: 'admin-nav-$id',
                            label: t(item.$2, item.$3),
                            selected: section == id,
                            onTap: () => setState(() => section = id),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopNavigationButton({
    required String key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => InkWell(
    key: ValueKey(key),
    onTap: onTap,
    child: Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: selected ? adminAccent : Colors.transparent,
            width: 3,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: selected ? adminAccent : adminSilver),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _desktopSubNavigationButton({
    required String key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => TextButton(
    key: ValueKey(key),
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: selected ? adminNavy : const Color(0xff526170),
      backgroundColor: selected ? const Color(0xfff7efd5) : Colors.transparent,
      minimumSize: const Size(48, 40),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
    ),
    child: Text(label, style: const TextStyle(fontSize: 12)),
  );

  Widget breadcrumbs() {
    final selected = adminSections.firstWhere((s) => s.$1 == section);
    final group = adminNavigationGroups.firstWhere(
      (g) => g.$3.contains(section),
    );
    return Container(
      key: const ValueKey('admin-breadcrumbs'),
      height: 48,
      padding: const EdgeInsetsDirectional.only(start: 20, end: 16),
      color: Colors.white,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        children: [
          Icon(Icons.home_outlined, size: 18, color: Colors.blueGrey.shade600),
          const SizedBox(width: 8),
          Flexible(
            fit: FlexFit.loose,
            child: Text(
              language == 'ar' ? group.$1 : group.$2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.blueGrey.shade700, fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right, size: 17, color: Colors.blueGrey.shade400),
          const SizedBox(width: 6),
          Icon(selected.$4, size: 18, color: adminRoyal),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              t(selected.$2, selected.$3),
              key: const ValueKey('admin-breadcrumb-current'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: adminInk,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget band(String title, {Widget? trailing}) => Container(
    color: adminRoyal,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 24,
      runSpacing: 12,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 17,
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        ?trailing,
      ],
    ),
  );
  Widget panel(String title, Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: const Color(0xffd7dee3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: const Color(0xffe5eff3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              color: adminInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        child,
      ],
    ),
  );
  Widget notice(String ar, String en) => Padding(
    padding: const EdgeInsets.all(10),
    child: Text(
      t(ar, en),
      style: const TextStyle(color: Colors.blueGrey, height: 1.5),
    ),
  );

  Widget _sectionActions() {
    final actions = widget.actions
        .where((action) => action.section == section)
        .toList();
    if (actions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('أقسام فرعية', 'Subsections'),
            style: const TextStyle(
              color: adminRoyal,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 44,
            child: ListView.separated(
              key: ValueKey('admin-subtabs-$section'),
              scrollDirection: Axis.horizontal,
              itemCount: actions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 4),
              itemBuilder: (context, index) {
                final action = actions[index];
                return InkWell(
                  key: ValueKey('admin-subtab-$section-$index'),
                  onTap: action.onTap,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: adminSilver.withValues(alpha: .8),
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(action.icon, size: 17, color: adminRoyal),
                        const SizedBox(width: 6),
                        Text(
                          t(action.ar, action.en),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: adminInk,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget period() => Wrap(
    spacing: 10,
    runSpacing: 8,
    children: [
      OutlinedButton(
        onPressed: busy ? null : () => preset(0),
        child: Text(t('اليوم', 'Today')),
      ),
      OutlinedButton(
        onPressed: busy ? null : () => preset(-1),
        child: Text(t('أمس', 'Yesterday')),
      ),
      OutlinedButton(
        key: const ValueKey('period-this-week'),
        onPressed: busy ? null : () => presetPeriod('week'),
        child: Text(t('هذا الأسبوع', 'This week')),
      ),
      OutlinedButton(
        key: const ValueKey('period-this-month'),
        onPressed: busy ? null : () => presetPeriod('month'),
        child: Text(t('هذا الشهر', 'This month')),
      ),
      OutlinedButton(
        key: const ValueKey('period-this-year'),
        onPressed: busy ? null : () => presetPeriod('year'),
        child: Text(t('هذه السنة', 'This year')),
      ),
      OutlinedButton.icon(
        onPressed: busy ? null : dates,
        icon: const Icon(Icons.date_range),
        label: Text('${t('مخصص', 'Custom')} · ${day(start)} — ${day(end)}'),
      ),
    ],
  );
  Widget filterBar() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(14),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () => setState(() => filters = !filters),
              icon: const Icon(Icons.tune),
              label: Text(t('التصفية', 'Filters')),
            ),
            Text(
              t('تاريخ النهاية غير مشمول', 'End date is exclusive'),
              style: const TextStyle(color: Colors.blueGrey),
            ),
            if (data?['financial'] == true) ...[
              OutlinedButton.icon(
                onPressed: exporting ? null : () => export('pdf'),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('PDF'),
              ),
              OutlinedButton.icon(
                onPressed: exporting ? null : () => export('xlsx'),
                icon: const Icon(Icons.table_view_outlined),
                label: const Text('Excel'),
              ),
              IconButton(
                tooltip: t('نسخ CSV', 'Copy CSV'),
                icon: const Icon(Icons.copy),
                onPressed: () async {
                  final lines = [
                    'hour_cairo,active_invoice_value_egp,refunded_invoice_value_egp,verified_completed_service_visits',
                    for (final r in report['hourly'] as List? ?? [])
                      '${r['hour']},${r['net_billed']},${r['refunded_invoice_value']},${r['completed_service_visits'] ?? 0}',
                  ];
                  await Clipboard.setData(
                    ClipboardData(text: lines.join('\n')),
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(t('تم نسخ CSV', 'CSV copied'))),
                    );
                  }
                },
              ),
              OutlinedButton.icon(
                onPressed: exporting ? null : () => export('print'),
                icon: const Icon(Icons.print_outlined),
                label: Text(t('طباعة A4', 'Print A4')),
              ),
              Tooltip(
                message: t(
                  'خدمة البريد للتقارير غير مهيأة بعد',
                  'Report email delivery is not configured',
                ),
                child: TextButton.icon(
                  onPressed: null,
                  icon: const Icon(Icons.mail_outline),
                  label: Text(t('بريد إلكتروني', 'Email')),
                ),
              ),
            ],
          ],
        ),
      ),
      if (filters)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              choice(
                t('الموظف', 'Employee'),
                employee,
                [
                  for (final s in staffOptions)
                    ('${s['user_id']}', '${s['full_name']}'),
                ],
                (v) {
                  setState(() => employee = v);
                  load();
                },
              ),
              choice(
                t('الخدمة', 'Service'),
                service,
                [for (final s in serviceOptions) (s, s)],
                (v) {
                  setState(() => service = v);
                  load();
                },
              ),
              choice(
                t('وسيلة الدفع', 'Payment method'),
                method,
                [
                  ('cash', t('نقدي', 'Cash')),
                  (
                    'electronic',
                    t('إلكتروني غير مفصل', 'Electronic, unclassified'),
                  ),
                ],
                (v) {
                  setState(() => method = v);
                  load();
                },
              ),
              SizedBox(
                width: 300,
                child: TextField(
                  controller: search,
                  onSubmitted: (_) => load(),
                  decoration: InputDecoration(
                    labelText: t(
                      'رقم الفاتورة أو الخدمة',
                      'Invoice or service',
                    ),
                    suffixIcon: IconButton(
                      onPressed: load,
                      icon: const Icon(Icons.search),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
  Widget metric(String label, String value) => Padding(
    padding: const EdgeInsets.all(10),
    child: Column(
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.blueGrey, fontSize: 11),
        ),
        const SizedBox(height: 6),
        Text(
          value,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 19,
            color: adminInk,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
  num paymentTotal(String method, {String event = 'sale'}) =>
      rows('payments')
          .where((p) => p['method'] == method && p['event_type'] == event)
          .fold<num>(0, (s, p) => s + (p['amount'] as num));

  Widget _salesMetricStrip() => Container(
    key: const ValueKey('sales-summary-metric-strip'),
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: const Color(0xffd5dde4)),
    ),
    child: Wrap(
      alignment: WrapAlignment.spaceAround,
      children: [
        metric(
          t('إجمالي المبيعات', 'Gross sales'),
          money(report['billed_before_discount']),
        ),
        metric(
          t('صافي المبيعات', 'Net sales'),
          money(report['net_sales_ex_tax']),
        ),
        metric(
          t('صافي التحصيل النقدي', 'Net cash collected'),
          money(paymentTotal('cash') - paymentTotal('cash', event: 'refund')),
        ),
        metric(
          t('تحصيل البطاقات المؤكد', 'Verified card terminal'),
          money(
            (paymentAnalytics?['summary'] as Map?)?['terminal_collections'],
          ),
        ),
        metric(
          t('إلكتروني غير مصنف', 'Unclassified electronic'),
          money(
            paymentTotal('electronic') -
                paymentTotal('electronic', event: 'refund'),
          ),
        ),
        metric(
          t('الخصومات الإجمالية', 'Total discounts'),
          money(report['discounts']),
        ),
        metric(
          t('خصم الولاء', 'Loyalty discount'),
          money(report['loyalty_discount_payable']),
        ),
        metric(t('الضرائب المسجلة', 'Recorded tax'), money(report['taxes'])),
      ],
    ),
  );

  Widget ownerSalesChart({bool compact = false}) {
    final supportedFilters =
        employee == null &&
        service == null &&
        method == null &&
        search.text.trim().isEmpty;
    return AdminTrendChart(
      key: ValueKey(
        'owner-sales-chart-$compact-${day(start)}-${day(end)}-${branch ?? 'all'}-${employee ?? ''}-${service ?? ''}-${method ?? ''}-${search.text.trim()}',
      ),
      payments: const [],
      arabic: language == 'ar',
      compact: compact,
      dailySales: salesWindow == null
          ? null
          : List<Map<String, dynamic>>.from(salesWindow?['daily'] ?? []),
      hourlySales: List<Map<String, dynamic>>.from(report['hourly'] ?? []),
      previousDailySales: previousSalesWindow == null
          ? null
          : List<Map<String, dynamic>>.from(
              previousSalesWindow?['daily'] ?? [],
            ),
      previousHourlySales: List<Map<String, dynamic>>.from(
        previousPeriodData?['report']?['hourly'] ?? [],
      ),
      salesDataAvailable: salesWindow != null && supportedFilters,
      fromDate: day(start),
      toDateExclusive: day(end),
      previousFromDate: previousSalesWindow?['from']?.toString(),
      previousToDateExclusive: previousSalesWindow?['to'] == null
          ? null
          : day(
              DateTime.parse('${previousSalesWindow!['to']}')
                  .add(const Duration(days: 1)),
            ),
      onCompareRequested: comparePreviousPeriod,
    );
  }

  Widget overview() {
    final cash = report['cash_activity'] as Map? ?? {};
    final shortcuts = widget.actions
        .where(
          (action) => const {
            'cashier',
            'finance',
            'intelligence',
            'promotions',
          }.contains(action.section),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shortcuts.isNotEmpty)
          Container(
            key: const ValueKey('owner-quick-access-strip'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xffd5dde4)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: Text(
                    t('وصول سريع', 'Quick access'),
                    style: const TextStyle(
                      color: adminRoyal,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                for (final action in shortcuts)
                  OutlinedButton.icon(
                    key: ValueKey('owner-quick-${action.en}'),
                    onPressed: action.onTap,
                    icon: Icon(action.icon, size: 14),
                    label: Text(
                      t(action.ar, action.en),
                      style: const TextStyle(fontSize: 11),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: adminNavy,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        band(
          t('نظرة عامة على المدفوعات', 'Payments Overview'),
          trailing: Theme(
            data: Theme.of(context).copyWith(
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xffeef1f5),
                  foregroundColor: adminRoyal,
                ),
              ),
            ),
            child: period(),
          ),
        ),
        if (data?['financial'] != true)
          notice(
            'حسابك يعرض المهام المعينة فقط؛ التقارير المالية غير مصرح بها.',
            'Your account shows assigned work only; financial reports are not authorized.',
          )
        else ...[
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(10),
            child: LayoutBuilder(
              builder: (c, b) {
                final total = metric(
                  t('إجمالي المدفوعات', 'Total Payments'),
                  money(cash['collections']),
                );
                final chart = ownerSalesChart(compact: true);
                return b.maxWidth > 800
                    ? Row(
                        textDirection: TextDirection.ltr,
                        children: [
                          SizedBox(width: 240, child: total),
                          Expanded(child: chart),
                        ],
                      )
                    : Column(children: [total, chart]);
              },
            ),
          ),
          _salesMetricStrip(),
          const SizedBox(height: 8),
          panel(
            t('مؤشرات العملاء والمعاملات', 'Customer & Transaction Insights'),
            Wrap(
              alignment: WrapAlignment.spaceAround,
              children: [
                metric(
                  t('العملاء المرتبطون بالفروع', 'Branch-linked customers'),
                  '${rows('customers').length}',
                ),
                metric(
                  t('حركات الدفع', 'Payment events'),
                  '${cash['transaction_count'] ?? 0}',
                ),
                metric(
                  t('متوسط الفاتورة', 'Average Invoice'),
                  money(report['average_invoice']),
                ),
              ],
            ),
          ),
          notice(
            'الفواتير حسب وقت الإصدار، والمدفوعات حسب وقت التحصيل. لا تُصنف المدفوعات الإلكترونية كبطاقات ائتمان أو خصم دون سجل موثوق.',
            'Invoices use issue time; payments use collection time. Electronic payments are not classified as credit/debit without a reliable record.',
          ),
        ],
        panel(
          t('التشغيل', 'Operations'),
          table(rows('bookings'), [
            ('service_name', 'الخدمة', 'Service'),
            ('booking_date', 'التاريخ', 'Date'),
            ('status', 'الحالة', 'Status'),
          ]),
        ),
      ],
    );
  }

  Widget detailRow(
    String ar,
    String en,
    String value,
    List<Widget> children, {
    bool highlight = false,
  }) => Material(
    color: highlight ? const Color(0xffedf1f4) : Colors.white,
    child: ExpansionTile(
      key: ValueKey('$en-$expanded'),
      initiallyExpanded: expanded,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      title: Text(
        t(ar, en),
        style: TextStyle(
          fontWeight: highlight ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      trailing: Text(
        value,
        style: TextStyle(
          fontWeight: highlight ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      children: children.isEmpty
          ? [
              notice(
                'لا توجد تفاصيل مسجلة لهذه الفترة.',
                'No details recorded in this period.',
              ),
            ]
          : children,
    ),
  );
  Widget periodComparison() {
    final prior = previousPeriodData;
    final current = data;
    final metrics = prior == null || current == null
        ? const <ReportComparisonMetric>[]
        : ownerPeriodComparison(current, prior);
    String label(String key) => switch (key) {
      'net_billed' => t('صافي الفواتير', 'Net billed'),
      'discounts' => t('الخصومات', 'Discounts'),
      'refunded_invoice_value' => t(
        'قيمة الفواتير المستردة',
        'Refunded invoice value',
      ),
      'expenses' => t('المصروفات المسجلة', 'Recorded expenses'),
      _ => t('الربح الفعلي', 'Actual profit'),
    };
    String changeLabel(ReportComparisonMetric metric) {
      final change = metric.change;
      if (change == null) return money(null);
      final sign = change > 0 ? '+' : '';
      final percent = metric.changePercent;
      return percent == null
          ? '$sign${change.toStringAsFixed(2)} EGP'
          : '$sign${change.toStringAsFixed(2)} EGP · $sign${percent.toStringAsFixed(1)}%';
    }

    return panel(
      t('مقارنة بالفترة السابقة', 'Previous period comparison'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('compare-previous-period'),
              onPressed: comparing || busy ? null : comparePreviousPeriod,
              icon: comparing
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.compare_arrows),
              label: Text(
                t('مقارنة بعدد أيام مماثل', 'Compare equal-length periods'),
              ),
            ),
          ),
          if (prior != null) ...[
            Text(
              t(
                'الحالية ${day(start)} — ${day(end)} · السابقة ${prior['from_local']} — ${prior['to_local']}',
                'Current ${day(start)} — ${day(end)} · Previous ${prior['from_local']} — ${prior['to_local']}',
              ),
            ),
            for (final metric in metrics)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      label(metric.key),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(
                          '${t('الحالية', 'Current')}: ${money(metric.current)}',
                        ),
                        Text(
                          '${t('السابقة', 'Previous')}: ${money(metric.previous)}',
                        ),
                        Text(
                          '${t('التغير', 'Change')}: ${changeLabel(metric)}',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            Text(
              t(
                'المقارنة وصفية؛ القيم غير المسجلة لا تُعامل كصفر، والربح لا يظهر دون بيانات تكلفة ورواتب مكتملة.',
                'Comparison is descriptive. Missing values are not zero; profit requires complete cost and payroll data.',
              ),
              style: const TextStyle(color: Colors.blueGrey),
            ),
          ],
        ],
      ),
    );
  }

  Widget summary() => LayoutBuilder(
    builder: (c, b) {
      final main = panel(
        t('تقرير ملخص المبيعات', 'Sales Summary Report'),
        Column(
          children: [
            detailRow(
              'صافي المبيعات',
              'Net Sales',
              money(report['net_sales_ex_tax']),
              [
                kv(
                  t('قبل الخصم', 'Before discount'),
                  money(report['billed_before_discount']),
                ),
                kv(
                  t('الخصومات الإجمالية', 'Total discounts'),
                  money(report['discounts']),
                ),
                kv(
                  t('الخصم اليدوي', 'Manual discounts'),
                  money(report['manual_discounts']),
                ),
                kv(
                  t('خصم النقاط المستبدلة', 'Redeemed-points discount'),
                  money(report['loyalty_discount_payable']),
                ),
                kv(
                  t('قيمة خصم الولاء قبل الضريبة', 'Gross loyalty discount'),
                  money(report['loyalty_discount_gross']),
                ),
                kv(
                  t('النقاط المستبدلة', 'Points redeemed'),
                  '${report['loyalty_points_redeemed'] ?? 0}',
                ),
                if (report['contains_reviewed_cashier'] == true) ...[
                  kv(
                    t('أثر الخصم على الضريبة', 'Discount tax effect'),
                    money(report['discount_tax_effect_recorded']),
                  ),
                  kv(
                    t('استردادات الفواتير النشطة', 'Active invoice refunds'),
                    money(report['cashier_refunds_on_active_invoices']),
                  ),
                  if (report['unpaid_credits_are_not_cash_refunds'] ==
                      true) ...[
                    kv(
                      t(
                        'تسويات الخدمات غير المدفوعة',
                        'Unpaid service credits',
                      ),
                      money(report['unpaid_service_credits']),
                    ),
                    kv(
                      t('الضريبة ضمن التسويات', 'Tax included in credits'),
                      money(report['unpaid_credit_tax']),
                    ),
                  ],
                  if (report['commissions'] is num)
                    kv(
                      t(
                        'عمولات الخدمات المكتملة',
                        'Earned service commissions',
                      ),
                      money(report['commissions']),
                    ),
                  if (report['cashier_commissions_earned_in_period'] is num)
                    kv(
                      t(
                        'عمولات حسب وقت الإكمال خلال الفترة',
                        'Commissions earned by completion time in period',
                      ),
                      money(report['cashier_commissions_earned_in_period']),
                    ),
                ],
                kv(
                  t('قيمة الفواتير النشطة', 'Net active invoice value'),
                  money(report['net_billed']),
                ),
              ],
            ),
            detailRow(
              'الضرائب والرسوم',
              'Total Tax and Surcharges',
              report['taxes'] == null || report['fees'] == null
                  ? money(null)
                  : money((report['taxes'] as num) + (report['fees'] as num)),
              [
                kv(t('الضرائب', 'Tax'), money(report['taxes'])),
                kv(t('الرسوم', 'Fees'), money(report['fees'])),
              ],
            ),
            detailRow('الالتزامات', 'Liabilities', money(null), [
              notice(
                'دفتر الالتزامات غير مكتمل؛ لا يُفترض أن القيمة صفر.',
                'The liabilities ledger is incomplete; zero is not assumed.',
              ),
            ]),
            detailRow(
              'صافي المبلغ المطلوب تسويته',
              'Net to Account For',
              money(null),
              [
                notice(
                  'يحتاج إلى دفتر التزامات وتسويات مكتمل.',
                  'Requires complete liabilities and settlement records.',
                ),
              ],
              highlight: true,
            ),
            detailRow('النقدي', 'Cash', money(paymentTotal('cash')), [
              paymentTable('cash'),
            ]),
            detailRow('بطاقات ائتمانية', 'Credit', money(null), [
              notice(
                'الوسيلة الإلكترونية الحالية لا تتضمن نوع البطاقة.',
                'Current electronic records do not specify card type.',
              ),
            ]),
            detailRow('بطاقات خصم', 'Debit', money(null), [
              notice(
                'لا يوجد تفصيل موثوق لبطاقات الخصم.',
                'A reliable debit-card breakdown is unavailable.',
              ),
            ]),
            detailRow(
              'مدفوعات إلكترونية غير مفصلة',
              'Custom / Unclassified Electronic',
              money(paymentTotal('electronic')),
              [paymentTable('electronic')],
            ),
            detailRow(
              'إجمالي المدفوعات',
              'Total Payments',
              money((report['cash_activity'] as Map?)?['collections']),
              [
                kv(
                  t('استردادات مسجلة', 'Recorded refunds'),
                  money((report['cash_activity'] as Map?)?['refunds']),
                ),
                kv(
                  t('تحصيل نقدي على دفعات', 'Cash installments'),
                  money(report['installment_cash_collected']),
                ),
                kv(
                  t('تحصيل بطاقة على دفعات', 'Card installments'),
                  money(report['installment_card_collected']),
                ),
                kv(
                  t('المتبقي على فواتير الدفعات', 'Open installment balances'),
                  money(report['installment_outstanding']),
                ),
                installmentTable(),
              ],
              highlight: true,
            ),
          ],
        ),
      );
      final analytics = analyticsPanel();
      final reportLayout = b.maxWidth >= 1050
          ? Row(
              textDirection: TextDirection.ltr,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: main),
                const SizedBox(width: 28),
                Expanded(flex: 4, child: analytics),
              ],
            )
          : Column(children: [main, analytics]);
      return Column(
        children: [
          if (data?['role'] == 'owner' && data?['financial'] == true)
            periodComparison(),
          reportLayout,
        ],
      );
    },
  );
  Widget kv(String key, String value) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    child: Row(
      children: [
        Expanded(child: Text(key)),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );
  Widget analyticsPanel() => panel(
    t('التحليلات', 'Analytics'),
    Column(
      children: [
        kv(
          t('عدد حركات الدفع', 'Payment Transaction Count'),
          '${(report['cash_activity'] as Map?)?['transaction_count'] ?? 0}',
        ),
        kv(
          t('عدد الفواتير النشطة', 'Active Invoice Count'),
          '${report['invoice_count'] ?? 0}',
        ),
        kv(
          t('متوسط قيمة الفاتورة', 'Average Check'),
          money(report['average_invoice']),
        ),
        detailRow('المبيعات حسب الخدمة والمنتج', 'Order Type Breakdown', '', [
          table(List<Map<String, dynamic>>.from(report['product_mix'] ?? []), [
            ('service_name', 'الخدمة / المنتج', 'Service / product'),
            ('invoices', 'العدد', 'Count'),
            ('total', 'EGP', 'EGP'),
          ]),
        ]),
        detailRow(
          'المدفوعات حسب الوسيلة والحالة',
          'Payments by Method and Status',
          '',
          [paymentTable(null)],
        ),
        detailRow('تفصيل الخصومات', 'Counted Discounts', '', [
          table(
            rows('invoices')
                .where(
                  (i) =>
                      ((i['discount'] as num?) ?? 0) > 0 ||
                      ((i['loyalty_points_redeemed'] as num?) ?? 0) > 0,
                )
                .map(
                  (i) => {
                    ...i,
                    'discount_type': t(
                      'خصم مسجل؛ النوع غير محفوظ',
                      'Recorded discount; type not stored',
                    ),
                  },
                )
                .toList(),
            [
              ('invoice_id', 'الفاتورة', 'Invoice'),
              ('discount_type', 'نوع الخصم', 'Discount type'),
              ('manual_discount', 'الخصم اليدوي', 'Manual discount'),
              ('loyalty_points_redeemed', 'النقاط', 'Points'),
              ('loyalty_discount_payable', 'خصم الولاء EGP', 'Loyalty EGP'),
            ],
          ),
        ]),
        detailRow('تسويات الكاشير', 'Cashier Settlements', '', [
          table(rows('shifts'), [
            ('status', 'الحالة', 'Status'),
            ('cash_tendered_total', 'نقد مستلم مسجل', 'Cash received recorded'),
            (
              'cash_collected_tender_total',
              'صافي النقد المفصل',
              'Net cash reconciled',
            ),
            ('change_given_total', 'باقي مسجل', 'Change recorded'),
            (
              'cash_tender_missing_records',
              'إيصالات بلا تفاصيل نقد',
              'Cash details missing',
            ),
            ('expected_cash', 'المتوقع', 'Expected'),
            ('actual_cash', 'الفعلي', 'Actual'),
            ('difference', 'الفرق', 'Difference'),
          ]),
        ]),
        detailRow(
          'المبالغ المستحقة',
          'Amounts Due',
          money(report['uncollected_recorded']),
          [
            notice(
              'حسب سجل التحصيل، وليس إثباتًا مستقلًا للديون.',
              'Based on recorded collections, not independent confirmation of debt.',
            ),
          ],
        ),
      ],
    ),
  );
  Widget paymentTable(String? method) => table(
    rows('payments')
        .where((p) => method == null || p['method'] == method)
        .toList(),
    [
      ('invoice_id', 'الفاتورة', 'Invoice'),
      ('method', 'الوسيلة', 'Method'),
      ('event_type', 'الحركة', 'Event'),
      ('amount', 'EGP', 'EGP'),
      ('cash_tendered', 'المستلم نقدًا', 'Cash received'),
      ('change_given', 'الباقي', 'Change'),
    ],
  );

  Widget installmentTable() => table(
    List<Map<String, dynamic>>.from(
      data?['installment_collections'] ?? const [],
    ),
    [
      ('invoice_number', 'الإيصال', 'Receipt'),
      ('method', 'الوسيلة', 'Method'),
      ('amount', 'الدفعة', 'Payment'),
      ('cash_tendered', 'النقد المستلم', 'Cash tendered'),
      ('change_given', 'الباقي', 'Change'),
    ],
  );

  Widget _summaryReportTabs() => Container(
    width: double.infinity,
    color: Colors.white,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final item in adminReportTabs)
            TextButton.icon(
              key: ValueKey('report-${item.$1}'),
              onPressed: () => setState(() => tab = item.$1),
              style: TextButton.styleFrom(
                foregroundColor: tab == item.$1 ? adminNavy : adminInk,
                backgroundColor: tab == item.$1
                    ? adminAccent
                    : Colors.transparent,
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              icon: const Icon(Icons.description_outlined, size: 15),
              label: Text(
                t(item.$2, item.$3),
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _summaryToolbar(double width) {
    final minHeight = width >= 1000 ? 34.0 : 44.0;
    final buttonStyle = OutlinedButton.styleFrom(
      minimumSize: Size(40, minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      visualDensity: width >= 1000
          ? VisualDensity.compact
          : VisualDensity.standard,
    );
    return Container(
      color: Colors.white,
      padding: EdgeInsets.symmetric(
        horizontal: width >= 1000 ? 12 : 8,
        vertical: 8,
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          PopupMenuButton<String>(
            key: const ValueKey('report-period-menu'),
            tooltip: t('اختيار الفترة', 'Select date range'),
            onSelected: (value) {
              switch (value) {
                case 'today':
                  preset(0);
                case 'yesterday':
                  preset(-1);
                case 'week':
                  presetPeriod('week');
                case 'month':
                  presetPeriod('month');
                case 'year':
                  presetPeriod('year');
                case 'custom':
                  dates();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                key: const ValueKey('period-today'),
                value: 'today',
                child: Text(t('اليوم', 'Today')),
              ),
              PopupMenuItem(
                key: const ValueKey('period-yesterday'),
                value: 'yesterday',
                child: Text(t('أمس', 'Yesterday')),
              ),
              PopupMenuItem(
                key: const ValueKey('period-this-week'),
                value: 'week',
                child: Text(t('هذا الأسبوع', 'This week')),
              ),
              PopupMenuItem(
                key: const ValueKey('period-this-month'),
                value: 'month',
                child: Text(t('هذا الشهر', 'This month')),
              ),
              PopupMenuItem(
                key: const ValueKey('period-this-year'),
                value: 'year',
                child: Text(t('هذه السنة', 'This year')),
              ),
              PopupMenuItem(
                key: const ValueKey('period-custom'),
                value: 'custom',
                child: Text(t('فترة مخصصة', 'Custom range')),
              ),
            ],
            child: Container(
              constraints: BoxConstraints(minHeight: minHeight),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xffb9c3cf)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.date_range_outlined, size: 16),
                  const SizedBox(width: 7),
                  Text(
                    currentPeriodLabel(),
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(width: 5),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ),
            ),
          ),
          OutlinedButton.icon(
            style: buttonStyle,
            onPressed: () => setState(() => filters = !filters),
            icon: const Icon(Icons.tune, size: 16),
            label: Text(t('الفلاتر', 'Filters')),
          ),
          if (data?['financial'] == true) ...[
            OutlinedButton.icon(
              style: buttonStyle,
              onPressed: exporting ? null : () => export('pdf'),
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
              label: const Text('PDF'),
            ),
            OutlinedButton.icon(
              style: buttonStyle,
              onPressed: exporting ? null : () => export('xlsx'),
              icon: const Icon(Icons.table_view_outlined, size: 16),
              label: const Text('Excel'),
            ),
            OutlinedButton.icon(
              style: buttonStyle,
              onPressed: exporting ? null : () => export('print'),
              icon: const Icon(Icons.print_outlined, size: 16),
              label: Text(t('طباعة', 'Print')),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: Size(40, minHeight)),
              onPressed: () => setState(() => expanded = !expanded),
              child: Text(
                expanded
                    ? t('طي التفاصيل', 'Collapse details')
                    : t('توسيع التفاصيل', 'Expand details'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryFilterFields() => Container(
    color: const Color(0xfff8fafc),
    padding: const EdgeInsets.all(10),
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        choice(
          t('الموظف', 'Employee'),
          employee,
          [
            for (final item in staffOptions)
              ('${item['user_id']}', '${item['full_name']}'),
          ],
          (value) {
            setState(() => employee = value);
            load();
          },
        ),
        choice(
          t('الخدمة', 'Service'),
          service,
          [for (final item in serviceOptions) (item, item)],
          (value) {
            setState(() => service = value);
            load();
          },
        ),
        choice(
          t('وسيلة الدفع', 'Payment method'),
          method,
          [
            ('cash', t('نقدي', 'Cash')),
            ('electronic', t('إلكتروني غير مفصل', 'Electronic, unclassified')),
          ],
          (value) {
            setState(() => method = value);
            load();
          },
        ),
        SizedBox(
          width: 270,
          child: TextField(
            controller: search,
            onSubmitted: (_) => load(),
            decoration: InputDecoration(
              labelText: t('رقم الفاتورة أو الخدمة', 'Invoice or service'),
              suffixIcon: IconButton(
                onPressed: load,
                icon: const Icon(Icons.search, size: 18),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _summaryPanel(String title, List<Widget> children, {Key? key}) =>
      Container(
        key: key,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xffd5dde4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: const Color(0xffe5eff3),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Text(
                title,
                style: const TextStyle(
                  color: adminInk,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ...children,
          ],
        ),
      );

  Widget _summaryLine(String label, String value, {bool emphasis = false}) =>
      Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: emphasis ? const Color(0xffedf1f4) : Colors.white,
          border: const Border(bottom: BorderSide(color: Color(0xffedf0f2))),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: emphasis ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: emphasis ? FontWeight.w700 : FontWeight.w500,
                  color: emphasis ? adminNavy : adminInk,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _summaryDetail(
    String ar,
    String en,
    String value,
    List<Widget> details, {
    bool emphasis = false,
  }) => ExpansionTile(
    key: ValueKey('sales-detail-$en-$expanded'),
    dense: true,
    initiallyExpanded: expanded,
    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    minTileHeight: 35,
    backgroundColor: emphasis ? const Color(0xffedf1f4) : Colors.white,
    collapsedBackgroundColor: emphasis ? const Color(0xffedf1f4) : Colors.white,
    title: Text(
      t(ar, en),
      style: TextStyle(
        fontSize: 12,
        fontWeight: emphasis ? FontWeight.w700 : FontWeight.w400,
      ),
    ),
    trailing: SizedBox(
      width: 150,
      child: Text(
        value,
        textAlign: TextAlign.end,
        style: TextStyle(
          fontSize: 12,
          fontWeight: emphasis ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    ),
    children: details,
  );

  Widget _summaryChart() => Column(
    children: [
      Container(
        key: const ValueKey('sales-summary-chart'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xffd5dde4)),
        ),
        child: ownerSalesChart(compact: true),
      ),
      _salesMetricStrip(),
    ],
  );

  String _countOrMissing(dynamic value) =>
      value is num ? '${value.round()}' : t('غير مسجل', 'Not recorded');

  String currentPeriodLabel() => '${day(start)} — ${day(end)}';

  Widget salesSummaryPage() => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 950;
      final currentPeriod = '${day(start)}  —  ${day(end)}';
      final summaryPanel = _summaryPanel(
        t('تقرير ملخص المبيعات', 'Sales Summary Report'),
        [
          _summaryDetail(
            'صافي المبيعات',
            'Net Sales',
            money(report['net_sales_ex_tax']),
            [
              _summaryLine(
                t('المبيعات قبل الخصم', 'Sales before discount'),
                money(report['billed_before_discount']),
              ),
              _summaryLine(
                t('الخصومات الإجمالية', 'Total discounts'),
                money(report['discounts']),
              ),
              _summaryLine(
                t('الخصم اليدوي', 'Manual discounts'),
                money(report['manual_discounts']),
              ),
              _summaryLine(
                t('خصم النقاط المستبدلة', 'Redeemed-points discount'),
                money(report['loyalty_discount_payable']),
              ),
              _summaryLine(
                t('قيمة خصم الولاء قبل الضريبة', 'Gross loyalty discount'),
                money(report['loyalty_discount_gross']),
              ),
              _summaryLine(
                t('النقاط المستبدلة', 'Points redeemed'),
                '${report['loyalty_points_redeemed'] ?? 0}',
              ),
              if (report['contains_reviewed_cashier'] == true) ...[
                _summaryLine(
                  t('أثر الخصم على الضريبة', 'Discount tax effect'),
                  money(report['discount_tax_effect_recorded']),
                ),
                _summaryLine(
                  t('تسويات الخدمات غير المدفوعة', 'Unpaid service credits'),
                  money(report['unpaid_service_credits']),
                ),
                _summaryLine(
                  t('الضريبة ضمن التسويات', 'Tax included in credits'),
                  money(report['unpaid_credit_tax']),
                ),
                if (report['commissions'] is num)
                  _summaryLine(
                    t('عمولات الخدمات المكتملة', 'Earned service commissions'),
                    money(report['commissions']),
                  ),
                if (report['cashier_commissions_earned_in_period'] is num)
                  _summaryLine(
                    t(
                      'عمولات حسب وقت الإكمال خلال الفترة',
                      'Commissions earned by completion time in period',
                    ),
                    money(report['cashier_commissions_earned_in_period']),
                  ),
              ],
              if (report['cashier_refunds_on_active_invoices'] != null)
                _summaryLine(
                  t('استردادات الفواتير النشطة', 'Active invoice refunds'),
                  money(report['cashier_refunds_on_active_invoices']),
                ),
              _summaryLine(
                t('قيمة الفواتير النشطة', 'Net active invoice value'),
                money(report['net_billed']),
              ),
            ],
          ),
          _summaryDetail(
            'إجمالي الضرائب والرسوم',
            'Total Tax and Surcharges',
            report['taxes'] == null || report['fees'] == null
                ? money(null)
                : money((report['taxes'] as num) + (report['fees'] as num)),
            [
              _summaryLine(t('الضريبة', 'Tax'), money(report['taxes'])),
              _summaryLine(t('الرسوم', 'Fees'), money(report['fees'])),
            ],
          ),
          _summaryDetail(
            'إجمالي المدفوعات المسجلة',
            'Recorded Payments',
            money((report['cash_activity'] as Map?)?['collections']),
            [
              _summaryLine(
                t('استردادات مسجلة', 'Recorded refunds'),
                money((report['cash_activity'] as Map?)?['refunds']),
              ),
              paymentTable(null),
            ],
            emphasis: true,
          ),
          _summaryLine(
            t('النقدي المحصل', 'Cash collected'),
            money(paymentTotal('cash')),
          ),
          _summaryLine(
            t('نقدي في دفعات جزئية', 'Cash installment collections'),
            money(report['installment_cash_collected']),
          ),
          _summaryLine(
            t('بطاقة في دفعات جزئية', 'Card installment collections'),
            money(report['installment_card_collected']),
          ),
          _summaryLine(
            t('أرصدة فواتير غير مسواة', 'Outstanding installment balances'),
            money(report['installment_outstanding']),
          ),
          _summaryLine(
            t('مدفوعات إلكترونية غير مصنفة', 'Unclassified electronic'),
            money(paymentTotal('electronic')),
          ),
          _summaryDetail('الالتزامات', 'Liabilities', money(null), [
            notice(
              'دفتر الالتزامات غير مكتمل؛ لا يُفترض أن القيمة صفر.',
              'The liabilities ledger is incomplete; zero is not assumed.',
            ),
          ]),
          _summaryDetail(
            'صافي المبلغ المطلوب تسويته',
            'Net to Account For',
            money(null),
            [
              notice(
                'يحتاج إلى دفتر التزامات وتسويات مكتمل.',
                'Requires complete liabilities and settlement records.',
              ),
            ],
            emphasis: true,
          ),
        ],
        key: const ValueKey('sales-summary-report-panel'),
      );
      final analytics = _summaryPanel(t('التحليلات', 'Analytics'), [
        _summaryLine(
          t('عدد حركات الدفع', 'Total Transactions'),
          _countOrMissing(
            (report['cash_activity'] as Map?)?['transaction_count'],
          ),
        ),
        _summaryLine(
          t('عدد الفواتير', 'Total Invoices'),
          _countOrMissing(report['invoice_count']),
        ),
        _summaryLine(
          t('متوسط الفاتورة', 'Average Check'),
          money(report['average_invoice']),
        ),
        _summaryLine(
          t('عدد العملاء', 'Total Customers'),
          report['customer_count'] == null
              ? t('غير مسجل', 'Not recorded')
              : '${report['customer_count']}',
        ),
        _summaryDetail(
          'المبيعات حسب الخدمة والمنتج',
          'Sales by Product and Service',
          '',
          [
            itemizedSalesMixPanel(),
            table(
              List<Map<String, dynamic>>.from(report['product_mix'] ?? []),
              [
                ('service_name', 'الخدمة / المنتج', 'Service / product'),
                ('invoices', 'العدد', 'Count'),
                ('total', 'EGP', 'EGP'),
              ],
            ),
          ],
        ),
        _summaryDetail(
          'المدفوعات حسب الوسيلة والحالة',
          'Payments by Method and Status',
          '',
          [paymentTable(null)],
        ),
        _summaryDetail('تفصيل الخصومات', 'Discount Details', '', [
          table(
            rows('invoices')
                .where(
                  (invoice) =>
                      ((invoice['discount'] as num?) ?? 0) > 0 ||
                      ((invoice['loyalty_points_redeemed'] as num?) ?? 0) > 0,
                )
                .map(
                  (invoice) => {
                    ...invoice,
                    'discount_type': t(
                      'خصم مسجل؛ النوع غير محفوظ',
                      'Recorded discount; type not stored',
                    ),
                  },
                )
                .toList(),
            [
              ('invoice_id', 'الفاتورة', 'Invoice'),
              ('discount_type', 'نوع الخصم', 'Discount type'),
              ('manual_discount', 'الخصم اليدوي', 'Manual discount'),
              ('loyalty_points_redeemed', 'النقاط', 'Points'),
              ('loyalty_discount_payable', 'خصم الولاء EGP', 'Loyalty EGP'),
            ],
          ),
        ]),
        _summaryDetail('تسويات الكاشير', 'Cashier Settlements', '', [
          table(rows('shifts'), [
            ('status', 'الحالة', 'Status'),
            ('cash_tendered_total', 'نقد مستلم مسجل', 'Cash received recorded'),
            (
              'cash_collected_tender_total',
              'صافي النقد المفصل',
              'Net cash reconciled',
            ),
            ('change_given_total', 'باقي مسجل', 'Change recorded'),
            (
              'cash_tender_missing_records',
              'إيصالات بلا تفاصيل نقد',
              'Cash details missing',
            ),
            ('expected_cash', 'المتوقع', 'Expected'),
            ('actual_cash', 'الفعلي', 'Actual'),
            ('difference', 'الفرق', 'Difference'),
          ]),
        ]),
      ], key: const ValueKey('sales-summary-analytics-panel'));

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _summaryReportTabs(),
          Container(
            color: adminRoyal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  t('ملخص المبيعات', 'Sales Summary'),
                  key: const ValueKey('sales-summary-title'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  currentPeriod,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
          ),
          _summaryToolbar(constraints.maxWidth),
          if (filters) _summaryFilterFields(),
          if (report['filter_notice_required'] == true)
            notice(
              'يعرض الفلتر الفواتير التي شارك فيها الموظف أو تضمنت الخدمة؛ الإجماليات ليست مبيعات بند واحد أو كشف راتب.',
              'Filters show invoices involving the employee or service; totals are not single-line sales or a payslip.',
            ),
          const SizedBox(height: 8),
          _summaryChart(),
          const SizedBox(height: 10),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              textDirection: TextDirection.ltr,
              children: [
                Expanded(flex: 6, child: summaryPanel),
                const SizedBox(width: 10),
                Expanded(flex: 4, child: analytics),
              ],
            )
          else ...[
            summaryPanel,
            const SizedBox(height: 10),
            analytics,
          ],
          if (data?['role'] == 'owner' && data?['financial'] == true) ...[
            const SizedBox(height: 10),
            periodComparison(),
          ],
        ],
      );
    },
  );

  Widget table(
    List<Map<String, dynamic>> list,
    List<(String, String, String)> columns,
  ) {
    if (list.isEmpty) {
      return notice(
        'لا توجد سجلات مطابقة في النطاق المصرح به.',
        'No matching records in the authorized scope.',
      );
    }
    return AdminRecordsTable(
      records: list,
      columns: columns,
      arabic: language == 'ar',
    );
  }

  Widget itemizedSalesMixPanel() {
    final mixValue = report['itemized_sales_mix'];
    if (mixValue is! Map || mixValue['kind'] == 'unavailable') {
      return notice(
        'تفصيل البنود غير متاح الآن؛ بقي ملخص الفواتير كما هو.',
        'Item detail is unavailable right now; the invoice summary remains available.',
      );
    }
    final mix = Map<String, dynamic>.from(mixValue);
    final items = List<Map<String, dynamic>>.from(mix['items'] ?? const [])
        .map((item) {
          final basis = item['source_basis'];
          return {
            ...item,
            'item_name': language == 'ar'
                ? item['item_name'] ?? item['item_name_en']
                : item['item_name_en'] ?? item['item_name'],
            'source_basis': basis == 'cashier_snapshot'
                ? t('لقطة الكاشير المعتمدة', 'Immutable cashier snapshot')
                : basis == 'cashier_full_refund_line_value_unallocated'
                ? t(
                    'استرداد كامل؛ القيمة غير موزعة على البنود',
                    'Full invoice refund; line value unallocated',
                  )
                : t(
                    'سطر قديم قبل خصم الفاتورة',
                    'Legacy line before invoice discount',
                  ),
            'item_type': switch (item['item_type']) {
              'product' => t('منتج', 'Product'),
              'service' => t('خدمة', 'Service'),
              _ => t('غير مصنف', 'Unclassified'),
            },
          };
        })
        .toList();
    final unitemizedCount = mix['unitemized_invoice_count'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            Text(
              '${t('الفواتير المفصلة', 'Itemized invoices')}: ${mix['itemized_invoice_count'] ?? 0}',
            ),
            Text(
              '${t('صافي البنود المسعّرة', 'Itemized net value')}: ${money(mix['itemized_net_invoice_value'])}',
            ),
          ],
        ),
        if (unitemizedCount is num && unitemizedCount > 0) ...[
          const SizedBox(height: 8),
          notice(
            'توجد $unitemizedCount فاتورة قديمة بقيمة ${money(mix['unitemized_net_invoice_value'])} لا يمكن توزيع خصمها بأمان على البنود. تظهر أسطرها القديمة قبل الخصم فقط.',
            '$unitemizedCount legacy invoices (${money(mix['unitemized_net_invoice_value'])}) have no safe line-level discount allocation. Their stored lines are shown before invoice-level discounts only.',
          ),
        ],
        const SizedBox(height: 6),
        table(items, [
          ('item_name', 'الصنف', 'Item'),
          ('source_basis', 'مصدر التفصيل', 'Detail basis'),
          ('item_type', 'النوع', 'Type'),
          ('invoice_count', 'الفواتير', 'Invoices'),
          ('quantity_sold', 'الكمية', 'Qty sold'),
          ('quantity_refunded', 'مرتجع', 'Returned'),
          ('quantity_credited', 'تسوية خدمة', 'Service credits'),
          ('quantity_net', 'الصافي', 'Net qty'),
          ('discounts', 'الخصم', 'Discount'),
          ('refunds', 'الاسترداد', 'Refund'),
          ('unpaid_credits', 'تسوية غير مدفوعة', 'Unpaid credit'),
          ('net_invoice_value', 'صافي الفاتورة EGP', 'Net invoice EGP'),
        ]),
      ],
    );
  }

  Widget reports() {
    if (tab == 'summary') {
      if (data?['financial'] != true) {
        return Column(
          children: [
            _summaryReportTabs(),
            notice(
              'التقارير المالية غير مصرح بها لهذا الحساب.',
              'Financial reports are not authorized for this account.',
            ),
          ],
        );
      }
      return salesSummaryPage();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final x in adminReportTabs)
              TextButton.icon(
                key: ValueKey('report-${x.$1}'),
                style: TextButton.styleFrom(
                  backgroundColor: tab == x.$1 ? adminAccent : Colors.white,
                  foregroundColor: tab == x.$1 ? adminNavy : Colors.blueGrey,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  shape: const RoundedRectangleBorder(),
                ),
                onPressed: () => setState(() => tab = x.$1),
                icon: const Icon(Icons.description_outlined, size: 18),
                label: Text(t(x.$2, x.$3)),
              ),
          ],
        ),
        band(
          t('التقارير', 'Reports'),
          trailing: Theme(
            data: Theme.of(context).copyWith(
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xffeef1f5),
                  foregroundColor: adminRoyal,
                ),
              ),
            ),
            child: period(),
          ),
        ),
        filterBar(),
        if (report['filter_notice_required'] == true)
          notice(
            'يعرض الفلتر الفواتير التي شارك فيها الموظف أو تضمنت الخدمة؛ الإجماليات ليست مبيعات بند واحد أو كشف راتب.',
            'Filters show invoices involving the employee or service; totals are not single-line sales or a payslip.',
          ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final a in widget.actions.where((a) => a.section == 'reports'))
              OutlinedButton.icon(
                onPressed: a.onTap,
                icon: Icon(a.icon),
                label: Text(t(a.ar, a.en)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (data?['financial'] != true)
          notice(
            'التقارير المالية غير مصرح بها لهذا الحساب.',
            'Financial reports are not authorized for this account.',
          )
        else
          switch (tab) {
            'summary' => Column(
              children: [
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => setState(() => expanded = !expanded),
                    child: Text(
                      expanded
                          ? t('إغلاق الكل', 'Collapse all')
                          : t('توسيع الكل', 'Expand all'),
                    ),
                  ),
                ),
                ownerSalesChart(),
                const SizedBox(height: 20),
                summary(),
              ],
            ),
            'operations' => panel(
              t('التشغيل والحجوزات', 'Operations & bookings'),
              table(rows('bookings'), [
                ('id', 'الحجز', 'Booking'),
                ('service_name', 'الخدمة', 'Service'),
                ('booking_date', 'التاريخ', 'Date'),
                ('status', 'الحالة', 'Status'),
              ]),
            ),
            'hourly' => panel(
              t(
                'قيمة الفواتير حسب ساعة الإصدار · الزيارات المكتملة حسب وقت انتهاء الخدمة الموثق',
                'Invoice value by issue hour · completed visits by verified service end time',
              ),
              Column(
                children: [
                  ownerSalesChart(),
                  table(
                    List<Map<String, dynamic>>.from(report['hourly'] ?? []),
                    [
                      ('hour', 'ساعة القاهرة', 'Cairo hour'),
                      (
                        'completed_service_visits',
                        'زيارات مكتملة موثقة',
                        'Verified completed visits',
                      ),
                      (
                        'net_billed',
                        'قيمة الفواتير النشطة',
                        'Active invoice value',
                      ),
                      (
                        'refunded_invoice_value',
                        'فواتير مستردة',
                        'Refunded invoice value',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            'mix' => panel(
              t('مزيج المبيعات', 'Product Mix'),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  itemizedSalesMixPanel(),
                  const SizedBox(height: 14),
                  notice(
                    'ملخص الفواتير القديم يجمع الفاتورة كوحدة واحدة ولا يوزعها على بنودها.',
                    'The legacy invoice summary groups each invoice as one container and does not allocate it across its lines.',
                  ),
                  table(
                    List<Map<String, dynamic>>.from(
                      report['product_mix'] ?? [],
                    ),
                    [
                      ('service_name', 'الخدمة / المنتج', 'Service / product'),
                      ('sale_type', 'النوع', 'Type'),
                      ('invoices', 'الفواتير', 'Invoices'),
                      ('total', 'EGP', 'EGP'),
                    ],
                  ),
                ],
              ),
            ),
            'history' => panel(
              t('سجل الطلبات والفواتير', 'Order & invoice history'),
              table(rows('invoices'), [
                ('invoice_id', 'الفاتورة', 'Invoice'),
                ('service_name', 'الخدمة', 'Service'),
                ('issued_at', 'الإصدار', 'Issued'),
                ('status', 'الحالة', 'Status'),
                ('total', 'EGP', 'EGP'),
              ]),
            ),
            'payments' => panel(
              t('ملخص المدفوعات', 'Payment Summary'),
              paymentTable(null),
            ),
            _ => Column(
              children: [
                analyticsPanel(),
                panel(
                  t(
                    'مصروفات الفرع والفترة — مستقلة عن تصفية الخدمة والدفع',
                    'Branch/window expenses — independent of service/payment filters',
                  ),
                  table(
                    List<Map<String, dynamic>>.from(
                      (data?['extra'] as Map?)?['expenses'] ?? [],
                    ),
                    [
                      ('category', 'الفئة', 'Category'),
                      ('expense_date', 'التاريخ', 'Date'),
                      (
                        'amount',
                        'قيمة التحصيل/الاسترداد الصافية',
                        'Net collected/refunded',
                      ),
                    ],
                  ),
                ),
                notice(
                  'الربح والرواتب والالتزامات تحتاج دفاتر مكتملة ومعتمدة؛ لا يتم احتساب أرقام افتراضية.',
                  'Profit, payroll and liabilities require complete approved ledgers; no assumed figures are calculated.',
                ),
              ],
            ),
          },
      ],
    );
  }

  Widget module() {
    final extra = data?['extra'] as Map? ?? {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        band(
          t(
            adminSections.firstWhere((s) => s.$1 == section).$2,
            adminSections.firstWhere((s) => s.$1 == section).$3,
          ),
        ),
        const SizedBox(height: 18),
        _sectionActions(),
        const SizedBox(height: 18),
        switch (section) {
          'cashier' => panel(
            t('نقطة البيع والتحصيل', 'Point of sale & collections'),
            Text(
              t(
                'اختر نقطة البيع للزيارات المباشرة والحجوزات، أو افتح المستندات والورديات. تأكيد الدفع الفعلي مطلوب قبل اعتماد الفاتورة.',
                'Open POS for walk-in visits and bookings, or review invoices and shifts. Payment must be confirmed before an invoice is finalized.',
              ),
              style: const TextStyle(color: adminInk, height: 1.45),
            ),
          ),
          'intelligence' => panel(
            t('التحليل المبني على الأدلة', 'Evidence-based analysis'),
            Text(
              t(
                'تعرض Sabiha AI مؤشرات مستخرجة من سجلات الفرع وتوضح البيانات الناقصة. لا تُنشأ أرباح أو توقعات افتراضية ولا تُتخذ قرارات آلية.',
                'Sabiha AI presents metrics from branch records and identifies missing data. It does not invent profit or forecasts, or make automated decisions.',
              ),
              style: const TextStyle(color: adminInk, height: 1.45),
            ),
          ),
          'promotions' => panel(
            t('الأسعار والعروض والولاء', 'Pricing, offers & loyalty'),
            Text(
              t(
                'تُراجع أهلية الخدمات والكوبونات والولاء على الخادم عند الحجز أو التحصيل. إعداد السياسة لا يعني تفعيل الصرف إذا كانت دورة الصرف غير متاحة.',
                'Service, coupon and loyalty eligibility is checked by the server at booking or checkout. Saving a policy does not activate reward spending when the issuance flow is unavailable.',
              ),
              style: const TextStyle(color: adminInk, height: 1.45),
            ),
          ),
          'products' => panel(
            t('كتالوج الفروع', 'Branch catalog'),
            table(rows('catalog'), [
              ('name', 'الاسم', 'Name'),
              ('item_type', 'النوع', 'Type'),
              ('price', 'السعر EGP', 'Price EGP'),
              ('duration_minutes', 'دقيقة', 'Minutes'),
              ('is_active', 'نشط', 'Active'),
            ]),
          ),
          'inventory' => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              panel(
                t('المخزون المسجل', 'Recorded Inventory'),
                table(
                  rows('catalog')
                      .where((c) => c['item_type'] == 'product')
                      .toList(),
                  [
                    ('name', 'المنتج', 'Product'),
                    ('stock_quantity', 'الكمية', 'Quantity'),
                    ('price', 'EGP', 'EGP'),
                    ('is_active', 'نشط', 'Active'),
                  ],
                ),
              ),
              if (data?['role'] == 'owner' || data?['role'] == 'manager')
                InventoryPurchasingPanel(
                  client: widget.client,
                  branchId: branch,
                  onStockChanged: load,
                  onBranchSelected: (v) {
                    setState(() => branch = v);
                    load();
                  },
                ),
            ],
          ),
          'employees' => Column(
            children: [
              panel(
                t(
                  'الموظفون حسب صلاحية الفروع',
                  'Authorized Employee Directory',
                ),
                table(rows('staff'), [
                  ('full_name', 'الاسم', 'Name'),
                  ('role', 'الدور', 'Role'),
                  ('is_active', 'نشط', 'Active'),
                ]),
              ),
              if (data?['role'] == 'owner')
                panel(
                  t('أرصدة السلف المسجلة', 'Recorded Worker Advances'),
                  table(
                    List<Map<String, dynamic>>.from(
                      extra['worker_advances'] ?? [],
                    ),
                    [
                      ('name', 'الاسم', 'Name'),
                      (
                        'advance_balance',
                        'رصيد السلفة EGP',
                        'Advance balance EGP',
                      ),
                    ],
                  ),
                ),
              notice(
                'تفاصيل الراتب والعمولات والحضور والسلف المعتمدة متاحة في تبويب الحضور والرواتب، بينما يعرض هذا الجدول أرصدة السلف القديمة المسجلة منفصلة.',
                'Salary, commission, attendance and recorded advances are managed in the Attendance & Payroll tab. This table shows the separate legacy advance balance.',
              ),
            ],
          ),
          'schedules' => Column(
            children: [
              panel(
                t('الجداول والحجوزات', 'Schedules & Bookings'),
                table(rows('bookings'), [
                  ('service_name', 'الخدمة', 'Service'),
                  ('booking_date', 'التاريخ', 'Date'),
                  ('booking_time', 'الوقت', 'Time'),
                  ('status', 'الحالة', 'Status'),
                ]),
              ),
              if (data?['role'] == 'owner')
                OwnerResourceMaintenancePanel(
                  key: ValueKey('resource-maintenance-$branch'),
                  client: widget.client,
                  branchId: branch,
                ),
            ],
          ),
          'crm' => Column(
            children: [
              panel(
                t('عملاء الفروع المصرح بها', 'Authorized Branch Customers'),
                table(rows('customers'), [
                  ('full_name', 'الاسم', 'Name'),
                  ('phone', 'الهاتف', 'Phone'),
                ]),
              ),
              panel(
                t('العروض المسجلة', 'Recorded Offers'),
                table(List<Map<String, dynamic>>.from(extra['offers'] ?? []), [
                  ('name', 'العرض', 'Offer'),
                  ('offer_type', 'النوع', 'Type'),
                  ('is_active', 'نشط', 'Active'),
                ]),
              ),
            ],
          ),
          'establishment' => panel(
            t('الفروع والمنشآت', 'Establishments'),
            table(rows('branches'), [
              ('name_ar', 'الاسم العربي', 'Arabic name'),
              ('name_en', 'الاسم الإنجليزي', 'English name'),
              ('address_ar', 'العنوان', 'Address'),
              ('currency', 'العملة', 'Currency'),
              ('is_active', 'نشط', 'Active'),
            ]),
          ),
          'security' => panel(
            t('الأمان والصلاحيات', 'Security & Access'),
            Column(
              children: [
                kv(
                  t('الدور الفعلي من الخادم', 'Live server role'),
                  '${data?['role']}',
                ),
                kv(
                  t('الوصول المالي', 'Financial access'),
                  '${data?['financial']}',
                ),
                notice(
                  'تُراجع هوية الموظف وحالته وعضوية الفرع في قاعدة البيانات عند كل طلب. حساب الموظف يعرض المهام المعينة؛ الكاشير يعرض تحصيل وردياته فقط.',
                  'The database checks live staff identity, activation and branch membership on every request. Employees see assigned tasks; cashiers see their own shift collections.',
                ),
              ],
            ),
          ),
          _ => panel(
            t('إعدادات المنشأة', 'Business Settings'),
            Column(
              children: [
                kv(t('العملة', 'Currency'), 'EGP'),
                kv(
                  t('التوقيت المحاسبي', 'Accounting time zone'),
                  'Africa/Cairo',
                ),
                kv(
                  t('لغة العرض', 'Display language'),
                  language == 'ar' ? 'العربية' : 'English',
                ),
                notice(
                  'الضرائب تؤخذ من بيانات الفاتورة المعتمدة. لا يتم افتراض نسبة ضريبة عند غياب السجل. إرسال التقارير بالبريد يحتاج إعداد الخدمة.',
                  'Taxes use approved invoice records. No tax rate is assumed when missing. Report email delivery requires service configuration.',
                ),
              ],
            ),
          ),
        },
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final compactDesktop = MediaQuery.sizeOf(context).width >= 1000;
    final theme = sabihaAdminTheme(compactDesktop: compactDesktop);
    return Localizations.override(
      context: context,
      locale: Locale(language ?? 'en'),
      child: Directionality(
        textDirection: language == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Theme(
          data: theme,
          child: Scaffold(
            drawer: Drawer(
              child: SafeArea(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    DrawerHeader(
                      decoration: const BoxDecoration(color: adminNavy),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Text(
                          t('إدارة Sabiha Hub', 'Sabiha Hub Management'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    for (final group in adminNavigationGroups) ...[
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          16,
                          12,
                          16,
                          4,
                        ),
                        child: Text(
                          language == 'ar' ? group.$1 : group.$2,
                          style: const TextStyle(
                            color: adminRoyal,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      for (final id in group.$3)
                        Builder(
                          builder: (context) {
                            final s = adminSections.firstWhere(
                              (item) => item.$1 == id,
                            );
                            return ListTile(
                              key: ValueKey('admin-drawer-${s.$1}'),
                              dense: true,
                              minLeadingWidth: 32,
                              selected: section == s.$1,
                              selectedTileColor: const Color(0xFFE8EEF5),
                              leading: Icon(
                                s.$4,
                                color: section == s.$1 ? adminRoyal : adminInk,
                              ),
                              title: Text(
                                t(s.$2, s.$3),
                                style: TextStyle(
                                  color: section == s.$1
                                      ? adminRoyal
                                      : adminInk,
                                  fontWeight: section == s.$1
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                              onTap: () {
                                setState(() => section = s.$1);
                                Navigator.of(context).pop();
                              },
                            );
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ),
            body: SafeArea(
              child: Column(
                children: [
                  header(),
                  if (busy) const LinearProgressIndicator(),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final desktop = constraints.maxWidth >= 1000;
                        final content = Column(
                          children: [
                            breadcrumbs(),
                            Expanded(
                              child: error != null
                                  ? Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            t(
                                              'تعذر تحميل البيانات. تحقق من الاتصال والصلاحيات.',
                                              'Could not load data. Check connection and permissions.',
                                            ),
                                          ),
                                          TextButton(
                                            onPressed: load,
                                            child: Text(
                                              t('إعادة المحاولة', 'Retry'),
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  : data == null
                                  ? const SizedBox()
                                  : SingleChildScrollView(
                                      child: Align(
                                        alignment: Alignment.topCenter,
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 1680,
                                          ),
                                          child: Padding(
                                            padding: EdgeInsets.all(
                                              desktop ? 16 : 12,
                                            ),
                                            child: section == 'overview'
                                                ? overview()
                                                : section == 'reports'
                                                ? reports()
                                                : module(),
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                          ],
                        );
                        return content;
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AdminRecordsTable extends StatefulWidget {
  const AdminRecordsTable({
    super.key,
    required this.records,
    required this.columns,
    required this.arabic,
  });

  final List<Map<String, dynamic>> records;
  final List<(String, String, String)> columns;
  final bool arabic;

  @override
  State<AdminRecordsTable> createState() => _AdminRecordsTableState();
}

class _AdminRecordsTableState extends State<AdminRecordsTable> {
  final search = TextEditingController();
  String? sortColumn;
  bool ascending = true;
  int page = 0;
  static const pageSize = 10;

  String t(String ar, String en) => widget.arabic ? ar : en;

  String value(Map<String, dynamic> row, String key) =>
      (key == 'invoice_id' ? row['invoice_number'] ?? row[key] : row[key])
          ?.toString() ??
      '—';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needle = search.text.trim().toLowerCase();
    final rows = widget.records.where((row) {
      return needle.isEmpty ||
          widget.columns.any(
            (column) => value(row, column.$1).toLowerCase().contains(needle),
          );
    }).toList();
    if (sortColumn != null) {
      rows.sort((a, b) {
        final av = a[sortColumn!], bv = b[sortColumn!];
        final comparison = av is num && bv is num
            ? av.compareTo(bv)
            : value(
                a,
                sortColumn!,
              ).toLowerCase().compareTo(value(b, sortColumn!).toLowerCase());
        return ascending ? comparison : -comparison;
      });
    }
    final pageCount = (rows.length / pageSize).ceil();
    if (pageCount == 0) page = 0;
    if (pageCount > 0 && page >= pageCount) page = pageCount - 1;
    final visible = rows.skip(page * pageSize).take(pageSize).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 12, end: 12, top: 8),
          child: SizedBox(
            width: 360,
            child: TextField(
              controller: search,
              onChanged: (_) => setState(() => page = 0),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 20),
                hintText: t('بحث في السجلات', 'Search records'),
                suffixIcon: search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: t('مسح البحث', 'Clear search'),
                        onPressed: () => setState(() {
                          search.clear();
                          page = 0;
                        }),
                        icon: const Icon(Icons.close, size: 18),
                      ),
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowColor: WidgetStateProperty.all(const Color(0xffeaf0f5)),
            headingRowHeight: 44,
            dataRowMinHeight: 42,
            dataRowMaxHeight: 56,
            horizontalMargin: 12,
            columnSpacing: 20,
            sortColumnIndex: sortColumn == null
                ? null
                : widget.columns.indexWhere(
                    (column) => column.$1 == sortColumn,
                  ),
            sortAscending: ascending,
            columns: [
              for (final column in widget.columns)
                DataColumn(
                  onSort: (_, ascendingNow) => setState(() {
                    sortColumn = column.$1;
                    ascending = ascendingNow;
                    page = 0;
                  }),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        t(column.$2, column.$3),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      if (sortColumn == column.$1) ...[
                        const SizedBox(width: 4),
                        Icon(
                          ascending ? Icons.arrow_upward : Icons.arrow_downward,
                          size: 14,
                        ),
                      ],
                    ],
                  ),
                ),
            ],
            rows: [
              for (final row in visible)
                DataRow(
                  cells: [
                    for (final column in widget.columns)
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: SelectableText(
                            value(row, column.$1),
                            maxLines: 3,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              t('لا توجد نتائج مطابقة للبحث.', 'No matching records.'),
              textAlign: TextAlign.center,
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                t(
                  'السجلات ${rows.isEmpty ? 0 : page * pageSize + 1}–${(page * pageSize + visible.length)} من ${rows.length}',
                  'Rows ${rows.isEmpty ? 0 : page * pageSize + 1}–${page * pageSize + visible.length} of ${rows.length}',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              IconButton(
                tooltip: t('السابق', 'Previous page'),
                onPressed: page > 0 ? () => setState(() => page--) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: t('التالي', 'Next page'),
                onPressed: page + 1 < pageCount
                    ? () => setState(() => page++)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Owner sales chart. Its series come from the owner-only branch report and
/// Cairo-bucketed admin report; payment rows are never used as invoice sales.
class AdminTrendChart extends StatefulWidget {
  final List<Map<String, dynamic>> payments;
  final bool arabic, compact, barChart, salesDataAvailable;
  final List<Map<String, dynamic>>? dailySales, previousDailySales;
  final List<Map<String, dynamic>> hourlySales, previousHourlySales;
  final String? fromDate, toDateExclusive;
  final String? previousFromDate, previousToDateExclusive;
  final VoidCallback? onCompareRequested;
  const AdminTrendChart({
    super.key,
    required this.payments,
    required this.arabic,
    this.compact = false,
    this.barChart = false,
    this.dailySales,
    this.hourlySales = const [],
    this.previousDailySales,
    this.previousHourlySales = const [],
    this.salesDataAvailable = false,
    this.fromDate,
    this.toDateExclusive,
    this.previousFromDate,
    this.previousToDateExclusive,
    this.onCompareRequested,
  });
  @override
  State<AdminTrendChart> createState() => _AdminTrendChartState();
}

class _SalesPoint {
  const _SalesPoint(this.label, this.amount);
  final String label;
  final double amount;
}

List<_SalesPoint> _salesPoints({
  required String granularity,
  required List<Map<String, dynamic>> daily,
  required List<Map<String, dynamic>> hourly,
  String? fromDate,
  String? toDateExclusive,
}) {
  if (granularity == 'hour') {
    final values = List<double>.filled(24, 0);
    for (final row in hourly) {
      final hour = row['hour'];
      final amount = row['net_billed'];
      if (hour is int && hour >= 0 && hour < 24 && amount is num) {
        values[hour] = amount.toDouble();
      }
    }
    return [
      for (var h = 0; h < 24; h++)
        _SalesPoint('${h.toString().padLeft(2, '0')}:00', values[h]),
    ];
  }
  final dailyMap = <String, double>{};
  for (final row in daily) {
    final key = '${row['day']}';
    final amount = row['sales'];
    if (DateTime.tryParse(key) != null && amount is num) {
      dailyMap[key] = amount.toDouble();
    }
  }
  final from = DateTime.tryParse(fromDate ?? '');
  final to = DateTime.tryParse(toDateExclusive ?? '');
  if (from == null || to == null || !to.isAfter(from)) return const [];
  final grouped = <String, double>{};
  for (
    var date = from;
    date.isBefore(to);
    date = date.add(const Duration(days: 1))
  ) {
    final bucket = switch (granularity) {
      'week' => date.subtract(Duration(days: date.weekday - 1)),
      'month' => DateTime(date.year, date.month),
      'year' => DateTime(date.year),
      _ => date,
    };
    final key =
        '${bucket.year.toString().padLeft(4, '0')}-${bucket.month.toString().padLeft(2, '0')}-${bucket.day.toString().padLeft(2, '0')}';
    grouped.update(
      key,
      (value) =>
          value +
          (dailyMap['${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'] ??
              0),
      ifAbsent: () =>
          dailyMap['${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'] ??
          0,
    );
  }
  return [
    for (final entry in grouped.entries)
      _SalesPoint(
        granularity == 'year'
            ? entry.key.substring(0, 4)
            : granularity == 'month'
            ? entry.key.substring(0, 7)
            : entry.key.substring(5),
        entry.value,
      ),
  ];
}

class _AdminTrendChartState extends State<AdminTrendChart> {
  int? selected;
  late bool bars;
  bool compare = false;
  String granularity = 'day';

  @override
  void initState() {
    super.initState();
    bars = widget.barChart;
  }

  @override
  Widget build(BuildContext context) {
    final salesMode = widget.fromDate != null && widget.toDateExclusive != null;
    if (!salesMode) return _legacyPaymentChart();
    final primary = _salesPoints(
      granularity: granularity,
      daily: widget.dailySales ?? const [],
      hourly: widget.hourlySales,
      fromDate: widget.fromDate,
      toDateExclusive: widget.toDateExclusive,
    );
    final previous = compare && widget.previousDailySales != null
        ? _salesPoints(
            granularity: granularity,
            daily: widget.previousDailySales!,
            hourly: widget.previousHourlySales,
            fromDate: widget.previousFromDate,
            toDateExclusive: widget.previousToDateExclusive,
          )
        : const <_SalesPoint>[];
    final height = widget.compact ? 158.0 : 252.0;
    final available = widget.salesDataAvailable;
    final hasSales =
        primary.any((point) => point.amount != 0) ||
        previous.any((point) => point.amount != 0);
    final chartValues = primary.map((point) => point.amount).toList();
    final previousValues = previous.map((point) => point.amount).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              widget.arabic
                  ? 'قيمة الفواتير النشطة · EGP'
                  : 'Active invoice sales · EGP',
              style: const TextStyle(
                color: adminInk,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                DropdownButton<String>(
                  key: const ValueKey('sales-chart-granularity'),
                  value: granularity,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items:
                      [
                            ('hour', 'بالساعة', 'Hourly'),
                            ('day', 'يومي', 'Daily'),
                            ('week', 'أسبوعي', 'Weekly'),
                            ('month', 'شهري', 'Monthly'),
                            ('year', 'سنوي', 'Yearly'),
                          ]
                          .map(
                            (item) => DropdownMenuItem(
                              value: item.$1,
                              child: Text(
                                widget.arabic ? item.$2 : item.$3,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          )
                          .toList(),
                  onChanged: (value) => setState(() {
                    granularity = value ?? 'day';
                    selected = null;
                  }),
                ),
                IconButton(
                  key: ValueKey('sales-chart-type-${bars ? 'bars' : 'line'}'),
                  tooltip: widget.arabic
                      ? 'تبديل نوع الرسم'
                      : 'Change chart type',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  onPressed: () => setState(() => bars = !bars),
                  icon: Icon(
                    bars ? Icons.show_chart : Icons.bar_chart,
                    color: adminRoyal,
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('sales-chart-compare'),
                  onPressed: () {
                    if (!compare && widget.previousDailySales == null) {
                      widget.onCompareRequested?.call();
                    }
                    setState(() => compare = !compare);
                  },
                  style: TextButton.styleFrom(
                    minimumSize: const Size(40, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: Icon(
                    compare
                        ? Icons.compare_arrows
                        : Icons.compare_arrows_outlined,
                    size: 15,
                    color: compare ? adminNavy : adminRoyal,
                  ),
                  label: Text(
                    widget.arabic ? 'مقارنة' : 'Compare',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ],
        ),
        if (!available)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              widget.dailySales != null
                  ? (widget.arabic
                        ? 'أزل فلاتر الموظف والخدمة والدفع لعرض الرسم الإجمالي للفرع.'
                        : 'Clear employee, service and payment filters to show the branch-wide chart.')
                  : (widget.arabic
                        ? 'تعذر تحميل سلسلة المبيعات المصرح بها.'
                        : 'The authorized sales series could not be loaded.'),
              style: const TextStyle(color: Colors.blueGrey, fontSize: 11),
            ),
          )
        else ...[
          SizedBox(
            height: height,
            child: GestureDetector(
              onTapDown: (details) => _selectPoint(
                details.localPosition.dx,
                context,
                primary.length,
              ),
              onPanUpdate: (details) => _selectPoint(
                details.localPosition.dx,
                context,
                primary.length,
              ),
              child: MouseRegion(
                onHover: (event) => _selectPoint(
                  event.localPosition.dx,
                  context,
                  primary.length,
                ),
                child: CustomPaint(
                  key: const ValueKey('admin-trend-painter'),
                  size: Size.infinite,
                  painter: _TrendPainter(
                    chartValues,
                    selected,
                    labels: [for (final point in primary) point.label],
                    secondary: previousValues,
                    bars: bars,
                    compact: widget.compact,
                  ),
                ),
              ),
            ),
          ),
          if (!hasSales)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  widget.arabic
                      ? 'لا توجد مبيعات خلال الفترة المحددة'
                      : 'No sales during the selected period',
                  style: const TextStyle(color: Colors.blueGrey, fontSize: 11),
                ),
              ),
            )
          else if (selected != null && primary.isNotEmpty)
            Text(
              '${primary[selected!.clamp(0, primary.length - 1)].label}: ${primary[selected!.clamp(0, primary.length - 1)].amount.toStringAsFixed(2)} EGP'
              '${previous.isNotEmpty ? ' · ${widget.arabic ? 'السابقة' : 'Prior'}: ${previous[(selected! * previous.length / primary.length).floor().clamp(0, previous.length - 1)].amount.toStringAsFixed(2)} EGP' : ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: adminRoyal,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            )
          else
            Text(
              widget.arabic
                  ? 'مرر المؤشر أو المس الرسم لعرض القيمة'
                  : 'Hover or tap the chart for values',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.blueGrey, fontSize: 10),
            ),
          if (compare && widget.previousDailySales == null)
            Text(
              widget.arabic
                  ? 'جارٍ تحميل الفترة السابقة…'
                  : 'Loading previous period…',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.blueGrey, fontSize: 10),
            ),
          if (compare && previous.isNotEmpty)
            Text(
              widget.arabic
                  ? 'الأزرق: الفترة الحالية · الفضي: الفترة السابقة'
                  : 'Blue: current period · silver: previous period',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.blueGrey, fontSize: 10),
            ),
        ],
      ],
    );
  }

  void _selectPoint(double x, BuildContext context, int count) {
    if (count <= 0) return;
    final width = context.size?.width ?? 0;
    final plotWidth = width - (widget.compact ? 50 : 58);
    if (plotWidth <= 0) return;
    final index = ((x - (widget.compact ? 38 : 42)) / plotWidth * (count - 1))
        .round()
        .clamp(0, count - 1);
    if (selected != index) setState(() => selected = index);
  }

  Widget _legacyPaymentChart() {
    final values = List<double>.filled(24, 0);
    var count = 0;
    for (final payment in widget.payments) {
      final hour = payment['cairo_hour'];
      final amount = payment['amount'];
      if (hour is! int || hour < 0 || hour > 23 || amount is! num) continue;
      values[hour] +=
          (payment['event_type'] == 'sale' ? 1 : -1) * amount.toDouble();
      count++;
    }
    return Column(
      children: [
        Text(
          widget.arabic
              ? 'حركة المدفوعات · القاهرة'
              : 'Payment activity · Cairo',
          style: const TextStyle(color: Colors.blueGrey, fontSize: 11),
        ),
        SizedBox(
          height: widget.compact ? 112 : 230,
          child: count == 0
              ? Center(
                  child: Text(
                    widget.arabic
                        ? 'لا توجد حركات دفع مسجلة في الفترة المحددة.'
                        : 'No payment events recorded for this period.',
                    style: const TextStyle(
                      color: Colors.blueGrey,
                      fontSize: 12,
                    ),
                  ),
                )
              : CustomPaint(
                  key: const ValueKey('admin-trend-painter'),
                  size: Size.infinite,
                  painter: _TrendPainter(
                    values,
                    selected,
                    labels: [for (var h = 0; h < 24; h++) '$h'],
                    bars: widget.barChart,
                    compact: widget.compact,
                  ),
                ),
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<double> values, secondary;
  final List<String> labels;
  final int? selected;
  final bool bars, compact;
  const _TrendPainter(
    this.values,
    this.selected, {
    required this.labels,
    this.secondary = const [],
    this.bars = false,
    this.compact = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || values.isEmpty) return;
    final left = compact ? 40.0 : 46.0;
    final right = 12.0;
    final top = 12.0;
    final bottom = compact ? 26.0 : 30.0;
    final plotWidth = math.max(1.0, size.width - left - right);
    final plotHeight = math.max(1.0, size.height - top - bottom);
    final all = [...values, ...secondary];
    final maxValue = all.fold<double>(0, math.max);
    final minValue = all.fold<double>(0, math.min);
    final span = math.max(1.0, maxValue - minValue);
    final grid = Paint()
      ..color = const Color(0xffdde3e7)
      ..strokeWidth = 1;
    void drawLabel(String text, Offset offset) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(color: Colors.blueGrey, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 64);
      painter.paint(canvas, offset);
    }

    double yFor(double value) =>
        top + plotHeight - ((value - minValue) / span) * plotHeight;
    for (var row = 0; row < 5; row++) {
      final y = top + plotHeight * row / 4;
      canvas.drawLine(Offset(left, y), Offset(size.width - right, y), grid);
      if (!compact || row == 0 || row == 4) {
        drawLabel(
          (maxValue - span * row / 4).toStringAsFixed(0),
          Offset(0, y - 5),
        );
      }
    }
    final count = values.length;
    final step = plotWidth / math.max(1, count);
    final zeroY = yFor(0);
    if (bars) {
      for (var i = 0; i < count; i++) {
        final groupWidth = step * .74;
        final seriesCount = secondary.isEmpty ? 1 : 2;
        final barWidth = math.max(1.0, groupWidth / (seriesCount + .25));
        final baseX = left + step * i + (step - groupWidth) / 2;
        void drawBar(double value, int slot, Color color) {
          final x1 = baseX + slot * barWidth;
          final rect = Rect.fromLTRB(
            x1,
            math.min(yFor(value), zeroY),
            x1 + barWidth * .9,
            math.max(yFor(value), zeroY),
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(1.5)),
            Paint()..color = selected == i && slot == 0 ? adminAccent : color,
          );
        }

        drawBar(values[i], 0, const Color(0xff3685a2));
        if (i < secondary.length) drawBar(secondary[i], 1, adminSilver);
      }
    } else {
      void drawLine(List<double> series, Color color, {bool primary = false}) {
        if (series.isEmpty) return;
        final path = Path();
        for (var i = 0; i < series.length; i++) {
          final x =
              left +
              (series.length == 1
                  ? plotWidth / 2
                  : plotWidth * i / (series.length - 1));
          final point = Offset(x, yFor(series[i]));
          if (i == 0) {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
          canvas.drawCircle(
            point,
            primary && selected == i ? 4.5 : 2.7,
            Paint()..color = primary && selected == i ? adminAccent : color,
          );
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
      }

      drawLine(secondary, adminSilver);
      drawLine(values, adminRoyal, primary: true);
    }
    final labelStep = math.max(1, (count / (compact ? 6 : 10)).ceil());
    for (var i = 0; i < count; i += labelStep) {
      final x =
          left + (count == 1 ? plotWidth / 2 : plotWidth * i / (count - 1));
      drawLabel(
        labels.length > i ? labels[i] : '$i',
        Offset(math.max(0, x - 18), size.height - bottom + 5),
      );
    }
    if (selected != null && selected! < values.length) {
      final x =
          left +
          (count == 1 ? plotWidth / 2 : plotWidth * selected! / (count - 1));
      canvas.drawLine(
        Offset(x, top),
        Offset(x, top + plotHeight),
        Paint()
          ..color = adminRoyal.withValues(alpha: .25)
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.values != values ||
      old.secondary != secondary ||
      old.selected != selected ||
      old.bars != bars ||
      old.labels != labels;
}
