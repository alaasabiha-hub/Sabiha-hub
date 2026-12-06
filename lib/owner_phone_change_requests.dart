import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class OwnerPhoneChangeGateway {
  Future<List<Map<String, dynamic>>> listPending();
  Future<Map<String, dynamic>> decide({
    required String requestId,
    required bool approve,
    required String reason,
    required bool independentlyCheckedNumberControl,
  });
}

class SupabaseOwnerPhoneChangeGateway implements OwnerPhoneChangeGateway {
  const SupabaseOwnerPhoneChangeGateway(this.client);
  final SupabaseClient client;

  @override
  Future<List<Map<String, dynamic>>> listPending() async {
    final data = await client.rpc('list_customer_phone_change_requests');
    if (data is! List) return const [];
    return data.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  @override
  Future<Map<String, dynamic>> decide({
    required String requestId,
    required bool approve,
    required String reason,
    required bool independentlyCheckedNumberControl,
  }) async => Map<String, dynamic>.from(
    await client.rpc(
      'decide_customer_phone_change',
      params: {
        'p_request': requestId,
        'p_decision': approve ? 'approve' : 'reject',
        'p_evidence_type': approve
            ? (independentlyCheckedNumberControl
                  ? 'in_person_customer_control'
                  : null)
            : null,
        'p_reason': reason,
      },
    ) as Map,
  );
}

class OwnerPhoneChangeRequestsScreen extends StatefulWidget {
  const OwnerPhoneChangeRequestsScreen({super.key, required this.gateway});
  final OwnerPhoneChangeGateway gateway;

  @override
  State<OwnerPhoneChangeRequestsScreen> createState() =>
      _OwnerPhoneChangeRequestsScreenState();
}

class _OwnerPhoneChangeRequestsScreenState
    extends State<OwnerPhoneChangeRequestsScreen> {
  List<Map<String, dynamic>> requests = const [];
  bool loading = true;
  String? error;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.gateway.listPending();
      if (mounted) setState(() => requests = result);
    } catch (_) {
      if (mounted) {
        setState(() {
          requests = const [];
          error = t(
            'تعذر تحميل الطلبات؛ تحقق من صلاحية المالك والاتصال.',
            'Could not load requests; check owner access and connection.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> decide(Map<String, dynamic> request, bool approve) async {
    final result = await showDialog<_PhoneReviewDecision>(
      context: context,
      builder: (context) => _PhoneReviewDialog(
        approve: approve,
        customerName: '${request['customer_name'] ?? ''}',
        requestedPhone: '${request['requested_phone'] ?? ''}',
        arabic: ar,
      ),
    );
    if (result == null) return;
    try {
      await widget.gateway.decide(
        requestId: '${request['request_id']}',
        approve: approve,
        reason: result.reason,
        independentlyCheckedNumberControl: result.numberControlChecked,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            approve
                ? t(
                    'تم اعتماد تغيير رقم الاتصال بعد المراجعة.',
                    'Contact change approved after review.',
                  )
                : t(
                    'تم رفض الطلب وتسجيل السبب.',
                    'Request rejected and reason recorded.',
                  ),
          ),
        ),
      );
      await refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر حفظ قرار المالك. لم يتغير الرقم.',
                'Could not save the owner decision. The number was not changed.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        t('طلبات تغيير أرقام العملاء', 'Customer phone change requests'),
      ),
      actions: [
        IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null
        ? Center(child: Text(error!))
        : requests.isEmpty
        ? Center(child: Text(t('لا توجد طلبات معلقة.', 'No pending requests.')))
        : ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: requests.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final row = requests[index];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${row['customer_name'] ?? t('عميل', 'Customer')} · ${row['email'] ?? ''}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        '${t('الرقم الحالي', 'Current number')}: ${row['previous_phone']}\n${t('الرقم المطلوب', 'Requested number')}: ${row['requested_phone']}',
                        textDirection: TextDirection.ltr,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        t(
                          'البريد الموثق وإعادة تسجيل الدخول يثبتان الوصول إلى الحساب فقط، ولا يثبتان ملكية الرقم. لا تعتمد إلا بعد فحص مستقل حضوري لقدرة العميل على استخدام الرقم الجديد. لا يُنقل سجل أو ولاء؛ يظل مربوطًا بمعرّف الحساب الحالي.',
                          'Verified email and reauthentication prove account access only, not ownership of the number. Approve only after independently checking in person that the customer controls the new number. No history or loyalty is transferred; it remains attached to the same account ID.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () => decide(row, true),
                            icon: const Icon(Icons.verified_user_outlined),
                            label: Text(
                              t(
                                'اعتماد بعد تحقق حضوري',
                                'Approve after in-person check',
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => decide(row, false),
                            icon: const Icon(Icons.close),
                            label: Text(t('رفض الطلب', 'Reject request')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
  );
}

class _PhoneReviewDecision {
  const _PhoneReviewDecision(this.reason, this.numberControlChecked);
  final String reason;
  final bool numberControlChecked;
}

class _PhoneReviewDialog extends StatefulWidget {
  const _PhoneReviewDialog({
    required this.approve,
    required this.customerName,
    required this.requestedPhone,
    required this.arabic,
  });
  final bool approve;
  final String customerName;
  final String requestedPhone;
  final bool arabic;
  @override
  State<_PhoneReviewDialog> createState() => _PhoneReviewDialogState();
}

class _PhoneReviewDialogState extends State<_PhoneReviewDialog> {
  final reason = TextEditingController();
  bool checked = false;
  @override
  void initState() {
    super.initState();
    reason.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    reason.removeListener(_refresh);
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String t(String a, String e) => widget.arabic ? a : e;
    final approve = widget.approve;
    return AlertDialog(
      title: Text(
        t(
          approve ? 'تأكيد مراجعة تغيير الرقم' : 'رفض طلب تغيير الرقم',
          approve
              ? 'Confirm phone change review'
              : 'Reject phone change request',
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.customerName} · ${widget.requestedPhone}',
              textDirection: TextDirection.ltr,
            ),
            if (approve) ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: checked,
                onChanged: (value) => setState(() => checked = value ?? false),
                title: Text(
                  t(
                    'تحققت حضوريًا وبشكل مستقل من سيطرة العميل على الرقم الجديد. البريد وحده ليس دليلًا.',
                    'I independently verified in person that the customer controls the new number. Email alone is not evidence.',
                  ),
                ),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
            TextField(
              key: const Key('phone-change-review-reason'),
              controller: reason,
              minLines: 2,
              maxLines: 4,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: t(
                  'سبب وملخص المراجعة (10 أحرف على الأقل)',
                  'Review reason and summary (at least 10 characters)',
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: reason.text.trim().length < 10 || (approve && !checked)
              ? null
              : () => Navigator.pop(
                  context,
                  _PhoneReviewDecision(reason.text.trim(), checked),
                ),
          child: Text(
            t(
              approve ? 'اعتماد' : 'تأكيد الرفض',
              approve ? 'Approve' : 'Confirm rejection',
            ),
          ),
        ),
      ],
    );
  }
}
