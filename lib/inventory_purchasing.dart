import 'app_config.dart';
import 'dropdown_options.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'workflow.dart' show newOrderRequestId;

String _t(BuildContext c, String ar, String en) =>
    Localizations.localeOf(c).languageCode == 'ar' ? ar : en;
String _egp(dynamic n) {
  final value = num.tryParse('$n');
  return value == null ? '—' : '${value.toStringAsFixed(2)} EGP';
}

String _digits(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    s = s.replaceAll(ar[i], '$i');
  }
  return s.trim().replaceAll('٫', '.');
}

/// Branch-scoped purchasing operations, backed by authenticated, audited RPCs.
class InventoryPurchasingPanel extends StatefulWidget {
  final SupabaseClient client;
  final String? branchId;
  final VoidCallback onStockChanged;
  final ValueChanged<String> onBranchSelected;
  const InventoryPurchasingPanel({
    super.key,
    required this.client,
    required this.branchId,
    required this.onStockChanged,
    required this.onBranchSelected,
  });
  @override
  State<InventoryPurchasingPanel> createState() =>
      _InventoryPurchasingPanelState();
}

class _InventoryPurchasingPanelState extends State<InventoryPurchasingPanel> {
  Map<String, dynamic>? data;
  bool loading = true, working = false;
  String? error;
  String supplierFilter = 'all';
  final supplierSearch = TextEditingController();
  final Map<String, String> requests = {};
  List<Map<String, dynamic>> rows(String k) =>
      List<Map<String, dynamic>>.from(data?[k] ?? []);
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant InventoryPurchasingPanel old) {
    super.didUpdateWidget(old);
    if (old.branchId != widget.branchId) load();
  }

  @override
  void dispose() {
    supplierSearch.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'get_inventory_context',
          params: {'p_branch': widget.branchId},
        ),
      );
      Map<String, dynamic>? salePolicy;
      try {
        salePolicy = Map<String, dynamic>.from(
          await widget.client.rpc(
            'get_inventory_sale_policy',
            params: {'p_branch': result['branch_id']},
          ),
        );
      } catch (_) {
        // Existing inventory read access remains useful if this newer policy
        // endpoint has not been deployed to a local/older test database.
      }
      Map<String, dynamic>? settlements;
      Map<String, dynamic>? returns;
      // Inventory access does not imply authority to read or record money.
      // The separate finance RPC deliberately fails closed for ordinary staff.
      try {
        settlements = Map<String, dynamic>.from(
          await widget.client.rpc(
            'get_inventory_supplier_settlement_context',
            params: {'p_branch': result['branch_id']},
          ),
        );
      } catch (_) {
        settlements = null;
      }
      // A return changes stock and produces a supplier credit-note record.
      // Keep its read/write route behind the separate finance authorization.
      try {
        returns = Map<String, dynamic>.from(
          await widget.client.rpc(
            'get_inventory_supplier_return_context',
            params: {'p_branch': result['branch_id']},
          ),
        );
      } catch (_) {
        returns = null;
      }
      if (mounted) {
        setState(
          () => data = {
            ...result,
            'sale_policy_info': salePolicy,
            'supplier_settlement_context': settlements,
            'supplier_return_context': returns,
          },
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          data = null;
          error = 'load';
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> saveSalePolicy(String value) async {
    final policy = data?['sale_policy_info'];
    if (working || policy is! Map || policy['is_owner'] != true) return;
    final request = newOrderRequestId();
    setState(() => working = true);
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'save_inventory_sale_policy',
          params: {
            'p_request': request,
            'p_branch': data!['branch_id'],
            'p_policy': value,
          },
        ),
      );
      if (result['branch_id'] != data!['branch_id'] ||
          result['policy'] != value) {
        throw StateError('Inventory policy confirmation did not match');
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                context,
                'تم حفظ سياسة المخزون لهذا الفرع.',
                'Inventory policy saved for this branch.',
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                context,
                'تعذر حفظ السياسة. يلزم دخول المالك، ولم يتغير إعداد الفرع.',
                'Could not save policy. Owner access is required; the branch setting was not changed.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> supplier() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _SupplierDialog(client: widget.client, branch: data!['branch_id']),
    );
    if (ok == true && mounted) {
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(context, 'تم حفظ المورد في QA.', 'Supplier saved.'),
            ),
          ),
        );
      }
    }
  }

  Future<void> editSupplier(Map<String, dynamic> value) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SupplierDialog(
        client: widget.client,
        branch: data!['branch_id'],
        existing: value,
      ),
    );
    if (ok == true && mounted) {
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(context, 'تم تحديث بيانات المورد.', 'Supplier updated.'),
            ),
          ),
        );
      }
    }
  }

  Future<void> changeSupplierStatus(
    Map<String, dynamic> value, {
    required bool archive,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SupplierStatusDialog(
        client: widget.client,
        branch: data!['branch_id'],
        supplier: value,
        archive: archive,
      ),
    );
    if (ok == true && mounted) {
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              archive
                  ? _t(
                      context,
                      'تمت أرشفة المورد مع الاحتفاظ بالسجلات.',
                      'Supplier archived; history was retained.',
                    )
                  : _t(
                      context,
                      'تمت إعادة تنشيط المورد.',
                      'Supplier reactivated.',
                    ),
            ),
          ),
        );
      }
    }
  }

  Future<void> purchase() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PurchaseDialog(
        client: widget.client,
        branch: data!['branch_id'],
        suppliers: uniqueDropdownRows(
          rows('suppliers').where((s) => s['is_active'] == true),
          'supplier_id',
        ),
        products: uniqueDropdownRows(
          rows(
            'products',
          ).where((p) => p['is_active'] == true && p['stock_quantity'] != null),
          'item_id',
        ),
      ),
    );
    if (ok == true && mounted) await load();
  }

  Future<void> cancel(Map<String, dynamic> purchase) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _CancelPurchaseDialog(client: widget.client, purchase: purchase),
    );
    if (ok == true && mounted) await load();
  }

  Future<void> count(Map<String, dynamic> product) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _StockCountDialog(client: widget.client, product: product),
    );
    if (ok == true && mounted) {
      await load();
      if (!mounted) return;
      widget.onStockChanged();
    }
  }

  Future<void> serviceRecipes() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ServiceMaterialRecipeDialog(
        client: widget.client,
        branch: data!['branch_id'],
      ),
    );
    if (ok == true && mounted) {
      await load();
      widget.onStockChanged();
    }
  }

  Future<void> receive(Map<String, dynamic> purchase) async {
    final lines = List<Map<String, dynamic>>.from(
      (purchase['lines'] as List? ?? const []).whereType<Map>().map(
        (line) => Map<String, dynamic>.from(line),
      ),
    );
    final selection = await showDialog<Map<String, int>>(
      context: context,
      builder: (_) => _ReceivePurchaseDialog(purchase: purchase, lines: lines),
    );
    if (selection == null || selection.isEmpty || !mounted) return;
    setState(() => working = true);
    final id = '${purchase['purchase_id']}';
    requests.putIfAbsent(id, newOrderRequestId);
    try {
      await widget.client.rpc(
        'receive_inventory_purchase',
        params: {
          'p_request': requests[id],
          'p_purchase': id,
          'p_lines': [
            for (final entry in selection.entries)
              {'item_id': entry.key, 'quantity': entry.value},
          ],
        },
      );
      if (mounted) {
        await load();
        requests.remove(id);
      }
      if (mounted) {
        widget.onStockChanged();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                context,
                'تعذر تأكيد الاستلام. حدّث السجل أو أعد المحاولة.',
                'Could not confirm receipt. Refresh the ledger or retry.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> settleSupplier(Map<String, dynamic> purchase) async {
    final finance = data?['supplier_settlement_context'];
    if (finance is! Map || finance['can_record_settlement'] != true) return;
    final purchases = (finance['purchases'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row));
    final settlement = purchases.cast<Map<String, dynamic>?>().firstWhere(
      (row) => row?['purchase_id'] == purchase['purchase_id'],
      orElse: () => null,
    );
    if (settlement == null) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SupplierSettlementDialog(
        client: widget.client,
        purchase: settlement,
      ),
    );
    if (ok != true || !mounted) return;
    await load();
  }

  Future<void> returnSupplierGoods(Map<String, dynamic> purchase) async {
    final finance = data?['supplier_return_context'];
    if (finance is! Map || finance['can_record_return'] != true) return;
    final purchases = (finance['purchases'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row));
    final selected = purchases.cast<Map<String, dynamic>?>().firstWhere(
      (row) => row?['purchase_id'] == purchase['purchase_id'],
      orElse: () => null,
    );
    if (selected == null) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _SupplierReturnDialog(client: widget.client, purchase: selected),
    );
    if (ok != true || !mounted) return;
    await load();
    if (mounted) widget.onStockChanged();
  }

  Future<void> markOrdered(Map<String, dynamic> purchase) async {
    final now = DateTime.now();
    final suggestedDays = (purchase['lines'] as List? ?? const [])
        .map(
          (line) =>
              int.tryParse('${line['supplier_lead_time_days'] ?? 0}') ?? 0,
        )
        .fold<int>(0, (a, b) => a > b ? a : b);
    final today = DateTime(now.year, now.month, now.day);
    final eta = await showDatePicker(
      context: context,
      initialDate: today.add(Duration(days: suggestedDays)),
      firstDate: today,
      lastDate: DateTime(now.year + 1, now.month, now.day),
      helpText: _t(context, 'موعد التوريد المتوقع', 'Expected receipt date'),
    );
    if (eta == null || !mounted) return;
    setState(() => working = true);
    try {
      final purchaseId = '${purchase['purchase_id']}';
      final result = await widget.client.rpc(
        'mark_inventory_purchase_ordered',
        params: {
          'p_request': newOrderRequestId(),
          'p_purchase': purchaseId,
          'p_eta':
              '${eta.year.toString().padLeft(4, '0')}-${eta.month.toString().padLeft(2, '0')}-${eta.day.toString().padLeft(2, '0')}',
        },
      );
      if ('$result' != purchaseId) throw StateError('Order was not confirmed');
      await load();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = _t(
            context,
            'تعذر تأكيد طلب المورد. لم يتغير المخزون؛ أعد تحميل السجل قبل المحاولة.',
            'Could not confirm the supplier order. Stock was not changed; reload the ledger before retrying.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Widget heading(String ar, String en) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Text(
      _t(context, ar, en),
      style: Theme.of(context).textTheme.titleLarge,
    ),
  );
  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: LinearProgressIndicator(),
      );
    }
    if (error != null) {
      return Column(
        children: [
          Text(
            _t(
              context,
              'تعذر تحميل المشتريات أو حسابك غير مصرح له بإدارتها.',
              'Unable to load purchasing, or your account is not authorized.',
            ),
          ),
          TextButton(
            onPressed: load,
            child: Text(_t(context, 'إعادة المحاولة', 'Retry')),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(
          'المشتريات والموردون والجرد',
          'Purchases, suppliers & stock counts',
        ),
        if (AppConfig.multiBranchEnabled)
          DropdownButtonFormField<String>(
            key: ValueKey(data!['branch_id']),
            initialValue: validDropdownId(
              '${data!['branch_id']}',
              uniqueDropdownRows(rows('branches'), 'branch_id'),
              'branch_id',
            ),
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _t(context, 'فرع المشتريات', 'Purchasing branch'),
            ),
            items: [
              for (final b in uniqueDropdownRows(rows('branches'), 'branch_id'))
                DropdownMenuItem(
                  value: b['branch_id'] as String,
                  child: Text(
                    '${b[Localizations.localeOf(context).languageCode == 'ar' ? 'name_ar' : 'name_en']}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: working
                ? null
                : (v) {
                    if (v != null) widget.onBranchSelected(v);
                  },
          ),
        const SizedBox(height: 14),
        if (data?['sale_policy_info'] is Map) ...[
          heading('سياسة البيع عند نقص المخزون', 'Sales when stock is short'),
          if ((data!['sale_policy_info'] as Map)['is_owner'] == true)
            DropdownButtonFormField<String>(
              isExpanded: true,
              key: ValueKey(
                'inventory_sale_policy_${(data!['sale_policy_info'] as Map)['policy']}',
              ),
              initialValue: '${(data!['sale_policy_info'] as Map)['policy']}',
              decoration: InputDecoration(
                labelText: _t(
                  context,
                  'سياسة هذا الفرع',
                  'Policy for this branch',
                ),
              ),
              items: [
                DropdownMenuItem(
                  value: 'allow',
                  child: Text(
                    _t(
                      context,
                      'السماح بالبيع دون تعطيل',
                      'Allow sale without blocking',
                    ),
                  ),
                ),
                DropdownMenuItem(
                  value: 'warn',
                  child: Text(
                    _t(context, 'السماح مع تحذير', 'Allow with warning'),
                  ),
                ),
                DropdownMenuItem(
                  value: 'block',
                  child: Text(
                    _t(
                      context,
                      'منع البيع عند عدم كفاية المخزون',
                      'Block when stock is insufficient',
                    ),
                  ),
                ),
              ],
              onChanged: working
                  ? null
                  : (value) {
                      if (value != null) saveSalePolicy(value);
                    },
            )
          else
            Text(
              _t(
                context,
                'إعداد المالك الحالي: ${(data!['sale_policy_info'] as Map)['policy']}. التعديل متاح للمالك فقط.',
                'Current owner setting: ${(data!['sale_policy_info'] as Map)['policy']}. Only the owner can change it.',
              ),
            ),
          Text(
            _t(
              context,
              'تُسجّل الكميات الناقصة كعجز فعلي. لا تُحتسب تكلفة أو أرباح مؤكدة للكمية التي لا تتوفر لها تكلفة شراء موثقة.',
              'Short quantities are recorded as an actual deficit. Units without documented purchase cost are not reported as confirmed cost or profit.',
            ),
          ),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: working ? null : supplier,
              icon: const Icon(Icons.person_add_alt),
              label: Text(_t(context, 'إضافة مورد', 'Add supplier')),
            ),
            FilledButton.icon(
              onPressed:
                  working ||
                      rows('suppliers').isEmpty ||
                      !rows('products').any(
                        (p) =>
                            p['is_active'] == true &&
                            p['stock_quantity'] != null,
                      )
                  ? null
                  : purchase,
              icon: const Icon(Icons.add_shopping_cart),
              label: Text(_t(context, 'أمر شراء جديد', 'New purchase order')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('service_material_recipes'),
              onPressed: working ? null : serviceRecipes,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: Text(
                _t(context, 'مواد كل خدمة', 'Service material recipes'),
              ),
            ),
            IconButton(
              tooltip: _t(context, 'تحديث المشتريات', 'Refresh purchasing'),
              onPressed: working ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (working) const LinearProgressIndicator(),
        heading('الموردون', 'Suppliers'),
        TextField(
          key: const ValueKey('supplier_search'),
          controller: supplierSearch,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: _t(context, 'بحث عن مورد', 'Search suppliers'),
            prefixIcon: const Icon(Icons.search, size: 18),
          ),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey('supplier_filter_$supplierFilter'),
          initialValue: supplierFilter,
          decoration: InputDecoration(
            labelText: _t(context, 'الحالة', 'Status'),
          ),
          items: [
            DropdownMenuItem(
              value: 'all',
              child: Text(_t(context, 'الكل', 'All')),
            ),
            DropdownMenuItem(
              value: 'active',
              child: Text(_t(context, 'نشط', 'Active')),
            ),
            DropdownMenuItem(
              value: 'archived',
              child: Text(_t(context, 'مؤرشف', 'Archived')),
            ),
          ],
          onChanged: (value) => setState(() => supplierFilter = value ?? 'all'),
        ),
        if (rows('suppliers').isEmpty)
          Text(
            _t(
              context,
              'لم يُسجل مورد لهذا الفرع.',
              'No supplier recorded for this branch.',
            ),
          ),
        for (final s
            in uniqueDropdownRows(rows('suppliers'), 'supplier_id').where((s) {
              final active = s['is_active'] == true;
              final matchesStatus =
                  supplierFilter == 'all' ||
                  (supplierFilter == 'active' && active) ||
                  (supplierFilter == 'archived' && !active);
              final query = supplierSearch.text.trim().toLowerCase();
              final matchesSearch =
                  query.isEmpty ||
                  ['name', 'phone', 'contact_name'].any(
                    (key) => '${s[key] ?? ''}'.toLowerCase().contains(query),
                  );
              return matchesStatus && matchesSearch;
            }))
          Card(
            child: ListTile(
              leading: const Icon(Icons.local_shipping_outlined),
              title: Text('${s['name']}'),
              subtitle: Text(
                '${s['phone']} · ${s['contact_name'] ?? ''}\n${s['address'] ?? ''}\n${s['tax_reference']} · ${s['is_active'] == true ? _t(context, 'نشط', 'Active') : _t(context, 'مؤرشف', 'Archived')}',
              ),
              trailing: Wrap(
                spacing: 2,
                children: [
                  IconButton(
                    key: ValueKey('supplier_edit_${s['supplier_id']}'),
                    tooltip: _t(context, 'تعديل المورد', 'Edit supplier'),
                    onPressed: working ? null : () => editSupplier(s),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                  ),
                  IconButton(
                    key: ValueKey('supplier_status_${s['supplier_id']}'),
                    tooltip: s['is_active'] == true
                        ? _t(context, 'أرشفة المورد', 'Archive supplier')
                        : _t(
                            context,
                            'إعادة تنشيط المورد',
                            'Reactivate supplier',
                          ),
                    onPressed: working
                        ? null
                        : () => changeSupplierStatus(
                            s,
                            archive: s['is_active'] == true,
                          ),
                    icon: Icon(
                      s['is_active'] == true
                          ? Icons.archive_outlined
                          : Icons.unarchive_outlined,
                      size: 18,
                    ),
                  ),
                ],
              ),
            ),
          ),
        heading('الجرد الفعلي للمنتجات', 'Physical product counts'),
        Text(
          _t(
            context,
            'المنتج غير المعدود يحتاج إلى جرد فعلي قبل استلام المشتريات؛ لا نفترض رصيده صفرًا.',
            'Uncounted products need a physical count before purchase receipt; an opening balance of zero is not assumed.',
          ),
        ),
        for (final p in rows('products'))
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${p['name']}'),
                  Text(
                    '${_t(context, 'المخزون', 'Stock')}: ${p['stock_quantity'] ?? _t(context, 'غير معدود', 'Not counted')}',
                  ),
                  OutlinedButton(
                    onPressed: working ? null : () => count(p),
                    child: Text(_t(context, 'تسجيل الجرد', 'Record count')),
                  ),
                ],
              ),
            ),
          ),
        heading('أوامر الشراء — آخر 100', 'Purchase orders — latest 100'),
        for (final p in rows('purchases'))
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${p['supplier_name']} · ${p['invoice_reference']}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${_egp(p['total_cost'])} · ${p['status'] == 'received'
                        ? _t(context, 'مستلم', 'Received')
                        : p['status'] == 'partially_received'
                        ? _t(context, 'مستلم جزئيًا', 'Partially received')
                        : p['status'] == 'ordered'
                        ? _t(context, 'تم طلبه من المورد', 'Ordered from supplier')
                        : p['status'] == 'cancelled'
                        ? _t(context, 'ملغى', 'Cancelled')
                        : _t(context, 'بانتظار الاستلام', 'Awaiting receipt')}',
                  ),
                  if (p['expected_receipt_date'] != null)
                    Text(
                      '${_t(context, 'التوريد المتوقع', 'Expected')}: ${p['expected_receipt_date']}',
                    ),
                  for (final l in p['lines'] as List? ?? [])
                    Text(
                      '${l['name']} × ${l['quantity']} · ${_egp(l['unit_cost'])}'
                      '${(int.tryParse('${l['received_quantity'] ?? 0}') ?? 0) > 0 ? ' · ${_t(context, 'المستلم', 'Received')}: ${l['received_quantity']}' : ''}'
                      '${l['remaining_quantity'] != null ? ' · ${_t(context, 'المتبقي', 'Remaining')}: ${l['remaining_quantity']}' : ''}',
                    ),
                  for (final rawReceipt
                      in p['receipt_history'] as List? ?? const [])
                    if (rawReceipt is Map)
                      Container(
                        margin: const EdgeInsetsDirectional.only(top: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_t(context, 'إيصال استلام', 'Receipt')} ${'${rawReceipt['receipt_id']}'.split('-').first} · ${rawReceipt['received_at']}',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            if ('${rawReceipt['received_by_name'] ?? ''}'
                                .isNotEmpty)
                              Text(
                                '${_t(context, 'استلمه', 'Received by')}: ${rawReceipt['received_by_name']}',
                              ),
                            for (final rawLine
                                in rawReceipt['items'] as List? ?? const [])
                              if (rawLine is Map)
                                Text(
                                  '${rawLine['name']} × ${rawLine['quantity']} · ${_egp(rawLine['unit_cost'])}',
                                ),
                          ],
                        ),
                      ),
                  if (p['status'] == 'draft' ||
                      p['status'] == 'ordered' ||
                      p['status'] == 'partially_received')
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        if (p['status'] == 'draft' ||
                            (p['status'] == 'partially_received' &&
                                p['order_request'] == null)) ...[
                          OutlinedButton.icon(
                            onPressed: working ? null : () => markOrdered(p),
                            icon: const Icon(Icons.local_shipping_outlined),
                            label: Text(
                              _t(
                                context,
                                'تأكيد الطلب من المورد',
                                'Confirm supplier order',
                              ),
                            ),
                          ),
                        ],
                        OutlinedButton(
                          onPressed: working ? null : () => cancel(p),
                          child: Text(
                            p['status'] == 'draft'
                                ? _t(
                                    context,
                                    'إلغاء أمر الشراء',
                                    'Cancel purchase order',
                                  )
                                : _t(
                                    context,
                                    'إلغاء الكميات المتبقية',
                                    'Cancel remaining quantities',
                                  ),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: working ? null : () => receive(p),
                          icon: const Icon(Icons.inventory_2_outlined),
                          label: Text(
                            _t(
                              context,
                              'تسجيل الاستلام الفعلي',
                              'Record physical receipt',
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (p['cancel_reason'] != null) Text('${p['cancel_reason']}'),
                ],
              ),
            ),
          ),
        if (data?['supplier_settlement_context'] is Map) ...[
          heading('مطابقة سداد الموردين', 'Supplier settlement reconciliation'),
          Text(
            _t(
              context,
              'هذا سجل لتسويات مؤكدة تمت خارج النظام؛ لا يرسل تحويلًا أو ينفذ دفعًا. تُحتسب المستحقات على الكميات التي تم استلامها فعليًا فقط، ولا تُستنتج ضريبة.',
              'This records settlements already confirmed outside Sabiha Hub; it does not send or execute a payment. The outstanding amount is limited to physically received quantities, with no tax inferred.',
            ),
          ),
          for (final raw
              in (data!['supplier_settlement_context'] as Map)['purchases']
                      as List? ??
                  const [])
            if (raw is Map)
              Card(
                key: ValueKey('supplier-settlement-${raw['purchase_id']}'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${raw['supplier_name']} · ${raw['invoice_reference']}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        '${_t(context, 'المستلم فعليًا', 'Physically received')}: ${_egp(raw['received_value'])} · ${_t(context, 'المسجل سداده', 'Recorded as settled')}: ${_egp(raw['settled_value'])} · ${_t(context, 'المتبقي', 'Outstanding')}: ${_egp(raw['outstanding_received_value'])}',
                      ),
                      Text(
                        '${_t(context, 'إشعارات الدائن قبل الضريبة', 'Supplier credit notes before tax')}: ${_egp(raw['credit_note_value_before_tax'])} · ${_t(context, 'رصيد المورد قبل الضريبة', 'Supplier credit balance before tax')}: ${_egp(raw['supplier_credit_value_before_tax'])}',
                      ),
                      for (final entry
                          in raw['settlements'] as List? ?? const [])
                        if (entry is Map)
                          Text(
                            '${_egp(entry['amount'])} · ${entry['method']} · ${entry['recorded_at']}${entry['external_reference'] == null ? '' : ' · ${entry['external_reference']}'} · ${entry['reason']}',
                          ),
                      if ((data!['supplier_settlement_context']
                              as Map)['can_record_settlement'] ==
                          true)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: OutlinedButton.icon(
                            key: ValueKey(
                              'record-supplier-settlement-${raw['purchase_id']}',
                            ),
                            onPressed:
                                working ||
                                    (num.tryParse(
                                              '${raw['outstanding_received_value']}',
                                            ) ??
                                            0) <=
                                        0
                                ? null
                                : () => settleSupplier(
                                    Map<String, dynamic>.from(raw),
                                  ),
                            icon: const Icon(Icons.receipt_long_outlined),
                            label: Text(
                              _t(
                                context,
                                'تسجيل تسوية مؤكدة',
                                'Record confirmed settlement',
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
        ],
        if (data?['supplier_return_context'] is Map) ...[
          heading(
            'مردودات المورد وإشعارات الدائن',
            'Supplier returns and credit notes',
          ),
          Text(
            _t(
              context,
              'يسجل هذا المسار البضائع المرتجعة فعليًا من دفعات استلام محددة وبمرجع إشعار دائن حقيقي. القيمة مبنية على تكلفة المخزون قبل الضريبة؛ لا يحسب ضريبة ولا يرسل أو يسترد أموالًا.',
              'This records goods physically returned from exact receipt lots against an existing supplier credit-note reference. The value is inventory cost before tax; tax is not calculated and no money is sent or refunded.',
            ),
          ),
          for (final raw
              in (data!['supplier_return_context'] as Map)['purchases']
                      as List? ??
                  const [])
            if (raw is Map)
              Card(
                key: ValueKey('supplier-return-${raw['purchase_id']}'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${raw['supplier_name']} · ${raw['invoice_reference']}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      for (final note in raw['returns'] as List? ?? const [])
                        if (note is Map)
                          Text(
                            '${note['credit_note_reference']} · ${_egp(note['credit_note_amount_before_tax'])} · ${note['recorded_at']} · ${note['reason']}',
                          ),
                      if ((raw['returnable_lines'] as List? ?? const [])
                              .isNotEmpty &&
                          (data!['supplier_return_context']
                                  as Map)['can_record_return'] ==
                              true)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: OutlinedButton.icon(
                            key: ValueKey(
                              'record-supplier-return-${raw['purchase_id']}',
                            ),
                            onPressed: working
                                ? null
                                : () => returnSupplierGoods(
                                    Map<String, dynamic>.from(raw),
                                  ),
                            icon: const Icon(Icons.assignment_return_outlined),
                            label: Text(
                              _t(
                                context,
                                'تسجيل مردود وإشعار دائن',
                                'Record return and credit note',
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
        ],
        heading('سجل المخزون — آخر 100', 'Stock ledger — latest 100'),
        for (final m in rows('movements'))
          Card(
            child: ListTile(
              title: Text(
                '${m['name']} · ${m['before_quantity'] ?? _t(context, 'غير معدود', 'Not counted')} → ${m['after_quantity']}',
              ),
              subtitle: Text(
                '${m['event_type'] == 'count'
                    ? _t(context, 'جرد', 'Count')
                    : m['event_type'] == 'service_use'
                    ? _t(context, 'استهلاك خدمة', 'Service use')
                    : m['event_type'] == 'stock_transfer_out'
                    ? _t(context, 'تحويل صادر', 'Transfer out')
                    : m['event_type'] == 'stock_transfer_in'
                    ? _t(context, 'تحويل وارد', 'Transfer in')
                    : m['event_type'] == 'pos_sale'
                    ? _t(context, 'بيع منتج', 'Product sale')
                    : m['event_type'] == 'customer_fulfillment_sale'
                    ? _t(context, 'تسليم طلب عميل', 'Customer order delivery')
                    : m['event_type'] == 'pos_refund'
                    ? _t(context, 'مرتجع مخزون', 'Restocked return')
                    : m['event_type'] == 'supplier_return'
                    ? _t(context, 'مردود للمورد', 'Supplier return')
                    : _t(context, 'استلام شراء', 'Purchase receipt')} · ${m['created_at']}\n${m['reason']}',
              ),
            ),
          ),
        const SizedBox(height: 16),
        Text(
          _t(
            context,
            'هذه العمليات تسجل حركة المخزون وتكلفة الاقتناء ومردودات المورد قبل الضريبة. إشعار الدائن لا يعني استردادًا نقديًا أو تحديدًا للضريبة، وسداد المورد وتكلفة المبيعات والربح المعتمد تُراجع في دفاترها المالية.',
            'These entries record stock, acquisition cost and pre-tax supplier returns. A credit note is not a cash refund or tax determination; supplier settlement, cost of sales and approved profit remain in their financial ledgers.',
          ),
        ),
      ],
    );
  }
}

class _ReceivePurchaseDialog extends StatefulWidget {
  final Map<String, dynamic> purchase;
  final List<Map<String, dynamic>> lines;
  const _ReceivePurchaseDialog({required this.purchase, required this.lines});

  @override
  State<_ReceivePurchaseDialog> createState() => _ReceivePurchaseDialogState();
}

class _ReceivePurchaseDialogState extends State<_ReceivePurchaseDialog> {
  final Map<String, TextEditingController> quantities = {};
  String? error;

  int remaining(Map<String, dynamic> line) =>
      int.tryParse('${line['remaining_quantity'] ?? line['quantity'] ?? 0}') ??
      0;

  @override
  void initState() {
    super.initState();
    for (final line in widget.lines) {
      final itemId = '${line['item_id'] ?? ''}';
      if (itemId.isNotEmpty) {
        quantities[itemId] = TextEditingController(text: '${remaining(line)}');
      }
    }
  }

  @override
  void dispose() {
    for (final controller in quantities.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void confirm() {
    final selected = <String, int>{};
    for (final line in widget.lines) {
      final id = '${line['item_id'] ?? ''}';
      final max = remaining(line);
      if (id.isEmpty || max <= 0) continue;
      final value = int.tryParse(_digits(quantities[id]?.text ?? ''));
      if (value == null || value < 0 || value > max) {
        setState(
          () => error = Localizations.localeOf(context).languageCode == 'ar'
              ? 'أدخل كمية صحيحة بين صفر والكمية المتبقية.'
              : 'Enter a whole quantity from zero to the remaining amount.',
        );
        return;
      }
      if (value > 0) selected[id] = value;
    }
    if (selected.isEmpty) {
      setState(
        () => error = Localizations.localeOf(context).languageCode == 'ar'
            ? 'اختر كمية مستلمة واحدة على الأقل.'
            : 'Select at least one received quantity.',
      );
      return;
    }
    Navigator.pop(context, selected);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _t(context, 'تأكيد استلام المشتريات', 'Confirm purchase receipt'),
      ),
      content: SizedBox(
        width: (MediaQuery.sizeOf(context).width - 56).clamp(280, 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.purchase['supplier_name']} · ${widget.purchase['invoice_reference']}',
              ),
              const SizedBox(height: 8),
              for (final line in widget.lines) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${line['name']} · ${_egp(line['unit_cost'])}\n${_t(context, 'المتبقي', 'Remaining')}: ${remaining(line)}',
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 84,
                      child: TextField(
                        key: ValueKey('receive_quantity_${line['item_id']}'),
                        controller: quantities['${line['item_id']}'],
                        enabled: remaining(line) > 0,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: _t(context, 'المستلم', 'Received'),
                          helperText: _t(
                            context,
                            'من أصل ${line['quantity']}',
                            'of ${line['quantity']}',
                          ),
                        ),
                        onChanged: (_) => setState(() => error = null),
                      ),
                    ),
                  ],
                ),
                const Divider(),
              ],
              Text(
                _t(
                  context,
                  'أدخل ما استلمته فعليًا فقط. يمكن استلام الباقي لاحقًا؛ لن تُسجل دفعة للمورد.',
                  'Enter only quantities physically received. Remaining units can arrive later; no supplier payment is recorded.',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t(context, 'إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: confirm,
          child: Text(_t(context, 'تأكيد الاستلام', 'Confirm receipt')),
        ),
      ],
    );
  }
}

class _ServiceMaterialRecipeDialog extends StatefulWidget {
  final SupabaseClient client;
  final String branch;
  const _ServiceMaterialRecipeDialog({
    required this.client,
    required this.branch,
  });
  @override
  State<_ServiceMaterialRecipeDialog> createState() =>
      _ServiceMaterialRecipeDialogState();
}

class _ServiceMaterialRecipeDialogState
    extends State<_ServiceMaterialRecipeDialog> {
  Map<String, dynamic>? data;
  String? serviceId, materialId;
  final Map<String, int> lines = {};
  final quantity = TextEditingController(text: '1');
  final reason = TextEditingController();
  final requestId = newOrderRequestId();
  bool enabled = true, loading = true, saving = false;
  String? error;

  List<Map<String, dynamic>> list(String key) =>
      List<Map<String, dynamic>>.from(data?[key] ?? const []);

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    quantity.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final value = Map<String, dynamic>.from(
        await widget.client.rpc(
          'get_service_material_recipe_context',
          params: {'p_branch': widget.branch},
        ) as Map,
      );
      if (!mounted) return;
      final services = List<Map<String, dynamic>>.from(
        value['services'] ?? const [],
      );
      setState(() {
        data = value;
        serviceId = services.isEmpty ? null : '${services.first['item_id']}';
      });
      readSelectedRecipe();
    } catch (_) {
      if (mounted) setState(() => error = 'denied');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void readSelectedRecipe() {
    if (serviceId == null) return;
    final recipes = list('recipes');
    final recipe = recipes.cast<Map<String, dynamic>?>().firstWhere(
      (r) => '${r?['service_item_id']}' == serviceId,
      orElse: () => null,
    );
    lines
      ..clear()
      ..addEntries([
        for (final row in List<Map<String, dynamic>>.from(
          recipe?['lines'] ?? const [],
        ))
          MapEntry(
            '${row['item_id']}',
            int.tryParse('${row['quantity']}') ?? 0,
          ),
      ]);
    enabled = recipe?['enabled'] != false;
    reason.clear();
  }

  Future<void> save() async {
    if (serviceId == null || reason.text.trim().length < 5) {
      setState(() => error = 'form');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.client.rpc(
        'save_service_material_recipe',
        params: {
          'p_request': requestId,
          'p_branch': widget.branch,
          'p_service': serviceId,
          'p_lines': [
            for (final entry in lines.entries)
              {'item_id': entry.key, 'quantity': entry.value},
          ],
          'p_reason': reason.text.trim(),
          'p_enabled': enabled,
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => error = 'save');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = uniqueDropdownRows(list('services'), 'item_id');
    final materials = uniqueDropdownRows(list('materials'), 'item_id');
    return AlertDialog(
      title: Text(
        _t(context, 'مواد الخدمة وتكلفتها', 'Service materials & cost'),
      ),
      content: SizedBox(
        width: (MediaQuery.sizeOf(context).width - 56).clamp(280, 560),
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : error == 'denied'
            ? Text(
                _t(
                  context,
                  'إعداد الوصفات متاح للمالك المخول لهذا الفرع فقط.',
                  'Recipe setup is available to the authorized owner for this branch only.',
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (services.isEmpty || materials.isEmpty)
                      Text(
                        _t(
                          context,
                          'يجب تسجيل خدمة فعالة ومادة منتج مجرودة في هذا الفرع أولًا.',
                          'Add an active service and a counted product in this branch first.',
                        ),
                      ),
                    DropdownButtonFormField<String>(
                      key: ValueKey('recipe_service_$serviceId'),
                      initialValue:
                          services.any((x) => x['item_id'] == serviceId)
                          ? serviceId
                          : null,
                      decoration: InputDecoration(
                        labelText: _t(context, 'الخدمة', 'Service'),
                      ),
                      items: [
                        for (final row in services)
                          DropdownMenuItem(
                            value: '${row['item_id']}',
                            child: Text('${row['name']}'),
                          ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) => setState(() {
                              serviceId = value;
                              readSelectedRecipe();
                            }),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: enabled,
                      onChanged: saving
                          ? null
                          : (value) => setState(() => enabled = value),
                      title: Text(
                        _t(
                          context,
                          'تطبيق وصفة المواد',
                          'Apply material recipe',
                        ),
                      ),
                    ),
                    for (final entry in lines.entries.toList())
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          materials
                              .firstWhere(
                                (m) => '${m['item_id']}' == entry.key,
                                orElse: () => {'name': entry.key},
                              )['name']
                              .toString(),
                        ),
                        subtitle: Text(
                          _t(
                            context,
                            '${entry.value} وحدة من أساس المخزون لكل خدمة',
                            '${entry.value} inventory base units per service',
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: _t(
                            context,
                            'إزالة المادة',
                            'Remove material',
                          ),
                          onPressed: saving
                              ? null
                              : () => setState(() => lines.remove(entry.key)),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                      ),
                    if (materials.isNotEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DropdownButtonFormField<String>(
                            key: ValueKey('recipe_material_$materialId'),
                            initialValue:
                                materials.any((m) => m['item_id'] == materialId)
                                ? materialId
                                : null,
                            decoration: InputDecoration(
                              labelText: _t(context, 'المادة', 'Material'),
                            ),
                            items: [
                              for (final m in materials)
                                if (!lines.containsKey('${m['item_id']}'))
                                  DropdownMenuItem(
                                    value: '${m['item_id']}',
                                    child: Text('${m['name']}'),
                                  ),
                            ],
                            onChanged: saving
                                ? null
                                : (value) => setState(() => materialId = value),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              SizedBox(
                                width: 120,
                                child: TextField(
                                  controller: quantity,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: _t(context, 'الكمية', 'Qty'),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                tooltip: _t(
                                  context,
                                  'إضافة مادة',
                                  'Add material',
                                ),
                                onPressed: saving || materialId == null
                                    ? null
                                    : () {
                                        final amount = int.tryParse(
                                          quantity.text.trim(),
                                        );
                                        if (amount == null ||
                                            amount < 1 ||
                                            amount > 100000) {
                                          setState(() => error = 'form');
                                          return;
                                        }
                                        setState(() {
                                          lines[materialId!] = amount;
                                          materialId = null;
                                          quantity.text = '1';
                                        });
                                      },
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                        ],
                      ),
                    TextField(
                      controller: reason,
                      maxLength: 300,
                      decoration: InputDecoration(
                        labelText: _t(
                          context,
                          'سبب تحديث الوصفة',
                          'Reason for recipe change',
                        ),
                      ),
                    ),
                    if (error == 'form')
                      Text(
                        _t(
                          context,
                          'أدخل سببًا من 5 أحرف وكمية صحيحة.',
                          'Enter a reason (5+ chars) and valid quantity.',
                        ),
                        style: const TextStyle(color: Colors.red),
                      ),
                    if (error == 'save')
                      Text(
                        _t(
                          context,
                          'تعذر الحفظ. تحقق من صلاحية المالك والفرع.',
                          'Save failed. Check owner access and branch.',
                        ),
                        style: const TextStyle(color: Colors.red),
                      ),
                    Text(
                      _t(
                        context,
                        'تُحفظ الوصفة لهذا الفرع وتُجمّد عند بدء الخدمة. يتطلب الإكمال رصيدًا كافيًا؛ وتبقى تكلفة الشراء المجهولة ظاهرة كمجهولة.',
                        'Saved per branch and frozen when work starts. Completion requires sufficient stock; unknown purchase cost stays marked unknown.',
                      ),
                    ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context, false),
          child: Text(_t(context, 'إغلاق', 'Close')),
        ),
        if (error != 'denied')
          FilledButton(
            onPressed: saving || loading || services.isEmpty ? null : save,
            child: Text(_t(context, 'حفظ الوصفة', 'Save recipe')),
          ),
      ],
    );
  }
}

class _SupplierDialog extends StatefulWidget {
  final SupabaseClient client;
  final String branch;
  final Map<String, dynamic>? existing;
  const _SupplierDialog({
    required this.client,
    required this.branch,
    this.existing,
  });
  @override
  State<_SupplierDialog> createState() => _SupplierDialogState();
}

class _SupplierDialogState extends State<_SupplierDialog> {
  final name = TextEditingController(),
      phone = TextEditingController(),
      tax = TextEditingController(),
      address = TextEditingController(),
      contactName = TextEditingController(),
      notes = TextEditingController(),
      reason = TextEditingController();
  final form = GlobalKey<FormState>();
  final request = newOrderRequestId();
  bool busy = false;
  String? error;
  bool get editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final row = widget.existing;
    if (row != null) {
      name.text = '${row['name'] ?? ''}';
      phone.text = '${row['phone'] ?? ''}';
      tax.text = '${row['tax_reference'] ?? ''}';
      address.text = '${row['address'] ?? ''}';
      contactName.text = '${row['contact_name'] ?? ''}';
      notes.text = '${row['notes'] ?? ''}';
    }
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    tax.dispose();
    address.dispose();
    contactName.dispose();
    notes.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    final payload = <String, dynamic>{
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'tax_reference': tax.text.trim(),
      'address': address.text.trim(),
      'contact_name': contactName.text.trim(),
      'notes': notes.text.trim(),
    };
    try {
      final result = await widget.client.rpc(
        editing
            ? 'manage_inventory_supplier'
            : 'create_inventory_supplier_profile',
        params: editing
            ? {
                'p_request': request,
                'p_supplier': widget.existing!['supplier_id'],
                'p_branch': widget.branch,
                'p_action': 'update',
                'p_payload': payload,
                'p_expected_updated_at': widget.existing!['updated_at'],
                'p_reason': reason.text.trim(),
              }
            : {
                'p_request': request,
                'p_branch': widget.branch,
                'p_payload': payload,
              },
      );
      if (result is! Map || result['supplier_id'] == null) {
        throw StateError('Supplier save was not confirmed');
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = _t(
            context,
            e is PostgrestException && e.code == '40001'
                ? 'تغير المورد منذ فتح النموذج. أعد تحميل بياناته ثم حاول.'
                : 'تعذر حفظ المورد. تحقق من الاسم أو وجود اسم مكرر وصلاحية الفرع.',
            e is PostgrestException && e.code == '40001'
                ? 'Supplier changed since the form opened. Reload it and retry.'
                : 'Could not save supplier. Check the name, duplicate names, and branch access.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        editing
            ? _t(context, 'تعديل المورد', 'Edit supplier')
            : _t(context, 'إضافة مورد', 'Add supplier'),
      ),
      content: SizedBox(
        width: 480,
        child: Form(
          key: form,
          child: IgnorePointer(
            ignoring: busy,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: name,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: _t(context, 'اسم المورد', 'Supplier name'),
                  ),
                  validator: (v) => (v?.trim().length ?? 0) < 2
                      ? _t(context, 'أدخل اسم المورد', 'Enter supplier name')
                      : null,
                ),
                TextFormField(
                  controller: phone,
                  maxLength: 60,
                  decoration: InputDecoration(
                    labelText: _t(context, 'هاتف المورد', 'Supplier phone'),
                  ),
                ),
                TextFormField(
                  controller: tax,
                  maxLength: 100,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الرقم الضريبي — إن توفر',
                      'Tax reference — if available',
                    ),
                  ),
                ),
                TextFormField(
                  controller: contactName,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: _t(context, 'جهة التواصل', 'Contact person'),
                  ),
                ),
                TextFormField(
                  controller: address,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: _t(context, 'العنوان', 'Address'),
                  ),
                ),
                TextFormField(
                  controller: notes,
                  maxLength: 2000,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: _t(context, 'ملاحظات', 'Notes'),
                  ),
                ),
                if (editing)
                  TextFormField(
                    controller: reason,
                    maxLength: 300,
                    decoration: InputDecoration(
                      labelText: _t(
                        context,
                        'سبب التعديل',
                        'Reason for change',
                      ),
                    ),
                    validator: (v) => (v?.trim().length ?? 0) < 5
                        ? _t(
                            context,
                            'اكتب سببًا مختصرًا',
                            'Enter a short reason',
                          )
                        : null,
                  ),
                if (error != null) Text(error!),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(_t(context, 'إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(
            editing
                ? _t(context, 'حفظ التعديل', 'Save changes')
                : _t(context, 'حفظ المورد', 'Save supplier'),
          ),
        ),
      ],
    ),
  );
}

class _SupplierStatusDialog extends StatefulWidget {
  const _SupplierStatusDialog({
    required this.client,
    required this.branch,
    required this.supplier,
    required this.archive,
  });
  final SupabaseClient client;
  final String branch;
  final Map<String, dynamic> supplier;
  final bool archive;
  @override
  State<_SupplierStatusDialog> createState() => _SupplierStatusDialogState();
}

class _SupplierStatusDialogState extends State<_SupplierStatusDialog> {
  final reason = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (reason.text.trim().length < 5) {
      setState(
        () =>
            error = _t(context, 'اكتب سببًا مختصرًا.', 'Enter a short reason.'),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.client.rpc(
        'manage_inventory_supplier',
        params: {
          'p_request': newOrderRequestId(),
          'p_supplier': widget.supplier['supplier_id'],
          'p_branch': widget.branch,
          'p_action': widget.archive ? 'archive' : 'reactivate',
          'p_payload': <String, dynamic>{},
          'p_expected_updated_at': widget.supplier['updated_at'],
          'p_reason': reason.text.trim(),
        },
      );
      if (result is! Map || result['supplier_id'] == null) {
        throw StateError('Supplier status change was not confirmed');
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is PostgrestException && e.code == '40001'
              ? _t(
                  context,
                  'تغيرت البيانات. أعد التحميل وحاول مجددًا.',
                  'Supplier changed. Reload and retry.',
                )
              : _t(
                  context,
                  'تعذر تحديث حالة المورد.',
                  'Could not update supplier status.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.archive
          ? _t(context, 'أرشفة المورد؟', 'Archive supplier?')
          : _t(context, 'إعادة تنشيط المورد؟', 'Reactivate supplier?'),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.archive
              ? _t(
                  context,
                  'سيبقى سجل المورد وأوامر الشراء السابقة محفوظة.',
                  'Supplier and purchase history will be retained.',
                )
              : _t(
                  context,
                  'سيظهر المورد مجددًا في أوامر الشراء.',
                  'Supplier will be available for new purchase orders.',
                ),
        ),
        TextField(
          controller: reason,
          maxLength: 300,
          decoration: InputDecoration(
            labelText: _t(context, 'السبب', 'Reason'),
          ),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context, false),
        child: Text(_t(context, 'إلغاء', 'Cancel')),
      ),
      FilledButton(
        onPressed: busy ? null : save,
        child: Text(
          widget.archive
              ? _t(context, 'أرشفة', 'Archive')
              : _t(context, 'تنشيط', 'Reactivate'),
        ),
      ),
    ],
  );
}

class _DraftLine {
  String? item;
  final quantity = TextEditingController(text: '1'),
      cost = TextEditingController();
  void dispose() {
    quantity.dispose();
    cost.dispose();
  }
}

class _PurchaseDialog extends StatefulWidget {
  final SupabaseClient client;
  final String branch;
  final List<Map<String, dynamic>> suppliers, products;
  const _PurchaseDialog({
    required this.client,
    required this.branch,
    required this.suppliers,
    required this.products,
  });
  @override
  State<_PurchaseDialog> createState() => _PurchaseDialogState();
}

class _PurchaseDialogState extends State<_PurchaseDialog> {
  final reference = TextEditingController();
  final form = GlobalKey<FormState>();
  final lines = [_DraftLine()];
  final removed = <_DraftLine>[];
  final request = newOrderRequestId();
  String? supplier, error;
  bool busy = false;
  @override
  void dispose() {
    reference.dispose();
    for (final l in [...lines, ...removed]) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    if (lines.map((l) => l.item).toSet().length != lines.length) {
      setState(
        () => error = _t(
          context,
          'اختر كل منتج مرة واحدة.',
          'Choose each product only once.',
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      await widget.client.rpc(
        'create_inventory_purchase',
        params: {
          'p_request': request,
          'p_branch': widget.branch,
          'p_supplier': supplier,
          'p_reference': reference.text.trim(),
          'p_lines': [
            for (final l in lines)
              {
                'item_id': l.item,
                'quantity': int.parse(_digits(l.quantity.text)),
                'unit_cost': num.parse(_digits(l.cost.text)),
              },
          ],
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = _t(
            context,
            'تعذر الحفظ. راجع مرجع المورد والمنتجات، أو تحقق من السجل قبل إعادة الإدخال.',
            'Could not save. Check supplier reference/products, or refresh the ledger before re-entering.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget lineNumbers(_DraftLine l) {
    final narrow = MediaQuery.sizeOf(context).width < 420;
    final quantity = TextFormField(
      controller: l.quantity,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: _t(context, 'الكمية', 'Quantity')),
      validator: (v) {
        final n = int.tryParse(_digits(v ?? ''));
        return n == null || n < 1 || n > 100000
            ? _t(context, 'كمية غير صحيحة', 'Invalid quantity')
            : null;
      },
    );
    final cost = TextFormField(
      controller: l.cost,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: _t(context, 'تكلفة الوحدة EGP', 'Unit cost EGP'),
      ),
      validator: (v) {
        final s = _digits(v ?? '');
        final n = num.tryParse(s);
        return !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s) ||
                n == null ||
                n > 99999999.99
            ? _t(context, 'تكلفة غير صحيحة', 'Invalid cost')
            : null;
      },
    );
    final remove = IconButton(
      tooltip: _t(context, 'حذف السطر', 'Remove line'),
      onPressed: () => setState(() {
        lines.remove(l);
        removed.add(l);
      }),
      icon: const Icon(Icons.remove_circle_outline),
    );
    return narrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              quantity,
              const SizedBox(height: 12),
              cost,
              if (lines.length > 1) remove,
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: quantity),
              const SizedBox(width: 12),
              Expanded(child: cost),
              if (lines.length > 1) remove,
            ],
          );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(_t(context, 'أمر شراء جديد', 'New purchase order')),
      content: SizedBox(
        width: 520,
        child: Form(
          key: form,
          child: IgnorePointer(
            ignoring: busy,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: _t(context, 'المورد', 'Supplier'),
                  ),
                  items: [
                    for (final s in uniqueDropdownRows(
                      widget.suppliers,
                      'supplier_id',
                    ))
                      DropdownMenuItem(
                        value: s['supplier_id'] as String,
                        child: Text(
                          '${s['name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => supplier = v,
                  validator: (v) => v == null
                      ? _t(context, 'اختر المورد', 'Choose supplier')
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: reference,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'مرجع فاتورة المورد الفريد',
                      'Unique supplier invoice reference',
                    ),
                  ),
                  validator: (v) => (v?.trim().isEmpty ?? true)
                      ? _t(
                          context,
                          'أدخل مرجع المورد',
                          'Enter supplier reference',
                        )
                      : null,
                ),
                for (final l in lines)
                  Padding(
                    key: ObjectKey(l),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      children: [
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: l.item,
                          decoration: InputDecoration(
                            labelText: _t(context, 'المنتج', 'Product'),
                          ),
                          items: [
                            for (final p in uniqueDropdownRows(
                              widget.products,
                              'item_id',
                            ))
                              DropdownMenuItem(
                                value: p['item_id'] as String,
                                child: Text(
                                  '${p['name']}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) => l.item = v,
                          validator: (v) => v == null
                              ? _t(context, 'اختر المنتج', 'Choose product')
                              : null,
                        ),
                        const SizedBox(height: 10),
                        lineNumbers(l),
                      ],
                    ),
                  ),
                if (lines.length < 50)
                  TextButton.icon(
                    onPressed: () => setState(() => lines.add(_DraftLine())),
                    icon: const Icon(Icons.add),
                    label: Text(_t(context, 'إضافة منتج', 'Add product')),
                  ),
                if (error != null) Text(error!),
                if (busy) const LinearProgressIndicator(),
                Text(
                  _t(
                    context,
                    'لا يزيد المخزون عند حفظ الأمر؛ الزيادة بعد تأكيد الاستلام الفعلي.',
                    'Saving the order does not increase stock; physical receipt must be confirmed.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(_t(context, 'إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(_t(context, 'حفظ أمر الشراء', 'Save purchase order')),
        ),
      ],
    ),
  );
}

class _StockCountDialog extends StatefulWidget {
  final SupabaseClient client;
  final Map<String, dynamic> product;
  const _StockCountDialog({required this.client, required this.product});
  @override
  State<_StockCountDialog> createState() => _StockCountDialogState();
}

class _StockCountDialogState extends State<_StockCountDialog> {
  final count = TextEditingController(), reason = TextEditingController();
  final form = GlobalKey<FormState>();
  final request = newOrderRequestId();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    count.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.client.rpc(
        'count_inventory_stock',
        params: {
          'p_request': request,
          'p_item': widget.product['item_id'],
          'p_count': int.parse(_digits(count.text)),
          'p_reason': reason.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = _t(
            context,
            'تعذر تسجيل الجرد؛ تحقق من الصلاحية وأعد المحاولة.',
            'Could not record count; check permission and retry.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        '${_t(context, 'الجرد الفعلي', 'Physical count')} · ${widget.product['name']}',
      ),
      content: SizedBox(
        width: 480,
        child: Form(
          key: form,
          child: IgnorePointer(
            ignoring: busy,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: count,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الكمية المعدودة فعليًا',
                      'Actual counted quantity',
                    ),
                  ),
                  validator: (v) {
                    final n = int.tryParse(_digits(v ?? ''));
                    return n == null || n < 0 || n > 10000000
                        ? _t(context, 'أدخل كمية صحيحة', 'Enter valid quantity')
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: reason,
                  maxLength: 300,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'سبب الجرد والتعديل',
                      'Count / adjustment reason',
                    ),
                  ),
                  validator: (v) => (v?.trim().length ?? 0) < 5
                      ? _t(context, 'اكتب سببًا واضحًا', 'Enter a clear reason')
                      : null,
                ),
                if (error != null) Text(error!),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(_t(context, 'إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(_t(context, 'تأكيد الجرد', 'Confirm count')),
        ),
      ],
    ),
  );
}

class _SupplierSettlementDialog extends StatefulWidget {
  const _SupplierSettlementDialog({
    required this.client,
    required this.purchase,
  });
  final SupabaseClient client;
  final Map<String, dynamic> purchase;

  @override
  State<_SupplierSettlementDialog> createState() =>
      _SupplierSettlementDialogState();
}

class _SupplierSettlementDialogState extends State<_SupplierSettlementDialog> {
  final form = GlobalKey<FormState>();
  final amount = TextEditingController();
  final reference = TextEditingController();
  final reason = TextEditingController();
  final requestId = newOrderRequestId();
  String method = 'bank_transfer';
  bool confirmedExternally = false;
  bool busy = false;
  String? error;

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String tr(String en, String arabic) => ar ? arabic : en;

  @override
  void initState() {
    super.initState();
    amount.text = '${widget.purchase['outstanding_received_value'] ?? ''}';
  }

  @override
  void dispose() {
    amount.dispose();
    reference.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!confirmedExternally || !form.currentState!.validate()) return;
    final value = num.parse(_digits(amount.text));
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final response = await widget.client.rpc(
        'record_inventory_supplier_settlement',
        params: {
          'p_request': requestId,
          'p_purchase': widget.purchase['purchase_id'],
          'p_amount': value,
          'p_method': method,
          'p_external_reference': reference.text.trim(),
          'p_reason': reason.text.trim(),
        },
      );
      if (response is! Map || response['status'] != 'recorded') {
        throw StateError('Supplier settlement was not recorded');
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = tr(
            'Could not reconcile the payment. Refresh the purchase ledger before retrying.',
            'تعذر مطابقة السداد. حدّث سجل الشراء قبل إعادة المحاولة.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(tr('Record supplier settlement', 'تسجيل تسوية المورد')),
      content: SizedBox(
        width: 480,
        child: Form(
          key: form,
          child: IgnorePointer(
            ignoring: busy,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${widget.purchase['supplier_name']} · ${widget.purchase['invoice_reference']}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  '${tr('Received value', 'قيمة المستلم')}: ${_egp(widget.purchase['received_value'])} · ${tr('Already settled', 'المسجل سداده')}: ${_egp(widget.purchase['settled_value'])} · ${tr('Maximum remaining', 'الحد الأقصى المتبقي')}: ${_egp(widget.purchase['outstanding_received_value'])}',
                ),
                TextFormField(
                  key: const ValueKey('supplier-settlement-amount'),
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: tr('Amount (EGP)', 'المبلغ (جنيه مصري)'),
                  ),
                  validator: (raw) {
                    final value = num.tryParse(_digits(raw ?? ''));
                    final maximum = num.tryParse(
                      '${widget.purchase['outstanding_received_value']}',
                    );
                    if (value == null ||
                        !value.isFinite ||
                        value <= 0 ||
                        value != num.parse(value.toStringAsFixed(2)) ||
                        maximum == null ||
                        value > maximum) {
                      return tr(
                        'Enter a positive amount within the received unpaid balance.',
                        'أدخل مبلغًا موجبًا لا يتجاوز قيمة المستلم غير المسدد.',
                      );
                    }
                    return null;
                  },
                ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('supplier-settlement-method'),
                  initialValue: method,
                  decoration: InputDecoration(
                    labelText: tr('Recorded method', 'وسيلة السداد المسجلة'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'bank_transfer',
                      child: Text(tr('Bank transfer', 'تحويل بنكي')),
                    ),
                    DropdownMenuItem(
                      value: 'cash',
                      child: Text(tr('Cash', 'نقدًا')),
                    ),
                    DropdownMenuItem(
                      value: 'cheque',
                      child: Text(tr('Cheque', 'شيك')),
                    ),
                    DropdownMenuItem(
                      value: 'other',
                      child: Text(tr('Other', 'أخرى')),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => method = value ?? method),
                ),
                TextFormField(
                  key: const ValueKey('supplier-settlement-reference'),
                  controller: reference,
                  maxLength: 160,
                  decoration: InputDecoration(
                    labelText: tr(
                      method == 'cash'
                          ? 'External reference (optional)'
                          : 'External confirmation reference (required)',
                      method == 'cash'
                          ? 'مرجع خارجي (اختياري)'
                          : 'مرجع التأكيد الخارجي (إلزامي)',
                    ),
                  ),
                  validator: (value) =>
                      method != 'cash' && (value?.trim().length ?? 0) < 3
                      ? tr(
                          'Enter the external bank/cheque reference.',
                          'أدخل مرجع التحويل أو الشيك الخارجي.',
                        )
                      : null,
                ),
                TextFormField(
                  key: const ValueKey('supplier-settlement-reason'),
                  controller: reason,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: tr('Reason / note', 'السبب / ملاحظة'),
                  ),
                  validator: (value) => (value?.trim().length ?? 0) < 3
                      ? tr(
                          'Enter at least 3 characters.',
                          'اكتب 3 أحرف على الأقل.',
                        )
                      : null,
                ),
                CheckboxListTile(
                  key: const ValueKey('supplier-settlement-confirmed'),
                  contentPadding: EdgeInsets.zero,
                  value: confirmedExternally,
                  onChanged: (value) =>
                      setState(() => confirmedExternally = value == true),
                  title: Text(
                    tr(
                      'I confirm this settlement has already been completed outside Sabiha Hub.',
                      'أؤكد أن التسوية تمت بالفعل خارج Sabiha Hub.',
                    ),
                  ),
                ),
                Text(
                  tr(
                    'This only records evidence of an external settlement. No money is sent or transferred by this screen.',
                    'تُسجل الشاشة إثبات تسوية خارجية فقط، ولا ترسل أو تحول أي أموال.',
                  ),
                ),
                if (error != null) Text(error!),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(tr('Cancel', 'إلغاء')),
        ),
        FilledButton(
          key: const ValueKey('save-supplier-settlement'),
          onPressed: busy || !confirmedExternally ? null : save,
          child: Text(tr('Record only', 'تسجيل فقط')),
        ),
      ],
    ),
  );
}

class _SupplierReturnDialog extends StatefulWidget {
  const _SupplierReturnDialog({required this.client, required this.purchase});
  final SupabaseClient client;
  final Map<String, dynamic> purchase;
  @override
  State<_SupplierReturnDialog> createState() => _SupplierReturnDialogState();
}

class _SupplierReturnDialogState extends State<_SupplierReturnDialog> {
  final form = GlobalKey<FormState>();
  final reference = TextEditingController();
  final reason = TextEditingController();
  final requestId = newOrderRequestId();
  late final List<Map<String, dynamic>> lines;
  late final List<TextEditingController> quantities;
  bool confirmed = false, busy = false;
  String? error;

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String tr(String en, String arabic) => ar ? arabic : en;

  @override
  void initState() {
    super.initState();
    lines = (widget.purchase['returnable_lines'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    quantities = List.generate(
      lines.length,
      (_) => TextEditingController(text: '0'),
    );
  }

  @override
  void dispose() {
    reference.dispose();
    reason.dispose();
    for (final controller in quantities) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!confirmed || !form.currentState!.validate()) return;
    final selected = <Map<String, dynamic>>[];
    for (var index = 0; index < lines.length; index++) {
      final quantity = int.tryParse(_digits(quantities[index].text));
      if (quantity == null || quantity == 0) continue;
      selected.add({
        'receipt_id': lines[index]['receipt_id'],
        'item_id': lines[index]['item_id'],
        'quantity': quantity,
      });
    }
    if (selected.isEmpty) {
      setState(
        () => error = tr(
          'Enter a return quantity.',
          'أدخل كمية مرتجعة واحدة على الأقل.',
        ),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final response = await widget.client.rpc(
        'record_inventory_supplier_return',
        params: {
          'p_request': requestId,
          'p_purchase': widget.purchase['purchase_id'],
          'p_credit_note_reference': reference.text.trim(),
          'p_reason': reason.text.trim(),
          'p_lines': selected,
        },
      );
      if (response is! Map ||
          response['status'] != 'recorded' ||
          response['tax_inferred'] != false ||
          response['cash_moved'] != false) {
        throw StateError(
          'Supplier return was not recorded with the expected financial scope',
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = tr(
            'Could not record the return. The lot may have changed or the credit-note reference may already exist; refresh the purchase ledger.',
            'تعذر تسجيل المردود. قد تكون الدفعة قد تغيرت أو سبق تسجيل مرجع الإشعار؛ حدّث سجل المشتريات.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(tr('Record supplier return', 'تسجيل مردود مورد')),
      content: SizedBox(
        width: 520,
        child: Form(
          key: form,
          child: IgnorePointer(
            ignoring: busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${widget.purchase['supplier_name']} · ${widget.purchase['invoice_reference']}',
                ),
                for (var i = 0; i < lines.length; i++)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${lines[i]['item_name']} · ${_egp(lines[i]['unit_cost'])} · ${tr('remaining lot', 'المتبقي بالدفعة')}: ${lines[i]['returnable_quantity']}',
                        ),
                      ),
                      SizedBox(
                        width: 96,
                        child: TextFormField(
                          key: ValueKey(
                            'supplier-return-qty-${lines[i]['receipt_id']}-${lines[i]['item_id']}',
                          ),
                          controller: quantities[i],
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: tr('Qty', 'الكمية'),
                          ),
                          validator: (raw) {
                            final value = int.tryParse(_digits(raw ?? ''));
                            final maximum =
                                int.tryParse(
                                  '${lines[i]['returnable_quantity']}',
                                ) ??
                                0;
                            return value == null || value < 0 || value > maximum
                                ? tr(
                                    'Enter 0–$maximum.',
                                    'أدخل كمية من 0 إلى $maximum.',
                                  )
                                : null;
                          },
                        ),
                      ),
                    ],
                  ),
                TextFormField(
                  key: const ValueKey('supplier-return-credit-reference'),
                  controller: reference,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: tr(
                      'Existing supplier credit-note reference',
                      'مرجع إشعار دائن صادر من المورد',
                    ),
                  ),
                  validator: (value) => (value?.trim().length ?? 0) < 1
                      ? tr('Enter the supplier reference.', 'أدخل مرجع المورد.')
                      : null,
                ),
                TextFormField(
                  key: const ValueKey('supplier-return-reason'),
                  controller: reason,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: tr('Return reason', 'سبب المردود'),
                  ),
                  validator: (value) => (value?.trim().length ?? 0) < 5
                      ? tr(
                          'Enter at least 5 characters.',
                          'اكتب خمسة أحرف على الأقل.',
                        )
                      : null,
                ),
                CheckboxListTile(
                  key: const ValueKey('supplier-return-confirmed'),
                  contentPadding: EdgeInsets.zero,
                  value: confirmed,
                  onChanged: (value) =>
                      setState(() => confirmed = value == true),
                  title: Text(
                    tr(
                      'The goods were physically returned and this is the supplier’s actual credit-note reference.',
                      'أؤكد أن البضائع أُعيدت فعليًا وأن هذا مرجع إشعار الدائن الحقيقي من المورد.',
                    ),
                  ),
                ),
                Text(
                  tr(
                    'The server deducts only units still available in the exact FIFO receipt lot. It records inventory-cost value before tax; it does not calculate tax, initiate a payment, or assert a cash refund.',
                    'يخصم الخادم وحدات ما زالت متاحة في دفعة الاستلام المحددة فقط. تُسجل القيمة وفق تكلفة المخزون قبل الضريبة؛ لا تُحسب ضريبة ولا يُنفذ دفع أو يُفترض استرداد نقدي.',
                  ),
                ),
                if (error != null) Text(error!),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(tr('Cancel', 'إلغاء')),
        ),
        FilledButton(
          key: const ValueKey('save-supplier-return'),
          onPressed: busy || !confirmed ? null : save,
          child: Text(tr('Record return', 'تسجيل المردود')),
        ),
      ],
    ),
  );
}

class _CancelPurchaseDialog extends StatefulWidget {
  final SupabaseClient client;
  final Map<String, dynamic> purchase;
  const _CancelPurchaseDialog({required this.client, required this.purchase});
  @override
  State<_CancelPurchaseDialog> createState() => _CancelPurchaseDialogState();
}

class _CancelPurchaseDialogState extends State<_CancelPurchaseDialog> {
  final reason = TextEditingController();
  final form = GlobalKey<FormState>();
  final request = newOrderRequestId();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.client.rpc(
        'cancel_inventory_purchase',
        params: {
          'p_request': request,
          'p_purchase': widget.purchase['purchase_id'],
          'p_reason': reason.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = _t(
            context,
            'تعذر الإلغاء. قد يكون الأمر قد استُلم؛ حدّث السجل.',
            'Could not cancel. The order may already be received; refresh the ledger.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        _t(
          context,
          'إلغاء الكميات غير المستلمة',
          'Cancel unreceived quantities',
        ),
      ),
      content: SizedBox(
        width: 480,
        child: Form(
          key: form,
          child: IgnorePointer(
            ignoring: busy,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${widget.purchase['invoice_reference']}'),
                TextFormField(
                  controller: reason,
                  maxLength: 300,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'سبب إلغاء أمر الشراء',
                      'Purchase cancellation reason',
                    ),
                  ),
                  validator: (v) => (v?.trim().length ?? 0) < 5
                      ? _t(context, 'اكتب سببًا واضحًا', 'Enter a clear reason')
                      : null,
                ),
                Text(
                  _t(
                    context,
                    'يبقى الأمر محفوظًا. أي كميات وصلت بالفعل تظل في المخزون، ويُلغى الباقي فقط.',
                    'The order stays in the ledger. Quantities already received remain in stock; only the remainder is cancelled.',
                  ),
                ),
                if (error != null) Text(error!),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(_t(context, 'رجوع', 'Back')),
        ),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(_t(context, 'تأكيد الإلغاء', 'Confirm cancellation')),
        ),
      ],
    ),
  );
}
