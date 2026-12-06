import 'package:flutter/material.dart';

/// A presentation-only employee portal. The dashboard payload must come from
/// the authenticated, self-scoped database RPC; never pass owner aggregates or
/// another employee's record into this view.
class EmployeeDashboardView extends StatelessWidget {
  const EmployeeDashboardView({
    super.key,
    required this.data,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onProfile,
    required this.onNotifications,
    required this.onClockIn,
    required this.onClockOut,
    required this.onLogout,
    required this.onCashier,
    required this.onDiscountApprovalInfo,
    required this.onFulfillment,
    required this.onLanguageChanged,
    this.onBookingManagement,
  });

  final Map<String, dynamic>? data;
  final bool loading;
  final bool error;
  final Future<void> Function() onRefresh;
  final VoidCallback onProfile;
  final VoidCallback onNotifications;
  final VoidCallback onClockIn;
  final ValueChanged<String> onClockOut;
  final VoidCallback onLogout;
  final VoidCallback onCashier;
  final VoidCallback onDiscountApprovalInfo;
  final VoidCallback onFulfillment;
  final ValueChanged<String> onLanguageChanged;
  final VoidCallback? onBookingManagement;

  static const Color navy = Color(0xFF12345A);
  static const Color gold = Color(0xFFC6A45D);

  String _t(BuildContext context, String ar, String en) =>
      Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

  Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  List<Map<String, dynamic>> _list(dynamic value) => value is List
      ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
      : <Map<String, dynamic>>[];

  double? _finiteNumber(dynamic value) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    return parsed != null && parsed.isFinite ? parsed : null;
  }

  String _money(BuildContext context, dynamic value) {
    final amount = _finiteNumber(value);
    // Keep unavailable or malformed payroll values distinct from a genuine
    // zero. Values outside cent-safe double precision are not reliable money.
    if (amount == null || amount.abs() > 90071992547409.91) return '—';
    return '${amount.toStringAsFixed(2)} ${_t(context, 'ج.م', 'EGP')}';
  }

  String _dateTime(BuildContext context, dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    final local = parsed.toLocal();
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$d/$m/${local.year} $h:$min';
  }

  bool _shiftIsCurrent(Map<String, dynamic> shift) {
    final start = DateTime.tryParse(shift['starts_at']?.toString() ?? '');
    final end = DateTime.tryParse(shift['ends_at']?.toString() ?? '');
    final now = DateTime.now();
    return start != null &&
        end != null &&
        !now.isBefore(start.toLocal()) &&
        now.isBefore(end.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final root = data ?? const <String, dynamic>{};
    final profile = _map(root['profile']);
    final permissions = _map(profile['permissions']);
    final hr = _map(root['hr']);
    final work = _map(root['work_counts']);
    final commissions = _map(root['commissions']);
    final reviews = _map(root['reviews']);
    final bookings = _list(_map(root['tasks'])['bookings']);
    final orders = _list(_map(root['tasks'])['orders']);
    final attendance = _list(hr['attendance']);
    final openAttendance = attendance
        .where((row) => row['clock_out'] == null)
        .firstOrNull;
    final adjustments = _list(hr['adjustments_month']);
    final payroll = _list(hr['payroll']);
    final shifts = _list(hr['scheduled_shifts']);
    final name = (profile['full_name'] ?? '').toString().trim();
    final role = profile['role']?.toString() ?? 'employee';
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    final isManager = role == 'manager';

    if (loading && data == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(_t(context, 'لوحة الموظف', 'Employee dashboard')),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (error && data == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(_t(context, 'لوحة الموظف', 'Employee dashboard')),
        ),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _t(
                  context,
                  'تعذر تحميل بياناتك. حاول مرة أخرى.',
                  'Could not load your dashboard. Please try again.',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => onRefresh(),
                icon: const Icon(Icons.refresh),
                label: Text(_t(context, 'إعادة المحاولة', 'Try again')),
              ),
            ],
          ),
        ),
      );
    }

    final salary = _map(hr['employment'])['salary'];
    final monthAdjustments = <String, double?>{
      'bonus': 0,
      'advance': 0,
      'deduction': 0,
    };
    for (final adjustment in adjustments) {
      final kind = adjustment['kind']?.toString();
      if (kind != null && monthAdjustments.containsKey(kind)) {
        final amount = _finiteNumber(adjustment['amount']);
        final prior = monthAdjustments[kind];
        final next = amount == null || prior == null ? null : prior + amount;
        monthAdjustments[kind] = next != null && next.isFinite ? next : null;
      }
    }
    final latestPayroll = payroll.isEmpty ? null : payroll.first;
    final permissionsFresh = data != null;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(_t(context, 'لوحة الموظف', 'Employee Dashboard')),
        actions: [
          TextButton(
            key: const ValueKey('employee_language_toggle'),
            onPressed: () => onLanguageChanged(isArabic ? 'en' : 'ar'),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: Text(isArabic ? 'English' : 'العربية'),
          ),
          IconButton(
            tooltip: _t(context, 'الإشعارات', 'Notifications'),
            onPressed: onNotifications,
            icon: const Icon(Icons.notifications_none),
          ),
          IconButton(
            tooltip: _t(context, 'الملف الشخصي', 'Profile'),
            onPressed: onProfile,
            icon: const Icon(Icons.account_circle_outlined),
          ),
          IconButton(
            tooltip: _t(context, 'تسجيل الخروج', 'Sign out'),
            onPressed: onLogout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: onRefresh,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: ListView(
              key: const ValueKey('employee_dashboard_content'),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: const LinearGradient(
                      colors: [navy, Color(0xFF1C527B)],
                    ),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: Container(
                          width: 52,
                          height: 52,
                          color: Colors.white,
                          padding: const EdgeInsets.all(5),
                          child: Image.asset(
                            'assets/sabiha_brand_approved.png',
                            fit: BoxFit.contain,
                            semanticLabel: 'Sabiha Hub',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _t(
                                context,
                                'مرحبًا${name.isEmpty ? '' : '، $name'}',
                                'Welcome${name.isEmpty ? '' : ', $name'}',
                              ),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isManager
                                  ? _t(
                                      context,
                                      'مدير — الصلاحيات الممنوحة فقط',
                                      'Manager — explicitly granted access only',
                                    )
                                  : _t(context, 'موظف', 'Employee'),
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      if (loading)
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: gold,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (error && data != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: MaterialBanner(
                      content: Text(
                        _t(
                          context,
                          'تعذر تحديث البيانات الآن. تظهر آخر بيانات محملة؛ أعد المحاولة عند عودة الاتصال.',
                          'Could not refresh right now. Showing the last loaded data; retry when the connection returns.',
                        ),
                      ),
                      actions: [
                        TextButton.icon(
                          onPressed: () => onRefresh(),
                          icon: const Icon(Icons.refresh),
                          label: Text(_t(context, 'إعادة المحاولة', 'Retry')),
                        ),
                      ],
                    ),
                  ),
                _sectionTitle(
                  context,
                  _t(context, 'ملخص الأداء', 'Performance summary'),
                ),
                _grid(context, [
                  _metric(
                    context,
                    Icons.directions_car_outlined,
                    _t(context, 'اليوم', 'Today'),
                    work['today'] ?? 0,
                    _t(context, 'سيارة / خدمة', 'cars / services'),
                  ),
                  _metric(
                    context,
                    Icons.calendar_view_week_outlined,
                    _t(context, 'هذا الأسبوع', 'This week'),
                    work['week'] ?? 0,
                    _t(context, 'سيارة / خدمة', 'cars / services'),
                  ),
                  _metric(
                    context,
                    Icons.calendar_month_outlined,
                    _t(context, 'هذا الشهر', 'This month'),
                    work['month'] ?? 0,
                    _t(context, 'سيارة / خدمة', 'cars / services'),
                  ),
                  _metric(
                    context,
                    Icons.payments_outlined,
                    _t(context, 'عمولة اليوم', 'Today’s commission'),
                    _money(context, commissions['today']),
                    '',
                  ),
                  _metric(
                    context,
                    Icons.savings_outlined,
                    _t(context, 'عمولة الشهر', 'Monthly commission'),
                    _money(context, commissions['month']),
                    '',
                  ),
                  _metric(
                    context,
                    Icons.star_outline,
                    _t(context, 'تقييم العملاء', 'Customer rating'),
                    _rating(reviews['average_stars']),
                    '${reviews['count'] ?? 0} ${_t(context, 'تقييم', 'reviews')}',
                  ),
                ]),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final left = _workAndRatingColumn(
                      context,
                      bookings,
                      orders,
                      reviews,
                    );
                    final right = _financeAndShiftColumn(
                      context,
                      role: role,
                      salary: salary,
                      adjustments: monthAdjustments,
                      payroll: latestPayroll,
                      hr: hr,
                      attendance: attendance,
                      openAttendance: openAttendance,
                      shifts: shifts,
                      permissions: permissions,
                      permissionsFresh: permissionsFresh,
                      onClockIn: onClockIn,
                      onClockOut: onClockOut,
                      onCashier: onCashier,
                      onDiscountApprovalInfo: onDiscountApprovalInfo,
                    );
                    if (constraints.maxWidth < 920) {
                      return Column(children: [left, right]);
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: left),
                        const SizedBox(width: 16),
                        Expanded(child: right),
                      ],
                    );
                  },
                ),
                if (!isArabic) const SizedBox(height: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Text(
      title,
      style: const TextStyle(
        color: navy,
        fontWeight: FontWeight.w800,
        fontSize: 15,
      ),
    ),
  );

  Widget _workAndRatingColumn(
    BuildContext context,
    List<Map<String, dynamic>> bookings,
    List<Map<String, dynamic>> orders,
    Map<String, dynamic> reviews,
  ) {
    final rows = [...bookings, ...orders];
    final recent = _list(reviews['recent_stars']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(
          context,
          _t(context, 'المهام والخدمات المسندة', 'Assigned tasks & services'),
        ),
        if (rows.isEmpty)
          _emptyCard(
            context,
            _t(
              context,
              'لا توجد خدمات مسندة حاليًا.',
              'No assigned services right now.',
            ),
          ),
        for (final row in rows) _taskCard(context, row),
        const SizedBox(height: 13),
        _sectionTitle(
          context,
          _t(context, 'تقييم العملاء', 'Customer ratings'),
        ),
        if (recent.isEmpty)
          _emptyCard(
            context,
            _t(context, 'لا توجد تقييمات بعد.', 'No reviews yet.'),
          )
        else
          _card(
            context,
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final star in recent.take(5))
                  Chip(
                    avatar: const Icon(Icons.star, color: gold, size: 17),
                    label: Text(_rating(star['stars'])),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _financeAndShiftColumn(
    BuildContext context, {
    required String role,
    required dynamic salary,
    required Map<String, double?> adjustments,
    required Map<String, dynamic>? payroll,
    required Map<String, dynamic> hr,
    required List<Map<String, dynamic>> attendance,
    required Map<String, dynamic>? openAttendance,
    required List<Map<String, dynamic>> shifts,
    required Map<String, dynamic> permissions,
    required bool permissionsFresh,
    required VoidCallback onClockIn,
    required ValueChanged<String> onClockOut,
    required VoidCallback onCashier,
    required VoidCallback onDiscountApprovalInfo,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sectionTitle(
        context,
        _t(context, 'الراتب والمستحقات', 'Salary & pay summary'),
      ),
      _payCard(context, salary, adjustments, payroll),
      const SizedBox(height: 13),
      _sectionTitle(
        context,
        _t(context, 'الحضور والورديات', 'Attendance & shifts'),
      ),
      _card(
        context,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _line(
              context,
              _t(context, 'حالة الدوام', 'Work status'),
              openAttendance == null
                  ? _t(context, 'لم تسجل حضورك', 'Not clocked in')
                  : _t(
                      context,
                      'على رأس الوردية منذ ${_dateTime(context, openAttendance['clock_in'])}',
                      'On shift since ${_dateTime(context, openAttendance['clock_in'])}',
                    ),
            ),
            _line(
              context,
              _t(context, 'ساعات العمل هذا الشهر', 'Hours worked this month'),
              _hoursWorked(context, hr['attendance_minutes_month']),
            ),
            if (openAttendance == null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.icon(
                  onPressed: onClockIn,
                  icon: const Icon(Icons.login),
                  label: Text(_t(context, 'تسجيل الحضور', 'Clock in')),
                ),
              )
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed: () => onClockOut(openAttendance['id'].toString()),
                  icon: const Icon(Icons.logout),
                  label: Text(_t(context, 'تسجيل الانصراف', 'Clock out')),
                ),
              ),
            const Divider(height: 18),
            if (attendance.isEmpty)
              Text(
                _t(
                  context,
                  'لا توجد حركات حضور مسجلة هذا الشهر.',
                  'No attendance records this month.',
                ),
              ),
            for (final row in attendance.take(4))
              _line(
                context,
                _t(
                  context,
                  'حضور ${_dateTime(context, row['clock_in'])}',
                  'In ${_dateTime(context, row['clock_in'])}',
                ),
                row['clock_out'] == null
                    ? _t(
                        context,
                        'لم يتم تسجيل الانصراف',
                        'Clock-out not recorded',
                      )
                    : _t(
                        context,
                        'انصراف ${_dateTime(context, row['clock_out'])}',
                        'Out ${_dateTime(context, row['clock_out'])}',
                      ),
              ),
            for (final shift in shifts.where(_shiftIsCurrent).take(1))
              _statusPill(
                context,
                _t(
                  context,
                  'الوردية الحالية ${_dateTime(context, shift['starts_at'])}',
                  'Current shift ${_dateTime(context, shift['starts_at'])}',
                ),
                Icons.work_history_outlined,
                const Color(0xFF176B50),
              ),
            for (final shift in shifts.take(4))
              _line(
                context,
                _t(context, 'وردية مجدولة', 'Scheduled shift'),
                '${_dateTime(context, shift['starts_at'])} — ${_dateTime(context, shift['ends_at'])}',
              ),
          ],
        ),
      ),
      const SizedBox(height: 13),
      _sectionTitle(
        context,
        _t(context, 'إمكانيات حسابك', 'Your enabled access'),
      ),
      if (!permissionsFresh)
        _emptyCard(
          context,
          _t(
            context,
            'تعذر التحقق من الصلاحيات الحالية؛ أعد تحميل الصفحة.',
            'Current permissions could not be confirmed; refresh the page.',
          ),
        ),
      if (permissionsFresh && permissions['cashier'] == true)
        _actionCard(
          context,
          Icons.point_of_sale,
          _t(context, 'الكاشير', 'Cashier'),
          _t(
            context,
            'فتح مساحة البيع المخصصة.',
            'Open the dedicated point of sale.',
          ),
          onCashier,
          key: const ValueKey('employee_cashier_access'),
        ),
      if (permissionsFresh &&
          role == 'manager' &&
          permissions['booking_management'] == true &&
          onBookingManagement != null)
        _actionCard(
          context,
          Icons.calendar_month_outlined,
          _t(context, 'إدارة الحجوزات والمهام', 'Manage bookings & work'),
          _t(
            context,
            'عرض حجوزات الفرع المصرح به وتحديثها وتكليف فريق العمل.',
            'View and update bookings in your authorized branch and assign staff.',
          ),
          onBookingManagement!,
          key: const ValueKey('employee_booking_management_access'),
        ),
      if (permissionsFresh && (role == 'employee' || role == 'manager'))
        _actionCard(
          context,
          Icons.local_shipping_outlined,
          _t(context, 'طلبات المنتجات المسندة', 'Assigned product orders'),
          permissions['booking_management'] == true
              ? _t(
                  context,
                  'إدارة طلبات الفروع المصرح بها وتكليف المندوبين.',
                  'Manage authorized branch orders and assign couriers.',
                )
              : _t(
                  context,
                  'يعرض الطلبات المسندة إلى حسابك فقط.',
                  'Shows only orders assigned to your account.',
                ),
          onFulfillment,
          key: const ValueKey('employee_assigned_product_orders'),
        ),
      if (permissionsFresh && permissions['manager_discount_approval'] == true)
        _actionCard(
          context,
          Icons.verified_user_outlined,
          _t(context, 'اعتماد خصومات الكاشير', 'Cashier discount approval'),
          _t(
            context,
            'تُطلب موافقتك داخل عملية الكاشير عند الحاجة؛ ولا تمنحك صلاحيات أخرى.',
            'Your approval is requested in the cashier flow when needed; this grants no other access.',
          ),
          onDiscountApprovalInfo,
          key: const ValueKey('employee_discount_approval_access'),
        ),
      if (permissionsFresh &&
          permissions['cashier'] != true &&
          permissions['manager_discount_approval'] != true &&
          role != 'employee' &&
          role != 'manager')
        _emptyCard(
          context,
          _t(
            context,
            'لا توجد صلاحيات تشغيل إضافية مفعّلة لهذا الحساب.',
            'No additional operational permissions are enabled for this account.',
          ),
        ),
    ],
  );

  Widget _grid(BuildContext context, List<Widget> children) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 560 ? 3 : 2;
      return GridView.count(
        crossAxisCount: columns,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: columns == 2 ? 1.48 : 1.55,
        children: children,
      );
    },
  );

  Widget _metric(
    BuildContext context,
    IconData icon,
    String label,
    dynamic value,
    String suffix,
  ) => Card(
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
      side: const BorderSide(color: Color(0xFFE5EAF0)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, color: gold, size: 18),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.black54,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '$value',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: navy,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
          if (suffix.isNotEmpty)
            Text(
              suffix,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.black45, fontSize: 10),
            ),
        ],
      ),
    ),
  );

  Widget _statusPill(
    BuildContext context,
    String label,
    IconData icon,
    Color color,
  ) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget _card(BuildContext context, Widget child) => Card(
    elevation: 1,
    child: Padding(padding: const EdgeInsets.all(14), child: child),
  );

  Widget _emptyCard(BuildContext context, String message) =>
      _card(context, Text(message));

  Widget _line(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: Colors.black54)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(color: navy, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

  Widget _taskCard(BuildContext context, Map<String, dynamic> row) {
    final title = row['service_name']?.toString().trim().isNotEmpty == true
        ? row['service_name'].toString()
        : _t(context, 'خدمة مسندة', 'Assigned service');
    final status = row['status']?.toString() ?? '—';
    final vehicle = [
      row['vehicle_type'],
      row['plate_number'],
    ].where((v) => v != null && v.toString().trim().isNotEmpty).join(' • ');
    return Card(
      elevation: 1,
      child: ListTile(
        leading: const CircleAvatar(
          backgroundColor: Color(0x1FC6A45D),
          child: Icon(Icons.local_car_wash_outlined, color: navy),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          [
            if (vehicle.isNotEmpty) vehicle,
            status,
            if (row['booking_date'] != null)
              '${row['booking_date']} ${row['booking_time'] ?? ''}',
            if (row['created_at'] != null)
              _dateTime(context, row['created_at']),
          ].join(' • '),
        ),
        isThreeLine: vehicle.isNotEmpty,
      ),
    );
  }

  Widget _payCard(
    BuildContext context,
    dynamic salary,
    Map<String, double?> adjustments,
    Map<String, dynamic>? payroll,
  ) {
    final paid = payroll?['paid'];
    final remaining = payroll?['remaining'];
    final approvedNet = payroll?['approved_net'];
    return _card(
      context,
      Column(
        children: [
          _line(
            context,
            _t(context, 'الراتب الأساسي الشهري', 'Monthly base salary'),
            salary == null
                ? _t(context, 'غير مسجل', 'Not configured')
                : _money(context, salary),
          ),
          _line(
            context,
            _t(context, 'مكافآت هذا الشهر', 'Bonuses this month'),
            _money(context, adjustments['bonus']),
          ),
          _line(
            context,
            _t(context, 'السلف هذا الشهر', 'Advances this month'),
            _money(context, adjustments['advance']),
          ),
          _line(
            context,
            _t(context, 'الخصومات هذا الشهر', 'Deductions this month'),
            _money(context, adjustments['deduction']),
          ),
          const Divider(),
          if (approvedNet == null)
            Text(
              _t(
                context,
                'صافي الاستحقاق النهائي يظهر بعد اعتماد مسير الرواتب.',
                'Final net pay appears after payroll approval.',
              ),
              style: const TextStyle(color: Colors.black54),
            )
          else ...[
            _line(
              context,
              _t(context, 'صافي المسير المعتمد', 'Approved net payroll'),
              _money(context, approvedNet),
            ),
            _line(
              context,
              _t(context, 'المدفوع', 'Paid'),
              _money(context, paid),
            ),
            _line(
              context,
              _t(context, 'المتبقي', 'Remaining'),
              _money(context, remaining),
            ),
          ],
        ],
      ),
    );
  }

  String _rating(dynamic value) {
    final stars = _finiteNumber(value);
    if (stars == null || stars < 1 || stars > 5) return '—';
    return '${stars.toStringAsFixed(1)} / 5';
  }

  String _hoursWorked(BuildContext context, dynamic minutes) {
    final value = _finiteNumber(minutes);
    if (value == null || value < 0) return '—';
    return '${(value / 60).toStringAsFixed(1)} ${_t(context, 'ساعة', 'hours')}';
  }

  Widget _actionCard(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap, {
    Key? key,
  }) => Card(
    key: key,
    child: ListTile(
      leading: Icon(icon, color: navy),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}
