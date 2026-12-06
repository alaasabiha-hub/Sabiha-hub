// Durable operational work transitions; financial settlement remains separate.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'service_quality.dart';
import 'invoices.dart' show InvoiceDocumentsScreen;
import 'vehicle_inspections.dart' show InspectionVisitScreen;
import 'workflow.dart' show newOrderRequestId;

enum ServiceWorkRoute { legacy, canonical, review }

// Only explicit, server-authorized legacy facts permit the original route.
// Unknown contexts and denied requests never fall back to a direct update.
ServiceWorkRoute serviceWorkRoute(
  Map<String, dynamic> work, {
  required bool booking,
  required String requestedStatus,
}) {
  if (booking && work['legacy_unpaired_booking'] == true) {
    return ServiceWorkRoute.legacy;
  }
  if (booking &&
      requestedStatus == 'in_progress' &&
      work['legacy_booking_alignment'] == true) {
    return ServiceWorkRoute.legacy;
  }
  if (!booking && work['legacy_active_progress'] == true) {
    return ServiceWorkRoute.legacy;
  }
  return work['canonical_work_supported'] == true
      ? ServiceWorkRoute.canonical
      : ServiceWorkRoute.review;
}

abstract class ServiceWorkGateway {
  Future<Map<String, dynamic>> context({String? order, String? booking});
  Future<Map<String, dynamic>> queue(String branch);
  Future<Map<String, dynamic>> prepare(Map<String, dynamic> parameters);
  Future<Map<String, dynamic>> recover(String? request);
  Future<Map<String, dynamic>> place(String request);
  Future<Map<String, dynamic>> close(String request);
  Future<Map<String, dynamic>> acknowledge(String request);
}

class SupabaseServiceWorkGateway implements ServiceWorkGateway {
  SupabaseServiceWorkGateway(this.client) : actor = client.auth.currentUser?.id;
  final SupabaseClient client;
  final String? actor;
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> parameters,
  ) async {
    if (actor == null || client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    final value = await client.rpc(name, params: parameters) as Map;
    if (client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    return Map<String, dynamic>.from(value);
  }

  @override
  Future<Map<String, dynamic>> context({String? order, String? booking}) =>
      call('get_service_work_context', {
        'p_order': order,
        'p_booking': booking,
      });
  @override
  Future<Map<String, dynamic>> queue(String branch) =>
      call('list_service_work_queue', {'p_branch': branch});
  @override
  Future<Map<String, dynamic>> prepare(Map<String, dynamic> parameters) =>
      call('prepare_service_work', parameters);
  @override
  Future<Map<String, dynamic>> recover(String? request) =>
      call('get_service_work_command', {'p_request': request});
  @override
  Future<Map<String, dynamic>> place(String request) =>
      call('place_service_work', {'p_request': request});
  @override
  Future<Map<String, dynamic>> close(String request) =>
      call('close_service_work_command', {'p_request': request});
  @override
  Future<Map<String, dynamic>> acknowledge(String request) =>
      call('ack_service_work_command', {'p_request': request});
}

abstract class ServiceWorkStore {
  Future<String?> read();
  Future<void> write(String request);
  Future<void> clear();
}

class SharedServiceWorkStore implements ServiceWorkStore {
  SharedServiceWorkStore(this.client) : actor = client.auth.currentUser?.id;
  final SupabaseClient client;
  final String? actor;
  String get key {
    if (actor == null || client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    return 'service_work_request_$actor';
  }

  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String request) async {
    if (!await (await SharedPreferences.getInstance()).setString(
      key,
      request,
    )) {
      throw StateError('Reference not saved');
    }
  }

  @override
  Future<void> clear() async {
    if (!await (await SharedPreferences.getInstance()).remove(key)) {
      throw StateError('Reference not cleared');
    }
  }
}

class ServiceWorkController extends ChangeNotifier {
  ServiceWorkController({
    required this.gateway,
    required this.store,
    this.order,
    this.booking,
  });
  final ServiceWorkGateway gateway;
  final ServiceWorkStore store;
  final String? order, booking;
  String? requestId, errorCode;
  Map<String, dynamic> command = {};
  Map<String, dynamic>? contextData, _pendingPreparation;
  bool initialized = false, busy = false, uncertain = false, _disposed = false;
  String? get status => command['status'] as String?;
  bool get terminal => status == 'succeeded' || status == 'closed';
  bool get locked => !initialized || busy || requestId != null || uncertain;
  bool get canPrepare => !locked && contextData?['can_prepare'] == true;
  bool get canRetryPreparation =>
      requestId != null && _pendingPreparation != null && !terminal;
  Map<String, dynamic>? get result => command['result'] is Map
      ? Map<String, dynamic>.from(command['result'] as Map)
      : null;
  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  void changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> run(
    Future<void> Function() action, {
    bool mutation = true,
  }) async {
    if (busy || _disposed) {
      return;
    }
    busy = true;
    errorCode = null;
    changed();
    try {
      await action();
    } on PostgrestException catch (error) {
      errorCode = switch (error.code) {
        '42501' => 'access_denied',
        '40001' => 'stale',
        '55000' => 'blocked',
        _ => 'unconfirmed',
      };
      if (mutation || requestId != null) {
        uncertain = true;
      }
    } catch (_) {
      errorCode = 'unconfirmed';
      if (mutation || requestId != null) {
        uncertain = true;
      }
    } finally {
      busy = false;
      changed();
    }
  }

  Future<void> apply(Map<String, dynamic> response) async {
    final state = response['status'];
    if (state == 'absent') {
      command = response;
      uncertain = requestId != null;
      if (uncertain) {
        errorCode = 'unconfirmed';
      }
      return;
    }
    final id = response['request_id'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        (requestId != null && requestId != id) ||
        !['prepared', 'succeeded', 'closed'].contains(state)) {
      throw StateError('Unconfirmed receipt');
    }
    if (requestId == null) {
      await store.write(id);
      requestId = id;
    }
    if (state == 'prepared') {
      final payload = response['payload'];
      if (payload is! Map ||
          payload['order_id'] is! String ||
          payload['expected_status'] is! String ||
          payload['next_status'] is! String ||
          payload['reason'] is! String) {
        throw StateError('Missing server preparation');
      }
    }
    if (state == 'succeeded' &&
        (response['result'] is! Map ||
            (response['result'] as Map)['order_id'] == null)) {
      throw StateError('Missing actual work receipt');
    }
    if (state == 'closed' &&
        (response['result'] is! Map ||
            (response['result'] as Map)['status'] != 'closed')) {
      throw StateError('Missing close fence');
    }
    command = response;
    uncertain = false;
  }

  Future<void> fetchContext() async {
    contextData = null;
    final savedOrder = (command['payload'] as Map?)?['order_id'] as String?;
    if (requestId != null && result?['current_state_available'] == false) {
      return;
    }
    if (savedOrder != null) {
      contextData = await gateway.context(order: savedOrder);
    } else if (order != null || booking != null) {
      contextData = await gateway.context(
        order: order,
        booking: order == null ? booking : null,
      );
    }
  }

  Future<void> refreshContextAdvisory() async {
    try {
      await fetchContext();
    } on PostgrestException catch (error) {
      errorCode = error.code == '42501'
          ? 'access_denied'
          : 'context_unavailable';
    } catch (_) {
      errorCode = 'context_unavailable';
    }
  }

  Future<void> recoverInternal() async {
    if (requestId == null) {
      final saved = await store.read();
      if (saved != null) {
        if (!_uuid.hasMatch(saved)) {
          throw StateError('Invalid saved reference');
        }
        requestId = saved;
      }
    }
    await apply(await gateway.recover(requestId));
    if (!uncertain) {
      await refreshContextAdvisory();
    }
  }

  Future<void> initialize() async {
    await run(recoverInternal);
    initialized = true;
    changed();
  }

  Future<void> recover() => run(recoverInternal);
  Future<void> refreshContext() => run(fetchContext, mutation: false);
  Future<void> prepare(String reason) async {
    if (!canPrepare) {
      return;
    }
    if (reason.trim().length < 5 || reason.trim().length > 500) {
      errorCode = 'invalid_reason';
      changed();
      return;
    }
    final view = contextData!;
    final target = view['order_id'];
    final expected = view['work_status'];
    final next = view['next_status'];
    if (target is! String || expected is! String || next is! String) {
      return;
    }
    await run(() async {
      final id = newOrderRequestId();
      // Persist only identity BEFORE any server preparation. Never save reason/context locally.
      await store.write(id);
      requestId = id;
      _pendingPreparation = Map<String, dynamic>.unmodifiable({
        'p_request': id,
        'p_order': target,
        'p_expected_status': expected,
        'p_next_status': next,
        'p_reason': reason.trim(),
      });
      await apply(await gateway.prepare(_pendingPreparation!));
    });
  }

  Future<void> retryPreparation() => run(() async {
    if (!canRetryPreparation) {
      return;
    }
    await apply(await gateway.prepare(_pendingPreparation!));
  });
  Future<void> place() => run(() async {
    if (requestId == null ||
        status != 'prepared' ||
        result?['current_state_available'] == false) {
      return;
    }
    await apply(await gateway.place(requestId!));
    if (result?['current_state_available'] != false) {
      await refreshContextAdvisory();
    }
  });
  Future<void> close() => run(() async {
    if (requestId == null) {
      return;
    }
    await apply(await gateway.close(requestId!));
  });
  Future<void> acknowledge() => run(() async {
    if (requestId == null || !terminal) {
      return;
    }
    final response = await gateway.acknowledge(requestId!);
    if (response['request_id'] != requestId ||
        response['acknowledged'] != true ||
        !['succeeded', 'closed'].contains(response['status'])) {
      throw StateError('Acknowledgment unconfirmed');
    }
    await store.clear();
    requestId = null;
    command = {};
    _pendingPreparation = null;
    uncertain = false;
    // Discover another device's own pending action before allowing a fresh change.
    await apply(await gateway.recover(null));
    if (!uncertain) {
      await refreshContextAdvisory();
    }
  });
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    super.dispose();
  }
}

String _say(BuildContext context, String ar, String en) =>
    Localizations.localeOf(context).languageCode == 'ar' ? ar : en;
String _statusText(BuildContext context, String? status) => switch (status) {
  'received' => _say(context, 'بانتظار العمل', 'Awaiting work'),
  'in_progress' => _say(context, 'قيد التنفيذ', 'In progress'),
  'quality_check' => _say(context, 'مراجعة الجودة', 'Quality check'),
  'completed' => _say(context, 'مكتمل', 'Completed'),
  'delivered' => _say(context, 'تم التسليم', 'Delivered'),
  _ => '—',
};
String _actionText(BuildContext context, String? status) => switch (status) {
  'in_progress' => _say(context, 'بدء الخدمة', 'Start service'),
  'quality_check' => _say(
    context,
    'الانتقال لمراجعة الجودة',
    'Move to quality check',
  ),
  'completed' => _say(context, 'تأكيد اكتمال الخدمة', 'Confirm completion'),
  'delivered' => _say(context, 'تأكيد التسليم', 'Confirm delivery'),
  _ => _say(context, 'لا توجد خطوة تالية', 'No next action'),
};
String _blockerText(BuildContext context, String code) => switch (code) {
  'capacity_recheck_required' => _say(
    context,
    'السعة مشغولة حالياً. حدّث الحالة قبل البدء.',
    'Capacity is occupied. Refresh before starting.',
  ),
  'typed_inspection_adapter_required' ||
  'approved_before_after_inspections_required' => _say(
    context,
    'تقارير الفحص المطلوبة لم تكتمل بعد.',
    'Required inspection reports are not ready.',
  ),
  'walk_in_before_inspection_required' => _say(
    context,
    'اعتمد فحص الاستلام وصوره قبل بدء الخدمة.',
    'Approve the intake inspection and its photos before starting service.',
  ),
  'walk_in_before_after_inspections_required' => _say(
    context,
    'اعتمد فحص الاستلام وفحص ما بعد الخدمة قبل الإكمال.',
    'Approve both intake and after-service inspections before completion.',
  ),
  'branch_closed_for_start' ||
  'service_hours_not_open' ||
  'booking_service_day_required' => _say(
    context,
    'موعد البدء خارج ساعات أو يوم الخدمة المسموح.',
    'Starting is outside the allowed service hours or day.',
  ),
  'current_work_permission_required' => _say(
    context,
    'هذه الخطوة تحتاج تكليفاً أو صلاحية إدارة.',
    'This step needs an assignment or management permission.',
  ),
  'no_next_work_action' => _say(
    context,
    'لا توجد خطوة عمل تالية.',
    'No further work action is available.',
  ),
  _ => _say(
    context,
    'تحتاج حالة الخدمة إلى مراجعة الإدارة قبل المتابعة.',
    'Management needs to review this service before continuing.',
  ),
};

class ServiceWorkScreen extends StatefulWidget {
  const ServiceWorkScreen({super.key, required this.controller});
  factory ServiceWorkScreen.forOrder({
    Key? key,
    required SupabaseClient client,
    required String order,
  }) => ServiceWorkScreen(
    key: key,
    controller: ServiceWorkController(
      gateway: SupabaseServiceWorkGateway(client),
      store: SharedServiceWorkStore(client),
      order: order,
    ),
  );
  factory ServiceWorkScreen.forBooking({
    Key? key,
    required SupabaseClient client,
    required String booking,
  }) => ServiceWorkScreen(
    key: key,
    controller: ServiceWorkController(
      gateway: SupabaseServiceWorkGateway(client),
      store: SharedServiceWorkStore(client),
      booking: booking,
    ),
  );
  final ServiceWorkController controller;
  @override
  State<ServiceWorkScreen> createState() => _ServiceWorkScreenState();
}

class _ServiceWorkScreenState extends State<ServiceWorkScreen> {
  final reason = TextEditingController();
  ServiceWorkController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    c.addListener(changed);
    if (!c.initialized) {
      unawaited(c.initialize());
    }
  }

  void changed() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    c.removeListener(changed);
    c.dispose();
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = c.contextData ?? <String, dynamic>{};
    final service = view['service'] as Map? ?? {};
    final payload = c.command['payload'] as Map? ?? {};
    final result = c.result ?? <String, dynamic>{};
    final blockers = (view['blockers'] as List? ?? [])
        .map((v) => v.toString())
        .toList();
    final crew = (view['assigned_staff'] as List? ?? [])
        .whereType<Map>()
        .map((v) => v['name'])
        .whereType<String>()
        .join(' · ');
    final reference = result['work_reference'] ?? view['work_reference'] ?? '—';
    return PopScope(
      canPop: !c.locked,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_say(context, 'تنفيذ الخدمة', 'Service work')),
          actions: [
            if (c.gateway is SupabaseServiceWorkGateway &&
                view['order_id'] is String &&
                (view['source_kind'] == 'walk_in' ||
                    view['source_kind'] == 'booking') &&
                !c.locked)
              IconButton(
                key: const ValueKey('service_work_vehicle_inspection'),
                tooltip: _say(
                  context,
                  'فحص السيارة وصورها',
                  'Vehicle inspection and photos',
                ),
                icon: const Icon(Icons.car_crash_outlined),
                onPressed: c.busy
                    ? null
                    : () async {
                        final gateway = c.gateway as SupabaseServiceWorkGateway;
                        final isWalkIn = view['source_kind'] == 'walk_in';
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => InspectionVisitScreen(
                              client: gateway.client,
                              booking: {
                                ...view,
                                'id': view['booking_id'],
                                'source_kind': isWalkIn ? 'walk_in' : 'booking',
                                'order_id': view['order_id'],
                              },
                              role: 'staff',
                            ),
                          ),
                        );
                        if (mounted && !c.locked) await c.refreshContext();
                      },
              ),
            if (c.gateway is SupabaseServiceWorkGateway &&
                view['order_id'] is String &&
                !c.locked)
              IconButton(
                tooltip: _say(
                  context,
                  'فحص جودة الخدمة',
                  'Service quality check',
                ),
                icon: const Icon(Icons.fact_check_outlined),
                onPressed: c.busy
                    ? null
                    : () async {
                        final gateway = c.gateway as SupabaseServiceWorkGateway;
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ServiceQualityScreen(
                              order: view['order_id'] as String,
                              gateway: SupabaseServiceQualityGateway(
                                gateway.client,
                              ),
                            ),
                          ),
                        );
                        if (mounted && !c.locked) await c.refreshContext();
                      },
              ),
            IconButton(
              tooltip: _say(context, 'تحديث', 'Refresh'),
              onPressed: c.busy
                  ? null
                  : c.requestId != null || c.uncertain
                  ? c.recover
                  : c.refreshContext,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (c.busy || !c.initialized) const LinearProgressIndicator(),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            reference.toString(),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (service['name'] != null)
                            Text(service['name'].toString()),
                          if (view['plate_number'] != null)
                            Text(view['plate_number'].toString()),
                          Text(
                            _statusText(
                              context,
                              result['current_state_available'] == false
                                  ? null
                                  : result['current_work_status'] as String? ??
                                        view['work_status'] as String?,
                            ),
                          ),
                          if (crew.isNotEmpty) Text(crew),
                        ],
                      ),
                    ),
                  ),
                  if (c.errorCode != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          c.errorCode == 'context_unavailable'
                              ? _say(
                                  context,
                                  'تعذر تحديث بيانات الخدمة. حدّث الحالة عند عودة الاتصال.',
                                  'Service details could not refresh. Try refreshing when connected.',
                                )
                              : c.errorCode == 'invalid_reason'
                              ? _say(
                                  context,
                                  'اكتب سبباً من ٥ إلى ٥٠٠ حرف قبل الحفظ.',
                                  'Enter a reason of 5 to 500 characters before saving.',
                                )
                              : c.errorCode == 'access_denied'
                              ? _say(
                                  context,
                                  c.requestId == null
                                      ? 'لا تملك صلاحية عرض هذه الخدمة. ارجع إلى قائمة أعمالك.'
                                      : 'تغيرت صلاحية الوصول. راجع طلبك المحفوظ دون تنفيذ خطوة جديدة.',
                                  c.requestId == null
                                      ? 'You do not have access to this service. Return to your work list.'
                                      : 'Access has changed. Review the saved request before making another change.',
                                )
                              : c.errorCode == 'stale'
                              ? _say(
                                  context,
                                  'تغيرت حالة أو تكليف الخدمة. أغلق التغيير المعلّق وحدّث البيانات.',
                                  'Service state or assignment changed. Close the pending change and refresh.',
                                )
                              : _say(
                                  context,
                                  'لم تتأكد نتيجة التغيير بعد. راجع الطلب المحفوظ أو أعد المحاولة بنفس الطلب.',
                                  'The result is not confirmed. Check the saved change or retry the same request.',
                                ),
                        ),
                      ),
                    ),
                  if (c.requestId != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _say(context, 'تغيير محفوظ', 'Saved change'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (payload['next_status'] is String)
                              Text(
                                _actionText(
                                  context,
                                  payload['next_status'] as String,
                                ),
                              ),
                            if (payload['reason'] is String)
                              Text(payload['reason'] as String),
                            if (c.status == 'succeeded')
                              Text(
                                _say(
                                  context,
                                  'تم تسجيل الخطوة. راجع الحالة الحالية ثم أكد الاستلام.',
                                  'The step was recorded. Review its current state and confirm receipt.',
                                ),
                              ),
                            if (c.status == 'closed')
                              Text(
                                _say(
                                  context,
                                  'أُغلق هذا التغيير المعلّق.',
                                  'This pending change is closed.',
                                ),
                              ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (c.status == 'prepared')
                                  FilledButton(
                                    onPressed: c.busy ? null : c.place,
                                    child: Text(
                                      _say(
                                        context,
                                        'تطبيق التغيير المحفوظ',
                                        'Apply saved change',
                                      ),
                                    ),
                                  ),
                                if (!c.terminal)
                                  OutlinedButton(
                                    onPressed: c.busy ? null : c.close,
                                    child: Text(
                                      _say(
                                        context,
                                        'إغلاق التغيير المعلّق',
                                        'Close pending change',
                                      ),
                                    ),
                                  ),
                                if (c.canRetryPreparation &&
                                    c.status != 'prepared')
                                  OutlinedButton(
                                    onPressed: c.busy
                                        ? null
                                        : c.retryPreparation,
                                    child: Text(
                                      _say(
                                        context,
                                        'إعادة نفس الطلب',
                                        'Retry same request',
                                      ),
                                    ),
                                  ),
                                if (c.terminal)
                                  FilledButton(
                                    onPressed: c.busy ? null : c.acknowledge,
                                    child: Text(
                                      _say(
                                        context,
                                        'تأكيد وتحديث',
                                        'Confirm and refresh',
                                      ),
                                    ),
                                  ),
                                TextButton(
                                  onPressed: c.busy ? null : c.recover,
                                  child: Text(
                                    _say(
                                      context,
                                      'مراجعة الطلب المحفوظ',
                                      'Check saved change',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (c.requestId == null && c.uncertain)
                    OutlinedButton(
                      onPressed: c.busy ? null : c.recover,
                      child: Text(
                        _say(
                          context,
                          'استعادة التغيير المحفوظ',
                          'Recover saved change',
                        ),
                      ),
                    ),
                  if (!c.locked && view.isNotEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final code in blockers)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(_blockerText(context, code)),
                              ),
                            TextField(
                              controller: reason,
                              enabled: c.canPrepare,
                              minLines: 2,
                              maxLines: 4,
                              maxLength: 500,
                              decoration: InputDecoration(
                                labelText: _say(
                                  context,
                                  'سبب الخطوة أو ملاحظتها',
                                  'Step reason or note',
                                ),
                              ),
                            ),
                            FilledButton(
                              onPressed: c.canPrepare
                                  ? () => c.prepare(reason.text)
                                  : null,
                              child: Text(
                                view['next_status'] == 'in_progress' &&
                                        view['admission_is_continuation'] ==
                                            true
                                    ? _say(
                                        context,
                                        'تسجيل تقدم العمل الحالي',
                                        'Record existing work progress',
                                      )
                                    : _actionText(
                                        context,
                                        view['next_status'] as String?,
                                      ),
                              ),
                            ),
                            TextButton(
                              onPressed: c.refreshContext,
                              child: Text(
                                _say(context, 'تحديث الحالة', 'Refresh status'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    _say(
                      context,
                      'إغلاق التغيير يخص الطلب المعلّق فقط ولا يوقف العمل. إلغاء خدمات الفاتورة المؤهلة متاح للإدارة من نقطة البيع، ورد المبلغ يحتاج تأكيدًا منفصلًا.',
                      'Closing a pending change affects that request only and does not stop work. Management can cancel eligible invoiced services from point of sale; a money refund requires separate confirmation.',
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

class ServiceWorkQueueScreen extends StatefulWidget {
  const ServiceWorkQueueScreen({
    super.key,
    required this.client,
    required this.branch,
  });
  final SupabaseClient client;
  final String branch;
  @override
  State<ServiceWorkQueueScreen> createState() => _ServiceWorkQueueScreenState();
}

abstract class CashierExistingBookingGateway {
  Future<Map<String, dynamic>> list(String branch);
  Future<Map<String, dynamic>> collect(Map<String, dynamic> request);
  Future<Map<String, dynamic>> collectCard(Map<String, dynamic> request);

  Future<Map<String, dynamic>> serviceReturnUnits(String invoice) async =>
      throw UnsupportedError('Service return controls are unavailable');

  Future<Map<String, dynamic>> serviceReturnHistory(String invoice) async =>
      throw UnsupportedError('Service return history is unavailable');

  Future<Map<String, dynamic>> previewServiceReturn(
    String invoice,
    String order,
    String expectedStatus,
    bool physicalClearance,
  ) async => throw UnsupportedError('Service return preview is unavailable');

  Future<Map<String, dynamic>> confirmServiceReturn(
    Map<String, dynamic> request,
  ) async =>
      throw UnsupportedError('Service return confirmation is unavailable');

  Future<Map<String, dynamic>> previewCashReturn(
    String invoice,
    double amount,
  ) async =>
      throw UnsupportedError('Booking cash return preview is unavailable');

  Future<Map<String, dynamic>> returnCashInstallment(
    Map<String, dynamic> request,
  ) async => throw UnsupportedError('Booking cash return is unavailable');

  Future<List<Map<String, dynamic>>> discountApprovers(String branch) async =>
      throw UnsupportedError('Booking discount approval is unavailable');

  Future<Map<String, dynamic>> quoteBookingDiscount(
    String invoice,
    String mode,
    double value,
  ) async => throw UnsupportedError('Booking discount quote is unavailable');

  Future<Map<String, dynamic>> approveBookingDiscount(
    Map<String, dynamic> request,
  ) async => throw UnsupportedError('Booking discount approval is unavailable');

  Future<Map<String, dynamic>> applyBookingDiscount(
    Map<String, dynamic> request,
  ) async => throw UnsupportedError('Booking discount is unavailable');
}

class _CashierBookingServiceReturnsDialog extends StatefulWidget {
  const _CashierBookingServiceReturnsDialog({
    required this.gateway,
    required this.invoice,
    required this.shift,
    required this.arabic,
  });

  final CashierExistingBookingGateway gateway;
  final String invoice;
  final String shift;
  final bool arabic;

  @override
  State<_CashierBookingServiceReturnsDialog> createState() =>
      _CashierBookingServiceReturnsDialogState();
}

class _CashierBookingServiceReturnsDialogState
    extends State<_CashierBookingServiceReturnsDialog> {
  Map<String, dynamic>? units;
  Map<String, dynamic>? history;
  bool loading = true;
  String? failure;
  final Set<String> processing = {};
  final Map<String, String> pendingRequests = {};

  bool get ar => widget.arabic;
  String t(String arabic, String english) => ar ? arabic : english;

  double number(Object? value) => value is num ? value.toDouble() : 0;

  String money(Object? value) => '${number(value).toStringAsFixed(2)} EGP';

  String exactTax(Object? value) {
    final amount = value is num ? value : num.tryParse('$value');
    if (amount == null || !amount.isFinite || amount < 0) return '— EGP';
    return '${amount == num.parse(amount.toStringAsFixed(2)) ? amount.toStringAsFixed(2) : amount.toStringAsFixed(5)} EGP';
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        failure = null;
      });
    }
    try {
      final values = await Future.wait([
        widget.gateway.serviceReturnUnits(widget.invoice),
        widget.gateway.serviceReturnHistory(widget.invoice),
      ]);
      if (!mounted) return;
      setState(() {
        units = values[0];
        history = values[1];
        loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        failure = t(
          'تعذر تحميل تفاصيل الاسترداد. تحقق من صلاحية إدارة الحجوزات.',
          'Could not load return details. Check booking management permission.',
        );
        loading = false;
      });
    }
  }

  Future<void> beginReturn(Map<String, dynamic> unit) async {
    final order = '${unit['order_id'] ?? ''}';
    final status = '${unit['work_status'] ?? ''}';
    final line = '${unit['line_id'] ?? ''}';
    if (order.isEmpty ||
        line.isEmpty ||
        unit['returnable'] != true ||
        processing.contains(line)) {
      return;
    }
    final form = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _CashierServiceReturnReasonDialog(
        arabic: ar,
        requiresClearance: status == 'in_progress',
      ),
    );
    if (!mounted || form == null) return;
    final reason = '${form['reason'] ?? ''}'.trim();
    final clearance = form['physical_clearance'] == true;
    if (reason.length < 5 ||
        reason.length > 500 ||
        (status == 'in_progress' && !clearance)) {
      return;
    }

    setState(() => processing.add(line));
    try {
      final quote = await widget.gateway.previewServiceReturn(
        widget.invoice,
        order,
        status,
        clearance,
      );
      if (!mounted) return;
      if (quote['quote_only'] != true ||
          quote['financial_event_created'] != false ||
          quote['invoice_id'] != widget.invoice ||
          quote['order_id'] != order ||
          quote['quote_hash'] is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch('${quote['quote_hash']}') ||
          quote['refund_amount'] is! num ||
          quote['card_refund_enabled'] != false ||
          quote['provider_invoked'] != false) {
        throw StateError(
          'Service return quote did not match the original invoice',
        );
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('booking-service-return-review'),
          title: Text(t('مراجعة استرداد الخدمة', 'Review service return')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${unit['service_name'] ?? ''}'),
              const SizedBox(height: 8),
              Text(
                '${t('المبلغ', 'Amount')}: ${money(quote['refund_amount'])}',
              ),
              Text(
                '${t('الضريبة المسجلة', 'Recorded tax')}: ${money(quote['tax_amount_exact'])}',
              ),
              Text(
                '${t('الخصم الأصلي', 'Original discount')}: ${money(quote['discount_exact'])}',
              ),
              const SizedBox(height: 8),
              Text(
                t(
                  'سيتم استخدام الفاتورة والوردية الأصليتين. ستطبق تسوية النقاط والعمولات حسب السياسة المسجلة. المخزون لا يُعاد تلقائيًا.',
                  'The original invoice and shift will be used. Points and commission follow the recorded policy. Inventory is not restored automatically.',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                t(
                  'الدفع بالبطاقة غير مفعّل، ولا يوجد اتصال بمزود دفع أو إصدار مستند ضريبي.',
                  'Card refunds are disabled. No payment provider or tax document is invoked.',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('رجوع', 'Back')),
            ),
            FilledButton(
              key: const ValueKey('booking-service-return-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('تأكيد العملية النقدية', 'Confirm cash return')),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final requestKey =
          '$line:$status:$reason:$clearance:${quote['quote_hash']}';
      final requestId = pendingRequests.putIfAbsent(
        requestKey,
        newOrderRequestId,
      );
      final result = await widget.gateway.confirmServiceReturn({
        'p_request': requestId,
        'p_shift': widget.shift,
        'p_invoice': widget.invoice,
        'p_order': order,
        'p_expected_status': status,
        'p_reason': reason,
        'p_physical_clearance': clearance,
        'p_quote_hash': quote['quote_hash'],
      });
      if (result['invoice_id'] != widget.invoice ||
          result['order_id'] != order ||
          result['line_id'] != line ||
          result['payment_event_recorded'] is! bool ||
          result['provider_invoked'] != false ||
          result['tax_credit_note_issued'] != false) {
        throw StateError(
          'Service return result did not match the reviewed line',
        );
      }
      pendingRequests.remove(requestKey);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${t('تم تسجيل الاسترداد على الفاتورة الأصلية', 'Return recorded on original invoice')} · ${result['return_number'] ?? ''} · ${money(result['refund_amount'])}',
            ),
          ),
        );
      }
      await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر تسجيل الاسترداد. لم تُعتمد العملية؛ حدّث التفاصيل وتحقق من الصلاحية والوردية.',
                'Return was not confirmed. Refresh details and check permission and open shift.',
              ),
            ),
          ),
        );
      }
      await load();
    } finally {
      if (mounted) setState(() => processing.remove(line));
    }
  }

  Widget detail(String label, Object? value) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text('$label: $value'),
  );

  @override
  Widget build(BuildContext context) {
    final serviceUnits =
        (units?['service_units'] as List?)
            ?.whereType<Map>()
            .map((value) => Map<String, dynamic>.from(value))
            .toList() ??
        const <Map<String, dynamic>>[];
    final returns =
        (history?['service_returns'] as List?)
            ?.whereType<Map>()
            .map((value) => Map<String, dynamic>.from(value))
            .toList() ??
        const <Map<String, dynamic>>[];
    return AlertDialog(
      title: Text(
        t('استرداد الخدمات وإلغاؤها', 'Service returns and cancellations'),
      ),
      content: SizedBox(
        width: 620,
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                shrinkWrap: true,
                children: [
                  if (failure != null) ...[
                    Text(failure!),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: load,
                        icon: const Icon(Icons.refresh),
                        label: Text(t('إعادة المحاولة', 'Retry')),
                      ),
                    ),
                  ] else ...[
                    Text(
                      '${t('الفاتورة الأصلية', 'Original invoice')}: ${widget.invoice}',
                    ),
                    detail(
                      t('حالة الفاتورة', 'Invoice status'),
                      history?['invoice_status'] ?? units?['invoice_status'],
                    ),
                    detail(
                      t('إجمالي الفاتورة', 'Invoice total'),
                      money(
                        history?['invoice_total'] ?? units?['invoice_total'],
                      ),
                    ),
                    detail(
                      t('المبلغ المسترد', 'Refunded amount'),
                      money(history?['refunded_amount']),
                    ),
                    detail(
                      t('الضريبة المعادة المسجلة', 'Recorded tax returned'),
                      money(history?['refunded_tax_amount']),
                    ),
                    const Divider(height: 24),
                    Text(
                      t('الخدمات على الفاتورة', 'Services on invoice'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (serviceUnits.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          t(
                            'لا توجد خدمات قابلة للعرض أو الإجراء بهذه الحالة.',
                            'No service lines are available for review in this state.',
                          ),
                        ),
                      ),
                    for (final unit in serviceUnits)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${unit['service_name'] ?? ''}',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              detail(
                                t('حالة الخدمة', 'Service status'),
                                unit['work_status'] ?? '',
                              ),
                              detail(
                                t('المبلغ', 'Amount'),
                                money(unit['line_amount']),
                              ),
                              detail(
                                t('الضريبة المحفوظة', 'Saved tax'),
                                exactTax(unit['tax_amount_exact']),
                              ),
                              detail(
                                t('الخصم المحفوظ', 'Saved discount'),
                                money(unit['discount_exact']),
                              ),
                              detail(
                                t(
                                  'النقاط المستخدمة / المعادة',
                                  'Points spent / restored',
                                ),
                                '${unit['points_spent'] ?? 0} / ${unit['points_restored'] ?? 0}',
                              ),
                              detail(
                                t(
                                  'العمولة المكتسبة / المعكوسة',
                                  'Commission earned / reversed',
                                ),
                                '${money(unit['commission_earned'])} / ${money(unit['commission_reversed'])}',
                              ),
                              detail(
                                t('استهلاك المواد', 'Material use'),
                                unit['materials_used'] == true
                                    ? t(
                                        'مسجل؛ الإجراء متوقف للمراجعة',
                                        'Recorded; action blocked for review',
                                      )
                                    : t(
                                        'لا يوجد استهلاك مسجل',
                                        'No recorded material use',
                                      ),
                              ),
                              detail(
                                t('الصلاحيات المطلوبة', 'Required permissions'),
                                ((unit['required_permissions'] as List?) ??
                                        const [])
                                    .join(', '),
                              ),
                              if (unit['manager_approval_required'] == true)
                                detail(
                                  t('الاعتماد', 'Approval'),
                                  t(
                                    'جلسة مالك أو مدير مخوّل صراحةً؛ يتحقق الخادم من الصلاحية والفرع والوردية',
                                    'Owner or explicitly authorized manager session; server checks permission, branch and shift',
                                  ),
                                ),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: OutlinedButton.icon(
                                  key: ValueKey(
                                    'booking_service_return_line_${unit['line_id']}',
                                  ),
                                  onPressed:
                                      unit['returnable'] == true &&
                                          !processing.contains(
                                            '${unit['line_id']}',
                                          )
                                      ? () => beginReturn(unit)
                                      : null,
                                  icon:
                                      processing.contains('${unit['line_id']}')
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.assignment_return_outlined,
                                        ),
                                  label: Text(
                                    unit['already_returned'] == true
                                        ? t('تمت المعالجة', 'Already processed')
                                        : unit['returnable'] == true
                                        ? t(
                                            'مراجعة الإلغاء / الاسترداد',
                                            'Review cancellation / return',
                                          )
                                        : t('غير متاح', 'Unavailable'),
                                  ),
                                ),
                              ),
                              if (unit['pin_policy_active'] == true)
                                detail(
                                  t('سياسة PIN', 'PIN policy'),
                                  t(
                                    'مفعّلة؛ يجب أن تكون جلسة الكاشير للمالك أو المدير المخوّل نفسه.',
                                    'Active; the cashier session must belong to the owner or explicitly authorized manager.',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    const Divider(height: 24),
                    Text(
                      t('سجل الاستردادات', 'Return history'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (returns.isEmpty)
                      Text(
                        t('لا توجد استردادات مسجلة.', 'No returns recorded.'),
                      ),
                    for (final entry in returns)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.receipt_long_outlined),
                          title: Text(
                            '${entry['return_number'] ?? ''} · ${ar ? entry['service_name'] ?? '' : entry['service_name_en'] ?? entry['service_name'] ?? ''}',
                          ),
                          subtitle: Text(
                            [
                              '${t('السبب', 'Reason')}: ${entry['reason'] ?? ''}',
                              '${t('المبلغ المسترد', 'Refund amount')}: ${money(entry['refund_amount'])}',
                              '${t('الضريبة المسجلة بدقة', 'Recorded tax (exact)')}: ${exactTax(entry['tax_amount_exact'])}',
                              '${t('النقاط المستخدمة / المعادة', 'Points spent / restored')}: ${entry['points_spent'] ?? 0} / ${entry['points_restored'] ?? 0}',
                              if (entry['manager_approval_required'] == true)
                                '${t('الاعتماد المطلوب', 'Required approval')}: ${t('مالك أو مدير مخوّل صراحةً', 'Owner or explicitly authorized manager')}',
                              if (entry['required_permissions'] is List)
                                '${t('الصلاحيات وقت العملية', 'Permissions at action time')}: ${(entry['required_permissions'] as List).join(', ')}',
                              if (entry['physical_clearance_confirmed'] == true)
                                t(
                                  'تم توثيق الإخلاء المادي',
                                  'Physical clearance was recorded',
                                ),
                              '${t('العمولة المعكوسة', 'Commission reversed')}: ${money(entry['commission_reversed'])}',
                              '${t('المخزون', 'Inventory')}: ${entry['inventory_note'] ?? (entry['inventory_restored'] == true ? t('أعيد', 'Restored') : t('لم يُعد تلقائيًا', 'Not restored automatically'))}',
                              '${t('المنفذ', 'Actor')}: ${entry['actor_name'] ?? entry['actor_id'] ?? t('العميل', 'Customer')}',
                            ].join('\n'),
                          ),
                          isThreeLine: true,
                        ),
                      ),
                  ],
                ],
              ),
      ),
      actions: [
        TextButton(onPressed: load, child: Text(t('تحديث', 'Refresh'))),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('إغلاق', 'Close')),
        ),
      ],
    );
  }
}

class _CashierServiceReturnReasonDialog extends StatefulWidget {
  const _CashierServiceReturnReasonDialog({
    required this.arabic,
    required this.requiresClearance,
  });
  final bool arabic;
  final bool requiresClearance;

  @override
  State<_CashierServiceReturnReasonDialog> createState() =>
      _CashierServiceReturnReasonDialogState();
}

class _CashierServiceReturnReasonDialogState
    extends State<_CashierServiceReturnReasonDialog> {
  final reason = TextEditingController();
  bool physicalClearance = false;
  bool get ar => widget.arabic;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      ar ? 'سبب الإلغاء أو الاسترداد' : 'Cancellation or return reason',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const ValueKey('booking-service-return-reason'),
          controller: reason,
          onChanged: (_) => setState(() {}),
          minLines: 2,
          maxLines: 4,
          maxLength: 500,
          decoration: InputDecoration(
            labelText: ar ? 'السبب (٥–٥٠٠ حرف)' : 'Reason (5–500 characters)',
          ),
        ),
        if (widget.requiresClearance)
          CheckboxListTile(
            key: const ValueKey('booking-service-return-physical-clearance'),
            value: physicalClearance,
            onChanged: (value) =>
                setState(() => physicalClearance = value == true),
            title: Text(
              ar ? 'تأكيد خلو السيارة والمعدات قبل إيقاف الخدمة' : 'Confirm vehicle and equipment are clear before stopping service',
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(ar ? 'إلغاء' : 'Back'),
      ),
      FilledButton(
        key: const ValueKey('booking-service-return-preview'),
        onPressed:
            reason.text.trim().length >= 5 &&
                reason.text.trim().length <= 500 &&
                (!widget.requiresClearance || physicalClearance)
            ? () => Navigator.pop(context, {
                'reason': reason.text.trim(),
                'physical_clearance': physicalClearance,
              })
            : null,
        child: Text(ar ? 'مراجعة المبلغ' : 'Review amount'),
      ),
    ],
  );
}

class SupabaseCashierExistingBookingGateway
    implements CashierExistingBookingGateway {
  SupabaseCashierExistingBookingGateway(this.client)
    : actor = client.auth.currentUser?.id;
  final SupabaseClient client;
  final String? actor;

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (actor == null || client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    final value = await client.rpc(name, params: params) as Map;
    if (client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    return Map<String, dynamic>.from(value);
  }

  @override
  Future<Map<String, dynamic>> list(String branch) =>
      _call('list_cashier_existing_bookings', {'p_branch': branch});

  @override
  Future<Map<String, dynamic>> serviceReturnUnits(String invoice) => _call(
    'list_customer_booking_service_return_units',
    {'p_invoice': invoice},
  );

  @override
  Future<Map<String, dynamic>> serviceReturnHistory(String invoice) =>
      _call('list_customer_booking_service_returns', {'p_invoice': invoice});

  @override
  Future<Map<String, dynamic>> previewServiceReturn(
    String invoice,
    String order,
    String expectedStatus,
    bool physicalClearance,
  ) => _call('preview_customer_booking_service_return', {
    'p_invoice': invoice,
    'p_order': order,
    'p_expected_status': expectedStatus,
    'p_physical_clearance': physicalClearance,
  });

  @override
  Future<Map<String, dynamic>> confirmServiceReturn(
    Map<String, dynamic> request,
  ) => _call('confirm_customer_booking_service_return', {
    'p_request': request['p_request'],
    'p_shift': request['p_shift'],
    'p_invoice': request['p_invoice'],
    'p_order': request['p_order'],
    'p_expected_status': request['p_expected_status'],
    'p_reason': request['p_reason'],
    'p_physical_clearance': request['p_physical_clearance'],
    'p_quote_hash': request['p_quote_hash'],
  });

  @override
  Future<Map<String, dynamic>> collect(Map<String, dynamic> request) async {
    final booking = '${request['p_booking'] ?? ''}';
    final order = '${request['p_order'] ?? ''}';
    final invoice = '${request['p_invoice'] ?? ''}';
    if (booking.isEmpty || order.isEmpty || invoice.isEmpty) {
      throw StateError('Original booking identity required');
    }
    final result = await _call('record_cashier_installment', {
      'p_request': request['p_request'],
      'p_shift': request['p_shift'],
      'p_invoice': invoice,
      'p_method': 'cash',
      'p_amount': request['p_amount'],
      'p_cash_tendered': request['p_cash_tendered'],
      'p_terminal': null,
      'p_reference': null,
      'p_verified': false,
      'p_language': null,
    });
    return {
      ...result,
      'booking_id': booking,
      'order_id': order,
      'invoice_id': invoice,
      'booking_created': false,
    };
  }

  @override
  Future<Map<String, dynamic>> collectCard(Map<String, dynamic> request) async {
    final booking = '${request['p_booking'] ?? ''}';
    final order = '${request['p_order'] ?? ''}';
    final invoice = '${request['p_invoice'] ?? ''}';
    if (booking.isEmpty ||
        order.isEmpty ||
        invoice.isEmpty ||
        request['p_verified'] != true ||
        request['p_terminal'] is! String ||
        request['p_reference'] is! String) {
      throw StateError('Verified external terminal receipt required');
    }
    final result = await _call('record_cashier_installment', {
      'p_request': request['p_request'],
      'p_shift': request['p_shift'],
      'p_invoice': invoice,
      'p_method': 'card_terminal',
      'p_amount': request['p_amount'],
      'p_cash_tendered': 0,
      'p_terminal': request['p_terminal'],
      'p_reference': request['p_reference'],
      'p_verified': true,
      'p_language': request['p_language'],
    });
    return {
      ...result,
      'booking_id': booking,
      'order_id': order,
      'invoice_id': invoice,
      'booking_created': false,
    };
  }

  @override
  Future<Map<String, dynamic>> previewCashReturn(
    String invoice,
    double amount,
  ) => _call('preview_cashier_installment_refund', {
    'p_invoice': invoice,
    'p_method': 'cash',
    'p_amount': amount,
  });

  @override
  Future<Map<String, dynamic>> returnCashInstallment(
    Map<String, dynamic> request,
  ) => _call('confirm_cashier_installment_refund', {
    'p_request': request['p_request'],
    'p_shift': request['p_shift'],
    'p_invoice': request['p_invoice'],
    'p_method': 'cash',
    'p_amount': request['p_amount'],
    'p_reason': request['p_reason'],
    'p_quote_hash': request['p_quote_hash'],
    'p_qa_simulation': false,
  });

  @override
  Future<List<Map<String, dynamic>>> discountApprovers(String branch) async {
    if (actor == null || client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    final value = await client.rpc(
      'cashier_pin_discount_approval_roster',
      params: {'p_branch': branch},
    );
    if (value is! List) throw StateError('Approval roster unavailable');
    if (client.auth.currentUser?.id != actor) {
      throw StateError('Staff session changed');
    }
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> quoteBookingDiscount(
    String invoice,
    String mode,
    double value,
  ) => _call('quote_customer_booking_invoice_discount', {
    'p_invoice': invoice,
    'p_mode': mode,
    'p_value': value,
  });

  @override
  Future<Map<String, dynamic>> approveBookingDiscount(
    Map<String, dynamic> request,
  ) => _call('issue_cashier_booking_discount_approval', request);

  @override
  Future<Map<String, dynamic>> applyBookingDiscount(
    Map<String, dynamic> request,
  ) => _call('apply_cashier_booking_invoice_discount', request);
}

class CashierExistingBookingQueueScreen extends StatefulWidget {
  const CashierExistingBookingQueueScreen({
    super.key,
    this.client,
    required this.branch,
    this.gateway,
  });
  final SupabaseClient? client;
  final String branch;
  final CashierExistingBookingGateway? gateway;

  @override
  State<CashierExistingBookingQueueScreen> createState() =>
      _CashierExistingBookingQueueScreenState();
}

class _CashierExistingBookingQueueScreenState
    extends State<CashierExistingBookingQueueScreen> {
  late final CashierExistingBookingGateway gateway =
      widget.gateway ?? SupabaseCashierExistingBookingGateway(widget.client!);
  List<Map<String, dynamic>> bookings = [];
  List<Map<String, dynamic>> shifts = [];
  bool busy = true, failed = false;
  bool terminalManualEnabled = false;
  final collectingBookings = <String>{};
  final pendingRequests = <String, String>{};

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        busy = true;
        failed = false;
      });
    }
    try {
      final response = await gateway.list(widget.branch);
      final items = (response['items'] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(growable: false);
      final openShifts = (response['open_shifts'] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(growable: false);
      final terminalEnabled = response['terminal_manual_enabled'] == true;
      if (mounted) {
        setState(() {
          bookings = items;
          shifts = openShifts;
          terminalManualEnabled = terminalEnabled;
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String schedule(Map<String, dynamic> item) =>
      '${item['booking_date'] ?? ''} · ${'${item['booking_time'] ?? ''}'.substring(0, '${item['booking_time'] ?? ''}'.length.clamp(0, 5))}';

  String assignedStaff(Map<String, dynamic> item) =>
      (item['assigned_staff_names'] as List? ?? const [])
          .map((name) => '$name'.trim())
          .where((name) => name.isNotEmpty)
          .join(ar ? '، ' : ', ');

  Future<void> collect(Map<String, dynamic> item, {bool byCard = false}) async {
    if (shifts.isEmpty ||
        item['paid'] == true ||
        item['reward_covered'] == true ||
        item['invoice_total'] is! num ||
        (byCard && !terminalManualEnabled)) {
      return;
    }
    final bookingId = '${item['booking_id']}';
    if (collectingBookings.contains(bookingId)) return;
    setState(() => collectingBookings.add(bookingId));
    try {
      final shiftId = shifts.length == 1
          ? '${shifts.single['id']}'
          : await showModalBottomSheet<String>(
              context: context,
              builder: (sheetContext) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        t('اختر وردية مفتوحة', 'Choose an open shift'),
                      ),
                    ),
                    for (final shift in shifts)
                      ListTile(
                        leading: const Icon(Icons.point_of_sale_outlined),
                        title: Text('${shift['id']}'),
                        onTap: () =>
                            Navigator.pop(sheetContext, '${shift['id']}'),
                      ),
                  ],
                ),
              ),
            );
      if (!mounted || shiftId == null) return;
      final remaining = item['remaining_amount'] is num
          ? (item['remaining_amount'] as num).toDouble()
          : (item['invoice_total'] as num).toDouble();
      if (remaining <= 0) return;
      final accepted = await showDialog<Map<String, double>>(
        context: context,
        builder: (_) => _CashierExistingBookingCollectionDialog(
          invoiceId: '${item['invoice_id']}',
          invoiceTotal: (item['invoice_total'] as num).toDouble(),
          collected: (item['collected_amount'] as num?)?.toDouble() ?? 0,
          remaining: remaining,
          card: byCard,
        ),
      );
      if (accepted == null || !mounted) return;
      final amountValue = accepted['amount']!;
      final tenderValue = byCard ? 0.0 : accepted['tender']!;
      Map<String, dynamic>? terminalReceipt;
      if (byCard) {
        terminalReceipt = await _requestBookingTerminalReceipt(amountValue);
        if (terminalReceipt == null || !mounted) return;
      }
      final requestKey = byCard
          ? '$bookingId:card:$amountValue:${terminalReceipt!['p_reference']}'
          : '$bookingId:cash:$amountValue:$tenderValue';
      final requestId = pendingRequests.putIfAbsent(
        requestKey,
        newOrderRequestId,
      );
      try {
        final request = {
          'p_request': requestId,
          'p_shift': shiftId,
          'p_booking': bookingId,
          'p_order': item['order_id'],
          'p_invoice': item['invoice_id'],
          'p_amount': amountValue,
          'p_cash_tendered': tenderValue,
          'p_expected_total': item['invoice_total'],
          if (byCard) ...terminalReceipt!,
        };
        final response = byCard
            ? await gateway.collectCard(request)
            : await gateway.collect(request);
        if (response['booking_created'] == true ||
            response['invoice_id'] != item['invoice_id'] ||
            response['booking_id'] != bookingId) {
          throw StateError(
            'Booking receipt did not match the original booking',
          );
        }
        pendingRequests.remove(requestKey);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                response['payment_status'] == 'paid'
                    ? '${t('اكتمل تحصيل الفاتورة الأصلية', 'Original invoice fully collected')} · ${item['invoice_id']}'
                    : '${t(byCard ? 'سُجلت دفعة البطاقة بإيصال الطرفية' : 'سُجّلت الدفعة النقدية', byCard ? 'Card installment recorded from terminal receipt' : 'Cash installment recorded')} · ${t('المتبقي', 'Remaining')}: ${response['remaining_amount']} EGP',
              ),
            ),
          );
        }
        await load();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                t(
                  'تعذر تأكيد التحصيل. حدّث الحجوزات قبل إعادة المحاولة.',
                  'Collection was not confirmed. Refresh bookings before retrying.',
                ),
              ),
            ),
          );
        }
        await load();
      }
    } finally {
      if (mounted) setState(() => collectingBookings.remove(bookingId));
    }
  }

  Future<void> discountBooking(Map<String, dynamic> item) async {
    final bookingId = '${item['booking_id']}';
    final invoice = '${item['invoice_id']}';
    if (invoice.isEmpty ||
        item['paid'] == true ||
        ((item['collected_amount'] as num?)?.toDouble() ?? 0) > 0 ||
        collectingBookings.contains(bookingId)) {
      return;
    }
    final form = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _BookingDiscountDialog(),
    );
    if (form == null || !mounted) return;
    setState(() => collectingBookings.add(bookingId));
    try {
      final mode = '${form['mode']}';
      final value = (form['value'] as num).toDouble();
      final reason = '${form['reason']}'.trim();
      final quote = await gateway.quoteBookingDiscount(invoice, mode, value);
      final quoteHash = '${quote['original_terms_hash'] ?? ''}';
      final amount = (quote['discount_amount'] as num?)?.toDouble();
      if (quote['invoice_id'] != invoice ||
          quoteHash.isEmpty ||
          amount == null ||
          amount <= 0) {
        throw StateError('Original invoice quote could not be verified');
      }
      String? approvalToken;
      if (quote['cashier_can_apply'] != true) {
        final approvers = await gateway.discountApprovers(widget.branch);
        if (!mounted) return;
        if (approvers.isEmpty) {
          throw StateError('No authorized discount approver is available');
        }
        final manager = await _requestBookingDiscountManager(approvers, amount);
        if (manager == null || !mounted) return;
        final random = Random.secure();
        approvalToken = List<int>.generate(
          32,
          (_) => random.nextInt(256),
        ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
        final approvalRequest = newOrderRequestId();
        final tokenHash = sha256.convert(utf8.encode(approvalToken)).toString();
        final approval = await gateway.approveBookingDiscount({
          'p_request': approvalRequest,
          'p_invoice': invoice,
          'p_branch': widget.branch,
          'p_manager_worker': manager['worker_id'],
          'p_manager_pin': manager['pin'],
          'p_mode': mode,
          'p_value': value,
          'p_reason': reason,
          'p_token_hash': tokenHash,
        });
        if (approval['ok'] != true || approval['invoice_id'] != invoice) {
          throw StateError(
            approval['locked'] == true
                ? 'Manager PIN is temporarily locked'
                : 'Manager PIN or discount approval was rejected',
          );
        }
      }
      final requestKey = '$bookingId:$mode:$value:$reason';
      final requestId = pendingRequests.putIfAbsent(
        requestKey,
        newOrderRequestId,
      );
      final applied = await gateway.applyBookingDiscount({
        'p_request': requestId,
        'p_invoice': invoice,
        'p_mode': mode,
        'p_value': value,
        'p_reason': reason,
        'p_manager_approval_token': approvalToken,
      });
      if (applied['booking_invoice_reused'] != true ||
          applied['invoice_id'] != invoice ||
          applied['payment_recorded'] != false) {
        throw StateError('Discount did not update the original invoice');
      }
      pendingRequests.remove(requestKey);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${t('تم تطبيق الخصم على فاتورة الحجز الأصلية', 'Discount applied to the original booking invoice')} · ${applied['discount_amount']} EGP · $invoice',
            ),
          ),
        );
      }
      await load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر تطبيق الخصم. راجع صلاحيات الموظف وحالة الفاتورة ثم حدّث القائمة.',
                'Discount was not applied. Check employee permission and invoice status, then refresh.',
              ),
            ),
          ),
        );
      }
      await load();
    } finally {
      if (mounted) setState(() => collectingBookings.remove(bookingId));
    }
  }

  Future<void> returnCashInstallment(Map<String, dynamic> item) async {
    final bookingId = '${item['booking_id']}';
    final invoice = '${item['invoice_id']}';
    final available = (item['refundable_cash_amount'] as num?)?.toDouble() ?? 0;
    if (invoice.isEmpty ||
        item['paid'] == true ||
        item['can_return_cash'] != true ||
        available <= 0 ||
        shifts.isEmpty ||
        collectingBookings.contains(bookingId)) {
      return;
    }
    setState(() => collectingBookings.add(bookingId));
    try {
      final shiftId = shifts.length == 1
          ? '${shifts.single['id']}'
          : await showModalBottomSheet<String>(
              context: context,
              builder: (sheetContext) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        t('اختر وردية مفتوحة', 'Choose an open shift'),
                      ),
                    ),
                    for (final shift in shifts)
                      ListTile(
                        leading: const Icon(Icons.point_of_sale_outlined),
                        title: Text('${shift['id']}'),
                        onTap: () =>
                            Navigator.pop(sheetContext, '${shift['id']}'),
                      ),
                  ],
                ),
              ),
            );
      if (!mounted || shiftId == null) return;
      final form = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _CashierBookingCashReturnDialog(maximum: available),
      );
      if (!mounted || form == null) return;
      final amount = form['amount'] as double;
      final reason = '${form['reason']}';
      final quote = await gateway.previewCashReturn(invoice, amount);
      if (!mounted) return;
      if (quote['quote_only'] != true ||
          quote['financial_event_created'] != false ||
          quote['booking_invoice_reused'] != true ||
          quote['quote_hash'] is! String ||
          quote['amount'] is! num ||
          (quote['amount'] as num).toDouble() != amount) {
        throw StateError('Original booking refund quote could not be verified');
      }
      final returnConfirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('booking-cash-return-review'),
          title: Text(t('مراجعة رد الدفعة', 'Review cash return')),
          content: Text(
            '${t('الفاتورة الأصلية', 'Original invoice')}: $invoice\n'
            '${t('المبلغ', 'Amount')}: ${amount.toStringAsFixed(2)} EGP\n'
            '${t('الرصيد بعد الرد', 'Balance after return')}: ${quote['remaining_balance_after']} EGP\n'
            '${t('السبب', 'Reason')}: $reason',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t('رجوع', 'Back')),
            ),
            FilledButton(
              key: const ValueKey('booking-cash-return-confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(t('تأكيد رد النقد', 'Confirm cash return')),
            ),
          ],
        ),
      );
      if (!mounted || returnConfirmed != true) return;
      final requestKey = '$bookingId:return:$amount:$reason';
      final requestId = pendingRequests.putIfAbsent(
        requestKey,
        newOrderRequestId,
      );
      final result = await gateway.returnCashInstallment({
        'p_request': requestId,
        'p_shift': shiftId,
        'p_invoice': invoice,
        'p_amount': amount,
        'p_reason': reason,
        'p_quote_hash': quote['quote_hash'],
      });
      if (result['booking_invoice_reused'] != true ||
          result['invoice_id'] != invoice ||
          result['event_type'] != 'collection_refund' ||
          result['stock_reversed'] != false) {
        throw StateError('Cash return did not resolve to the original invoice');
      }
      pendingRequests.remove(requestKey);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${t('تم تسجيل رد الدفعة على الفاتورة الأصلية', 'Cash installment returned on the original invoice')} · $invoice · $amount EGP',
            ),
          ),
        );
      }
      await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر تسجيل رد النقد. تحقق من الصلاحية والوردية والرصيد ثم حدّث الحجوزات.',
                'Cash return was not confirmed. Check permission, shift and balance, then refresh bookings.',
              ),
            ),
          ),
        );
      }
      await load();
    } finally {
      if (mounted) setState(() => collectingBookings.remove(bookingId));
    }
  }

  Future<void> serviceReturns(Map<String, dynamic> item) async {
    final invoice = '${item['invoice_id'] ?? ''}';
    final bookingId = '${item['booking_id'] ?? ''}';
    if (invoice.isEmpty ||
        item['can_return_service'] != true ||
        shifts.isEmpty ||
        collectingBookings.contains(bookingId)) {
      return;
    }
    setState(() => collectingBookings.add(bookingId));
    try {
      final shiftId = shifts.length == 1
          ? '${shifts.single['id']}'
          : await showModalBottomSheet<String>(
              context: context,
              builder: (sheetContext) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        t('اختر وردية مفتوحة', 'Choose an open shift'),
                      ),
                    ),
                    for (final shift in shifts)
                      ListTile(
                        leading: const Icon(Icons.point_of_sale_outlined),
                        title: Text('${shift['id']}'),
                        onTap: () =>
                            Navigator.pop(sheetContext, '${shift['id']}'),
                      ),
                  ],
                ),
              ),
            );
      if (!mounted || shiftId == null) return;
      await showDialog<void>(
        context: context,
        builder: (_) => _CashierBookingServiceReturnsDialog(
          gateway: gateway,
          invoice: invoice,
          shift: shiftId,
          arabic: ar,
        ),
      );
      await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر فتح استردادات الخدمات. تحقق من صلاحيات الإدارة والوردية ثم حدّث الحجوزات.',
                'Service returns could not be opened. Check management permission and shift, then refresh bookings.',
              ),
            ),
          ),
        );
      }
      await load();
    } finally {
      if (mounted) setState(() => collectingBookings.remove(bookingId));
    }
  }

  Future<Map<String, dynamic>?> _requestBookingDiscountManager(
    List<Map<String, dynamic>> approvers,
    double amount,
  ) => showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _BookingDiscountManagerDialog(
      approvers: approvers,
      amount: amount,
      arabic: ar,
    ),
  );

  Future<Map<String, dynamic>?> _requestBookingTerminalReceipt(
    double amount,
  ) async {
    final terminal = TextEditingController();
    final reference = TextEditingController();
    var verified = false;
    try {
      return await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            key: const ValueKey('booking-card-terminal-dialog'),
            scrollable: true,
            title: Text(
              t('إثبات إيصال ماكينة البطاقة', 'Verify terminal receipt'),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${t('المبلغ', 'Amount')}: $amount EGP'),
                Text(
                  t(
                    'يُستخدم بعد نجاح العملية على ماكينة معتمدة فقط. لا تدخل رقم البطاقة أو بياناتها هنا.',
                    'Use only after the payment succeeds on an approved terminal. Never enter card details here.',
                  ),
                ),
                TextField(
                  key: const ValueKey('booking-card-terminal-id'),
                  controller: terminal,
                  decoration: InputDecoration(
                    labelText: t('معرّف الماكينة', 'Terminal ID'),
                  ),
                ),
                TextField(
                  key: const ValueKey('booking-card-reference'),
                  controller: reference,
                  decoration: InputDecoration(
                    labelText: t('مرجع الإيصال', 'Receipt reference'),
                  ),
                ),
                CheckboxListTile(
                  value: verified,
                  onChanged: (value) => update(() => verified = value == true),
                  title: Text(
                    t(
                      'تحققت من نجاح الدفع وإيصال الماكينة',
                      'I verified successful payment and its receipt',
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(t('إلغاء', 'Cancel')),
              ),
              FilledButton(
                onPressed:
                    verified &&
                        RegExp(r'^[A-Za-z0-9_-]{2,60}$')
                            .hasMatch(terminal.text.trim()) &&
                        RegExp(r'^[A-Za-z0-9._-]{4,80}$')
                            .hasMatch(reference.text.trim()) &&
                        !RegExp(r'[0-9]{12}').hasMatch(reference.text)
                    ? () => Navigator.pop(dialogContext, {
                        'p_terminal': terminal.text.trim(),
                        'p_reference': reference.text.trim(),
                        'p_verified': true,
                        'p_language': ar ? 'ar' : 'en',
                      })
                    : null,
                child: Text(t('تأكيد الإيصال', 'Confirm receipt')),
              ),
            ],
          ),
        ),
      );
    } finally {
      terminal.dispose();
      reference.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(t('حجوزات العملاء', 'Customer bookings')),
      actions: [
        IconButton(
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: busy
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: load,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (failed)
                  Text(
                    t(
                      'تعذر تحميل الحجوزات. تحقق من صلاحية الكاشير وإدارة الحجوزات لهذا الفرع.',
                      'Bookings could not be loaded. Check cashier and booking-management access for this branch.',
                    ),
                  ),
                if (!failed && bookings.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      t(
                        'لا توجد حجوزات قائمة لهذا الفرع.',
                        'No active bookings for this branch.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final item in bookings)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${item['service_name'] ?? ''} · ${item['plate_number'] ?? ''}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${item['customer_name'] ?? ''} · ${schedule(item)}',
                          ),
                          Text(
                            '${item['work_status'] ?? ''} · ${item['invoice_id'] ?? ''} · ${item['invoice_total'] ?? 0} EGP · ${t('المتبقي', 'Due')}: ${item['remaining_amount'] ?? item['invoice_total'] ?? 0} EGP',
                          ),
                          if (assignedStaff(item).isNotEmpty)
                            Text(
                              t('الموظف: ', 'Assigned: ') + assignedStaff(item),
                            ),
                          const SizedBox(height: 8),
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                key: ValueKey(
                                  'start_booking_${item['booking_id']}',
                                ),
                                onPressed: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          ServiceWorkScreen.forOrder(
                                            client: widget.client!,
                                            order: '${item['order_id']}',
                                          ),
                                    ),
                                  );
                                  await load();
                                },
                                icon: const Icon(Icons.play_arrow),
                                label: Text(t('بدء الخدمة', 'Start service')),
                              ),
                              FilledButton.icon(
                                key: ValueKey(
                                  'collect_booking_${item['booking_id']}',
                                ),
                                onPressed:
                                    item['paid'] == true ||
                                        item['reward_covered'] == true ||
                                        (item['invoice_total'] is num &&
                                            (item['invoice_total'] as num) <=
                                                0) ||
                                        shifts.isEmpty ||
                                        collectingBookings.contains(
                                          '${item['booking_id']}',
                                        )
                                    ? null
                                    : () => collect(item),
                                icon: const Icon(Icons.payments_outlined),
                                label: Text(
                                  item['paid'] == true
                                      ? t('تم التحصيل', 'Paid')
                                      : item['reward_covered'] == true
                                      ? t('مغطى بمكافأة', 'Reward covered')
                                      : t('تحصيل نقدي', 'Collect cash'),
                                ),
                              ),
                              if (item['can_return_cash'] == true &&
                                  item['paid'] != true &&
                                  (item['refundable_cash_amount'] as num? ??
                                          0) >
                                      0)
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'return_booking_cash_${item['booking_id']}',
                                  ),
                                  onPressed:
                                      shifts.isEmpty ||
                                          collectingBookings.contains(
                                            '${item['booking_id']}',
                                          )
                                      ? null
                                      : () => returnCashInstallment(item),
                                  icon: const Icon(
                                    Icons.keyboard_return_outlined,
                                  ),
                                  label: Text(
                                    t(
                                      'رد دفعة نقدية',
                                      'Return cash installment',
                                    ),
                                  ),
                                ),
                              if (item['can_return_service'] == true)
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'return_booking_service_${item['booking_id']}',
                                  ),
                                  onPressed:
                                      shifts.isEmpty ||
                                          collectingBookings.contains(
                                            '${item['booking_id']}',
                                          )
                                      ? null
                                      : () => serviceReturns(item),
                                  icon: const Icon(
                                    Icons.assignment_return_outlined,
                                  ),
                                  label: Text(
                                    t('استرداد خدمة', 'Return a service'),
                                  ),
                                ),
                              OutlinedButton.icon(
                                key: ValueKey(
                                  'discount_booking_${item['booking_id']}',
                                ),
                                onPressed:
                                    item['paid'] == true ||
                                        item['reward_covered'] == true ||
                                        ((item['collected_amount'] as num?)
                                                    ?.toDouble() ??
                                                0) >
                                            0 ||
                                        collectingBookings.contains(
                                          '${item['booking_id']}',
                                        )
                                    ? null
                                    : () => discountBooking(item),
                                icon: const Icon(Icons.discount_outlined),
                                label: Text(
                                  t('خصم على الفاتورة', 'Discount invoice'),
                                ),
                              ),
                              OutlinedButton.icon(
                                key: ValueKey(
                                  'collect_card_booking_${item['booking_id']}',
                                ),
                                onPressed:
                                    item['paid'] == true ||
                                        item['reward_covered'] == true ||
                                        shifts.isEmpty ||
                                        !terminalManualEnabled ||
                                        collectingBookings.contains(
                                          '${item['booking_id']}',
                                        )
                                    ? null
                                    : () => collect(item, byCard: true),
                                icon: const Icon(Icons.credit_card),
                                label: Text(
                                  t('تحصيل بالبطاقة', 'Collect by card'),
                                ),
                              ),
                              if (!terminalManualEnabled)
                                Text(
                                  t(
                                    'البطاقة جاهزة برمجيًا؛ تبقى معطلة حتى اعتماد إعداد الطرفية وتجهيز الجهاز.',
                                    'Card flow is prepared but remains disabled until terminal setup is approved and the device is ready.',
                                  ),
                                ),
                              if (item['paid'] == true ||
                                  ((item['collected_amount'] as num?)
                                              ?.toDouble() ??
                                          0) >
                                      0)
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'receipt_booking_${item['booking_id']}',
                                  ),
                                  onPressed: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => InvoiceDocumentsScreen(
                                          client: widget.client!,
                                          initialOrderId: '${item['order_id']}',
                                          role: 'cashier',
                                        ),
                                      ),
                                    );
                                    await load();
                                  },
                                  icon: const Icon(Icons.receipt_long_outlined),
                                  label: Text(
                                    item['paid'] == true
                                        ? t(
                                            'عرض / طباعة الإيصال',
                                            'View / print receipt',
                                          )
                                        : t(
                                            'عرض الدفعات والرصيد',
                                            'View collections and balance',
                                          ),
                                  ),
                                ),
                            ],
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

class _CashierBookingCashReturnDialog extends StatefulWidget {
  const _CashierBookingCashReturnDialog({required this.maximum});
  final double maximum;

  @override
  State<_CashierBookingCashReturnDialog> createState() =>
      _CashierBookingCashReturnDialogState();
}

class _CashierBookingCashReturnDialogState
    extends State<_CashierBookingCashReturnDialog> {
  late final amount = TextEditingController(text: maximum.toStringAsFixed(2));
  final reason = TextEditingController();
  bool invalid = false;

  double get maximum => widget.maximum;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    amount.dispose();
    reason.dispose();
    super.dispose();
  }

  void confirm() {
    final value = double.tryParse(amount.text.replaceAll(',', '.'));
    final why = reason.text.trim();
    if (value == null ||
        !value.isFinite ||
        value <= 0 ||
        value > maximum ||
        why.length < 5) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, {'amount': value, 'reason': why});
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('booking-cash-return-dialog'),
    title: Text(t('رد دفعة نقدية', 'Return cash installment')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${t('المتاح للرد', 'Cash available')}: ${maximum.toStringAsFixed(2)} EGP',
        ),
        TextField(
          key: const ValueKey('booking_return_amount'),
          controller: amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: t('مبلغ الرد', 'Return amount'),
            suffixText: 'EGP',
          ),
        ),
        TextField(
          key: const ValueKey('booking_return_reason'),
          controller: reason,
          maxLength: 500,
          decoration: InputDecoration(labelText: t('السبب', 'Reason')),
        ),
        if (invalid)
          Text(
            t(
              'أدخل مبلغًا ضمن النقد المتاح وسببًا من ٥ أحرف على الأقل.',
              'Enter an amount within cash available and a reason of at least 5 characters.',
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('إلغاء', 'Cancel')),
      ),
      FilledButton(
        key: const ValueKey('booking_return_confirm_form'),
        onPressed: confirm,
        child: Text(t('متابعة المعاينة', 'Continue to preview')),
      ),
    ],
  );
}

class _CashierExistingBookingCollectionDialog extends StatefulWidget {
  const _CashierExistingBookingCollectionDialog({
    required this.invoiceId,
    required this.invoiceTotal,
    required this.collected,
    required this.remaining,
    this.card = false,
  });

  final String invoiceId;
  final double invoiceTotal;
  final double collected;
  final double remaining;
  final bool card;

  @override
  State<_CashierExistingBookingCollectionDialog> createState() =>
      _CashierExistingBookingCollectionDialogState();
}

class _CashierExistingBookingCollectionDialogState
    extends State<_CashierExistingBookingCollectionDialog> {
  late final amount = TextEditingController(
    text: widget.remaining.toStringAsFixed(2),
  );
  late final tender = TextEditingController(
    text: widget.remaining.toStringAsFixed(2),
  );
  bool invalid = false;

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    amount.dispose();
    tender.dispose();
    super.dispose();
  }

  void confirm() {
    final amountValue = double.tryParse(amount.text.replaceAll(',', '.'));
    final tenderValue = double.tryParse(tender.text.replaceAll(',', '.'));
    if (amountValue == null ||
        !amountValue.isFinite ||
        amountValue <= 0 ||
        amountValue > widget.remaining ||
        (!widget.card &&
            (tenderValue == null ||
                !tenderValue.isFinite ||
                tenderValue < amountValue))) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, {
      'amount': amountValue,
      if (!widget.card) 'tender': tenderValue!,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.card
          ? t(
              'دفعة بطاقة للحجز القائم',
              'Card installment for existing booking',
            )
          : t('تحصيل الحجز القائم', 'Collect existing booking'),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${widget.invoiceId} · ${widget.invoiceTotal} EGP'),
        Text(
          '${t('المحصّل', 'Collected')}: ${widget.collected.toStringAsFixed(2)} EGP · ${t('المتبقي', 'Remaining')}: ${widget.remaining.toStringAsFixed(2)} EGP',
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('booking_collection_amount'),
          controller: amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: t('المبلغ المحصّل الآن', 'Amount collected now'),
            suffixText: 'EGP',
          ),
        ),
        if (!widget.card)
          TextField(
            key: const ValueKey('booking_cash_tender'),
            controller: tender,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: t('النقد المستلم', 'Cash tendered'),
              suffixText: 'EGP',
            ),
          ),
        if (invalid)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              t(
                'أدخل دفعة موجبة لا تتجاوز الرصيد، والنقد المستلم لا يقل عنها.',
                'Enter a positive installment within the balance and cash received at least equal to it.',
              ),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('إلغاء', 'Cancel')),
      ),
      FilledButton(
        onPressed: confirm,
        child: Text(t('تأكيد التحصيل', 'Confirm collection')),
      ),
    ],
  );
}

class _BookingDiscountDialog extends StatefulWidget {
  const _BookingDiscountDialog();

  @override
  State<_BookingDiscountDialog> createState() => _BookingDiscountDialogState();
}

class _BookingDiscountManagerDialog extends StatefulWidget {
  const _BookingDiscountManagerDialog({
    required this.approvers,
    required this.amount,
    required this.arabic,
  });

  final List<Map<String, dynamic>> approvers;
  final double amount;
  final bool arabic;

  @override
  State<_BookingDiscountManagerDialog> createState() =>
      _BookingDiscountManagerDialogState();
}

class _BookingDiscountManagerDialogState
    extends State<_BookingDiscountManagerDialog> {
  final pin = TextEditingController();
  String? workerId;
  bool invalidPin = false;
  bool get ar => widget.arabic;
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    if (widget.approvers.isNotEmpty) {
      workerId = '${widget.approvers.first['worker_id']}';
    }
  }

  @override
  void dispose() {
    pin.dispose();
    super.dispose();
  }

  void submit() {
    final value = pin.text;
    final valid =
        value.length == 6 &&
        value.codeUnits.every((digit) => digit >= 48 && digit <= 57);
    if (workerId == null || !valid) {
      setState(() => invalidPin = true);
      return;
    }
    Navigator.pop(context, {'worker_id': workerId, 'pin': value});
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('booking-manager-discount-dialog'),
    title: Text(t('موافقة مدير على الفاتورة', 'Manager approval for invoice')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${t('قيمة الخصم', 'Discount amount')}: ${widget.amount.toStringAsFixed(2)} EGP',
        ),
        DropdownButtonFormField<String>(
          initialValue: workerId,
          items: [
            for (final approver in widget.approvers)
              DropdownMenuItem(
                value: '${approver['worker_id']}',
                child: Text(
                  '${approver['full_name'] ?? t('مدير مخوّل', 'Authorized manager')}',
                ),
              ),
          ],
          onChanged: (value) => setState(() => workerId = value),
          decoration: InputDecoration(
            labelText: t('المدير المخوّل', 'Authorized manager'),
          ),
        ),
        TextField(
          key: const ValueKey('booking-manager-pin'),
          controller: pin,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => setState(() => invalidPin = false),
          decoration: InputDecoration(
            labelText: t('أدخل المدير PIN بنفسه', 'Manager enters their PIN'),
          ),
        ),
        if (invalidPin)
          Text(
            t('أدخل رمزًا صحيحًا من ٦ أرقام.', 'Enter a valid six-digit PIN.'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('إلغاء', 'Cancel')),
      ),
      FilledButton(
        onPressed: submit,
        child: Text(t('تحقق واعتماد', 'Verify and approve')),
      ),
    ],
  );
}

class _BookingDiscountDialogState extends State<_BookingDiscountDialog> {
  final value = TextEditingController(text: '10');
  final reason = TextEditingController();
  String mode = 'percentage';
  bool invalid = false;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    value.dispose();
    reason.dispose();
    super.dispose();
  }

  void confirm() {
    final parsed = double.tryParse(value.text.replaceAll(',', '.'));
    final why = reason.text.trim();
    if (parsed == null || !parsed.isFinite || parsed <= 0 || why.length < 5) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, {'mode': mode, 'value': parsed, 'reason': why});
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('booking-invoice-discount-dialog'),
    title: Text(t('خصم على الفاتورة الأصلية', 'Discount original invoice')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: mode,
          items: [
            DropdownMenuItem(
              value: 'percentage',
              child: Text(t('نسبة مئوية', 'Percentage')),
            ),
            DropdownMenuItem(
              value: 'fixed',
              child: Text(t('مبلغ ثابت', 'Fixed amount')),
            ),
          ],
          onChanged: (next) => setState(() => mode = next ?? mode),
          decoration: InputDecoration(
            labelText: t('نوع الخصم', 'Discount type'),
          ),
        ),
        TextField(
          key: const ValueKey('booking-invoice-discount-value'),
          controller: value,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: t('القيمة', 'Value')),
        ),
        TextField(
          key: const ValueKey('booking-invoice-discount-reason'),
          controller: reason,
          maxLength: 500,
          decoration: InputDecoration(
            labelText: t(
              'سبب الخصم (٥ أحرف على الأقل)',
              'Reason (at least 5 characters)',
            ),
          ),
        ),
        if (invalid)
          Text(
            t(
              'أدخل قيمة موجبة وسببًا واضحًا للخصم.',
              'Enter a positive value and a clear discount reason.',
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('إلغاء', 'Cancel')),
      ),
      FilledButton(onPressed: confirm, child: Text(t('متابعة', 'Continue'))),
    ],
  );
}

class _ServiceWorkQueueScreenState extends State<ServiceWorkQueueScreen> {
  List<Map<String, dynamic>> items = [];
  bool busy = true, failed = false, more = false;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        busy = true;
        failed = false;
      });
    }
    try {
      final response = await SupabaseServiceWorkGateway(widget.client)
          .queue(widget.branch);
      if (mounted) {
        setState(() {
          items = (response['items'] as List)
              .map((v) => Map<String, dynamic>.from(v as Map))
              .toList();
          more = response['more_available'] == true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => failed = true);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_say(context, 'طابور الخدمات', 'Service queue')),
      actions: [
        IconButton(
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: busy
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (failed)
                Text(
                  _say(
                    context,
                    'تعذر تحميل أعمال الفرع. حدّث القائمة.',
                    'Could not load branch work. Refresh the list.',
                  ),
                ),
              for (final item in items)
                Card(
                  child: ListTile(
                    leading: Icon(
                      item['vip'] == true
                          ? Icons.star
                          : Icons.build_circle_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: Text(
                      '${item['work_reference']} · ${(item['service'] as Map?)?['name'] ?? ''}',
                    ),
                    subtitle: Text(
                      '${item['plate_number'] ?? ''} · ${_statusText(context, item['work_status'] as String?)}',
                    ),
                    onTap: item['canonical_work_supported'] == true
                        ? () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ServiceWorkScreen.forOrder(
                                  client: widget.client,
                                  order: item['order_id'] as String,
                                ),
                              ),
                            );
                            await load();
                          }
                        : null,
                  ),
                ),
              if (more)
                Text(
                  _say(
                    context,
                    'تظهر أول ١٠٠ خدمة حسب أولوية الخادم.',
                    'Showing the first 100 services in server priority order.',
                  ),
                ),
            ],
          ),
  );
}
