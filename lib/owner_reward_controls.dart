import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'hr_payroll.dart' show hrRequestId;
import 'invoice_presentation.dart' show invoiceDate;

abstract class OwnerRewardReviewGateway {
  String? get actor;
  Stream<AuthState> get authChanges;
  Future<List<Map<String, dynamic>>> list(String? branch);
  Future<void> resolve(String request, String review, String note);
}

class SupabaseOwnerRewardReviewGateway implements OwnerRewardReviewGateway {
  SupabaseOwnerRewardReviewGateway(this.client)
    : _actor = client.auth.currentUser?.id;
  final SupabaseClient client;
  final String? _actor;
  @override
  String? get actor => client.auth.currentUser?.id;
  @override
  Stream<AuthState> get authChanges => client.auth.onAuthStateChange;
  bool get current => _actor != null && actor == _actor;

  @override
  Future<List<Map<String, dynamic>>> list(String? branch) async {
    if (!current) throw StateError('Owner session changed');
    final result = await client.rpc(
      'list_reward_refund_reviews',
      params: {'p_branch': branch},
    );
    if (!current) throw StateError('Owner session changed');
    if (result is! List) throw const FormatException('Invalid review list');
    return result
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();
  }

  @override
  Future<void> resolve(String request, String review, String note) async {
    if (!current) throw StateError('Owner session changed');
    await client.rpc(
      'resolve_reward_refund_review',
      params: {'p_request': request, 'p_review': review, 'p_note': note},
    );
    if (!current) throw StateError('Owner session changed');
  }
}

class OwnerRewardReviewPanel extends StatefulWidget {
  const OwnerRewardReviewPanel({
    super.key,
    required this.client,
    required this.branch,
    this.gateway,
  });
  final SupabaseClient client;
  final String? branch;
  final OwnerRewardReviewGateway? gateway;
  @override
  State<OwnerRewardReviewPanel> createState() => _ReviewState();
}

class _ReviewState extends State<OwnerRewardReviewPanel> {
  late OwnerRewardReviewGateway gateway;
  StreamSubscription<AuthState>? auth;
  String? boundActor;
  int generation = 0;
  List<Map<String, dynamic>>? rows;
  bool busy = false;
  String? error;
  final requests = <String, String>{};
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    gateway = widget.gateway ?? SupabaseOwnerRewardReviewGateway(widget.client);
    boundActor = gateway.actor;
    auth = gateway.authChanges.listen((event) {
      final nextActor = event.session?.user.id;
      if (nextActor == boundActor && event.event != AuthChangeEvent.signedOut) {
        return;
      }
      if (!mounted) return;
      setState(() {
        generation++;
        boundActor = nextActor;
        rows = null;
        requests.clear();
        busy = false;
        error = null;
      });
    });
  }

  @override
  void dispose() {
    generation++;
    auth?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant OwnerRewardReviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.gateway != widget.gateway) {
      generation++;
      gateway =
          widget.gateway ?? SupabaseOwnerRewardReviewGateway(widget.client);
      boundActor = gateway.actor;
      rows = null;
      requests.clear();
      busy = false;
      error = null;
      return;
    }
    if (oldWidget.branch != widget.branch) {
      generation++;
      rows = null;
      requests.clear();
      busy = false;
      error = null;
    }
  }

  bool current(int requestGeneration, String? branch, String? actor) =>
      mounted &&
      generation == requestGeneration &&
      widget.branch == branch &&
      gateway.actor != null &&
      gateway.actor == actor &&
      boundActor == actor;

  Future<void> load() async {
    final branch = widget.branch;
    final actor = gateway.actor;
    if (actor == null) {
      setState(() {
        generation++;
        rows = null;
        error = t('يلزم تسجيل دخول المالك.', 'Owner sign-in is required.');
      });
      return;
    }
    final requestGeneration = ++generation;
    setState(() => busy = true);
    try {
      final result = await gateway.list(branch);
      if (current(requestGeneration, branch, actor)) {
        setState(() {
          rows = result;
          error = null;
        });
      }
    } catch (_) {
      if (current(requestGeneration, branch, actor)) {
        setState(
          () => error = t(
            'تعذر تحميل مراجعات الاسترداد المصرح بها.',
            'Unable to load authorized refund reviews.',
          ),
        );
      }
    } finally {
      if (current(requestGeneration, branch, actor)) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> acknowledge(Map row) async {
    final branch = widget.branch;
    final actor = gateway.actor;
    if (actor == null || !mounted || busy) return;
    final dialogGeneration = generation;
    final review = '${row['review_id']}';
    if (review.isEmpty || row['acknowledged_at'] != null) return;
    final note = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('إقرار مراجعة الاسترداد', 'Acknowledge refund review')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t(
                'هذا إقرار مراجعة فقط: لا يُعفي من أثر الاسترداد ولا يُنشئ زيارات ولا يفرض مالاً بأثر رجعي.',
                'This acknowledges review only: no debt waiver, new visits or retroactive money charge.',
              ),
            ),
            TextField(
              controller: note,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: t('ملاحظة تدقيق صريحة', 'Explicit audit note'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('إقرار دون إعفاء', 'Acknowledge without waiver')),
          ),
        ],
      ),
    );
    final text = note.text.trim();
    // showDialog completes when its result is returned, before the route's
    // reverse transition necessarily removes the TextField from the tree.
    // Keep its controller alive through that transition.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    note.dispose();
    if (accepted != true ||
        text.length < 2 ||
        !current(dialogGeneration, branch, actor)) {
      return;
    }
    final signature = '$branch:$actor:$review:$text';
    final request = requests.putIfAbsent(signature, hrRequestId);
    final requestGeneration = ++generation;
    setState(() => busy = true);
    try {
      await gateway.resolve(request, review, text);
      if (!current(requestGeneration, branch, actor)) return;
      await load();
    } catch (_) {
      if (current(requestGeneration, branch, actor)) {
        setState(
          () => error = t(
            'الإقرار غير مؤكد. أعد المحاولة بنفس الملاحظة أو حدّث الحالة.',
            'Acknowledgment is unconfirmed. Retry with the same note or refresh status.',
          ),
        );
      }
    } finally {
      if (current(requestGeneration, branch, actor)) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      title: Text(
        t('مراجعات أثر استرداد الزيارات', 'Visit refund-effect reviews'),
      ),
      onExpansionChanged: (open) {
        if (open && rows == null && !busy) load();
      },
      childrenPadding: const EdgeInsets.all(16),
      children: [
        Text(
          t(
            'الإقرار لا يمحو الالتزام. تبقى تسوية الأثر من الزيارات المستقبلية المؤهلة وفق الشروط المحفوظة.',
            'Acknowledgment does not waive the obligation. Eligible future visits offset it according to the frozen terms.',
          ),
        ),
        if (error != null) Text(error!),
        if (busy) const LinearProgressIndicator(),
        if (rows != null && rows!.isEmpty)
          Text(
            t(
              'لا توجد مراجعات فعلية في هذا النطاق.',
              'No actual reviews exist in this scope.',
            ),
          ),
        for (final row in rows ?? <Map<String, dynamic>>[])
          ListTile(
            title: Text(
              '${t('مرجع مراجعة فعلي', 'Actual review reference')}: ${row['booking_number'] ?? row['invoice_number'] ?? row['review_id']}',
            ),
            subtitle: Text(
              '${row['mode'] == 'freeze_for_owner_review' ? t('تجميد للمراجعة', 'Frozen for review') : t('خصم الأثر من الزيارات المستقبلية', 'Offset against future visits')}\n${row['debt_outstanding'] == true ? t('ما زال أثر الاسترداد قائماً', 'Refund obligation remains outstanding') : t('لا يوجد أثر مستحق وفق الخادم', 'No outstanding obligation according to the server')}\n${row['acknowledged_at'] == null ? t('لم يُقر بعد', 'Not acknowledged') : invoiceDate({'issued_at': row['acknowledged_at']}, ar)}',
            ),
            trailing: row['acknowledged_at'] == null
                ? TextButton(
                    onPressed: busy ? null : () => acknowledge(row),
                    child: Text(t('مراجعة', 'Review')),
                  )
                : null,
          ),
        TextButton(
          onPressed: busy ? null : load,
          child: Text(t('تحديث المراجعات', 'Refresh reviews')),
        ),
      ],
    ),
  );
}
