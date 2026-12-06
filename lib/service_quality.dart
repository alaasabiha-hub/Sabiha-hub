import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'workflow.dart' show newOrderRequestId;

String _t(BuildContext c, String ar, String en) =>
    Localizations.localeOf(c).languageCode == 'en' ? en : ar;

abstract class ServiceQualityGateway {
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> params);
}

class SupabaseServiceQualityGateway implements ServiceQualityGateway {
  SupabaseServiceQualityGateway(this.client)
    : actor = client.auth.currentUser?.id,
      token = client.auth.currentSession?.accessToken;
  final SupabaseClient client;
  final String? actor, token;
  bool get valid =>
      actor != null &&
      token != null &&
      client.auth.currentUser?.id == actor &&
      client.auth.currentSession?.accessToken == token;
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (!valid ||
        !const {
          'get_service_quality',
          'submit_service_quality',
          'get_service_quality_policy',
          'save_service_quality_policy',
          'get_quality_service_options',
          'get_quality_service_template',
          'save_quality_service_template',
          'submit_service_quality_steps',
          'override_service_quality_steps',
        }.contains(name)) {
      throw StateError('Quality scope changed');
    }
    final data = await client.rpc(name, params: params);
    if (!valid) throw StateError('Quality scope changed');
    return Map<String, dynamic>.from(data as Map);
  }
}

/// Frozen operational checklist; this screen never changes work/payment status.
class ServiceQualityScreen extends StatefulWidget {
  const ServiceQualityScreen({
    super.key,
    required this.order,
    required this.gateway,
  });
  final String order;
  final ServiceQualityGateway gateway;
  @override
  State<ServiceQualityScreen> createState() => _ServiceQualityScreenState();
}

class _ServiceQualityScreenState extends State<ServiceQualityScreen> {
  Map<String, dynamic>? data, pending, pendingOverride;
  final note = TextEditingController();
  final answers = <String, bool?>{};
  final stepWorkers = <String, String?>{};
  bool busy = false, failed = false;
  int epoch = 0;
  StreamSubscription<AuthState>? auth;
  void watch() {
    auth?.cancel();
    final gateway = widget.gateway;
    if (gateway is SupabaseServiceQualityGateway) {
      auth = gateway.client.auth.onAuthStateChange.listen((_) {
        if (!gateway.valid && mounted) {
          epoch++;
          setState(() {
            data = null;
            pending = null;
            pendingOverride = null;
            busy = false;
            failed = true;
          });
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    watch();
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant ServiceQualityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order ||
        oldWidget.gateway != widget.gateway) {
      watch();
      epoch++;
      data = null;
      pending = null;
      pendingOverride = null;
      answers.clear();
      stepWorkers.clear();
      note.clear();
      unawaited(load());
    }
  }

  @override
  void dispose() {
    auth?.cancel();
    epoch++;
    note.dispose();
    super.dispose();
  }

  List<Map> items(Map<String, dynamic> value) {
    if (value['order_id'] != widget.order ||
        value['required'] is! bool ||
        value['can_submit'] is! bool ||
        value['items'] is! List ||
        value['checks'] is! List) {
      throw const FormatException('Quality context');
    }
    final rows = List<Map>.from(value['items'] as List);
    if (rows.length > 30 ||
        (value['required'] == true && rows.isEmpty) ||
        rows.map((v) => v['id']).toSet().length != rows.length ||
        rows.any(
          (v) =>
              !RegExp(r'^[a-z][a-z0-9_]{0,39}$').hasMatch('${v['id']}') ||
              v['ar'] is! String ||
              (v['ar'] as String).trim().isEmpty ||
              v['en'] is! String ||
              (v['en'] as String).trim().isEmpty,
        )) {
      throw const FormatException('Quality items');
    }
    return rows;
  }

  List<Map<String, dynamic>> crew(Map<String, dynamic> value) {
    if (value['step_tracking_required'] != true) return const [];
    if (value['crew'] is! List) {
      throw const FormatException('Quality crew');
    }
    final rows = (value['crew'] as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    if (rows.isEmpty ||
        rows.length > 20 ||
        rows.map((row) => row['id']).toSet().length != rows.length ||
        rows.any(
          (row) =>
              !RegExp(
                r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
              ).hasMatch('${row['id']}') ||
              row['name'] is! String ||
              (row['name'] as String).trim().isEmpty,
        )) {
      throw const FormatException('Quality crew');
    }
    return rows;
  }

  Future<void> load() async {
    final scope = ++epoch;
    setState(() {
      busy = true;
      failed = false;
      data = null;
    });
    try {
      final value = await widget.gateway.call('get_service_quality', {
        'p_order': widget.order,
      });
      final checklist = items(value);
      final assignedCrew = crew(value);
      if (!mounted || scope != epoch) return;
      if (value['step_tracking_required'] == true) {
        stepWorkers
          ..clear()
          ..addEntries(
            checklist.map(
              (item) => MapEntry(
                item['id'] as String,
                assignedCrew.length == 1
                    ? assignedCrew.single['id'] as String
                    : null,
              ),
            ),
          );
      } else {
        stepWorkers.clear();
      }
      setState(() {
        data = value;
        busy = false;
      });
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
          data = null;
        });
      }
    }
  }

  Future<void> submit() async {
    if (busy || pendingOverride != null || data?['can_submit'] != true) return;
    final rows = items(data!);
    final tracksSteps = data?['step_tracking_required'] == true;
    if (pending == null && rows.any((v) => answers[v['id']] == null)) return;
    if (pending == null &&
        tracksSteps &&
        rows.any((v) => stepWorkers[v['id']] == null)) {
      return;
    }
    pending ??= {
      'p_request': newOrderRequestId(),
      'p_order': widget.order,
      'p_answers': {for (final v in rows) v['id']: answers[v['id']]},
      if (tracksSteps)
        'p_step_workers': {for (final v in rows) v['id']: stepWorkers[v['id']]},
      'p_note': note.text.trim(),
    };
    final scope = epoch;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final result = await widget.gateway.call(
        tracksSteps ? 'submit_service_quality_steps' : 'submit_service_quality',
        Map.of(pending!),
      );
      if (result['request_id'] != pending!['p_request'] ||
          result['passed'] is! bool ||
          (tracksSteps && result['step_count'] != rows.length)) {
        throw const FormatException('Quality result');
      }
      if (!mounted || scope != epoch) return;
      pending = null;
      answers.clear();
      stepWorkers.clear();
      note.clear();
      await load();
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  Future<void> overrideFailedSteps(Map check) async {
    if (busy ||
        data?['can_override'] != true ||
        check['current_crew'] != true) {
      return;
    }
    if (pendingOverride == null) {
      final checkId = check['request_id']?.toString();
      final ids = (check['overrideable_step_ids'] as List? ?? const [])
          .whereType<String>()
          .toList();
      if (checkId == null || ids.isEmpty) return;
      var reasonDraft = '';
      final english = Localizations.localeOf(context).languageCode == 'en';
      final reason = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(
              _t(
                context,
                'تجاوز إداري لخطوات غير حرجة',
                'Management override for non-safety steps',
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(
                    context,
                    'ستظل الخطوات بحالة «يحتاج معالجة»، ويُحفظ اسم المسؤول والفرع والخدمة والسبب. لا يمكن تجاوز خطوات السلامة.',
                    'Steps remain marked “Needs correction”; the approver, branch, service and reason are recorded. Safety steps cannot be overridden.',
                  ),
                ),
                const SizedBox(height: 12),
                for (final id in ids)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${rowsForHistory(id)?[english ? 'en' : 'ar'] ?? id}',
                    ),
                  ),
                TextField(
                  key: const Key('quality-override-reason'),
                  onChanged: (value) =>
                      setDialogState(() => reasonDraft = value),
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'سبب التجاوز (5 أحرف على الأقل)',
                      'Override reason (at least 5 characters)',
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(_t(context, 'إلغاء', 'Cancel')),
              ),
              FilledButton(
                onPressed: reasonDraft.trim().length >= 5
                    ? () => Navigator.pop(dialogContext, reasonDraft.trim())
                    : null,
                child: Text(_t(context, 'تسجيل التجاوز', 'Record override')),
              ),
            ],
          ),
        ),
      );
      if (reason == null || !mounted) return;
      pendingOverride = {
        'p_request': newOrderRequestId(),
        'p_order': widget.order,
        'p_check': checkId,
        'p_step_ids': ids,
        'p_reason': reason,
      };
    }
    final scope = epoch;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final receipt = await widget.gateway.call(
        'override_service_quality_steps',
        Map.of(pendingOverride!),
      );
      if (receipt['request_id'] != pendingOverride!['p_request'] ||
          receipt['check_request_id'] != pendingOverride!['p_check'] ||
          receipt['passed'] != false ||
          receipt['step_ids'] is! List ||
          (receipt['step_ids'] as List).length !=
              (pendingOverride!['p_step_ids'] as List).length) {
        throw const FormatException('Quality override receipt');
      }
      if (!mounted || scope != epoch) return;
      pendingOverride = null;
      await load();
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  String stepEventLabel(Map event) {
    final itemId = event['item_id'];
    final item = rowsForHistory(itemId);
    final english = Localizations.localeOf(context).languageCode == 'en';
    final label = item == null ? '$itemId' : item[english ? 'en' : 'ar'];
    final when = DateTime.tryParse('${event['recorded_at'] ?? ''}')
        ?.toLocal()
        .toString();
    final worker = event['worker_name'] ?? event['worker_id'] ?? '';
    final result = event['passed'] == true
        ? _t(context, 'ناجح', 'Passed')
        : _t(context, 'يحتاج معالجة', 'Needs correction');
    return '$label · $worker · ${when ?? event['recorded_at'] ?? ''} · $result';
  }

  Map? rowsForHistory(Object? id) {
    if (data?['items'] is! List) return null;
    for (final item in data!['items'] as List) {
      if (item is Map && item['id'] == id) return item;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final rows = data == null ? <Map>[] : items(data!);
    final assignedCrew = data == null ? <Map<String, dynamic>>[] : crew(data!);
    final tracksSteps = data?['step_tracking_required'] == true;
    final locked = busy || pending != null || pendingOverride != null;
    return PopScope(
      canPop: pending == null && pendingOverride == null && !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_t(context, 'فحص جودة الخدمة', 'Service quality check')),
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              _t(
                context,
                'يُسجل الفحص فقط؛ إكمال الخدمة والتسليم والدفع خطوات مستقلة.',
                'Records inspection only; service completion, delivery and payment are separate steps.',
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (failed)
              Text(
                _t(
                  context,
                  'تعذر تأكيد النتيجة. أعد المحاولة بنفس الطلب؛ لن تتغير إجابات الطلب المعلق.',
                  'Could not confirm the result. Retry the same request; pending answers stay unchanged.',
                ),
              ),
            if (data == null && !busy)
              OutlinedButton(
                onPressed: load,
                child: Text(_t(context, 'إعادة التحميل', 'Reload')),
              ),
            if (data != null && data!['required'] == false)
              Text(
                _t(
                  context,
                  'لا توجد قائمة إلزامية مجمدة لهذه الزيارة. تبقى فحوص الاستلام والصور منفصلة.',
                  'No mandatory checklist was frozen for this visit. Reception and photo inspections remain separate.',
                ),
              ),
            for (final row in rows)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row[Localizations.localeOf(context).languageCode == 'en'
                                ? 'en'
                                : 'ar']
                            as String,
                      ),
                      const SizedBox(height: 8),
                      if (tracksSteps) ...[
                        DropdownButtonFormField<String>(
                          key: ValueKey('quality-worker-${row['id']}'),
                          initialValue: stepWorkers[row['id']],
                          decoration: InputDecoration(
                            labelText: _t(
                              context,
                              'العامل المنفذ لهذه الخطوة',
                              'Worker for this step',
                            ),
                          ),
                          items: assignedCrew
                              .map(
                                (worker) => DropdownMenuItem<String>(
                                  value: worker['id'] as String,
                                  child: Text(worker['name'] as String),
                                ),
                              )
                              .toList(),
                          onChanged: locked || data?['can_submit'] != true
                              ? null
                              : (worker) => setState(() {
                                  stepWorkers[row['id'] as String] = worker;
                                }),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Semantics(
                            identifier: 'quality-pass-${row['id']}',
                            child: ChoiceChip(
                              label: Text(_t(context, 'ناجح', 'Passed')),
                              selected: answers[row['id']] == true,
                              onSelected: locked || data?['can_submit'] != true
                                  ? null
                                  : (_) => setState(() {
                                      answers[row['id'] as String] = true;
                                    }),
                            ),
                          ),
                          Semantics(
                            identifier: 'quality-fail-${row['id']}',
                            child: ChoiceChip(
                              label: Text(
                                _t(context, 'يحتاج معالجة', 'Needs correction'),
                              ),
                              selected: answers[row['id']] == false,
                              onSelected: locked || data?['can_submit'] != true
                                  ? null
                                  : (_) => setState(() {
                                      answers[row['id'] as String] = false;
                                    }),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (data?['required'] == true)
              TextField(
                controller: note,
                enabled: !locked && data?['can_submit'] == true,
                maxLength: 1000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _t(context, 'ملاحظات الفحص', 'Inspection notes'),
                ),
              ),
            if (data?['can_submit'] == true)
              FilledButton(
                onPressed:
                    busy ||
                        (pending == null &&
                            (rows.any((v) => answers[v['id']] == null) ||
                                tracksSteps &&
                                    rows.any(
                                      (v) => stepWorkers[v['id']] == null,
                                    )))
                    ? null
                    : submit,
                child: Text(
                  pending != null
                      ? _t(
                          context,
                          'إعادة نفس طلب الفحص',
                          'Retry same inspection request',
                        )
                      : _t(
                          context,
                          'تسجيل نتيجة الفحص',
                          'Record inspection result',
                        ),
                ),
              ),
            if (pendingOverride != null)
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => overrideFailedSteps({
                        'request_id': pendingOverride!['p_check'],
                        'current_crew': true,
                        'overrideable_step_ids': pendingOverride!['p_step_ids'],
                      }),
                child: Text(
                  _t(
                    context,
                    'إعادة إرسال طلب التجاوز نفسه',
                    'Retry the same override request',
                  ),
                ),
              ),
            if (data != null) ...[
              const Divider(),
              Text(
                _t(context, 'سجل الفحوص الأخير', 'Recent inspection history'),
              ),
              for (final check in (data!['checks'] as List).whereType<Map>())
                if (check['passed'] == false &&
                    data?['can_override'] == true &&
                    check['current_crew'] == true &&
                    check['overrideable_step_ids'] is List &&
                    (check['overrideable_step_ids'] as List).isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: ValueKey('quality-override-${check['request_id']}'),
                      onPressed: locked
                          ? null
                          : () => overrideFailedSteps(
                              Map<String, dynamic>.from(check),
                            ),
                      icon: const Icon(Icons.admin_panel_settings_outlined),
                      label: Text(
                        _t(
                          context,
                          'طلب تجاوز إداري للخطوات غير الحرجة',
                          'Request management override for non-safety steps',
                        ),
                      ),
                    ),
                  ),
              for (final c in data!['checks'] as List) ...[
                ListTile(
                  title: Text(
                    c['passed'] == true
                        ? _t(context, 'ناجح', 'Passed')
                        : _t(context, 'يحتاج معالجة', 'Needs correction'),
                  ),
                  subtitle: Text(
                    '${c['note'] ?? ''}\n${c['current_crew'] == true ? _t(context, 'الطاقم الحالي', 'Current crew') : _t(context, 'طاقم سابق؛ يلزم فحص جديد', 'Previous crew; new inspection required')}',
                  ),
                ),
                if (c is Map && c['override'] is Map)
                  Builder(
                    builder: (context) {
                      final override = Map<String, dynamic>.from(
                        c['override'] as Map,
                      );
                      final at = DateTime.tryParse(
                        '${override['created_at'] ?? ''}',
                      )?.toLocal();
                      final role = override['actor_role'] == 'owner'
                          ? _t(context, 'المالك', 'Owner')
                          : _t(context, 'مدير مخول', 'Authorized manager');
                      return ListTile(
                        leading: const Icon(
                          Icons.admin_panel_settings_outlined,
                        ),
                        title: Text(
                          _t(
                            context,
                            'تجاوز مسجل — الخطوات ما زالت غير ناجحة',
                            'Override recorded — steps remain failed',
                          ),
                        ),
                        subtitle: Text(
                          '${override['actor_name'] ?? override['actor_id']} · $role · ${at ?? override['created_at']}\n${override['reason'] ?? ''}',
                        ),
                      );
                    },
                  ),
                if (c is Map && c['step_events'] is List)
                  for (final event in c['step_events'] as List)
                    if (event is Map)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 18,
                          bottom: 8,
                        ),
                        child: Text(
                          '${stepEventLabel(event)}${c['override'] is Map && ((c['override'] as Map)['step_ids'] as List? ?? const []).contains(event['item_id']) ? _t(context, ' · متجاوز إداريًا، غير مكتمل', ' · administratively overridden, still incomplete') : ''}',
                        ),
                      ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Owner-only policy editor. Both languages required; changes affect future starts.
class ServiceQualityPolicyScreen extends StatefulWidget {
  const ServiceQualityPolicyScreen({
    super.key,
    required this.branch,
    required this.gateway,
  });
  final String branch;
  final ServiceQualityGateway gateway;
  @override
  State<ServiceQualityPolicyScreen> createState() =>
      _ServiceQualityPolicyScreenState();
}

class _ServiceQualityPolicyScreenState
    extends State<ServiceQualityPolicyScreen> {
  final ar = TextEditingController(),
      en = TextEditingController(),
      reason = TextEditingController();
  Map<String, dynamic>? data, pending;
  bool busy = true, failed = false, enabled = false, versionConflict = false;
  int epoch = 0;
  StreamSubscription<AuthState>? auth;
  void watch() {
    auth?.cancel();
    final gateway = widget.gateway;
    if (gateway is SupabaseServiceQualityGateway) {
      auth = gateway.client.auth.onAuthStateChange.listen((_) {
        if (!gateway.valid && mounted) {
          epoch++;
          setState(() {
            data = null;
            pending = null;
            busy = false;
            failed = true;
          });
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    watch();
    unawaited(load());
  }

  @override
  void dispose() {
    auth?.cancel();
    epoch++;
    ar.dispose();
    en.dispose();
    reason.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ServiceQualityPolicyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branch != widget.branch ||
        oldWidget.gateway != widget.gateway) {
      watch();
      epoch++;
      data = null;
      pending = null;
      ar.clear();
      en.clear();
      reason.clear();
      unawaited(load());
    }
  }

  Future<void> load() async {
    final scope = ++epoch;
    setState(() {
      busy = true;
      failed = false;
      versionConflict = false;
      data = null;
    });
    try {
      final value = await widget.gateway.call('get_service_quality_policy', {
        'p_branch': widget.branch,
      });
      if (value['version'] is! int ||
          value['enabled'] is! bool ||
          value['items'] is! List ||
          value['future_starts_only'] != true) {
        throw const FormatException('Policy');
      }
      final rows = List<Map>.from(value['items'] as List);
      if (rows.length > 30 ||
          rows.any((v) => v['ar'] is! String || v['en'] is! String)) {
        throw const FormatException('Policy items');
      }
      if (!mounted || scope != epoch) return;
      ar.text = rows.map((v) => v['ar']).join('\n');
      en.text = rows.map((v) => v['en']).join('\n');
      setState(() {
        data = value;
        enabled = value['enabled'] as bool;
        busy = false;
      });
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  Future<void> save() async {
    if (busy || data == null) return;
    if (pending == null) {
      final aa = ar.text.trim().isEmpty
          ? <String>[]
          : ar.text.trim().split('\n').map((v) => v.trim()).toList();
      final ee = en.text.trim().isEmpty
          ? <String>[]
          : en.text.trim().split('\n').map((v) => v.trim()).toList();
      if (aa.length != ee.length ||
          aa.length > 30 ||
          (enabled && aa.isEmpty) ||
          [...aa, ...ee].any((v) => v.isEmpty || v.length > 200) ||
          reason.text.trim().length < 5) {
        setState(() {
          failed = true;
        });
        return;
      }
      pending = {
        'p_request': newOrderRequestId(),
        'p_branch': widget.branch,
        'p_expected_version': data!['version'],
        'p_enabled': enabled,
        'p_items': [
          for (var i = 0; i < aa.length; i++)
            {'id': 'item_${i + 1}', 'ar': aa[i], 'en': ee[i]},
        ],
        'p_reason': reason.text.trim(),
      };
    }
    final scope = epoch;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final result = await widget.gateway.call(
        'save_service_quality_policy',
        jsonDecode(jsonEncode(pending)) as Map<String, dynamic>,
      );
      if (result['request_id'] != pending!['p_request'] ||
          result['version'] != (pending!['p_expected_version'] as int) + 1) {
        throw const FormatException('Policy receipt');
      }
      if (!mounted || scope != epoch) return;
      pending = null;
      reason.clear();
      await load();
    } catch (error) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
          versionConflict =
              error is PostgrestException && error.code == '40001';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lock = busy || pending != null || data == null;
    return PopScope(
      canPop: pending == null && !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _t(context, 'سياسة فحص الجودة', 'Quality checklist policy'),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              _t(
                context,
                'للمالك فقط. تطبق النسخة الجديدة على الخدمات التي تبدأ لاحقًا؛ لا تغير شروط الزيارات السابقة.',
                'Owner only. New versions apply to later service starts and never change earlier visit requirements.',
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (failed)
              Text(
                _t(
                  context,
                  'تعذر الحفظ أو البيانات غير مكتملة. طابق البنود العربية والإنجليزية واذكر سببًا. الطلب المعلق يُعاد كما هو.',
                  'Could not save or input is incomplete. Match Arabic and English items and provide a reason. Pending requests retry unchanged.',
                ),
              ),
            if (versionConflict && pending != null)
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () {
                        pending = null;
                        reason.clear();
                        unawaited(load());
                      },
                child: Text(
                  _t(
                    context,
                    'تجاهل الطلب المرفوض وتحميل النسخة الحالية',
                    'Discard rejected request and load current version',
                  ),
                ),
              ),
            if (data == null && !busy)
              OutlinedButton(
                onPressed: load,
                child: Text(_t(context, 'إعادة التحميل', 'Reload')),
              ),
            if (data != null)
              Text('${_t(context, 'الإصدار', 'Version')}: ${data!['version']}'),
            SwitchListTile(
              title: Text(
                _t(
                  context,
                  'إلزام الفحص للخدمات الجديدة',
                  'Require checklist for new starts',
                ),
              ),
              value: enabled,
              onChanged: lock
                  ? null
                  : (v) => setState(() {
                      enabled = v;
                    }),
            ),
            TextField(
              controller: ar,
              enabled: !lock,
              maxLines: 8,
              maxLength: 6030,
              decoration: InputDecoration(
                labelText: _t(
                  context,
                  'البنود العربية؛ بند في كل سطر',
                  'Arabic items; one per line',
                ),
              ),
            ),
            TextField(
              controller: en,
              enabled: !lock,
              maxLines: 8,
              maxLength: 6030,
              decoration: InputDecoration(
                labelText: _t(
                  context,
                  'البنود الإنجليزية بنفس الترتيب',
                  'English items in matching order',
                ),
              ),
            ),
            TextField(
              controller: reason,
              enabled: !lock,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: _t(context, 'سبب التغيير', 'Reason for change'),
              ),
            ),
            FilledButton(
              onPressed: busy || data == null ? null : save,
              child: Text(
                pending == null
                    ? _t(context, 'حفظ نسخة جديدة', 'Save new version')
                    : _t(
                        context,
                        'إعادة نفس طلب الحفظ',
                        'Retry same save request',
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Owner-managed versioned templates scoped to one active service and branch.
/// Saving a version never rewrites the frozen template on a visit already in
/// progress.
class ServiceQualityTemplateManagerScreen extends StatefulWidget {
  const ServiceQualityTemplateManagerScreen({
    super.key,
    required this.branch,
    required this.gateway,
  });
  final String branch;
  final ServiceQualityGateway gateway;

  @override
  State<ServiceQualityTemplateManagerScreen> createState() =>
      _ServiceQualityTemplateManagerScreenState();
}

class _ServiceQualityTemplateManagerScreenState
    extends State<ServiceQualityTemplateManagerScreen> {
  final ar = TextEditingController(), en = TextEditingController();
  final reason = TextEditingController();
  final safetyCritical = <String, bool>{};
  final safetyArabicLabels = <String, String>{};
  List<Map<String, dynamic>> services = const [];
  Map<String, dynamic>? data, pending;
  String? service;
  bool busy = true, failed = false, enabled = false, versionConflict = false;
  int epoch = 0;
  StreamSubscription<AuthState>? auth;

  void watch() {
    auth?.cancel();
    final gateway = widget.gateway;
    if (gateway is SupabaseServiceQualityGateway) {
      auth = gateway.client.auth.onAuthStateChange.listen((_) {
        if (!gateway.valid && mounted) {
          epoch++;
          setState(() {
            services = const [];
            data = null;
            pending = null;
            busy = false;
            failed = true;
          });
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    watch();
    unawaited(loadServices());
  }

  @override
  void didUpdateWidget(
    covariant ServiceQualityTemplateManagerScreen oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branch != widget.branch ||
        oldWidget.gateway != widget.gateway) {
      watch();
      service = null;
      data = null;
      pending = null;
      ar.clear();
      en.clear();
      reason.clear();
      safetyCritical.clear();
      safetyArabicLabels.clear();
      unawaited(loadServices());
    }
  }

  @override
  void dispose() {
    auth?.cancel();
    epoch++;
    ar.dispose();
    en.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> loadServices() async {
    final scope = ++epoch;
    setState(() {
      busy = true;
      failed = false;
      versionConflict = false;
      services = const [];
      data = null;
    });
    try {
      final result = await widget.gateway.call('get_quality_service_options', {
        'p_branch': widget.branch,
      });
      if (result['branch_id'] != widget.branch || result['services'] is! List) {
        throw const FormatException('Quality services');
      }
      final rows = (result['services'] as List)
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList();
      if (rows.length > 250 ||
          rows.any(
            (row) =>
                row['service_item_id'] is! String ||
                row['name'] is! String ||
                row['name_en'] is! String ||
                row['version'] is! int ||
                row['enabled'] is! bool,
          )) {
        throw const FormatException('Quality services');
      }
      if (!mounted || scope != epoch) return;
      setState(() {
        services = rows;
        service = rows.any((row) => row['service_item_id'] == service)
            ? service
            : null;
        busy = false;
      });
      if (service != null) await loadTemplate(service!);
    } catch (_) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  Future<void> loadTemplate(String selectedService) async {
    final scope = ++epoch;
    setState(() {
      busy = true;
      failed = false;
      versionConflict = false;
      pending = null;
      data = null;
      safetyCritical.clear();
      safetyArabicLabels.clear();
    });
    try {
      final value = await widget.gateway.call('get_quality_service_template', {
        'p_branch': widget.branch,
        'p_service': selectedService,
      });
      if (value['branch_id'] != widget.branch ||
          value['service_item_id'] != selectedService ||
          value['version'] is! int ||
          value['enabled'] is! bool ||
          value['items'] is! List ||
          value['future_starts_only'] != true) {
        throw const FormatException('Quality service template');
      }
      final rows = (value['items'] as List).whereType<Map>().toList();
      if (rows.length > 30 ||
          rows.any((row) => row['ar'] is! String || row['en'] is! String)) {
        throw const FormatException('Quality service steps');
      }
      if (!mounted || scope != epoch) return;
      ar.text = rows.map((row) => row['ar']).join('\n');
      en.text = rows.map((row) => row['en']).join('\n');
      safetyArabicLabels
        ..clear()
        ..addEntries(
          rows.asMap().entries.map(
            (entry) =>
                MapEntry('step_${entry.key + 1}', entry.value['ar'] as String),
          ),
        );
      safetyCritical
        ..clear()
        ..addEntries(
          rows.asMap().entries.map(
            (entry) => MapEntry(
              'step_${entry.key + 1}',
              entry.value['safety_critical'] != false,
            ),
          ),
        );
      setState(() {
        data = value;
        enabled = value['enabled'] as bool;
        busy = false;
      });
    } catch (error) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
          versionConflict =
              error is PostgrestException && error.code == '40001';
        });
      }
    }
  }

  void _syncSafetyClassificationToArabicSteps() {
    final labels = ar.text.trim().isEmpty
        ? <String>[]
        : ar.text.trim().split('\n').map((value) => value.trim()).toList();
    final activeIds = <String>{};
    for (var index = 0; index < labels.length; index++) {
      final id = 'step_${index + 1}';
      activeIds.add(id);
      if (safetyArabicLabels[id] != labels[index]) {
        // A renamed/replaced step is a new safety assertion. Fail closed until
        // an authorized owner explicitly classifies it as non-safety.
        safetyCritical[id] = true;
      }
      safetyArabicLabels[id] = labels[index];
    }
    safetyArabicLabels.removeWhere((id, _) => !activeIds.contains(id));
    safetyCritical.removeWhere((id, _) => !activeIds.contains(id));
  }

  Future<void> save() async {
    final current = data;
    final selectedService = service;
    if (busy || current == null || selectedService == null) return;
    if (pending == null) {
      final aa = ar.text.trim().isEmpty
          ? <String>[]
          : ar.text.trim().split('\n').map((value) => value.trim()).toList();
      final ee = en.text.trim().isEmpty
          ? <String>[]
          : en.text.trim().split('\n').map((value) => value.trim()).toList();
      if (aa.length != ee.length ||
          aa.length > 30 ||
          (enabled && aa.isEmpty) ||
          [...aa, ...ee].any((value) => value.isEmpty || value.length > 200) ||
          reason.text.trim().length < 5) {
        setState(() => failed = true);
        return;
      }
      pending = {
        'p_request': newOrderRequestId(),
        'p_branch': widget.branch,
        'p_service': selectedService,
        'p_expected_version': current['version'],
        'p_enabled': enabled,
        'p_items': [
          for (var index = 0; index < aa.length; index++)
            {
              'id': 'step_${index + 1}',
              'ar': aa[index],
              'en': ee[index],
              'safety_critical': safetyCritical['step_${index + 1}'] != false,
            },
        ],
        'p_reason': reason.text.trim(),
      };
    }
    final scope = epoch;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final result = await widget.gateway.call(
        'save_quality_service_template',
        jsonDecode(jsonEncode(pending)) as Map<String, dynamic>,
      );
      if (result['request_id'] != pending!['p_request'] ||
          result['version'] != (pending!['p_expected_version'] as int) + 1) {
        throw const FormatException('Quality service template receipt');
      }
      if (!mounted || scope != epoch) return;
      pending = null;
      reason.clear();
      await loadTemplate(selectedService);
    } catch (error) {
      if (mounted && scope == epoch) {
        setState(() {
          busy = false;
          failed = true;
          versionConflict =
              error is PostgrestException && error.code == '40001';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: pending == null && !busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _t(context, 'قوائم الجودة لكل خدمة', 'Service quality templates'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _t(
              context,
              'للمالك فقط. اختر خدمة من هذا الفرع، واحفظ نسخة ثنائية اللغة. تؤثر النسخة على الزيارات التي تبدأ بعد حفظها فقط؛ الزيارة الجارية تحتفظ بقائمتها المجمدة.',
              'Owner only. Choose a service in this branch and save a bilingual version. It affects visits started after saving; active visits keep their frozen checklist.',
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          if (failed)
            Text(
              _t(
                context,
                'تعذر التحميل أو الحفظ. راجع البنود وسبب التغيير ثم أعد المحاولة بنفس الطلب المعلق.',
                'Could not load or save. Review the steps and reason, then retry the unchanged pending request.',
              ),
            ),
          if (versionConflict && pending != null)
            OutlinedButton(
              onPressed: busy || service == null
                  ? null
                  : () {
                      pending = null;
                      reason.clear();
                      unawaited(loadTemplate(service!));
                    },
              child: Text(
                _t(
                  context,
                  'تجاهل النسخة القديمة وتحميل النسخة الحالية',
                  'Discard stale request and load current version',
                ),
              ),
            ),
          DropdownButtonFormField<String>(
            key: const ValueKey('quality-service-select'),
            initialValue: service,
            decoration: InputDecoration(
              labelText: _t(context, 'الخدمة', 'Service'),
            ),
            items: services
                .map(
                  (row) => DropdownMenuItem<String>(
                    value: row['service_item_id'] as String,
                    child: Text(
                      Localizations.localeOf(context).languageCode == 'en'
                          ? row['name_en'] as String
                          : row['name'] as String,
                    ),
                  ),
                )
                .toList(),
            onChanged: busy || pending != null
                ? null
                : (value) {
                    setState(() {
                      service = value;
                      data = null;
                    });
                    if (value != null) unawaited(loadTemplate(value));
                  },
          ),
          if (data != null) ...[
            const SizedBox(height: 12),
            Text(
              '${_t(context, 'النسخة الحالية', 'Current version')}: ${data!['version']}',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                _t(
                  context,
                  'تفعيل فحص الخطوات لهذه الخدمة',
                  'Require checklist for this service',
                ),
              ),
              value: enabled,
              onChanged: busy || pending != null
                  ? null
                  : (value) => setState(() => enabled = value),
            ),
            TextField(
              controller: ar,
              enabled: !busy && pending == null,
              onChanged: (_) =>
                  setState(_syncSafetyClassificationToArabicSteps),
              maxLines: 8,
              maxLength: 6030,
              decoration: InputDecoration(
                labelText: _t(
                  context,
                  'خطوات الفحص بالعربية — خطوة في كل سطر',
                  'Arabic inspection steps — one per line',
                ),
              ),
            ),
            TextField(
              controller: en,
              enabled: !busy && pending == null,
              onChanged: (_) => setState(() {}),
              maxLines: 8,
              maxLength: 6030,
              decoration: InputDecoration(
                labelText: _t(
                  context,
                  'خطوات الفحص بالإنجليزية بنفس الترتيب',
                  'English inspection steps in matching order',
                ),
              ),
            ),
            if (ar.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _t(
                  context,
                  'تصنيف السلامة — الإعداد الافتراضي لكل خطوة إلزامي ولا يمكن تجاوزه.',
                  'Safety classification — each step defaults to mandatory and cannot be overridden.',
                ),
              ),
              for (final entry in ar.text.trim().split('\n').asMap().entries)
                SwitchListTile(
                  key: ValueKey('quality-safety-step-${entry.key + 1}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    entry.value.trim().isEmpty
                        ? 'step_${entry.key + 1}'
                        : entry.value.trim(),
                  ),
                  subtitle: Text(
                    safetyCritical['step_${entry.key + 1}'] == false
                        ? _t(
                            context,
                            'غير متعلق بالسلامة — قد يخضع لتجاوز إداري موثق',
                            'Non-safety step — may be eligible for an audited management override',
                          )
                        : _t(
                            context,
                            'متطلب سلامة إلزامي',
                            'Mandatory safety requirement',
                          ),
                  ),
                  value: safetyCritical['step_${entry.key + 1}'] != false,
                  onChanged: busy || pending != null
                      ? null
                      : (value) => setState(
                          () => safetyCritical['step_${entry.key + 1}'] = value,
                        ),
                ),
            ],
            TextField(
              controller: reason,
              enabled: !busy && pending == null,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: _t(context, 'سبب التغيير', 'Reason for change'),
              ),
            ),
            FilledButton(
              onPressed: busy ? null : save,
              child: Text(
                pending == null
                    ? _t(context, 'حفظ نسخة خدمة جديدة', 'Save service version')
                    : _t(
                        context,
                        'إعادة نفس طلب الحفظ',
                        'Retry same save request',
                      ),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
