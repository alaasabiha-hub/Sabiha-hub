import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cashier_invoice_draft.dart' show CashierCartGateway;
import 'cashier_session_binding.dart' show cashierPinSessionRejected;
import 'workflow.dart' show newOrderRequestId;

String cashierDraftCancellationFailure(Object failure, {required bool arabic}) {
  final code = failure is PostgrestException ? failure.code : null;
  if (code == '42501') {
    return arabic
        ? 'تعذر إلغاء المسودة من جلسة الكاشير أو الفرع الحالي. بقيت محفوظة دون تحصيل.'
        : 'This draft cannot be cancelled from the current cashier session or branch. It remains saved and unpaid.';
  }
  if (code == '40001') {
    return arabic
        ? 'تغيرت المسودة أثناء الإلغاء. حدّث القائمة ثم أعد المحاولة.'
        : 'The draft changed during cancellation. Refresh the list and retry.';
  }
  if (code == '55000') {
    return arabic
        ? 'صدرت فاتورة لهذه المسودة؛ استخدم مسار الإلغاء أو الاسترداد المصرح به.'
        : 'This draft has an issued invoice. Use the authorized cancellation or refund flow.';
  }
  if (code == '22023') {
    return arabic
        ? 'أدخل سبب إلغاء واضحًا من 5 إلى 500 حرف.'
        : 'Enter a clear cancellation reason between 5 and 500 characters.';
  }
  if (code == 'PGRST301' || code == '401') {
    return arabic
        ? 'انتهت جلسة الجهاز. أعد تسجيل PIN ثم حاول مجددًا؛ بقيت المسودة محفوظة.'
        : 'The device session expired. Sign in with PIN and retry; the draft remains saved.';
  }
  if (code != null && code.startsWith('PGRST')) {
    return arabic
        ? 'خدمة قاعدة البيانات غير متاحة مؤقتًا. بقيت المسودة محفوظة؛ حدّث القائمة لاحقًا.'
        : 'The database service is temporarily unavailable. The draft remains saved; refresh later.';
  }
  return arabic
      ? 'تعذر إلغاء المسودة. بقيت محفوظة؛ حدّث القائمة وحاول مرة أخرى.'
      : 'Could not cancel the draft. It remains saved; refresh the list and retry.';
}

class CashierOpenDraftsScreen extends StatefulWidget {
  const CashierOpenDraftsScreen({
    super.key,
    required this.gateway,
    required this.branch,
    this.onPinSessionRejected,
  });
  final CashierCartGateway gateway;
  final String branch;
  final VoidCallback? onPinSessionRejected;
  @override
  State<CashierOpenDraftsScreen> createState() =>
      _CashierOpenDraftsScreenState();
}

class _CashierOpenDraftsScreenState extends State<CashierOpenDraftsScreen> {
  final rows = <Map<String, dynamic>>[];
  bool busy = false, more = true, sessionInvalidated = false;
  StreamSubscription<void>? sessionSubscription;
  int generation = 0;
  String? error;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  static bool _isStillOpen(Map<String, dynamic> row) {
    if (row['state'] != 'issued') return row['state'] == 'open';
    // Fail open for an unknown server status so a legacy/unverified invoice is
    // never hidden from the cashier. The payment RPC remains authoritative.
    return !const {
      'paid',
      'refunded',
      'partially_refunded',
      'cancelled',
      'settled_by_credit',
      'covered_by_reward',
    }.contains(row['payment_status']);
  }

  Future<void> cancelDraft(Map<String, dynamic> row) async {
    if (!mounted || !widget.gateway.current || busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.gateway.call('cancel_cashier_draft', {
        'p_request': newOrderRequestId(),
        'p_branch': widget.branch,
        'p_draft': row['draft_id'],
        'p_version': row['version'],
        'p_reason': 'Cashier cancelled unpaid draft',
      });
      if (result['draft_id'] != row['draft_id'] ||
          result['state'] != 'cancelled' ||
          result['financial_operation'] != false) {
        throw StateError('Invalid draft cancellation receipt');
      }
      if (mounted) setState(() => busy = false);
      await load(reset: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'أُلغيت المسودة وسُجل الإجراء.',
              'Draft cancelled and the action was recorded.',
            ),
          ),
        ),
      );
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = cashierDraftCancellationFailure(failure, arabic: ar),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    sessionSubscription = widget.gateway.changes.listen((_) {
      if (!mounted) return;
      generation++;
      setState(() {
        sessionInvalidated = true;
        rows.clear();
        error = null;
        busy = false;
      });
    });
    load();
  }

  @override
  void dispose() {
    generation++;
    sessionSubscription?.cancel();
    super.dispose();
  }

  Future<void> load({bool reset = false}) async {
    if (busy || sessionInvalidated || !widget.gateway.current) return;
    final requestGeneration = generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final last = !reset && rows.isNotEmpty ? rows.last : null;
      final data = await widget.gateway.call('list_cashier_open_drafts', {
        'p_branch': widget.branch,
        'p_before_time': last?['updated_at'],
        'p_before_id': last?['draft_id'],
      });
      if (!mounted ||
          sessionInvalidated ||
          requestGeneration != generation ||
          !widget.gateway.current) {
        return;
      }
      if (data['scope'] != 'own_cashier_branch' ||
          data['loyalty_authorized'] != false) {
        throw StateError('Invalid scope');
      }
      setState(() {
        if (reset) rows.clear();
        rows.addAll(
          List<Map<String, dynamic>>.from(data['drafts']).where(_isStillOpen),
        );
        more = data['has_more'] == true;
      });
    } catch (e) {
      if (cashierPinSessionRejected(e)) {
        if (!mounted || requestGeneration != generation) return;
        setState(() {
          sessionInvalidated = true;
          rows.clear();
          error = null;
        });
        widget.onPinSessionRejected?.call();
        return;
      }
      if (mounted && requestGeneration == generation) {
        setState(
          () => error = t(
            'تعذر تحميل الفواتير المفتوحة.',
            'Unable to load open invoices.',
          ),
        );
      }
    } finally {
      if (mounted && requestGeneration == generation) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff5f7fa),
    appBar: AppBar(
      backgroundColor: const Color(0xff071a36),
      foregroundColor: Colors.white,
      title: Text(t('الفواتير المفتوحة', 'Open invoices')),
    ),
    body: sessionInvalidated || !widget.gateway.current
        ? Center(child: Text(t('أعد تسجيل الدخول.', 'Sign in again.')))
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                t(
                  'المسودات غير الصادرة والفواتير غير المسددة أو المسددة جزئيًا في هذا الفرع.',
                  'Unissued drafts and unpaid or partially paid invoices in this branch.',
                ),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => load(reset: true),
                child: Text(t('تحديث', 'Refresh')),
              ),
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (rows.isEmpty && !busy && error == null)
                Text(t('لا توجد مسودات محفوظة.', 'No saved drafts.')),
              for (final row in rows)
                Card(
                  child: ListTile(
                    title: Text(
                      row['customer_name']?.toString() ??
                          t('عميل لم يحدد بعد', 'Customer not selected'),
                    ),
                    subtitle: Text(
                      row['preliminary_unpriced'] == true
                          ? '${row['line_count']} ${t('بند', 'lines')} · ${t('مسودة غير مسعّرة — بانتظار مراجعة الضريبة؛ لا دفع أو فاتورة', 'Unpriced draft — tax review pending; no payment or invoice')}\n${t('طلب محفوظ', 'Request saved')}'
                          : row['line_count'] == 0
                          ? t(
                              'ابدأ باختيار العميل والسيارة؛ لم تُضف بنود أو تحصيل.',
                              'Select the customer and vehicle to begin; no lines or payment exist.',
                            )
                          : '${(row['car'] as Map?)?['plate_number'] ?? ''}\n${row['line_count']} ${t('بند', 'lines')} · ${row['total'] ?? '—'}${row['total'] == null ? '' : ' EGP'}\n${row['state'] == 'issued' ? '${t('فاتورة', 'Invoice')} ${row['invoice_number'] ?? ''} · ${t('المتبقي', 'Due')}: ${row['amount_outstanding'] ?? '—'} EGP · ${row['payment_status'] ?? t('تحتاج مراجعة الحالة', 'status needs review')}' : t('مسودة مفتوحة', 'Open draft')}',
                    ),
                    trailing: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (row['state'] == 'open')
                          IconButton(
                            key: ValueKey('cancel_draft_${row['draft_id']}'),
                            tooltip: t('إلغاء المسودة', 'Cancel draft'),
                            onPressed: busy ? null : () => cancelDraft(row),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onTap: busy
                        ? null
                        : () =>
                              Navigator.pop(context, row['draft_id'] as String),
                  ),
                ),
              if (more)
                OutlinedButton(
                  onPressed: busy ? null : () => load(),
                  child: Text(t('المزيد', 'More')),
                ),
            ],
          ),
  );
}
