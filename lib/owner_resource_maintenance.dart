import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'workflow.dart' show newOrderRequestId;

class OwnerResourceMaintenancePanel extends StatefulWidget {
  const OwnerResourceMaintenancePanel({
    super.key,
    required this.client,
    required this.branchId,
  });

  final SupabaseClient client;
  final String? branchId;

  @override
  State<OwnerResourceMaintenancePanel> createState() =>
      _OwnerResourceMaintenancePanelState();
}

class _OwnerResourceMaintenancePanelState
    extends State<OwnerResourceMaintenancePanel> {
  final reason = TextEditingController();
  String resource = 'wash';
  DateTime day = DateTime.now().add(const Duration(days: 1));
  late DateTime endDay = day;
  TimeOfDay start = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay end = const TimeOfDay(hour: 9, minute: 0);
  List<Map<String, dynamic>> blocks = const [];
  String branchTimeZone = '';
  bool loading = true;
  bool saving = false;

  bool get arabic => Localizations.localeOf(context).languageCode == 'ar';
  String t(String ar, String en) => arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant OwnerResourceMaintenancePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId) {
      branchTimeZone = '';
      load();
    }
  }

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (widget.branchId == null) {
      if (mounted) {
        setState(() {
          blocks = const [];
          loading = false;
        });
      }
      return;
    }
    setState(() => loading = true);
    try {
      final result = await widget.client.rpc(
        'get_service_resource_maintenance_context',
        params: {'p_branch': widget.branchId},
      );
      final contextValue = Map<String, dynamic>.from(result as Map);
      final rows = contextValue['blocks'] as List? ?? const [];
      final zone = contextValue['time_zone']?.toString() ?? '';
      final localNow = DateTime.tryParse(
        contextValue['local_now']?.toString() ?? '',
      );
      if (mounted) {
        setState(() {
          if (branchTimeZone.isEmpty && zone.isNotEmpty && localNow != null) {
            branchTimeZone = zone;
            final tomorrow = DateUtils.dateOnly(
              DateTime(localNow.year, localNow.month, localNow.day).add(
                const Duration(days: 1),
              ),
            );
            day = tomorrow;
            endDay = tomorrow;
          } else if (zone.isNotEmpty) {
            branchTimeZone = zone;
          }
          blocks = rows
              .map((row) => Map<String, dynamic>.from(row as Map))
              .toList();
          loading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => loading = false);
        _message('$error');
      }
    }
  }

  Future<void> createBlock() async {
    final note = reason.text.trim();
    if (widget.branchId == null || note.length < 5) {
      _message(
        t(
          'اختر الفرع واكتب سببًا من 5 أحرف على الأقل.',
          'Choose a branch and enter a reason of at least 5 characters.',
        ),
      );
      return;
    }
    final from = _localTimestamp(day, start);
    final to = _localTimestamp(endDay, end);
    final startsAt = DateTime(
      day.year,
      day.month,
      day.day,
      start.hour,
      start.minute,
    );
    final endsAt = DateTime(
      endDay.year,
      endDay.month,
      endDay.day,
      end.hour,
      end.minute,
    );
    if (!endsAt.isAfter(startsAt)) {
      _message(
        t(
          'يجب أن يكون تاريخ ووقت النهاية بعد البداية.',
          'End date and time must be after the start.',
        ),
      );
      return;
    }
    if (endsAt.difference(startsAt) > const Duration(days: 30)) {
      _message(
        t(
          'لا يمكن أن تتجاوز فترة الصيانة 30 يومًا.',
          'A maintenance window cannot exceed 30 days.',
        ),
      );
      return;
    }
    setState(() => saving = true);
    try {
      await widget.client.rpc(
        'create_service_resource_maintenance',
        params: {
          'p_request': newOrderRequestId(),
          'p_branch': widget.branchId,
          'p_resource': resource,
          'p_local_start': from,
          'p_local_end': to,
          'p_reason': note,
        },
      );
      reason.clear();
      await load();
      if (mounted) {
        _message(
          t('تم حجز المورد للصيانة.', 'Resource maintenance window saved.'),
        );
      }
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> cancelBlock(Map<String, dynamic> block) async {
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('إلغاء حجز الصيانة', 'Cancel maintenance window')),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: t('سبب الإلغاء', 'Cancellation reason'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(t('تأكيد', 'Confirm')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (note == null) return;
    if (note.length < 5) {
      _message(t('سبب الإلغاء مطلوب.', 'A cancellation reason is required.'));
      return;
    }
    try {
      await widget.client.rpc(
        'cancel_service_resource_maintenance',
        params: {
          'p_request': newOrderRequestId(),
          'p_block': block['block_id'],
          'p_reason': note,
        },
      );
      await load();
    } catch (error) {
      if (mounted) _message('$error');
    }
  }

  String _localTimestamp(DateTime date, TimeOfDay time) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:00';

  String _clock(TimeOfDay value) => value.format(context);

  void _message(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final active = blocks
        .where((block) => block['cancelled_at'] == null)
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('صيانة موارد الفرع', 'Branch resource maintenance'),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              t(
                'تحجب هذه الفترات المورد من الحجوزات وتمنع بدء الخدمة. لا يمكن تسجيل صيانة تتعارض مع حجز أو خدمة قائمة.',
                'These windows remove a resource from booking availability and block service admission. A window cannot overlap an existing booking or active service.',
              ),
            ),
            if (branchTimeZone.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                t(
                  'كل الأوقات حسب توقيت الفرع: $branchTimeZone',
                  'All times use the branch timezone: $branchTimeZone',
                ),
                key: const ValueKey('maintenance-branch-timezone'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, box) {
                final narrow = box.maxWidth < 560;
                final resourceField = DropdownButtonFormField<String>(
                  initialValue: resource,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: t('المورد', 'Resource'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'wash',
                      child: Text(t('حارة الغسيل', 'Wash bay')),
                    ),
                    DropdownMenuItem(
                      value: 'polish',
                      child: Text(t('حارة التلميع', 'Polish bay')),
                    ),
                  ],
                  onChanged: saving
                      ? null
                      : (value) => setState(() => resource = value ?? 'wash'),
                );
                final startDateButton = OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_month),
                  label: Text(
                    '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          final today = DateUtils.dateOnly(DateTime.now());
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: day,
                            firstDate: today,
                            lastDate: today.add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setState(() {
                              day = DateUtils.dateOnly(picked);
                              if (endDay.isBefore(day)) endDay = day;
                            });
                          }
                        },
                );
                final endDateButton = OutlinedButton.icon(
                  icon: const Icon(Icons.event_available_outlined),
                  label: Text(
                    '${endDay.year}-${endDay.month.toString().padLeft(2, '0')}-${endDay.day.toString().padLeft(2, '0')}',
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: endDay,
                            firstDate: day,
                            lastDate: day.add(const Duration(days: 30)),
                          );
                          if (picked != null) {
                            setState(() => endDay = DateUtils.dateOnly(picked));
                          }
                        },
                );
                final startButton = OutlinedButton.icon(
                  icon: const Icon(Icons.schedule),
                  label: Text(_clock(start)),
                  onPressed: saving
                      ? null
                      : () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: start,
                          );
                          if (picked != null) setState(() => start = picked);
                        },
                );
                final endButton = OutlinedButton.icon(
                  icon: const Icon(Icons.schedule_outlined),
                  label: Text(_clock(end)),
                  onPressed: saving
                      ? null
                      : () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: end,
                          );
                          if (picked != null) setState(() => end = picked);
                        },
                );
                final fields = <Widget>[
                  resourceField,
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(t('تاريخ البداية', 'Start date')),
                      startDateButton,
                    ],
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(t('تاريخ النهاية', 'End date')),
                      endDateButton,
                    ],
                  ),
                  startButton,
                  endButton,
                ];
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final field in fields)
                      SizedBox(
                        width: narrow ? box.maxWidth : 190,
                        child: field,
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: reason,
              minLines: 1,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: t('سبب الصيانة', 'Maintenance reason'),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                onPressed: saving || widget.branchId == null
                    ? null
                    : createBlock,
                icon: saving
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.build_outlined),
                label: Text(t('حجز فترة صيانة', 'Block maintenance window')),
              ),
            ),
            const Divider(height: 24),
            if (loading) const LinearProgressIndicator(),
            if (!loading && active.isEmpty)
              Text(
                t(
                  'لا توجد فترات صيانة نشطة.',
                  'No active maintenance windows.',
                ),
              ),
            for (final block in blocks.take(30))
              Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            block['cancelled_at'] == null
                                ? Icons.construction
                                : Icons.check_circle_outline,
                            color: block['cancelled_at'] == null
                                ? const Color(0xff174b83)
                                : Colors.grey,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${block['resource_key'] == 'wash' ? t('غسيل', 'Wash') : t('تلميع', 'Polish')} · ${block['local_start'] ?? ''} — ${block['local_end'] ?? ''}',
                              softWrap: true,
                            ),
                          ),
                          if (block['cancelled_at'] == null)
                            IconButton(
                              tooltip: t(
                                'إلغاء فترة الصيانة',
                                'Cancel maintenance',
                              ),
                              onPressed: () => cancelBlock(block),
                              icon: const Icon(Icons.event_busy),
                            ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 36,
                          end: 8,
                          bottom: 4,
                        ),
                        child: Text(
                          '${block['reason']}${block['cancelled_at'] == null ? '' : '\n${t('أُلغي', 'Cancelled')}: ${block['cancel_reason'] ?? ''}'}',
                          softWrap: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
