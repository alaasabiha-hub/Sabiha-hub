import 'package:flutter/material.dart';

class OwnerWhatIfAssumptions {
  const OwnerWhatIfAssumptions({
    required this.salesVolumeChangePercent,
    required this.priceChangePercent,
    required this.additionalDiscountPercent,
    required this.variableCostPercent,
    this.hiringCost = 0,
    this.materialCost = 0,
    this.additionalFixedCost = 0,
    this.newBranchRevenue = 0,
    this.newBranchFixedCost = 0,
  });

  final double salesVolumeChangePercent;
  final double priceChangePercent;
  final double additionalDiscountPercent;
  final double variableCostPercent;
  final double hiringCost;
  final double materialCost;
  final double additionalFixedCost;
  final double newBranchRevenue;
  final double newBranchFixedCost;
}

double? ownerWhatIfExpandedProfit({
  required double? confirmedProfit,
  required double? recordedRevenue,
  required OwnerWhatIfAssumptions assumptions,
}) {
  final inputs = <double>[
    assumptions.salesVolumeChangePercent,
    assumptions.priceChangePercent,
    assumptions.additionalDiscountPercent,
    assumptions.variableCostPercent,
    assumptions.hiringCost,
    assumptions.materialCost,
    assumptions.additionalFixedCost,
    assumptions.newBranchRevenue,
    assumptions.newBranchFixedCost,
  ];
  if (confirmedProfit == null ||
      recordedRevenue == null ||
      !confirmedProfit.isFinite ||
      !recordedRevenue.isFinite ||
      recordedRevenue < 0 ||
      inputs.any((value) => !value.isFinite) ||
      assumptions.salesVolumeChangePercent < -100 ||
      assumptions.salesVolumeChangePercent > 500 ||
      assumptions.priceChangePercent < -100 ||
      assumptions.priceChangePercent > 500 ||
      assumptions.additionalDiscountPercent < 0 ||
      assumptions.additionalDiscountPercent > 50 ||
      assumptions.variableCostPercent < 0 ||
      assumptions.variableCostPercent > 100 ||
      inputs.skip(4).any((value) => value < 0)) {
    return null;
  }

  final existingScenarioRevenue =
      recordedRevenue *
      (1 + assumptions.salesVolumeChangePercent / 100) *
      (1 + assumptions.priceChangePercent / 100) *
      (1 - assumptions.additionalDiscountPercent / 100);
  final deltaRevenue = existingScenarioRevenue - recordedRevenue;
  final branchContribution =
      assumptions.newBranchRevenue *
          (1 - assumptions.variableCostPercent / 100) -
      assumptions.newBranchFixedCost;
  final scenarioProfit =
      confirmedProfit +
      deltaRevenue * (1 - assumptions.variableCostPercent / 100) +
      branchContribution -
      assumptions.hiringCost -
      assumptions.materialCost -
      assumptions.additionalFixedCost;
  return scenarioProfit.isFinite ? scenarioProfit : null;
}

double? ownerWhatIfProfit({
  required double? confirmedProfit,
  required double? recordedRevenue,
  required double? salesChangePercent,
  required double? variableCostPercent,
}) {
  if (confirmedProfit == null ||
      recordedRevenue == null ||
      salesChangePercent == null ||
      variableCostPercent == null ||
      !confirmedProfit.isFinite ||
      !recordedRevenue.isFinite ||
      !salesChangePercent.isFinite ||
      !variableCostPercent.isFinite ||
      recordedRevenue < 0 ||
      salesChangePercent < -100 ||
      salesChangePercent > 500 ||
      variableCostPercent < 0 ||
      variableCostPercent > 100) {
    return null;
  }
  final deltaRevenue = recordedRevenue * salesChangePercent / 100;
  final scenarioProfit =
      confirmedProfit + deltaRevenue * (1 - variableCostPercent / 100);
  return scenarioProfit.isFinite ? scenarioProfit : null;
}

class OwnerWhatIfPanel extends StatefulWidget {
  const OwnerWhatIfPanel({
    super.key,
    required this.facts,
    required this.arabic,
  });
  final List<Map<String, dynamic>> facts;
  final bool arabic;

  @override
  State<OwnerWhatIfPanel> createState() => _OwnerWhatIfPanelState();
}

class _OwnerWhatIfPanelState extends State<OwnerWhatIfPanel> {
  double? salesChange;
  double? priceChange;
  double? additionalDiscount;
  double? variableCost;
  final hiringCost = TextEditingController(text: '0');
  final materialCost = TextEditingController(text: '0');
  final additionalFixedCost = TextEditingController(text: '0');
  final newBranchRevenue = TextEditingController(text: '0');
  final newBranchFixedCost = TextEditingController(text: '0');

  @override
  void dispose() {
    hiringCost.dispose();
    materialCost.dispose();
    additionalFixedCost.dispose();
    newBranchRevenue.dispose();
    newBranchFixedCost.dispose();
    super.dispose();
  }

  double? value(String id) {
    final row = widget.facts.where((fact) => fact['id'] == id).firstOrNull;
    final raw = row?['value'];
    return raw is num && raw.isFinite ? raw.toDouble() : null;
  }

  String money(double amount) =>
      '${amount.toStringAsFixed(2)} ${widget.arabic ? 'جنيه' : 'EGP'}';

  double? amount(TextEditingController controller) =>
      double.tryParse(controller.text.trim());

  double? get expandedScenario {
    if (salesChange == null ||
        priceChange == null ||
        additionalDiscount == null ||
        variableCost == null) {
      return null;
    }
    return ownerWhatIfExpandedProfit(
      confirmedProfit: value('confirmed_net_profit'),
      recordedRevenue: value('confirmed_profit_basis_revenue'),
      assumptions: OwnerWhatIfAssumptions(
        salesVolumeChangePercent: salesChange!,
        priceChangePercent: priceChange!,
        additionalDiscountPercent: additionalDiscount!,
        variableCostPercent: variableCost!,
        hiringCost: amount(hiringCost) ?? double.nan,
        materialCost: amount(materialCost) ?? double.nan,
        additionalFixedCost: amount(additionalFixedCost) ?? double.nan,
        newBranchRevenue: amount(newBranchRevenue) ?? double.nan,
        newBranchFixedCost: amount(newBranchFixedCost) ?? double.nan,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final actualProfit = value('confirmed_net_profit');
    final revenue = value('confirmed_profit_basis_revenue');
    final scenario = expandedScenario;
    final t = widget.arabic;
    return Card(
      key: const ValueKey('owner-what-if-card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t ? 'افتراضات السيناريو' : 'Scenario assumptions'),
              if (actualProfit == null || revenue == null)
                Text(
                  t
                      ? 'المحاكاة غير متاحة حتى يؤكد تقييم الربح والإيراد للفترة.'
                      : 'Simulation is unavailable until the period revenue and profit are confirmed.',
                )
              else ...[
                Text(
                  '${t ? 'الإيراد قبل الضريبة في تقييم الربح' : 'Ex-tax revenue in profit assessment'}: ${money(revenue)}',
                ),
                Text(
                  '${t ? 'الربح التشغيلي المؤكد' : 'Confirmed operating profit'}: ${money(actualProfit)}',
                ),
                DropdownButtonFormField<double>(
                  key: const ValueKey('owner-what-if-sales-change'),
                  initialValue: salesChange,
                  decoration: InputDecoration(
                    labelText: t
                        ? 'تغير المبيعات المفترض (%)'
                        : 'Assumed sales change (%)',
                  ),
                  items: const [-50, -25, -10, 0, 10, 20, 50, 100]
                      .map(
                        (value) => DropdownMenuItem<double>(
                          value: value.toDouble(),
                          child: Text(value.toString()),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setState(() => salesChange = value),
                ),
                DropdownButtonFormField<double>(
                  key: const ValueKey('owner-what-if-price-change'),
                  initialValue: priceChange,
                  decoration: InputDecoration(
                    labelText: t
                        ? 'تغير السعر المفترض (%)'
                        : 'Assumed price change (%)',
                  ),
                  items: const [-25, -10, 0, 5, 10, 20, 50, 100]
                      .map(
                        (value) => DropdownMenuItem<double>(
                          value: value.toDouble(),
                          child: Text(value.toString()),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setState(() => priceChange = value),
                ),
                DropdownButtonFormField<double>(
                  key: const ValueKey('owner-what-if-discount-change'),
                  initialValue: additionalDiscount,
                  decoration: InputDecoration(
                    labelText: t
                        ? 'خصم إضافي مفترض (%)'
                        : 'Additional discount (%)',
                  ),
                  items: const [0, 2, 5, 10, 15, 25, 50]
                      .map(
                        (value) => DropdownMenuItem<double>(
                          value: value.toDouble(),
                          child: Text(value.toString()),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => additionalDiscount = value),
                ),
                DropdownButtonFormField<double>(
                  key: const ValueKey('owner-what-if-variable-cost'),
                  initialValue: variableCost,
                  decoration: InputDecoration(
                    labelText: t
                        ? 'التكلفة المتغيرة المفترضة من الزيادة (%)'
                        : 'Assumed variable cost on change (%)',
                  ),
                  items: const [0, 20, 40, 60, 80, 100]
                      .map(
                        (value) => DropdownMenuItem<double>(
                          value: value.toDouble(),
                          child: Text(value.toString()),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setState(() => variableCost = value),
                ),
                const SizedBox(height: 8),
                Text(
                  t
                      ? 'تكاليف إضافية مفترضة للفترة'
                      : 'Assumed additional costs for the period',
                ),
                _amountField(
                  'owner-what-if-hiring-cost',
                  t ? 'تكلفة العمالة الجديدة' : 'Additional hiring cost',
                  hiringCost,
                ),
                _amountField(
                  'owner-what-if-material-cost',
                  t ? 'تكلفة المواد الإضافية' : 'Additional material cost',
                  materialCost,
                ),
                _amountField(
                  'owner-what-if-fixed-cost',
                  t ? 'مصروفات ثابتة إضافية' : 'Additional fixed expenses',
                  additionalFixedCost,
                ),
                const SizedBox(height: 8),
                Text(
                  t
                      ? 'سيناريو فرع افتراضي (افتراضات يدوية)'
                      : 'Hypothetical branch (manual assumptions)',
                ),
                _amountField(
                  'owner-what-if-branch-revenue',
                  t
                      ? 'إيراد الفرع الإضافي قبل الضريبة'
                      : 'Additional branch ex-tax revenue',
                  newBranchRevenue,
                ),
                _amountField(
                  'owner-what-if-branch-cost',
                  t ? 'التكلفة الثابتة للفرع' : 'Additional branch fixed cost',
                  newBranchFixedCost,
                ),
                if (scenario != null)
                  Text(
                    '${t ? 'ربح السيناريو الحسابي' : 'Calculated scenario profit'}: ${money(scenario)}',
                    key: const ValueKey('owner-what-if-result'),
                  )
                else
                  Text(
                    t ? 'اختر افتراضات النسب الأربعة لعرض المحاكاة.' : 'Select all four percentage assumptions to calculate the scenario.',
                  ),
              ],
              Text(
                t
                    ? 'محاكاة افتراضية وليست توقعًا. تغير السعر والخصم لا يتنبأ بتغير الطلب؛ أدخل افتراض حجم المبيعات منفصلًا. التكاليف الإضافية والفرع افتراضات يدوية. لا يعاد احتساب الضريبة أو الرسوم أو مزيج الخدمات.'
                    : 'Scenario only, not a forecast. Price/discount do not predict demand; volume change is a separate assumption. Added costs and branch inputs are manual. Tax, fees and service mix are not recalculated.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _amountField(
    String key,
    String label,
    TextEditingController controller,
  ) => TextField(
    key: ValueKey(key),
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label),
    onChanged: (_) => setState(() {}),
  );
}
