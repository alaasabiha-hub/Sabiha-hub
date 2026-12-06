import 'package:flutter/material.dart';

const _reviewNavy = Color(0xff071a36);
const _reviewBlue = Color(0xff174b83);

typedef FinancialReviewAction = Future<void> Function({
  required String caseId,
  required String outcome,
  required String note,
});

typedef CashVarianceThresholdAction = Future<void> Function({
  required double reviewThresholdEgp,
  required double highThresholdEgp,
  required String reason,
});

class OwnerFinancialReviewPanel extends StatelessWidget {
  final List<Map<String, dynamic>> cases;
  final bool arabic;
  final bool loading;
  final bool unavailable;
  final bool thresholdsUnavailable;
  final bool savingThresholds;
  final Map<String, dynamic>? thresholds;
  final Future<void> Function() onRefresh;
  final FinancialReviewAction onReview;
  final CashVarianceThresholdAction? onSaveThresholds;

  const OwnerFinancialReviewPanel({
    super.key,
    required this.cases,
    required this.arabic,
    required this.loading,
    required this.unavailable,
    this.thresholdsUnavailable = false,
    this.savingThresholds = false,
    this.thresholds,
    required this.onRefresh,
    required this.onReview,
    this.onSaveThresholds,
  });

  String t(String ar, String en) => arabic ? ar : en;

  Future<void> _editThresholds(BuildContext context) async {
    final current = thresholds ?? const <String, dynamic>{};
    final result = await showDialog<(double, double, String)>(
      context: context,
      builder: (_) => _CashVarianceThresholdDialog(
        arabic: arabic,
        reviewThreshold: '${current['review_threshold_egp'] ?? ''}',
        highThreshold: '${current['high_threshold_egp'] ?? ''}',
      ),
    );
    if (result != null) {
      await onSaveThresholds?.call(
        reviewThresholdEgp: result.$1,
        highThresholdEgp: result.$2,
        reason: result.$3,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = cases.where((row) => row['review_status'] == 'open').length;
    final high = cases
        .where(
          (row) => row['review_status'] == 'open' && row['severity'] == 'high',
        )
        .length;
    return Card(
      key: const ValueKey('owner-financial-review'),
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.shield_outlined, color: _reviewBlue),
                    const SizedBox(width: 8),
                    Text(
                      t('مراجعة المؤشرات المالية', 'Financial review signals'),
                      style: const TextStyle(
                        color: _reviewNavy,
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  key: const ValueKey('financial-review-refresh'),
                  onPressed: loading ? null : onRefresh,
                  icon: loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.manage_search),
                  label: Text(t('فحص الآن', 'Scan now')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              t(
                'هذه مؤشرات لطلب المراجعة فقط، ولا تثبت التلاعب أو المخالفة.',
                'These are review signals only; they do not prove manipulation or misconduct.',
              ),
              style: TextStyle(color: Colors.blueGrey.shade700),
            ),
            if (onSaveThresholds != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('cash-variance-threshold-controls'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xfff5f8fc),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xffdbe4ef)),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t(
                            'حدود فرق الصندوق لهذا الفرع',
                            'Branch cash variance limits',
                          ),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (thresholds != null)
                          Text(
                            t(
                              'مراجعة من ${thresholds!['review_threshold_egp']} ج.م · عالية من ${thresholds!['high_threshold_egp']} ج.م',
                              'Review from EGP ${thresholds!['review_threshold_egp']} · High from EGP ${thresholds!['high_threshold_egp']}',
                            ),
                          )
                        else
                          Text(
                            thresholdsUnavailable
                                ? t(
                                    'تعذر تحميل الحدود الحالية.',
                                    'Current limits could not be loaded.',
                                  )
                                : t('جارٍ تحميل الحدود…', 'Loading limits…'),
                          ),
                      ],
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cash-variance-threshold-edit'),
                      onPressed: savingThresholds
                          ? null
                          : () => _editThresholds(context),
                      icon: savingThresholds
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.tune),
                      label: Text(t('تعديل الحدود', 'Adjust limits')),
                    ),
                  ],
                ),
              ),
            ],
            if (unavailable) ...[
              const SizedBox(height: 10),
              Text(
                t(
                  'تعذر تحميل سجل المراجعة. تحقق من صلاحية المالك واتصال QA.',
                  'Could not load review cases. Check owner access and QA connectivity.',
                ),
                style: const TextStyle(color: Colors.red),
              ),
            ] else ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _CountChip(label: t('مفتوحة', 'Open'), value: '$open'),
                  _CountChip(
                    label: t('عالية الخطورة', 'High severity'),
                    value: '$high',
                    high: true,
                  ),
                  _CountChip(
                    label: t('في الفترة', 'In period'),
                    value: '${cases.length}',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (cases.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    t(
                      'لا توجد مؤشرات محفوظة لهذه الفترة. اختر «فحص الآن» لتحديثها.',
                      'No saved signals for this period. Select “Scan now” to refresh them.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                )
              else
                ...cases.map(
                  (item) => _ReviewCaseTile(
                    item: item,
                    arabic: arabic,
                    onReview: onReview,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CashVarianceThresholdDialog extends StatefulWidget {
  final bool arabic;
  final String reviewThreshold;
  final String highThreshold;

  const _CashVarianceThresholdDialog({
    required this.arabic,
    required this.reviewThreshold,
    required this.highThreshold,
  });

  @override
  State<_CashVarianceThresholdDialog> createState() =>
      _CashVarianceThresholdDialogState();
}

class _CashVarianceThresholdDialogState
    extends State<_CashVarianceThresholdDialog> {
  late final TextEditingController review = TextEditingController(
    text: widget.reviewThreshold,
  );
  late final TextEditingController high = TextEditingController(
    text: widget.highThreshold,
  );
  final reason = TextEditingController();
  final formKey = GlobalKey<FormState>();
  String t(String arabic, String english) => widget.arabic ? arabic : english;

  @override
  void dispose() {
    review.dispose();
    high.dispose();
    reason.dispose();
    super.dispose();
  }

  String? validateAmount(String? value, {double? minimum}) {
    final amount = double.tryParse((value ?? '').trim());
    if (amount == null || amount <= 0 || amount > 50000) {
      return t('أدخل مبلغًا بين 0.01 و50000', 'Enter 0.01 to 50000');
    }
    if (minimum != null && amount < minimum) {
      return t(
        'يجب ألا يقل عن حد المراجعة',
        'Must be at least the review limit',
      );
    }
    if ((amount * 100 - (amount * 100).round()).abs() > 0.000001) {
      return t('استخدم منزلتين عشريتين كحد أقصى', 'Use at most 2 decimals');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('cash-variance-threshold-dialog'),
    title: Text(t('حدود مراجعة فرق الصندوق', 'Cash variance review limits')),
    content: Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const ValueKey('cash-variance-review-threshold'),
            controller: review,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: t('بدء المراجعة (جنيه)', 'Review from (EGP)'),
            ),
            validator: validateAmount,
          ),
          TextFormField(
            key: const ValueKey('cash-variance-high-threshold'),
            controller: high,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: t('خطورة عالية من (جنيه)', 'High severity from (EGP)'),
            ),
            validator: (value) => validateAmount(
              value,
              minimum: double.tryParse(review.text.trim()),
            ),
          ),
          TextFormField(
            key: const ValueKey('cash-variance-threshold-reason'),
            controller: reason,
            minLines: 2,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: t('سبب التعديل', 'Reason for change'),
            ),
            validator: (value) => (value ?? '').trim().length < 5
                ? t(
                    'اكتب سببًا من 5 أحرف على الأقل',
                    'Enter a reason of at least 5 characters',
                  )
                : null,
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'تُستخدم هذه الحدود للمراجعة فقط؛ لا توقف الدفع أو تغلق الوردية تلقائيًا.',
              'These limits only flag review signals; they do not block payments or close shifts.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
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
        key: const ValueKey('cash-variance-threshold-save'),
        onPressed: () {
          if (!formKey.currentState!.validate()) return;
          Navigator.pop(context, (
            double.parse(review.text.trim()),
            double.parse(high.text.trim()),
            reason.text.trim(),
          ));
        },
        child: Text(t('حفظ', 'Save')),
      ),
    ],
  );
}

class _CountChip extends StatelessWidget {
  final String label;
  final String value;
  final bool high;
  const _CountChip({
    required this.label,
    required this.value,
    this.high = false,
  });
  @override
  Widget build(BuildContext context) => Chip(
    avatar: high
        ? const Icon(Icons.priority_high, size: 17, color: Colors.red)
        : null,
    label: Text('$label: $value'),
    backgroundColor: high ? const Color(0xffffeeee) : const Color(0xffedf3fa),
    side: BorderSide(
      color: high ? const Color(0xffe4aaaa) : const Color(0xffccd9e8),
    ),
  );
}

class _ReviewCaseTile extends StatelessWidget {
  final Map<String, dynamic> item;
  final bool arabic;
  final FinancialReviewAction onReview;
  const _ReviewCaseTile({
    required this.item,
    required this.arabic,
    required this.onReview,
  });

  String t(String ar, String en) => arabic ? ar : en;
  String _severity(String value) => switch (value) {
    'high' => t('عالية', 'High'),
    'low' => t('منخفضة', 'Low'),
    _ => t('متوسطة', 'Medium'),
  };
  String _status(String value) => switch (value) {
    'no_issue_found' => t('لم يظهر خلل', 'No issue found'),
    'action_needed' => t('إجراء مطلوب', 'Action needed'),
    'monitor' => t('متابعة', 'Monitor'),
    _ => t('بانتظار المراجعة', 'Open'),
  };
  String _reason(String code, dynamic fallback) => switch (code) {
    'repeated_discounts' => t(
      'تكررت الخصومات في الفترة المحددة وتجاوز مجموعها حد المراجعة.',
      'Repeated discounts in the selected period exceeded the review threshold.',
    ),
    'discount_share_at_least_20_percent' => t(
      'الخصم يساوي 20% أو أكثر من القيمة قبل الخصم، وبحد أدنى 100 جنيه.',
      'Discount is at least 20% of the pre-discount amount and at least EGP 100.',
    ),
    'repeated_refunds' => t(
      'تكررت عمليات الاسترداد في الفترة المحددة وتجاوز مجموعها حد المراجعة.',
      'Repeated refunds in the selected period exceeded the review threshold.',
    ),
    'refund_amount_review' => t(
      'قيمة الاسترداد بلغت حد المراجعة.',
      'Refund amount reached the review threshold.',
    ),
    'invoice_cancellation_review' => t(
      'سُجل إلغاء فاتورة؛ راجع السبب وحالة الدفع والخدمة المرتبطة.',
      'Invoice cancellation was recorded; review its reason, payment status and linked service.',
    ),
    'cash_variance_at_close' => t(
      'يوجد فرق بين النقدية المتوقعة والمعدودة عند إغلاق الوردية.',
      'Counted cash differs from the expected amount at shift close.',
    ),
    'recorded_duplicate_or_idempotency_retry' => t(
      'سُجلت محاولة مكررة أو إعادة إرسال؛ قد تكون إعادة المحاولة سليمة.',
      'A duplicate attempt or idempotency retry was recorded; it may be benign.',
    ),
    'recorded_financial_permission_denial' => t(
      'سُجل رفض لمحاولة إجراء مالي؛ راجع الإجراء والصلاحية وقت المحاولة.',
      'A financial action denial was recorded; review the action and permission at that time.',
    ),
    'catalog_price_change_review' => t(
      'تغير سعر الصنف بنسبة بلغت حد المراجعة أو تجاوزته.',
      'Catalogue price change reached the review threshold.',
    ),
    'unusual_loyalty_adjustment' => t(
      'حركة نقاط كبيرة أو تصحيح يدوي يستدعي مطابقة البيع والموافقة.',
      'Large loyalty movement or manual adjustment needs sale and consent reconciliation.',
    ),
    'commission_ledger_differs_from_frozen_amount' => t(
      'دفتر العمولات يختلف عن قيمة العمولة المثبتة؛ طابق الإلغاءات والحركات.',
      'Commission ledger differs from its frozen amount; reconcile reversals and entries.',
    ),
    _ => '$fallback',
  };
  String _formatDate(dynamic raw) {
    final parsed = DateTime.tryParse('$raw')?.toLocal();
    if (parsed == null) return '$raw';
    return '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')} ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final severity = '${item['severity'] ?? 'medium'}';
    final unit = '${item['amount_unit'] ?? 'EGP'}';
    final amount = item['amount'];
    final localizedUnit = switch (unit) {
      'points' => t('نقطة', 'points'),
      'count' => t('عملية', 'events'),
      _ => unit,
    };
    final amountText = amount is num
        ? '${amount.toStringAsFixed(2)} $localizedUnit'
        : t('غير محدد', 'Not specified');
    final opened = item['review_status'] == 'open';
    final employee = '${item['employee_name'] ?? '—'}';
    return Card(
      key: ValueKey('financial-review-case-${item['case_id']}'),
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: const Color(0xfff7f9fc),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: severity == 'high'
              ? const Color(0xffe1a9a9)
              : const Color(0xffdce4ed),
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 7,
              children: [
                Text(
                  '${t('المعاملة', 'Transaction')}: ${item['transaction_number'] ?? '—'}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: _reviewNavy,
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    Chip(
                      label: Text(_severity(severity)),
                      backgroundColor: severity == 'high'
                          ? const Color(0xffffe5e5)
                          : const Color(0xfffff2dc),
                    ),
                    Chip(
                      label: Text(
                        _status('${item['review_status'] ?? 'open'}'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${t('الموظف', 'Employee')}: $employee · ${t('الفرع', 'Branch')}: ${arabic ? item['branch_name_ar'] ?? '—' : item['branch_name_en'] ?? '—'}',
            ),
            Text(
              '${t('التوقيت', 'Time')}: ${_formatDate(item['occurred_at'])} · ${t('المبلغ', 'Amount')}: $amountText',
            ),
            const SizedBox(height: 5),
            Text(
              '${t('سبب المراجعة', 'Review reason')}: ${_reason('${item['reason_code'] ?? ''}', item['reason'] ?? '')}',
              style: const TextStyle(color: _reviewNavy),
            ),
            if ('${item['review_note'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                '${t('نتيجة المراجعة', 'Review result')}: ${item['review_note']}',
              ),
            ],
            if (opened)
              Align(
                alignment: arabic
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: TextButton.icon(
                  key: ValueKey('financial-review-action-${item['case_id']}'),
                  onPressed: () => _showReviewDialog(context),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(
                    t('تسجيل نتيجة المراجعة', 'Record review outcome'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReviewDialog(BuildContext context) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _FinancialReviewDecisionDialog(arabic: arabic),
    );
    if (result == null || '${item['case_id'] ?? ''}'.isEmpty) return;
    await onReview(
      caseId: '${item['case_id']}',
      outcome: result.$1,
      note: result.$2,
    );
  }
}

class _FinancialReviewDecisionDialog extends StatefulWidget {
  final bool arabic;

  const _FinancialReviewDecisionDialog({required this.arabic});

  @override
  State<_FinancialReviewDecisionDialog> createState() =>
      _FinancialReviewDecisionDialogState();
}

class _FinancialReviewDecisionDialogState
    extends State<_FinancialReviewDecisionDialog> {
  final note = TextEditingController();
  var outcome = 'monitor';

  String t(String ar, String en) => widget.arabic ? ar : en;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('نتيجة مراجعة المؤشر', 'Review signal outcome')),
    content: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 460,
        maxHeight: MediaQuery.sizeOf(context).height * .65,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t(
                'اختر النتيجة واكتب ملاحظة توضح المراجعة.',
                'Choose an outcome and record a note explaining the review.',
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: outcome,
              items: [
                DropdownMenuItem(
                  value: 'monitor',
                  child: Text(t('متابعة', 'Monitor')),
                ),
                DropdownMenuItem(
                  value: 'no_issue_found',
                  child: Text(t('لم يظهر خلل', 'No issue found')),
                ),
                DropdownMenuItem(
                  value: 'action_needed',
                  child: Text(t('إجراء مطلوب', 'Action needed')),
                ),
              ],
              onChanged: (value) =>
                  setState(() => outcome = value ?? 'monitor'),
            ),
            TextField(
              controller: note,
              key: const ValueKey('financial-review-note'),
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: t(
                  'ملاحظة المراجعة (5 أحرف على الأقل)',
                  'Review note (at least 5 characters)',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('إغلاق', 'Cancel')),
      ),
      FilledButton(
        key: const ValueKey('financial-review-save'),
        onPressed: note.text.trim().length < 5
            ? null
            : () => Navigator.pop(context, (outcome, note.text.trim())),
        child: Text(t('حفظ النتيجة', 'Save outcome')),
      ),
    ],
  );
}
