import 'package:flutter/material.dart';

import 'workflow.dart' show newOrderRequestId;

final _fleetUuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
);

List<Map<String, dynamic>> validateCashierFleetOptions(
  Map<String, dynamic> response,
  String branch,
) {
  if (response['branch_id'] != branch ||
      response['read_only_context'] != true ||
      response['invoice_issue_ready'] != false ||
      response['credit_posting_ready'] != false ||
      response['vehicle_binding_required'] != true ||
      response['tax_configuration'] != 'use_branch_policy_at_invoice_time' ||
      response['items'] is! List) {
    throw StateError('Unverified fleet options');
  }
  final rows = <Map<String, dynamic>>[];
  for (final raw in response['items'] as List) {
    if (raw is! Map) throw StateError('Unverified fleet contract');
    final row = Map<String, dynamic>.from(raw);
    if (!_fleetUuid.hasMatch('${row['party_id']}') ||
        !_fleetUuid.hasMatch('${row['activation_id']}') ||
        row['branch_id'] != branch ||
        row['contract_status'] != 'active' ||
        row['invoice_issue_ready'] != false ||
        row['credit_posting_ready'] != false ||
        row['vehicles'] is! List ||
        row['service_rates'] is! List) {
      throw StateError('Unverified fleet contract');
    }
    for (final vehicle in row['vehicles'] as List) {
      if (vehicle is! Map ||
          !_fleetUuid.hasMatch('${vehicle['vehicle_id']}') ||
          (vehicle['plate_number'] as String? ?? '').isEmpty) {
        throw StateError('Unverified fleet vehicle');
      }
    }
    for (final rate in row['service_rates'] as List) {
      if (rate is! Map ||
          !_fleetUuid.hasMatch('${rate['service_id']}') ||
          rate['payable_egp'] is! num ||
          !(rate['payable_egp'] as num).isFinite ||
          (rate['payable_egp'] as num) < 0) {
        throw StateError('Unverified fleet service rate');
      }
    }
    rows.add(row);
  }
  return rows;
}

Map<String, dynamic> validateCashierFleetBinding({
  required Map<String, dynamic> response,
  required String branch,
  required String draft,
  required int draftVersion,
  required int oldBindingVersion,
  required String party,
  required String vehicle,
  required String activation,
  required Set<String> serviceIds,
}) {
  final raw = response['snapshot'];
  if (response['bound'] != true ||
      response['price_quote_ready'] != true ||
      response['invoice_issue_ready'] != true ||
      response['credit_posting_ready'] != false ||
      response['draft_id'] != draft ||
      response['draft_version'] != draftVersion ||
      response['binding_version'] != oldBindingVersion + 1 ||
      raw is! Map) {
    throw StateError('Unverified fleet binding');
  }
  final snapshot = Map<String, dynamic>.from(raw);
  if (snapshot['party_id'] != party ||
      snapshot['vehicle_id'] != vehicle ||
      snapshot['activation_id'] != activation ||
      snapshot['branch_id'] != branch ||
      snapshot['invoice_issue_ready'] != false ||
      snapshot['credit_posting_ready'] != false ||
      snapshot['tax_configuration'] != 'use_branch_policy_at_invoice_time' ||
      snapshot['service_rates'] is! List) {
    throw StateError('Unverified fleet binding snapshot');
  }
  final rates = <String>{};
  for (final rawRate in snapshot['service_rates'] as List) {
    if (rawRate is! Map) throw StateError('Unverified fleet rate');
    final rate = Map<String, dynamic>.from(rawRate);
    final id = '${rate['service_id']}';
    final amount = rate['contract_price_egp'];
    if (!_fleetUuid.hasMatch(id) ||
        !serviceIds.contains(id) ||
        !rates.add(id) ||
        amount is! num ||
        !amount.isFinite ||
        amount < 0 ||
        rate['currency'] != 'EGP') {
      throw StateError('Unverified fleet rate');
    }
  }
  if (!rates.containsAll(serviceIds)) {
    throw StateError('Contract rate missing for a service');
  }
  final quote = validateCashierFleetContractQuote(
    response['contract_quote'],
    branch: branch,
    party: party,
    vehicle: vehicle,
    activation: activation,
    serviceIds: serviceIds,
  );
  if (snapshot['invoice_issue_ready'] != false ||
      snapshot['credit_posting_ready'] != false ||
      snapshot.containsKey('credit_limit_egp')) {
    throw StateError('Unverified fleet binding capability');
  }
  return {
    'binding_version': response['binding_version'],
    'snapshot': snapshot,
    'contract_quote': quote,
  };
}

/// Validates the server's frozen contract price quote. This is still only a
/// quote: the invoice RPC rechecks current contract terms before issuance.
Map<String, dynamic> validateCashierFleetContractQuote(
  dynamic raw, {
  required String branch,
  required String party,
  required String vehicle,
  required String activation,
  required Set<String> serviceIds,
}) {
  if (raw is! Map) throw StateError('Missing reviewed fleet quote');
  final quote = Map<String, dynamic>.from(raw);
  final fleet = quote['fleet_contract_snapshot'];
  if (quote['kind'] != 'cashier_fleet_reviewed_quote_v1' ||
      quote['quote_only'] != true ||
      quote['can_issue'] != true ||
      quote['earned_commission'] != false ||
      quote['eta_submission_enabled'] != false ||
      quote['contract_tax_override'] != false ||
      quote['vehicle_pricing_ready'] != true ||
      quote['staff_configuration_complete'] is! bool ||
      quote['total'] is! num ||
      !(quote['total'] as num).isFinite ||
      (quote['total'] as num) < 0 ||
      quote.containsKey('credit_limit_egp') ||
      fleet is! Map ||
      fleet['party_id'] != party ||
      fleet['vehicle_id'] != vehicle ||
      fleet['activation_id'] != activation ||
      fleet['branch_id'] != branch ||
      fleet['tax_configuration'] != 'use_branch_policy_at_invoice_time' ||
      fleet['invoice_snapshot_required'] != true ||
      fleet['terms_immutable'] != true ||
      fleet.containsKey('credit_limit_egp') ||
      quote['lines'] is! List) {
    throw StateError('Unverified fleet contract quote');
  }
  final seenServiceIds = <String>{};
  for (final rawLine in quote['lines'] as List) {
    if (rawLine is! Map) throw StateError('Unverified fleet quote line');
    final line = Map<String, dynamic>.from(rawLine);
    if (line['item_type'] != 'service') continue;
    final itemId = '${line['item_id']}';
    final unitPrice = line['unit_price'];
    final quantity = line['quantity'];
    if (!_fleetUuid.hasMatch(itemId) ||
        !serviceIds.contains(itemId) ||
        unitPrice is! num ||
        !unitPrice.isFinite ||
        unitPrice < 0 ||
        quantity is! num ||
        !quantity.isFinite ||
        quantity < 1) {
      throw StateError('Unverified fleet quote line');
    }
    seenServiceIds.add(itemId);
  }
  if (!seenServiceIds.containsAll(serviceIds)) {
    throw StateError('Fleet quote is missing a contracted service');
  }
  return quote;
}

typedef CashierFleetRpc = Future<Map<String, dynamic>> Function(
  String,
  Map<String, dynamic>,
);

class CashierFleetDraftBinding extends StatefulWidget {
  const CashierFleetDraftBinding({
    super.key,
    required this.call,
    required this.branch,
    required this.draft,
    required this.draftVersion,
    required this.serviceIds,
    this.onContractQuoteReady,
    this.enabled = true,
  });
  final CashierFleetRpc call;
  final String branch, draft;
  final int draftVersion;
  final Set<String> serviceIds;
  final ValueChanged<Map<String, dynamic>>? onContractQuoteReady;
  final bool enabled;
  @override
  State<CashierFleetDraftBinding> createState() =>
      _CashierFleetDraftBindingState();
}

class _CashierFleetDraftBindingState extends State<CashierFleetDraftBinding> {
  List<Map<String, dynamic>> options = const [];
  Map<String, dynamic>? snapshot;
  String? partyId, activationId, vehicleId, error;
  int bindingVersion = 0;
  bool loading = false, loaded = false;
  Map<String, dynamic>? pendingCommand;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  Map<String, dynamic>? get contract => options
      .where(
        (row) =>
            row['party_id'] == partyId && row['activation_id'] == activationId,
      )
      .firstOrNull;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didUpdateWidget(covariant CashierFleetDraftBinding oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branch != widget.branch ||
        oldWidget.draft != widget.draft ||
        oldWidget.draftVersion != widget.draftVersion) {
      options = const [];
      snapshot = null;
      partyId = activationId = vehicleId = error = null;
      bindingVersion = 0;
      pendingCommand = null;
      loaded = false;
    }
  }

  Future<void> _load() async {
    if (!widget.enabled) return;
    setState(() {
      loading = true;
      error = null;
      pendingCommand = null;
    });
    try {
      final loadedOptions = validateCashierFleetOptions(
        await widget.call('list_cashier_fleet_contract_options', {
          'p_branch': widget.branch,
        }),
        widget.branch,
      );
      final current = await widget.call('get_cashier_fleet_draft_binding', {
        'p_branch': widget.branch,
        'p_draft': widget.draft,
      });
      if (!{'bound', 'unbound', 'stale'}.contains(current['state'])) {
        throw StateError('Unverified binding');
      }
      if (current['state'] == 'bound' &&
          (current['draft_version'] != widget.draftVersion ||
              current['bound_draft_version'] != widget.draftVersion ||
              current['snapshot'] is! Map)) {
        throw StateError('Stale binding');
      }
      if (!mounted) return;
      setState(() {
        loaded = true;
        options = loadedOptions;
        bindingVersion = (current['binding_version'] as num?)?.toInt() ?? 0;
        if (current['state'] == 'bound') {
          snapshot = Map<String, dynamic>.from(current['snapshot'] as Map);
          partyId = snapshot!['party_id'] as String?;
          activationId = snapshot!['activation_id'] as String?;
          vehicleId = snapshot!['vehicle_id'] as String?;
        } else if (current['state'] == 'stale') {
          error = t(
            'تغير العقد أو السيارة؛ أعد اختيار بيانات نشطة.',
            'The contract or vehicle changed. Select active records again.',
          );
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => error = t(
            'تعذر تحميل العقود أو الربط. لم تتغير الفاتورة.',
            'Could not load the contracts or binding. No invoice changed.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _bind() async {
    final selected = contract;
    if (!widget.enabled ||
        loading ||
        selected == null ||
        vehicleId == null ||
        widget.serviceIds.isEmpty) {
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      pendingCommand ??= {
        'p_request': newOrderRequestId(),
        'p_branch': widget.branch,
        'p_draft': widget.draft,
        'p_expected_draft_version': widget.draftVersion,
        'p_expected_binding_version': bindingVersion,
        'p_party': partyId,
        'p_vehicle': vehicleId,
        'p_activation': activationId,
      };
      final result = await widget.call(
        'bind_cashier_fleet_draft',
        Map<String, dynamic>.from(pendingCommand!),
      );
      final valid = validateCashierFleetBinding(
        response: result,
        branch: widget.branch,
        draft: widget.draft,
        draftVersion: widget.draftVersion,
        oldBindingVersion: bindingVersion,
        party: partyId!,
        vehicle: vehicleId!,
        activation: activationId!,
        serviceIds: widget.serviceIds,
      );
      if (!mounted) return;
      setState(() {
        bindingVersion = valid['binding_version'] as int;
        snapshot = valid['snapshot'] as Map<String, dynamic>;
        pendingCommand = null;
      });
      widget.onContractQuoteReady?.call(
        valid['contract_quote'] as Map<String, dynamic>,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => error = t(
            'لم يؤكد الخادم الربط. حدّث الاختيارات؛ لم تصدر فاتورة ولم يسجل تحصيل.',
            'The server did not confirm the binding. Refresh; no invoice or payment was created.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = contract;
    final vehicles = selected?['vehicles'] as List? ?? const [];
    final rates = selected?['service_rates'] as List? ?? const [];
    return Card(
      key: const ValueKey('cashier_fleet_draft_binding'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('شركة أو أسطول (اختياري)', 'Company or fleet (optional)'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              t(
                'يعتمد سعر العقد للخدمات في معاينة الخادم. يظل الائتمان خاضعًا لمسار الفوترة والتحصيل المعتمد.',
                'Applies the contract service rates to the server quote. Credit remains subject to the approved billing and collection workflow.',
              ),
            ),
            if (loading) const LinearProgressIndicator(),
            if (!loaded && !loading)
              Text(
                t(
                  'حمّل عقود الفرع عند الحاجة؛ لا يُطلب اتصال إضافي أثناء فتح الطلب.',
                  'Load branch contracts when needed; opening a ticket makes no extra network call.',
                ),
              ),
            if (loaded && options.isEmpty && !loading && error == null)
              Text(
                t(
                  'لا توجد عقود نشطة لهذا الفرع.',
                  'No active contracts for this branch.',
                ),
              ),
            if (options.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey('fleet-party-$partyId-$activationId'),
                initialValue: partyId == null || activationId == null
                    ? null
                    : '$partyId|$activationId',
                decoration: InputDecoration(
                  labelText: t('الشركة والعقد', 'Company contract'),
                ),
                items: [
                  for (final row in options)
                    DropdownMenuItem(
                      value: '${row['party_id']}|${row['activation_id']}',
                      child: Text('${row['company_name']}'),
                    ),
                ],
                onChanged: loading || !widget.enabled
                    ? null
                    : (value) {
                        final row = options
                            .where(
                              (x) =>
                                  '${x['party_id']}|${x['activation_id']}' ==
                                  value,
                            )
                            .firstOrNull;
                        setState(() {
                          partyId = row?['party_id'] as String?;
                          activationId = row?['activation_id'] as String?;
                          vehicleId = null;
                          snapshot = null;
                          pendingCommand = null;
                        });
                      },
              ),
            if (selected != null)
              DropdownButtonFormField<String>(
                key: ValueKey('fleet-vehicle-$vehicleId-$partyId'),
                initialValue: vehicleId,
                decoration: InputDecoration(
                  labelText: t('سيارة الأسطول', 'Fleet vehicle'),
                ),
                items: [
                  for (final raw in vehicles)
                    DropdownMenuItem(
                      value: raw['vehicle_id'] as String,
                      child: Text(
                        [raw['plate_number'], raw['make'], raw['model']]
                            .whereType<String>()
                            .where((x) => x.isNotEmpty)
                            .join(' · '),
                      ),
                    ),
                ],
                onChanged: loading || !widget.enabled
                    ? null
                    : (value) => setState(() {
                        vehicleId = value;
                        snapshot = null;
                        pendingCommand = null;
                      }),
              ),
            if (selected != null)
              for (final raw in rates)
                if (raw is Map && widget.serviceIds.contains(raw['service_id']))
                  Text(
                    '${ar ? raw['name_ar'] : raw['name_en'] ?? raw['name_ar']}: ${raw['payable_egp']} EGP',
                  ),
            if (snapshot != null)
              Text(
                t(
                  'تم ربط الشركة والسيارة وتثبيت معاينة سعر العقد. يعاد التحقق من العقد عند إصدار الفاتورة؛ لم يُسجل تحصيل.',
                  'Company and vehicle are bound and the contract quote is frozen. The invoice flow rechecks the contract; no payment was recorded.',
                ),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: loading || !widget.enabled ? null : _load,
                  icon: const Icon(Icons.refresh),
                  label: Text(
                    loaded
                        ? t('تحديث العقود', 'Refresh contracts')
                        : t('تحميل العقود', 'Load contracts'),
                  ),
                ),
                FilledButton.icon(
                  onPressed:
                      loading ||
                          !widget.enabled ||
                          selected == null ||
                          vehicleId == null
                      ? null
                      : _bind,
                  icon: const Icon(Icons.link),
                  label: Text(t('ربط بطلب الكاشير', 'Bind to cashier ticket')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
