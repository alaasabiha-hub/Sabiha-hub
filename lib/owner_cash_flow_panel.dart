import 'package:flutter/material.dart';

const _navy = Color(0xff071a36);
const _blue = Color(0xff174b83);

/// Owner-only evidence view for the branch-scoped, partial cash-flow estimate.
/// What-if values are calculated in memory and never written to the database.
class OwnerCashFlowPanel extends StatefulWidget {
  final Map<String, dynamic>? forecast;
  final bool arabic;
  final bool unavailable;
  final VoidCallback? onRecordBalance;

  const OwnerCashFlowPanel({
    super.key,
    required this.forecast,
    required this.arabic,
    required this.unavailable,
    this.onRecordBalance,
  });

  @override
  State<OwnerCashFlowPanel> createState() => _OwnerCashFlowPanelState();
}

class _OwnerCashFlowPanelState extends State<OwnerCashFlowPanel> {
  int selectedDays = 30;
  double collectionChange = 0;
  double variableChange = 0;
  final oneOff = TextEditingController(text: '0');

  bool get ar => widget.arabic;
  String t(String a, String e) => ar ? a : e;
  List<Map<String, dynamic>> get horizons =>
      (widget.forecast?['horizons'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
  Map<String, dynamic> get selected =>
      horizons.cast<Map<String, dynamic>?>().firstWhere(
        (item) => item?['days'] == selectedDays,
        orElse: () => null,
      ) ??
      const {};
  double? n(dynamic value) =>
      value is num && value.isFinite ? value.toDouble() : null;
  String money(dynamic value) {
    final valueNumber = n(value);
    return valueNumber == null
        ? t('غير متاح', 'Unavailable')
        : '${valueNumber.toStringAsFixed(2)} EGP';
  }

  @override
  void dispose() {
    oneOff.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.forecast;
    final history = Map<String, dynamic>.from(
      data?['history'] as Map? ?? const {},
    );
    final opening = Map<String, dynamic>.from(
      data?['opening_balance'] as Map? ?? const {},
    );
    final projected = n(selected['projected_known_liquidity']);
    final expectedCash = n(selected['expected_cash_collections']);
    final variableOutflow = n(selected['expected_variable_outflow']);
    final extraOutflow = double.tryParse(oneOff.text) ?? 0;
    final whatIf =
        projected == null || expectedCash == null || !extraOutflow.isFinite
        ? null
        : projected +
              expectedCash * collectionChange / 100 -
              (variableOutflow ?? 0) * variableChange / 100 -
              extraOutflow;
    final limitations = (data?['limitations'] as List? ?? const [])
        .whereType<String>();
    final deficit = selected['deficit_alert'] == true;

    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.account_balance_wallet_outlined, color: _blue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t('توقع التدفق النقدي', 'Cash-flow outlook'),
                    style: const TextStyle(
                      color: _navy,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (widget.onRecordBalance != null)
                  OutlinedButton.icon(
                    key: const ValueKey('cashflow-record-balance'),
                    onPressed: widget.onRecordBalance,
                    icon: const Icon(Icons.edit_note),
                    label: Text(t('تسجيل الرصيد', 'Record balance')),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              t(
                'تقدير إحصائي محدود من سجلات الفرع، وليس كشفًا بنكيًا أو ضمانًا للسيولة.',
                'A limited statistical estimate from branch records, not a bank statement or liquidity guarantee.',
              ),
              style: const TextStyle(color: _blue),
            ),
            const SizedBox(height: 12),
            if (widget.unavailable || data == null)
              ListTile(
                key: const ValueKey('cashflow-unavailable'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.info_outline, color: _blue),
                title: Text(
                  t(
                    'التوقع غير متاح حاليًا. يتطلب صلاحية مالك والاتصال ببيانات الفرع.',
                    'Forecast is unavailable. Owner access and branch data connectivity are required.',
                  ),
                ),
              )
            else ...[
              Wrap(
                spacing: 8,
                children: [7, 30, 90]
                    .map(
                      (days) => ChoiceChip(
                        key: ValueKey('cashflow-horizon-$days'),
                        label: Text(t('$days يوم', '$days days')),
                        selected: selectedDays == days,
                        onSelected: (_) => setState(() => selectedDays = days),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 8),
              if (deficit)
                Container(
                  key: ValueKey('cashflow-deficit-$selectedDays'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.orange.shade300),
                  ),
                  child: Text(
                    t(
                      'تنبيه: قد تتجاوز الالتزامات المعروفة الرصيد المسجل خلال هذه المدة. راجع المواعيد والالتزامات غير المؤكدة.',
                      'Alert: known obligations may exceed recorded balances within this horizon. Review due dates and unconfirmed obligations.',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth > 680;
                  final width = wide
                      ? (constraints.maxWidth - 12) / 2
                      : constraints.maxWidth;
                  final items = <(String, String, dynamic)>[
                    (
                      t('الإيراد المفوتر المتوقع', 'Expected invoiced revenue'),
                      'cashflow-revenue',
                      selected['expected_invoiced_revenue'],
                    ),
                    (
                      t('إجمالي التحصيل المتوقع', 'Expected total collections'),
                      'cashflow-collections',
                      selected['expected_collections_total'],
                    ),
                    (
                      t('التحصيل النقدي المتوقع', 'Expected cash collections'),
                      'cashflow-cash-collections',
                      selected['expected_cash_collections'],
                    ),
                    (
                      t('مصروفات ثابتة مستحقة', 'Known fixed expenses due'),
                      'cashflow-fixed-expenses',
                      selected['fixed_expense_due_known'],
                    ),
                    (
                      t(
                        'مصروفات متغيرة مستحقة/وتيرتها',
                        'Variable expenses due/run rate',
                      ),
                      'cashflow-variable-expenses',
                      selected['expected_variable_outflow'],
                    ),
                    (
                      t(
                        'السيولة الافتتاحية المسجلة',
                        'Recorded opening liquidity',
                      ),
                      'cashflow-opening-liquidity',
                      selected['opening_liquidity'],
                    ),
                    (
                      t(
                        'السيولة المعروفة المتوقعة',
                        'Projected known liquidity',
                      ),
                      'cashflow-known-liquidity',
                      selected['projected_known_liquidity'],
                    ),
                    (
                      t(
                        'رواتب مع تاريخ صرف غير مسجل',
                        'Payroll with no recorded due date',
                      ),
                      'cashflow-payroll-unknown',
                      selected['approved_payroll_open_due_date_unknown'],
                    ),
                    (
                      t(
                        'عمولات الموظفين وتوقيت الصرف مجهول',
                        'Staff commissions with unknown payout timing',
                      ),
                      'cashflow-commission-unknown',
                      selected['employee_commission_payment_timing_unknown'],
                    ),
                    (
                      t(
                        'مشتريات وتوقيت الدفع غير معلوم',
                        'Purchases with unknown payment timing',
                      ),
                      'cashflow-purchase-unknown',
                      selected['purchase_orders_payment_timing_unknown'],
                    ),
                    (
                      t(
                        'رصيد موردين مستلم وتاريخ سداده غير مسجل',
                        'Received supplier balance with no recorded payment date',
                      ),
                      'cashflow-supplier-balance-unknown',
                      data['supplier_settlement_reconciliation'] is Map
                          ? (data['supplier_settlement_reconciliation']
                                as Map)['received_supplier_balance_payment_timing_unknown']
                          : null,
                    ),
                    (
                      t(
                        'تسويات موردين مسجلة خلال 84 يومًا',
                        'Supplier settlements recorded in the last 84 days',
                      ),
                      'cashflow-supplier-settlements-84d',
                      data['supplier_settlement_reconciliation'] is Map
                          ? (data['supplier_settlement_reconciliation']
                                as Map)['recorded_external_outflow_last_84_days']
                          : null,
                    ),
                    (
                      t(
                        'مصروفات غير مدفوعة خارج الأفق/بلا موعد',
                        'Unpaid expenses outside horizon/without date',
                      ),
                      'cashflow-expenses-unknown',
                      selected['unpaid_expenses_due_date_unknown_or_after_horizon'],
                    ),
                  ];
                  return Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: items
                        .map(
                          (item) => SizedBox(
                            width: width,
                            child: ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              tileColor: const Color(0xfff5f7fa),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              title: Text(
                                item.$1,
                                style: const TextStyle(fontSize: 12),
                              ),
                              subtitle: Text(
                                money(item.$3),
                                key: ValueKey(item.$2),
                                style: const TextStyle(
                                  color: _navy,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              ),
              if (selected['expected_noncash_collections_timing_unknown'] !=
                  null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    t(
                      'التحصيل غير النقدي ${money(selected['expected_noncash_collections_timing_unknown'])} معروض منفصلًا ولا يدخل في تقدير السيولة قبل معرفة موعد التسوية.',
                      'Non-cash collections ${money(selected['expected_noncash_collections_timing_unknown'])} are shown separately and excluded from liquidity until settlement timing is known.',
                    ),
                    style: const TextStyle(fontSize: 12, color: _blue),
                  ),
                ),
              const Divider(height: 24),
              Row(
                children: [
                  const Icon(Icons.auto_awesome, color: _blue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t(
                        'محاكاة What-if للتدفق النقدي',
                        'Cash-flow What-if scenario',
                      ),
                      style: const TextStyle(
                        color: _navy,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Text(
                    t(
                      'لا تحفظ أو تغير السجلات',
                      'Does not save or change records',
                    ),
                    style: const TextStyle(fontSize: 11, color: _blue),
                  ),
                ],
              ),
              if (projected == null || expectedCash == null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    t(
                      'المحاكاة غير متاحة حتى يتوفر رصيد حالي موثق وتاريخ تحصيل كافٍ.',
                      'Scenario simulation is unavailable until a verified current balance and sufficient collection history are available.',
                    ),
                  ),
                )
              else ...[
                _scenarioSlider(
                  key: const ValueKey('cashflow-collections-scenario'),
                  label: t('تغير التحصيل النقدي', 'Cash collection change'),
                  value: collectionChange,
                  onChanged: (value) =>
                      setState(() => collectionChange = value),
                ),
                _scenarioSlider(
                  key: const ValueKey('cashflow-variable-expense-scenario'),
                  label: t('تغير المصروف المتغير', 'Variable expense change'),
                  value: variableChange,
                  onChanged: (value) => setState(() => variableChange = value),
                ),
                TextField(
                  key: const ValueKey('cashflow-one-off-scenario'),
                  controller: oneOff,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: t(
                      'مصروف استثنائي افتراضي',
                      'Hypothetical one-off outflow',
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Text(
                  '${t('السيولة المعروفة في السيناريو', 'Known liquidity in scenario')}: ${money(whatIf)}',
                  key: const ValueKey('cashflow-what-if-result'),
                  style: const TextStyle(
                    color: _navy,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              const Divider(height: 24),
              Text(
                t('اكتمال البيانات', 'Data sufficiency'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                t(
                  'أسابيع التحصيل النشطة ${history['active_collection_weeks'] ?? 0}/12 — عمليات ${history['payment_event_count'] ?? 0}. الأساس: وسيط الأسابيع المكتملة؛ لا تُستنتج مواعيد الرواتب أو العمولات أو الدفع للموردين.',
                  'Active collection weeks ${history['active_collection_weeks'] ?? 0}/12 — events ${history['payment_event_count'] ?? 0}. Basis: median of complete weeks; payroll, commission, and supplier payment dates are not inferred.',
                ),
                style: const TextStyle(fontSize: 12, color: _blue),
              ),
              Text(
                t(
                  'الرواتب ذات موعد صرف غير معروف: ${money(data['payroll_due_date_unknown_amount'])}. عمولات العمالة التشغيلية ذات حالة دفع غير معروفة: ${money(selected['operational_commission_payment_status_unknown'])}.',
                  'Payroll with unknown due date: ${money(data['payroll_due_date_unknown_amount'])}. Operational commissions with unknown payment status: ${money(selected['operational_commission_payment_status_unknown'])}.',
                ),
                style: const TextStyle(fontSize: 12, color: _blue),
              ),
              if (opening.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    t(
                      'لم يسجل المالك رصيدًا حاليًا بعد؛ لذلك لا تظهر سيولة متوقعة أو تنبيهات عجز.',
                      'The owner has not recorded current balances, so projected liquidity and deficit alerts are withheld.',
                    ),
                  ),
                ),
              if (limitations.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(t('حدود التوقع', 'Forecast limitations')),
                    children: [
                      for (final limitation in limitations)
                        ListTile(
                          dense: true,
                          title: Text(
                            limitation,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _scenarioSlider({
    required Key key,
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
  }) => Row(
    key: key,
    children: [
      SizedBox(
        width: 190,
        child: Text(
          '$label (${value.toStringAsFixed(0)}%)',
          style: const TextStyle(fontSize: 12),
        ),
      ),
      Expanded(
        child: Slider(
          value: value,
          min: -100,
          max: 200,
          divisions: 30,
          onChanged: onChanged,
        ),
      ),
    ],
  );
}
