import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'hr_payroll_export.dart';

abstract class HrGateway {
  Future<Map<String, dynamic>> action(String action, Map<String, dynamic> data);
  Future<Map<String, dynamic>> shiftContext(
    String? branchId,
    DateTime from,
    DateTime to,
  );
  Future<Map<String, dynamic>> scheduleShift({
    required String requestId,
    required String branchId,
    required String staffId,
    required String startLocal,
    required String endLocal,
    required String reason,
  });
  Future<Map<String, dynamic>> cancelShift({
    required String requestId,
    required String shiftId,
    required String reason,
  });
  Future<List<Map<String, dynamic>>> completedWork(
    DateTime from,
    DateTime to, {
    String? staffId,
  });
  Future<Map<String, dynamic>> recordBranchAllocation({
    required String requestId,
    required String payrollId,
    required List<Map<String, dynamic>> allocations,
    required String reason,
  });
}

class SupabaseHrGateway implements HrGateway {
  SupabaseHrGateway(this.client);
  final SupabaseClient client;
  @override
  Future<Map<String, dynamic>> action(
    String action,
    Map<String, dynamic> data,
  ) async => Map<String, dynamic>.from(
    await client.rpc('hr_action', params: {'p_action': action, 'p_data': data})
        as Map,
  );

  @override
  Future<Map<String, dynamic>> shiftContext(
    String? branchId,
    DateTime from,
    DateTime to,
  ) async => Map<String, dynamic>.from(
    await client.rpc(
      'get_owner_hr_shift_context',
      params: {
        'p_branch': branchId,
        'p_from': _hrDate(from),
        'p_to': _hrDate(to),
      },
    ) as Map,
  );

  @override
  Future<Map<String, dynamic>> scheduleShift({
    required String requestId,
    required String branchId,
    required String staffId,
    required String startLocal,
    required String endLocal,
    required String reason,
  }) async => Map<String, dynamic>.from(
    await client.rpc(
      'schedule_owner_staff_shift',
      params: {
        'p_request': requestId,
        'p_branch': branchId,
        'p_staff': staffId,
        'p_start_local': startLocal,
        'p_end_local': endLocal,
        'p_reason': reason,
      },
    ) as Map,
  );

  @override
  Future<Map<String, dynamic>> cancelShift({
    required String requestId,
    required String shiftId,
    required String reason,
  }) async => Map<String, dynamic>.from(
    await client.rpc(
      'cancel_owner_staff_shift',
      params: {'p_request': requestId, 'p_shift': shiftId, 'p_reason': reason},
    ) as Map,
  );

  @override
  Future<Map<String, dynamic>> recordBranchAllocation({
    required String requestId,
    required String payrollId,
    required List<Map<String, dynamic>> allocations,
    required String reason,
  }) async => Map<String, dynamic>.from(
    await client.rpc(
      'record_owner_payroll_branch_allocation',
      params: {
        'p_request': requestId,
        'p_payroll': payrollId,
        'p_allocations': allocations,
        'p_reason': reason,
      },
    ) as Map,
  );

  @override
  Future<List<Map<String, dynamic>>> completedWork(
    DateTime from,
    DateTime to, {
    String? staffId,
  }) async {
    final result = await client.rpc(
      'hr_completed_service_activity',
      params: {
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
        'p_staff': ?staffId,
      },
    );
    if (result is! List) return const [];
    return result.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }
}

String _hrDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String hrCommissionExplanation(Map line, {required bool arabic}) {
  if (line['model'] == 'owner_service_policy') {
    final base = line['before_discount'];
    final share = line['allocation_share_percent'];
    final amount = line['commission'];
    final version = line['service_policy_version'];
    return arabic
        ? 'توزيع عمولة الخدمة المجمد (إصدار $version) · أساس قبل الخصم دون الضريبة: $base · حصة العامل: $share% · المستحق: $amount EGP'
        : 'Frozen service commission allocation (version $version) · Pretax, pre-discount base: $base · Worker share: $share% · Earned: $amount EGP';
  }
  return '${line['before_discount']} × ${line['rate_percent']}% ÷ ${line['assigned_count']} = ${line['commission']}';
}

String hrRequestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final h = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class HrPayrollScreen extends StatefulWidget {
  const HrPayrollScreen({
    super.key,
    required this.client,
    this.owner = false,
    this.gateway,
  });
  final SupabaseClient client;
  final bool owner;
  final HrGateway? gateway;
  @override
  State<HrPayrollScreen> createState() => _HrPayrollScreenState();
}

class _HrPayrollScreenState extends State<HrPayrollScreen> {
  late final HrGateway api = widget.gateway ?? SupabaseHrGateway(widget.client);
  Map<String, dynamic>? data;
  String? staffId;
  String? error;
  bool busy = false;
  bool activityBusy = false;
  int activityDays = 30;
  List<Map<String, dynamic>> completedActivity = [];
  String? activityError;
  int _readGeneration = 0;
  int _activityGeneration = 0;
  int _shiftGeneration = 0;
  String? pendingSignature;
  String? pendingRequest;
  Map<String, dynamic>? shiftData;
  String? shiftBranchId;
  bool shiftBusy = false;
  String? shiftError;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String tr(String en, String arabic) => ar ? arabic : en;
  String label(String value) => tr(
    value,
    {
          'pending': 'بانتظار الموافقة',
          'approved': 'موافق عليه',
          'rejected': 'مرفوض',
          'bonus': 'مكافأة',
          'deduction': 'خصم',
          'advance': 'سلفة',
        }[value] ??
        value,
  );
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_readGeneration;
    final requestedStaffId = staffId;
    final actor = widget.client.auth.currentUser?.id;
    bool current() =>
        mounted &&
        generation == _readGeneration &&
        staffId == requestedStaffId &&
        widget.client.auth.currentUser?.id == actor;
    try {
      final result = await api.action('read', {
        ...?(requestedStaffId == null ? null : {'staff_id': requestedStaffId}),
      });
      if (current()) {
        setState(() {
          data = result;
          error = null;
        });
        await _loadCompletedActivity(activityDays);
        if (current() && widget.owner) await _loadShiftContext();
      }
    } catch (e) {
      if (current()) setState(() => error = e.toString());
    }
  }

  Future<void> _loadShiftContext() async {
    final generation = ++_shiftGeneration;
    final requestedBranchId = shiftBranchId;
    final actor = widget.client.auth.currentUser?.id;
    bool current() =>
        mounted &&
        generation == _shiftGeneration &&
        shiftBranchId == requestedBranchId &&
        widget.client.auth.currentUser?.id == actor;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      shiftBusy = true;
      shiftError = null;
    });
    try {
      final result = await api.shiftContext(
        requestedBranchId,
        today,
        today.add(const Duration(days: 13)),
      );
      if (!current()) return;
      final selected = result['branch_id']?.toString();
      setState(() {
        shiftData = result;
        shiftBranchId = selected;
        shiftBusy = false;
      });
    } catch (e) {
      if (!current()) return;
      setState(() {
        shiftError = e.toString();
        shiftBusy = false;
      });
    }
  }

  Future<void> _openScheduleShift() async {
    final branches = (shiftData?['branches'] as List? ?? [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final staff = (shiftData?['staff'] as List? ?? [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    if (shiftBranchId == null || branches.isEmpty || staff.isEmpty) return;
    final now = DateTime.now();
    final defaults = <String, String>{
      'start': '${_hrDate(DateTime(now.year, now.month, now.day + 1))} 09:00',
      'end': '${_hrDate(DateTime(now.year, now.month, now.day + 1))} 17:00',
      'reason': tr('Planned branch shift', 'وردية فرع مجدولة'),
    };
    var selectedStaff = staff.first['staff_id'].toString();
    final entered = Map<String, String>.from(defaults);
    final formKey = GlobalKey<FormState>();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(tr('Schedule a staff shift', 'جدولة وردية موظف')),
          content: SizedBox(
            width: 460,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: shiftBranchId,
                      decoration: InputDecoration(
                        labelText: tr('Branch', 'الفرع'),
                      ),
                      items: [
                        for (final branch in branches)
                          DropdownMenuItem(
                            value: branch['branch_id'].toString(),
                            child: Text(
                              (ar ? branch['name_ar'] : branch['name_en'])
                                      ?.toString() ??
                                  branch['name_en'].toString(),
                            ),
                          ),
                      ],
                      onChanged: null,
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: selectedStaff,
                      decoration: InputDecoration(
                        labelText: tr('Employee', 'الموظف'),
                      ),
                      items: [
                        for (final row in staff)
                          DropdownMenuItem(
                            value: row['staff_id'].toString(),
                            child: Text(row['full_name'].toString()),
                          ),
                      ],
                      onChanged: (value) => setDialogState(
                        () => selectedStaff = value ?? selectedStaff,
                      ),
                    ),
                    for (final field in [
                      (
                        'start',
                        tr(
                          'Start · branch local time',
                          'البداية · توقيت الفرع',
                        ),
                      ),
                      (
                        'end',
                        tr('End · branch local time', 'النهاية · توقيت الفرع'),
                      ),
                      ('reason', tr('Reason', 'السبب')),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: TextFormField(
                          initialValue: defaults[field.$1],
                          onSaved: (value) =>
                              entered[field.$1] = value?.trim() ?? '',
                          decoration: InputDecoration(
                            labelText: field.$2,
                            helperText: field.$1 == 'reason'
                                ? null
                                : 'YYYY-MM-DD HH:MM',
                            border: const OutlineInputBorder(),
                          ),
                          validator: (value) {
                            final v = value?.trim() ?? '';
                            if (field.$1 != 'reason' &&
                                !RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$')
                                    .hasMatch(v)) {
                              return tr(
                                'Use YYYY-MM-DD HH:MM',
                                'استخدم YYYY-MM-DD HH:MM',
                              );
                            }
                            if (v.length < 3) {
                              return tr('Required', 'مطلوب');
                            }
                            return null;
                          },
                        ),
                      ),
                    Text(
                      tr(
                        'Shifts are planned, not proof of attendance. Overlaps and approved leave are rejected.',
                        'الوردية خطة وليست إثبات حضور. تُرفض التداخلات والإجازات المعتمدة.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() != true) return;
                formKey.currentState!.save();
                Navigator.pop(dialogContext, {
                  ...entered,
                  'staff_id': selectedStaff,
                });
              },
              child: Text(tr('Save shift', 'حفظ الوردية')),
            ),
          ],
        ),
      ),
    );
    if (values == null) return;
    setState(() {
      shiftBusy = true;
      shiftError = null;
    });
    try {
      await api.scheduleShift(
        requestId: hrRequestId(),
        branchId: shiftBranchId!,
        staffId: values['staff_id']!,
        startLocal: values['start']!,
        endLocal: values['end']!,
        reason: values['reason']!,
      );
      await _loadShiftContext();
    } catch (e) {
      if (mounted) setState(() => shiftError = e.toString());
    } finally {
      if (mounted) setState(() => shiftBusy = false);
    }
  }

  Future<void> _cancelShift(Map<String, dynamic> shift) async {
    final reason = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Cancel scheduled shift', 'إلغاء الوردية المجدولة')),
        content: TextField(
          controller: reason,
          decoration: InputDecoration(labelText: tr('Reason', 'السبب')),
          minLines: 2,
          maxLines: 3,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Back', 'رجوع')),
          ),
          FilledButton(
            onPressed: () {
              if (reason.text.trim().length >= 3) {
                Navigator.pop(ctx, reason.text.trim());
              }
            },
            child: Text(tr('Cancel shift', 'إلغاء الوردية')),
          ),
        ],
      ),
    );
    reason.dispose();
    if (value == null) return;
    setState(() {
      shiftBusy = true;
      shiftError = null;
    });
    try {
      await api.cancelShift(
        requestId: hrRequestId(),
        shiftId: shift['shift_id'].toString(),
        reason: value,
      );
      await _loadShiftContext();
    } catch (e) {
      if (mounted) setState(() => shiftError = e.toString());
    } finally {
      if (mounted) setState(() => shiftBusy = false);
    }
  }

  Future<void> _loadCompletedActivity(int days) async {
    final generation = ++_activityGeneration;
    final requestedStaffId = staffId;
    final actor = widget.client.auth.currentUser?.id;
    bool current() =>
        mounted &&
        generation == _activityGeneration &&
        staffId == requestedStaffId &&
        activityDays == days &&
        widget.client.auth.currentUser?.id == actor;
    final now = DateTime.now().toUtc();
    final end = now;
    final today = DateTime.utc(now.year, now.month, now.day);
    final start = switch (days) {
      1 => today,
      7 => today.subtract(Duration(days: today.weekday - DateTime.monday)),
      30 => DateTime.utc(now.year, now.month, 1),
      _ => now.subtract(Duration(days: days)),
    };
    setState(() {
      activityDays = days;
      activityBusy = true;
      activityError = null;
    });
    try {
      final result = await api.completedWork(
        start,
        end,
        staffId: requestedStaffId,
      );
      if (!current()) return;
      setState(() {
        completedActivity = result;
        activityBusy = false;
      });
    } catch (e) {
      if (!current()) return;
      setState(() {
        activityError = e.toString();
        completedActivity = [];
        activityBusy = false;
      });
    }
  }

  Future<void> _exportPayroll(Map<String, dynamic> payroll) async {
    try {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final bytes = await buildHrPayrollPdf(
        payroll,
        arabicFontBytes: font.buffer.asUint8List(),
        arabic: ar,
        includeOwnerAuditDetails: widget.owner,
      );
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = tr(
            'تعذر إنشاء كشف PDF.',
            'Could not create the payroll PDF statement.',
          ),
        );
      }
    }
  }

  Future<void> _exportPayrollExcel(Map<String, dynamic> payroll) async {
    try {
      final bytes = buildHrPayrollWorkbook(
        payroll,
        arabic: ar,
        includeOwnerAuditDetails: widget.owner,
      );
      await FilePicker.saveFile(
        fileName:
            'sabiha_payroll_${payroll['from_date'] ?? 'period'}_${payroll['to_date'] ?? 'period'}.xlsx',
        bytes: bytes,
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => error = tr(
            'Could not create the payroll Excel workbook.',
            'تعذر إنشاء ملف الرواتب Excel.',
          ),
        );
      }
    }
  }

  Future<void> _clockInAtBranch() async {
    final branches = rows('branches');
    if (branches.isEmpty) {
      setState(
        () => error = tr(
          'No authorized branch is available for attendance.',
          'لا يوجد فرع مصرح به لتسجيل الحضور.',
        ),
      );
      return;
    }
    String? branchId;
    if (branches.length == 1) {
      branchId = branches.first['branch_id']?.toString();
    } else {
      branchId = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Select attendance branch', 'اختر فرع الحضور')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final branch in branches)
                ListTile(
                  leading: const Icon(Icons.store_outlined),
                  title: Text(
                    (ar ? branch['name_ar'] : branch['name_en'])?.toString() ??
                        '',
                  ),
                  onTap: () =>
                      Navigator.pop(ctx, branch['branch_id']?.toString()),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Cancel', 'إلغاء')),
            ),
          ],
        ),
      );
    }
    if (branchId != null) await _act('clock_in', {'branch_id': branchId});
  }

  Future<void> _editPayrollBranchAllocation(
    Map<String, dynamic> payroll,
  ) async {
    final branches = rows('branches');
    if (branches.isEmpty) {
      setState(
        () => error = tr(
          'No finance-authorized branches are available.',
          'لا توجد فروع متاحة لصلاحيات المالية.',
        ),
      );
      return;
    }
    final snapshot = Map<String, dynamic>.from(payroll['snapshot'] as Map);
    final base = double.tryParse('${snapshot['base_earned']}') ?? 0;
    final adjustments = double.tryParse('${snapshot['adjustments']}') ?? 0;
    final priorOverride = payroll['branch_allocation_override'] as Map?;
    final priorRows =
        (priorOverride?['allocations'] as List?) ??
        (((snapshot['branch_allocation'] as Map?)?['rows'] as List?) ??
            const []);
    final priorBaseByBranch = <String, String>{};
    final priorAdjustmentByBranch = <String, String>{};
    for (final row in priorRows) {
      final value = Map<String, dynamic>.from(row as Map);
      final branch = value['branch_id']?.toString();
      if (branch != null) {
        priorBaseByBranch[branch] =
            '${value['base_amount'] ?? value['amount'] ?? 0}';
        priorAdjustmentByBranch[branch] = '${value['adjustment_amount'] ?? 0}';
      }
    }
    final baseControllers = <String, TextEditingController>{
      for (final branch in branches)
        branch['branch_id'].toString(): TextEditingController(
          text: priorBaseByBranch[branch['branch_id'].toString()] ?? '0',
        ),
    };
    final adjustmentControllers = <String, TextEditingController>{
      for (final branch in branches)
        branch['branch_id'].toString(): TextEditingController(
          text: priorAdjustmentByBranch[branch['branch_id'].toString()] ?? '0',
        ),
    };
    final reason = TextEditingController();
    final form = GlobalKey<FormState>();
    try {
      final payload =
          await showDialog<({List<Map<String, dynamic>> rows, String reason})>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(
                tr(
                  'Allocate approved salary by branch',
                  'توزيع الراتب المعتمد حسب الفرع',
                ),
              ),
              content: SizedBox(
                width: 520,
                child: Form(
                  key: form,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr(
                            'Base salary: $base EGP · net payroll adjustments: $adjustments EGP. Enter each component separately; any remainder stays unallocated. The latest owner edit replaces the previous allocation.',
                            'الأجر الأساسي: $base جنيه · صافي تسويات الراتب: $adjustments جنيه. أدخل كل مكون منفصلًا؛ يبقى أي متبقٍ غير موزع. آخر تعديل للمالك يحل محل التوزيع السابق.',
                          ),
                        ),
                        for (final branch in branches) ...[
                          TextFormField(
                            controller:
                                baseControllers[branch['branch_id'].toString()],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: tr(
                                'Base · ${branch['name_en']}',
                                'أساسي · ${branch['name_ar']}',
                              ),
                              suffixText: 'EGP',
                            ),
                            validator: (value) {
                              final amount = double.tryParse(
                                (value ?? '').trim(),
                              );
                              if (amount == null ||
                                  !amount.isFinite ||
                                  amount < 0) {
                                return tr(
                                  'Enter a valid non-negative amount.',
                                  'أدخل مبلغًا صحيحًا غير سالب.',
                                );
                              }
                              return null;
                            },
                          ),
                          TextFormField(
                            controller:
                                adjustmentControllers[branch['branch_id']
                                    .toString()],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            decoration: InputDecoration(
                              labelText: tr(
                                'Adjustment · ${branch['name_en']}',
                                'تسوية · ${branch['name_ar']}',
                              ),
                              suffixText: 'EGP',
                            ),
                            validator: (value) {
                              final amount = double.tryParse(
                                (value ?? '').trim(),
                              );
                              if (amount == null || !amount.isFinite) {
                                return tr(
                                  'Enter a finite adjustment amount.',
                                  'أدخل مبلغ تسوية صحيحًا.',
                                );
                              }
                              return null;
                            },
                          ),
                        ],
                        TextFormField(
                          controller: reason,
                          minLines: 2,
                          maxLines: 3,
                          decoration: InputDecoration(
                            labelText: tr(
                              'Reason (required for audit)',
                              'سبب التعديل (مطلوب للتدقيق)',
                            ),
                          ),
                          validator: (value) => (value ?? '').trim().length < 5
                              ? tr(
                                  'Enter at least 5 characters.',
                                  'أدخل خمسة أحرف على الأقل.',
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('Cancel', 'إلغاء')),
                ),
                FilledButton(
                  onPressed: () {
                    if (form.currentState?.validate() != true) return;
                    final rows = [
                      for (final branch in branches)
                        {
                          'branch_id': branch['branch_id'].toString(),
                          'base_amount': double.parse(
                            baseControllers[branch['branch_id'].toString()]!
                                .text
                                .trim(),
                          ),
                          'adjustment_amount': double.parse(
                            adjustmentControllers[branch['branch_id']
                                    .toString()]!
                                .text
                                .trim(),
                          ),
                        },
                    ];
                    final baseSum = rows.fold<double>(
                      0,
                      (total, row) => total + (row['base_amount'] as double),
                    );
                    final adjustmentSum = rows.fold<double>(
                      0,
                      (total, row) =>
                          total + (row['adjustment_amount'] as double),
                    );
                    if (baseSum > base + 0.0001 ||
                        adjustmentSum.abs() > adjustments.abs() + 0.0001 ||
                        (adjustments >= 0 && adjustmentSum < -0.0001) ||
                        (adjustments < 0 && adjustmentSum > 0.0001)) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(
                          content: Text(
                            tr(
                              'Allocated amounts must keep the approved sign and cannot exceed the payroll snapshot.',
                              'يجب أن تحافظ التوزيعات على إشارة التسوية المعتمدة وألا تتجاوز مسير الرواتب.',
                            ),
                          ),
                        ),
                      );
                      return;
                    }
                    Navigator.pop(ctx, (
                      rows: rows,
                      reason: reason.text.trim(),
                    ));
                  },
                  child: Text(
                    tr('Save audited allocation', 'حفظ التوزيع المدقق'),
                  ),
                ),
              ],
            ),
          );
      if (payload == null) return;
      setState(() {
        busy = true;
        error = null;
      });
      await api.recordBranchAllocation(
        requestId: hrRequestId(),
        payrollId: payroll['id'].toString(),
        allocations: payload.rows,
        reason: payload.reason,
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      // showDialog completes as its reverse transition starts. The dialog's
      // TextFormFields may still be detaching controller listeners during that
      // animation, so do not dispose them before the route subtree is gone.
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _act(String action, Map<String, dynamic> payload) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final inputs = {if (staffId != null) 'staff_id': staffId, ...payload};
      final signature = '$action:${jsonEncode(inputs)}';
      if (pendingSignature != signature) {
        pendingSignature = signature;
        pendingRequest = hrRequestId();
      }
      await api.action(action, {'request_id': pendingRequest, ...inputs});
      pendingSignature = null;
      pendingRequest = null;
      await _load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
    if (mounted) setState(() => busy = false);
  }

  List<Map<String, dynamic>> rows(String key) => ((data?[key] as List?) ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
  String branchesName(dynamic id) {
    final branch = rows('branches')
        .where((row) => row['branch_id']?.toString() == id?.toString())
        .firstOrNull;
    if (branch == null) return tr('Unassigned branch', 'فرع غير محدد');
    return (ar ? branch['name_ar'] : branch['name_en'])?.toString() ?? '';
  }

  Future<void> _form(
    String title,
    String action,
    List<(String, String)> fields, {
    Map<String, dynamic> defaults = const {},
    Map<String, dynamic> fixed = const {},
  }) async {
    final controllers = {
      for (final field in fields)
        field.$1: TextEditingController(
          text: defaults[field.$1]?.toString() ?? '',
        ),
    };
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: TextField(
                      controller: controllers[field.$1],
                      decoration: InputDecoration(
                        labelText: field.$2,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              if (controllers.entries.any(
                (e) => e.key != 'ends_on' && e.value.text.trim().isEmpty,
              )) {
                return;
              }
              Navigator.pop(ctx, {
                for (final entry in controllers.entries)
                  entry.key: entry.value.text.trim().isEmpty
                      ? null
                      : entry.value.text.trim(),
              });
            },
            child: Text(tr('Save', 'حفظ')),
          ),
        ],
      ),
    );
    // Controllers remain alive until the closing dialog animation has finished.
    if (result != null && mounted) await _act(action, {...fixed, ...result});
  }

  Widget _button(String label, VoidCallback onPressed) => FilledButton.tonal(
    onPressed: busy ? null : onPressed,
    child: Text(label),
  );
  Widget _section(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final employment = data?['employment'] as Map?;
    final attendance = rows('attendance');
    final own =
        staffId == null || staffId == widget.client.auth.currentUser?.id;
    return Scaffold(
      backgroundColor: const Color(0xffeef1f6),
      appBar: AppBar(
        backgroundColor: const Color(0xff102342),
        foregroundColor: Colors.white,
        title: Text(tr('Staff & payroll', 'الموظفون والرواتب')),
        actions: [
          IconButton(
            key: const Key('hr-refresh'),
            onPressed: busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: data == null && error == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (error != null)
                      Card(
                        color: Colors.red.shade50,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(error!, key: const Key('hr-error')),
                        ),
                      ),
                    if (busy) const LinearProgressIndicator(),
                    if (widget.owner)
                      _section(tr('Employee', 'الموظف'), [
                        DropdownButtonFormField<String>(
                          key: const Key('hr-staff-filter'),
                          initialValue: staffId,
                          isExpanded: true,
                          hint: Text(tr('My records', 'سجلاتي')),
                          items: [
                            for (final s in rows('staff'))
                              DropdownMenuItem(
                                value: s['user_id'] as String,
                                child: Text(s['full_name'] as String),
                              ),
                          ],
                          onChanged: busy
                              ? null
                              : (v) {
                                  setState(() {
                                    staffId = v;
                                    data = null;
                                    completedActivity = [];
                                    activityError = null;
                                  });
                                  _load();
                                },
                        ),
                      ]),
                    if (widget.owner)
                      _section(
                        tr(
                          'Branch shift roster · next 14 days',
                          'جدول ورديات الفرع · 14 يومًا',
                        ),
                        [
                          if (shiftData == null && shiftError == null)
                            const LinearProgressIndicator(),
                          if (shiftError != null)
                            Text(shiftError!, key: const Key('hr-shift-error')),
                          if (shiftData != null) ...[
                            DropdownButtonFormField<String>(
                              key: const Key('hr-shift-branch'),
                              initialValue: shiftBranchId,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: tr('Branch', 'الفرع'),
                              ),
                              items: [
                                for (final raw
                                    in shiftData!['branches'] as List? ??
                                        const [])
                                  (() {
                                    final branch = Map<String, dynamic>.from(
                                      raw as Map,
                                    );
                                    return DropdownMenuItem<String>(
                                      value: branch['branch_id'].toString(),
                                      child: Text(
                                        (ar
                                                    ? branch['name_ar']
                                                    : branch['name_en'])
                                                ?.toString() ??
                                            branch['name_en'].toString(),
                                      ),
                                    );
                                  })(),
                              ],
                              onChanged: shiftBusy
                                  ? null
                                  : (value) {
                                      setState(() {
                                        shiftBranchId = value;
                                        shiftData = null;
                                        shiftError = null;
                                      });
                                      _loadShiftContext();
                                    },
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                tr(
                                  'Times use branch local time (${shiftData!['time_zone']}). Planned roster is compared with actual clock attendance for current and past bookings.',
                                  'الأوقات بتوقيت الفرع (${shiftData!['time_zone']}). تتم مقارنة الجدول المخطط بالحضور المسجل للحجوزات الحالية والسابقة.',
                                ),
                              ),
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _button(
                                  tr('Schedule shift', 'جدولة وردية'),
                                  _openScheduleShift,
                                ),
                                IconButton(
                                  tooltip: tr('Refresh roster', 'تحديث الجدول'),
                                  onPressed: shiftBusy
                                      ? null
                                      : _loadShiftContext,
                                  icon: const Icon(Icons.refresh),
                                ),
                              ],
                            ),
                            if (shiftBusy) const LinearProgressIndicator(),
                            if ((shiftData!['staff'] as List? ?? const [])
                                .isEmpty)
                              Text(
                                tr(
                                  'No active employees are assigned to this branch.',
                                  'لا يوجد موظفون نشطون مرتبطون بهذا الفرع.',
                                ),
                              ),
                            for (final raw
                                in shiftData!['shifts'] as List? ?? const [])
                              Builder(
                                builder: (context) {
                                  final shift = Map<String, dynamic>.from(
                                    raw as Map,
                                  );
                                  final scheduled =
                                      shift['status'] == 'scheduled';
                                  return ListTile(
                                    key: Key('hr-shift-${shift['shift_id']}'),
                                    leading: Icon(
                                      scheduled
                                          ? Icons.event_available
                                          : Icons.event_busy,
                                    ),
                                    title: Text(
                                      '${shift['full_name']} · ${shift['starts_at']}',
                                    ),
                                    subtitle: Text(
                                      '${shift['ends_at']} · ${shift['reason']} · ${shift['status']}',
                                    ),
                                    trailing: scheduled
                                        ? IconButton(
                                            tooltip: tr(
                                              'Cancel shift',
                                              'إلغاء الوردية',
                                            ),
                                            onPressed: shiftBusy
                                                ? null
                                                : () => _cancelShift(shift),
                                            icon: const Icon(
                                              Icons.cancel_outlined,
                                            ),
                                          )
                                        : null,
                                  );
                                },
                              ),
                          ],
                        ],
                      ),
                    _section(tr('Employment', 'بيانات التوظيف'), [
                      Text(
                        employment == null
                            ? tr(
                                'No compensation configured. Payroll is blocked.',
                                'لم يتم تحديد الأجر. حساب الراتب غير متاح.',
                              )
                            : '${tr('Base salary', 'الراتب الأساسي')}: ${employment['salary']} ${employment['currency']} • ${tr('Commission', 'العمولة')}: ${employment['commission_percent']}%\n${employment['starts_on']} — ${employment['ends_on'] ?? ''}',
                      ),
                      if (widget.owner)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _button(
                            tr('Configure employment', 'تحديد الأجر والتوظيف'),
                            () => _form(
                              tr('Employment terms', 'شروط التوظيف'),
                              'employment',
                              [
                                (
                                  'salary',
                                  tr(
                                    'Base per payroll period',
                                    'الراتب الأساسي لكل فترة',
                                  ),
                                ),
                                (
                                  'commission_percent',
                                  tr(
                                    'Service commission % (split across assigned staff)',
                                    'نسبة عمولة الخدمة (تقسم على الموظفين المكلفين)',
                                  ),
                                ),
                                (
                                  'currency',
                                  tr('Currency: EGP', 'العملة: EGP'),
                                ),
                                (
                                  'starts_on',
                                  tr(
                                    'Employment start YYYY-MM-DD',
                                    'بداية التوظيف YYYY-MM-DD',
                                  ),
                                ),
                                (
                                  'ends_on',
                                  tr(
                                    'Employment end YYYY-MM-DD (optional)',
                                    'نهاية التوظيف YYYY-MM-DD (اختياري)',
                                  ),
                                ),
                              ],
                              defaults: employment == null
                                  ? {}
                                  : Map<String, dynamic>.from(employment),
                            ),
                          ),
                        ),
                    ]),
                    _section(tr('Completed services', 'الخدمات المكتملة'), [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final days in [1, 7, 30])
                            ChoiceChip(
                              label: Text(
                                days == 1
                                    ? tr('Today', 'اليوم')
                                    : days == 7
                                    ? tr('This week', 'هذا الأسبوع')
                                    : tr('This month', 'هذا الشهر'),
                              ),
                              selected: activityDays == days,
                              onSelected: activityBusy
                                  ? null
                                  : (_) => _loadCompletedActivity(days),
                            ),
                        ],
                      ),
                      if (activityBusy) const LinearProgressIndicator(),
                      if (activityError != null)
                        Text(
                          tr(
                            'Could not load completed services. Refresh to retry.',
                            'تعذر تحميل الخدمات المكتملة. حدّث القائمة للمحاولة مرة أخرى.',
                          ),
                          key: const Key('hr-activity-error'),
                        ),
                      if (!activityBusy && activityError == null)
                        Text(
                          tr(
                            'Completed cars: ${completedActivity.length}',
                            'السيارات المكتملة: ${completedActivity.length}',
                          ),
                          key: const Key('hr-completed-count'),
                        ),
                      if (!activityBusy &&
                          activityError == null &&
                          completedActivity.isEmpty)
                        Text(
                          tr(
                            'No completed services recorded for this period.',
                            'لا توجد خدمات مكتملة مسجلة في هذه الفترة.',
                          ),
                          key: const Key('hr-completed-empty'),
                        ),
                      for (final item in completedActivity)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.directions_car_outlined),
                          title: Text(
                            '${item['plate_number'] ?? tr('Plate not recorded', 'لوحة غير مسجلة')} · ${item['service_name'] ?? ''}',
                          ),
                          subtitle: Text(
                            '${item['completed_at'] ?? ''} · ${item['vehicle_type'] ?? ''} · ${tr('Commission', 'العمولة')}: ${item['commission'] ?? '-'} EGP',
                          ),
                        ),
                    ]),
                    _section(tr('Attendance · UTC', 'الحضور · UTC'), [
                      if (own)
                        Wrap(
                          spacing: 8,
                          children: [
                            _button(
                              tr('Clock in now', 'تسجيل الحضور الآن'),
                              _clockInAtBranch,
                            ),
                            for (final a in attendance.where(
                              (a) => a['clock_out'] == null,
                            ))
                              _button(
                                tr('Clock out now', 'تسجيل الانصراف الآن'),
                                () => _act('clock_out', {'id': a['id']}),
                              ),
                          ],
                        ),
                      for (final a in attendance.take(20))
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.schedule),
                          title: Text('${a['clock_in']}'),
                          subtitle: Text(
                            '${a['clock_out'] ?? tr('Open shift', 'دوام مفتوح')} · ${branchesName(a['branch_id'])}',
                          ),
                        ),
                    ]),
                    _section(tr('Leave requests', 'طلبات الإجازة'), [
                      Text(
                        tr(
                          'Approval records leave only. Payroll uses actual attendance; no paid leave rule is assumed.',
                          'الموافقة تسجل الإجازة فقط. يحتسب الراتب من الحضور الفعلي دون افتراض قواعد إجازة مدفوعة.',
                        ),
                      ),
                      if (own)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _button(
                            tr('Request leave', 'طلب إجازة'),
                            () => _form(
                              tr('Request leave', 'طلب إجازة'),
                              'leave',
                              [
                                (
                                  'from_date',
                                  tr('From YYYY-MM-DD', 'من YYYY-MM-DD'),
                                ),
                                (
                                  'to_date',
                                  tr('To YYYY-MM-DD', 'إلى YYYY-MM-DD'),
                                ),
                                ('reason', tr('Reason', 'السبب')),
                              ],
                            ),
                          ),
                        ),
                      for (final l in rows('leave'))
                        ListTile(
                          title: Text(
                            '${l['from_date']} → ${l['to_date']} · ${label(l['status'].toString())}',
                          ),
                          subtitle: Text('${l['reason']}'),
                          trailing: widget.owner && l['status'] == 'pending'
                              ? Wrap(
                                  children: [
                                    IconButton(
                                      tooltip: tr('Approve', 'موافقة'),
                                      onPressed: busy
                                          ? null
                                          : () => _act('decide_leave', {
                                              'id': l['id'],
                                              'status': 'approved',
                                            }),
                                      icon: const Icon(Icons.check),
                                    ),
                                    IconButton(
                                      tooltip: tr('Reject', 'رفض'),
                                      onPressed: busy
                                          ? null
                                          : () => _act('decide_leave', {
                                              'id': l['id'],
                                              'status': 'rejected',
                                            }),
                                      icon: const Icon(Icons.close),
                                    ),
                                  ],
                                )
                              : null,
                        ),
                    ]),
                    _section(tr('Adjustments ledger', 'سجل التسويات'), [
                      if (widget.owner)
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final kind in [
                              'bonus',
                              'deduction',
                              'advance',
                            ])
                              _button(
                                tr(
                                  kind,
                                  {
                                    'bonus': 'مكافأة',
                                    'deduction': 'خصم',
                                    'advance': 'سلفة',
                                  }[kind]!,
                                ),
                                () => _form(
                                  tr(
                                    'Record $kind',
                                    'تسجيل ${{'bonus': 'مكافأة', 'deduction': 'خصم', 'advance': 'سلفة'}[kind]}',
                                  ),
                                  'adjustment',
                                  [
                                    (
                                      'on_date',
                                      tr(
                                        'Date YYYY-MM-DD',
                                        'التاريخ YYYY-MM-DD',
                                      ),
                                    ),
                                    ('amount', tr('Amount', 'المبلغ')),
                                    ('reason', tr('Reason', 'السبب')),
                                  ],
                                  fixed: {'kind': kind},
                                ),
                              ),
                          ],
                        ),
                      for (final a in rows('adjustments'))
                        ListTile(
                          title: Text(
                            '${a['on_date']} · ${label(a['kind'].toString())} · ${a['amount']} ${a['currency']}',
                          ),
                          subtitle: Text('${a['reason']}'),
                        ),
                    ]),
                    _section(tr('Approved payroll', 'الرواتب المعتمدة'), [
                      Text(
                        tr(
                          'Base earned = configured base × actual minutes / scheduled minutes, capped at base. Commission uses completed service invoices before discounts, split equally across assigned staff. Approval creates an immutable record and does not transfer money.',
                          'الأجر المستحق = الأساسي × دقائق الحضور الفعلي ÷ الدقائق المقررة، بحد أقصى الأساسي. العمولة من فواتير الخدمات المكتملة قبل الخصم وتقسم بالتساوي على الموظفين المكلفين. الاعتماد ينشئ سجلاً ثابتاً دون تحويل أموال.',
                        ),
                      ),
                      if (widget.owner)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _button(
                            tr(
                              'Approve closed payroll period',
                              'اعتماد راتب فترة منتهية',
                            ),
                            () => _form(
                              tr(
                                'Approve immutable payroll',
                                'اعتماد راتب غير قابل للتعديل',
                              ),
                              'approve_payroll',
                              [
                                (
                                  'from_date',
                                  tr(
                                    'From YYYY-MM-DD (UTC)',
                                    'من YYYY-MM-DD (UTC)',
                                  ),
                                ),
                                (
                                  'to_date',
                                  tr(
                                    'To YYYY-MM-DD (UTC)',
                                    'إلى YYYY-MM-DD (UTC)',
                                  ),
                                ),
                                (
                                  'scheduled_minutes',
                                  tr(
                                    'Scheduled working minutes for this period',
                                    'دقائق العمل المقررة لهذه الفترة',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      for (final p in rows('payroll'))
                        Builder(
                          builder: (context) {
                            final s = p['snapshot'] as Map;
                            return ExpansionTile(
                              title: Text(
                                '${p['from_date']} → ${p['to_date']} · ${s['net']} ${s['currency']}',
                              ),
                              subtitle: Text(
                                '${tr('Approved', 'معتمد')} · ${hrPayrollPayoutSummary(p, arabic: ar)}',
                                key: Key('hr-payroll-status-${p['id']}'),
                              ),
                              children: [
                                if (widget.owner)
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: _button(
                                      tr(
                                        'Allocate salary by branch',
                                        'توزيع الراتب حسب الفرع',
                                      ),
                                      () => _editPayrollBranchAllocation(
                                        Map<String, dynamic>.from(p),
                                      ),
                                    ),
                                  ),
                                if (widget.owner)
                                  Builder(
                                    builder: (context) {
                                      final override =
                                          p['branch_allocation_override']
                                              as Map?;
                                      final snapshotAllocation =
                                          s['branch_allocation'] as Map?;
                                      final isOverride = override != null;
                                      final allocationRows =
                                          ((isOverride
                                                  ? override['allocations']
                                                  : snapshotAllocation?['rows'])
                                              as List?) ??
                                          const [];
                                      final hasAdjustmentOverride =
                                          isOverride &&
                                          allocationRows.any(
                                            (row) => (row as Map).containsKey(
                                              'adjustment_amount',
                                            ),
                                          );
                                      final allocated = allocationRows
                                          .fold<double>(0, (sum, row) {
                                            final value = row as Map;
                                            final amount =
                                                double.tryParse(
                                                  '${value['base_amount'] ?? value['amount'] ?? 0}',
                                                ) ??
                                                0;
                                            return sum + amount;
                                          });
                                      final base =
                                          double.tryParse(
                                            '${s['base_earned']}',
                                          ) ??
                                          0;
                                      final unallocated = isOverride
                                          ? max(base - allocated, 0)
                                          : (double.tryParse(
                                                  '${snapshotAllocation?['unallocated_base'] ?? base}',
                                                ) ??
                                                base);
                                      final adjustmentTotal =
                                          double.tryParse(
                                            '${s['adjustments'] ?? 0}',
                                          ) ??
                                          0;
                                      final allocatedAdjustments =
                                          allocationRows.fold<double>(0, (
                                            sum,
                                            row,
                                          ) {
                                            final value = row as Map;
                                            return sum +
                                                (double.tryParse(
                                                      '${value['adjustment_amount'] ?? 0}',
                                                    ) ??
                                                    0);
                                          });
                                      final unallocatedAdjustments =
                                          hasAdjustmentOverride
                                          ? (adjustmentTotal -
                                                    allocatedAdjustments)
                                                .abs()
                                          : (double.tryParse(
                                                      '${snapshotAllocation?['unallocated_adjustments'] ?? adjustmentTotal}',
                                                    ) ??
                                                    adjustmentTotal)
                                                .abs();
                                      return Padding(
                                        padding:
                                            const EdgeInsetsDirectional.fromSTEB(
                                              16,
                                              8,
                                              16,
                                              0,
                                            ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            for (final row in allocationRows)
                                              Builder(
                                                builder: (context) {
                                                  final value = row as Map;
                                                  final baseValue =
                                                      value['base_amount'] ??
                                                      value['amount'] ??
                                                      0;
                                                  return Text(
                                                    '${branchesName(value['branch_id'])}: ${tr('base', 'أساسي')} $baseValue EGP · ${tr('adjustments', 'تسويات')} ${value['adjustment_amount'] ?? 0} EGP${!isOverride ? ' · ${value['actual_minutes']} ${tr('minutes', 'دقيقة')}' : ''}',
                                                  );
                                                },
                                              ),
                                            Text(
                                              '${tr('Unallocated base salary', 'راتب أساسي غير موزع')}: $unallocated EGP · ${tr('unallocated adjustment', 'تسوية غير موزعة')}: $unallocatedAdjustments EGP',
                                            ),
                                            if (isOverride)
                                              Text(
                                                '${tr('Owner adjustment', 'تعديل المالك')}: ${override['reason']}',
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _button(
                                      tr('Export PDF', 'تصدير PDF'),
                                      () => _exportPayroll(
                                        Map<String, dynamic>.from(p),
                                      ),
                                    ),
                                    _button(
                                      tr('Export Excel', 'تصدير Excel'),
                                      () => _exportPayrollExcel(
                                        Map<String, dynamic>.from(p),
                                      ),
                                    ),
                                  ],
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Text(
                                    '${tr('Attendance minutes', 'دقائق الحضور')}: ${s['actual_minutes']} / ${s['scheduled_minutes']}\n${tr('Base earned', 'الأجر المستحق')}: ${s['base_earned']}\n${tr('Commission', 'العمولة')}: ${s['commission']}\n${tr('Adjustments', 'التسويات')}: ${s['adjustments']}',
                                  ),
                                ),
                                for (final line
                                    in s['commission_lines'] as List)
                                  ListTile(
                                    title: Text('${line['invoice_id']}'),
                                    subtitle: Text(
                                      hrCommissionExplanation(line, arabic: ar),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                    ]),
                  ],
                ),
        ),
      ),
    );
  }
}
