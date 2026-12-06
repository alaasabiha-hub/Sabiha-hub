import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cashier_invoice_draft.dart' show CashierCartGateway;
import 'cashier_invoice_draft.dart' show CashierPointsSupervisorGateway;
import 'vehicle_inspections.dart' show SignatureCaptureDialog;
import 'workflow.dart' show newOrderRequestId;

/// A server-funded, draft-bound approval. It is never a payment confirmation.
class CashierPointsVerbalPanel extends StatefulWidget {
  const CashierPointsVerbalPanel({
    super.key,
    required this.gateway,
    required this.branch,
    required this.draft,
    required this.onApproval,
    required this.onBusy,
    required this.onSelectionPending,
    this.disabled = false,
  });
  final CashierCartGateway gateway;
  final String branch, draft;
  final ValueChanged<Map<String, dynamic>?> onApproval;
  final ValueChanged<bool> onBusy, onSelectionPending;
  final bool disabled;
  @override
  State<CashierPointsVerbalPanel> createState() =>
      _CashierPointsVerbalPanelState();
}

class _CashierPointsVerbalPanelState extends State<CashierPointsVerbalPanel> {
  final points = TextEditingController(), evidence = TextEditingController();
  final managerPin = TextEditingController();
  Map<String, dynamic>? data, hold, approved, command;
  List<Map<String, dynamic>> approvers = const [];
  Uint8List? customerSignature;
  String? policy, document, method, error;
  String? managerWorker;
  bool busy = false, identityChecked = false, customerAccepted = false;
  bool invalid = false;
  StreamSubscription<void>? changes;
  int epoch = 0;
  String? seal;
  String? sealRequestForHold, managerApprovalRequest;
  final sealRequest = newOrderRequestId();
  bool get current => mounted && !invalid && widget.gateway.current;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  String money(dynamic value) => value is num ? value.toStringAsFixed(2) : '—';
  List<Map<String, dynamic>> rows(String key) =>
      List<Map<String, dynamic>>.from(data?[key] as List? ?? []);
  @override
  void initState() {
    super.initState();
    changes = widget.gateway.changes.listen((_) {
      if (mounted) {
        setState(() {
          invalid = true;
          data = hold = approved = null;
          epoch++;
        });
      }
    });
    unawaited(load());
  }

  @override
  void dispose() {
    epoch++;
    changes?.cancel();
    points.dispose();
    evidence.dispose();
    managerPin.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final generation = ++epoch;
    try {
      final result = await widget.gateway.call(
        'get_cashier_mixed_points_context',
        {'p_branch': widget.branch, 'p_draft': widget.draft},
      );
      if (!current || generation != epoch) return;
      setState(() {
        data = result;
        if (result['hold'] is Map) {
          hold = Map<String, dynamic>.from(result['hold'] as Map);
          if (result['approval'] is Map) {
            approved = Map<String, dynamic>.from(result['approval'] as Map);
          }
        }
      });
      final supervisor = widget.gateway is CashierPointsSupervisorGateway
          ? widget.gateway as CashierPointsSupervisorGateway
          : null;
      final candidates = supervisor == null
          ? <Map<String, dynamic>>[]
          : await supervisor.loyaltyApprovers(widget.branch);
      if (!current || generation != epoch) return;
      approvers = candidates;
      widget.onApproval(approved);
      widget.onSelectionPending(hold != null && approved == null);
    } catch (e) {
      if (!current || generation != epoch) return;
      if (e is PostgrestException && e.code == 'PGRST202') return;
      setState(
        () => error = t(
          'تعذر التحقق من الولاء.',
          'Loyalty could not be verified.',
        ),
      );
    }
  }

  Future<void> act(String kind) async {
    if (!current || busy || widget.disabled) return;
    final generation = epoch;
    setState(() {
      busy = true;
      error = null;
    });
    widget.onBusy(true);
    try {
      if (command == null) {
        if (kind == 'reserve') {
          final normalized = points.text.trim().replaceAllMapped(
            RegExp(r'[٠-٩۰-۹]'),
            (m) {
              final c = m[0]!.runes.single;
              return '${c >= 0x6f0 ? c - 0x6f0 : c - 0x660}';
            },
          );
          if (policy == null ||
              !RegExp(r'^[1-9][0-9]{0,8}$').hasMatch(normalized)) {
            throw const FormatException('Exact integer points required');
          }
          if (data?['seal_expired'] == true) {
            throw const FormatException(
              'Save and confirm a fresh draft version',
            );
          }
          if (data?['intent_id'] is String) {
            seal = data!['intent_id'] as String;
          } else {
            final result = await widget.gateway.call(
              'seal_cashier_loyalty_draft',
              {
                'p_request': sealRequest,
                'p_branch': widget.branch,
                'p_draft': widget.draft,
                'p_expected_draft_version': data!['draft_version'],
                'p_expected_binding_version': data!['binding_version'],
              },
            );
            if (!current || generation != epoch) return;
            if (result['intent_id'] != sealRequest ||
                result['seal_only'] != true) {
              throw const FormatException('Unverified seal');
            }
            seal = result['intent_id'] as String;
          }
          command = {
            'kind': kind,
            'name': 'reserve_cashier_mixed_points',
            'params': {
              'p_request': newOrderRequestId(),
              'p_branch': widget.branch,
              'p_intent': seal,
              'p_earning_policy': policy,
              'p_points': normalized,
            },
          };
        } else if (kind == 'approve') {
          if (hold == null ||
              !identityChecked ||
              !customerAccepted ||
              customerSignature == null ||
              document == null ||
              method == null ||
              evidence.text.trim().length < 10 ||
              managerWorker == null ||
              !RegExp(r'^\d{6}$').hasMatch(managerPin.text)) {
            throw const FormatException(
              'Independent identity, signed acceptance and a separate manager approval are required',
            );
          }
          if (widget.gateway is! CashierPointsSupervisorGateway) {
            throw const FormatException(
              'Authorized manager approval unavailable',
            );
          }
          sealRequestForHold ??= newOrderRequestId();
          managerApprovalRequest ??= newOrderRequestId();
          final notice = hold![ar ? 'signed_notice_ar' : 'signed_notice_en'];
          if (notice is! String || notice.isEmpty) {
            throw const FormatException('Exact signed terms are unavailable');
          }
          command = {
            'kind': kind,
            'name': 'submit_cashier_mixed_points_signed_consent',
            'params': {
              'p_request': sealRequestForHold,
              'p_branch': widget.branch,
              'p_reservation': hold!['reservation_id'],
              'p_fingerprint': hold!['fingerprint'],
              'p_identity_method': method,
              'p_identity_invoice': document,
              'p_evidence_note': evidence.text.trim(),
              'p_language': ar ? 'ar' : 'en',
              'p_notice': notice,
              'p_customer_accepts': true,
              'p_signature_base64': base64Encode(customerSignature!),
              'manager_worker_id': managerWorker,
              'manager_pin': managerPin.text,
              'approval_request_id': managerApprovalRequest,
            },
          };
        } else if (kind == 'release') {
          if (hold == null) return;
          command = {
            'kind': kind,
            'name': 'release_cashier_mixed_points',
            'params': {
              'p_request': newOrderRequestId(),
              'p_reservation': hold!['reservation_id'],
              'p_reason': 'Cashier releases unissued points selection at customer request',
            },
          };
        }
      }
      final pending = command!;
      widget.onSelectionPending(true);
      late final Map<String, dynamic> result;
      final pendingParams = Map<String, dynamic>.from(pending['params'] as Map);
      if (pending['kind'] == 'approve') {
        final signed = await widget.gateway.call(
          'submit_cashier_mixed_points_signed_consent',
          {
            for (final entry in pendingParams.entries)
              if (!const {
                'manager_worker_id',
                'manager_pin',
                'approval_request_id',
              }.contains(entry.key))
                entry.key: entry.value,
          },
        );
        if (!current ||
            signed['signed'] != true ||
            signed['payment_confirmed'] != false ||
            signed['awaiting_independent_approval'] != true ||
            signed['consent_id'] != pendingParams['p_request']) {
          throw const FormatException('Unverified signed consent');
        }
        final supervisor = widget.gateway as CashierPointsSupervisorGateway;
        result = await supervisor.approveLoyaltyRedemption({
          'request_id': pendingParams['approval_request_id'],
          'consent_id': pendingParams['p_request'],
          'manager_worker_id': pendingParams['manager_worker_id'],
          'pin': pendingParams['manager_pin'],
          'branch_id': widget.branch,
        });
      } else {
        result = await widget.gateway.call(
          pending['name'] as String,
          pendingParams,
        );
      }
      if (!current || generation != epoch) return;
      if (pending['kind'] == 'reserve') {
        if (result['balance_reserved'] != true ||
            result['payment_confirmed'] != false ||
            result['reservation_id'] !=
                (pending['params'] as Map)['p_request'] ||
            result['fingerprint'] is! String ||
            result['quote'] is! Map ||
            result['signed_notice_ar'] is! String ||
            result['signed_notice_en'] is! String) {
          throw const FormatException('Unverified hold');
        }
        hold = result;
        sealRequestForHold = null;
        managerApprovalRequest = null;
        widget.onSelectionPending(true);
      } else if (pending['kind'] == 'approve') {
        final params = pendingParams;
        if (!current ||
            result['approved'] != true ||
            result['one_time'] != true ||
            result['payment_confirmed'] != false ||
            result['consent_id'] != params['p_request']) {
          throw const FormatException('Unverified independent approval');
        }
        approved = {
          'reservation_id': hold!['reservation_id'],
          'consent_id': params['p_request'],
          'approval_id': result['approval_id'],
        };
        managerPin.clear();
        widget.onApproval(Map.unmodifiable(approved!));
        widget.onSelectionPending(false);
      } else {
        if (result['released'] != true) {
          throw const FormatException('Unverified release');
        }
        hold = approved = null;
        customerSignature = null;
        customerAccepted = false;
        identityChecked = false;
        document = method = managerWorker = null;
        managerPin.clear();
        sealRequestForHold = managerApprovalRequest = null;
        widget.onApproval(null);
        widget.onSelectionPending(false);
      }
      command = null;
    } catch (e) {
      if (current && generation == epoch) {
        error = t(
          'لم يكتمل التأكيد. راجع الهوية والسياسة والرصيد. عند انقطاع الاتصال أعد محاولة نفس الطلب.',
          'Confirmation did not complete. Check identity, policy and points. After a connection failure retry the same request.',
        );
        if (e is PostgrestException ||
            e is FormatException ||
            e is StateError) {
          command = null;
        }
        widget.onSelectionPending(
          command != null || hold != null && approved == null,
        );
      }
    } finally {
      if (current && generation == epoch) {
        setState(() => busy = false);
        widget.onBusy(false);
      }
    }
  }

  Future<void> captureCustomerSignature() async {
    if (!current || busy || widget.disabled) return;
    final value = await showDialog<Uint8List>(
      context: context,
      builder: (_) => SignatureCaptureDialog(
        title: t(
          'توقيع العميل على استبدال النقاط',
          'Customer signature for point redemption',
        ),
        description: t(
          'يوقّع العميل بعد عرض عدد النقاط والخصم والإجمالي النهائي. التوقيع يوثق الموافقة على هذه العملية فقط ولا يثبت ملكية الرصيد وحده.',
          'The customer signs after reviewing the exact points, discount and final amount. This records consent for this transaction only and does not by itself prove balance ownership.',
        ),
        clearLabel: t('مسح التوقيع', 'Clear signature'),
        cancelLabel: t('إلغاء', 'Cancel'),
        saveLabel: t('حفظ التوقيع', 'Save signature'),
      ),
    );
    if (!current || value == null) return;
    setState(() {
      customerSignature = value;
      customerAccepted = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (invalid || data?['enabled'] != true) return const SizedBox.shrink();
    final usable = !busy && !widget.disabled && command == null;
    final quote = hold?['quote'] is Map
        ? Map<String, dynamic>.from(hold!['quote'] as Map)
        : null;
    return Card(
      color: const Color(0xfff5f7fa),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('استبدال نقاط الولاء', 'Redeem loyalty points'),
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xff071a36),
              ),
            ),
            Text(
              t(
                'لا يلزم تطبيق أو SMS. الهاتف أو التوقيع وحده لا يثبت ملكية الرصيد؛ يلزم تحقق حضوري واعتماد مدير مخول مستقل.',
                'No app or SMS is required. A phone number or signature alone does not prove balance ownership; in-person identity review and separate approval by an authorized manager are required.',
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (error != null) Text(error!),
            if (command != null)
              OutlinedButton(
                onPressed: busy ? null : () => act(command!['kind'] as String),
                child: Text(
                  t('إعادة محاولة نفس الطلب', 'Retry the same request'),
                ),
              ),
            if (data?['seal_expired'] == true && hold == null)
              Text(
                t(
                  'انتهت صلاحية المراجعة. أعد حفظ المسودة وتأكيد السيارة قبل استبدال النقاط.',
                  'Review expired. Save a new draft version and confirm the car before redeeming points.',
                ),
              ),
            if (data?['state'] != 'ready')
              Text(
                t(
                  'لا توجد نقاط متاحة أو يلزم ربط السيارة أو مراجعة المالك.',
                  'No points are available, or vehicle binding or owner review is required.',
                ),
              ),
            if (hold == null && data?['state'] == 'ready') ...[
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: policy,
                decoration: InputDecoration(
                  labelText: t(
                    'رصيد بشروطه الأصلية',
                    'Balance at original terms',
                  ),
                ),
                items: [
                  for (final b in rows('buckets'))
                    DropdownMenuItem(
                      value: b['earning_policy_id'] as String,
                      child: Text(
                        '${b['available_points']} ${t('نقطة', 'points')} · ${b['point_value_egp']} EGP',
                      ),
                    ),
                ],
                onChanged: usable ? (v) => setState(() => policy = v) : null,
              ),
              TextField(
                key: const ValueKey('points_quantity'),
                controller: points,
                enabled: usable,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: t('عدد النقاط', 'Points to use'),
                ),
              ),
              OutlinedButton(
                onPressed: usable && data?['seal_expired'] != true
                    ? () => act('reserve')
                    : null,
                child: Text(
                  t(
                    'حجز النقاط ومعاينة السعر',
                    'Reserve points and preview price',
                  ),
                ),
              ),
            ],
            if (hold != null && quote != null) ...[
              Text('${t('النقاط', 'Points')}: ${quote['loyalty_points']}'),
              Text(
                '${t('خصم الولاء', 'Loyalty discount')}: ${money(quote['loyalty_payable_reduction'])} EGP',
              ),
              Text(
                '${t('الإجمالي النهائي', 'Final total')}: ${money(quote['total'])} EGP',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Container(
                key: const ValueKey('points_exact_customer_terms'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xffeaf2ff),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xffbfd2f0)),
                ),
                child: Text(
                  '${t('النص الذي يراجعه العميل:', 'Terms shown to the customer:')}\n${hold![ar ? 'signed_notice_ar' : 'signed_notice_en']}',
                ),
              ),
              if (approved == null) ...[
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  key: const ValueKey('points_identity_method'),
                  initialValue: method,
                  decoration: InputDecoration(
                    labelText: t(
                      'التحقق المستقل من الهوية',
                      'Independent identity verification',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'original_service_document_and_vehicle',
                      child: Text(
                        t(
                          'وثيقة خدمة أصلية ومطابقة السيارة',
                          'Original service document and matching car',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'in_person_identity_and_registered_vehicle',
                      child: Text(
                        t(
                          'إثبات الهوية حضوريًا والسيارة المسجلة',
                          'In-person identity and registered vehicle',
                        ),
                      ),
                    ),
                  ],
                  onChanged: usable ? (v) => setState(() => method = v) : null,
                ),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  key: const ValueKey('points_identity_record'),
                  initialValue: document,
                  decoration: InputDecoration(
                    labelText: t(
                      'سجل الخدمة الأصلي',
                      'Original service record',
                    ),
                  ),
                  items: [
                    for (final doc in rows('documents'))
                      DropdownMenuItem(
                        value: doc['invoice_id'] as String,
                        child: Text('${doc['number']}'),
                      ),
                  ],
                  onChanged: usable
                      ? (v) => setState(() => document = v)
                      : null,
                ),
                TextField(
                  key: const ValueKey('points_identity_note'),
                  controller: evidence,
                  enabled: usable,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: t(
                      'ملاحظة التحقق دون أرقام هوية أو بيانات حساسة',
                      'Verification note without identity numbers or sensitive data',
                    ),
                  ),
                ),
                CheckboxListTile(
                  key: const ValueKey('points_identity_checked'),
                  value: identityChecked,
                  onChanged: usable
                      ? (v) => setState(() => identityChecked = v == true)
                      : null,
                  title: Text(
                    t(
                      'تحققت من صاحب الرصيد بوثيقة مستقلة والسيارة، وليس الهاتف وحده.',
                      'I checked the balance owner using independent documents and the car, not the phone alone.',
                    ),
                  ),
                ),
                CheckboxListTile(
                  key: const ValueKey('points_customer_acceptance'),
                  value: customerAccepted,
                  onChanged: usable
                      ? (v) => setState(() => customerAccepted = v == true)
                      : null,
                  title: Text(
                    t(
                      'راجع العميل النص أعلاه ووافق على النقاط والخصم والإجمالي لهذه الفاتورة فقط.',
                      'The customer reviewed the exact terms above and accepts the points, discount and total for this invoice only.',
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('points_customer_signature'),
                  onPressed: usable && customerAccepted
                      ? captureCustomerSignature
                      : null,
                  icon: const Icon(Icons.draw_outlined),
                  label: Text(
                    customerSignature == null
                        ? t('تسجيل توقيع العميل', 'Capture customer signature')
                        : t(
                            'تم حفظ توقيع العميل',
                            'Customer signature captured',
                          ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('points_independent_manager'),
                  isExpanded: true,
                  initialValue: managerWorker,
                  decoration: InputDecoration(
                    labelText: t(
                      'اعتماد منفصل من مدير مخول',
                      'Separate approval by an authorized manager',
                    ),
                  ),
                  items: [
                    for (final approver in approvers)
                      DropdownMenuItem(
                        value: approver['worker_id'] as String,
                        child: Text('${approver['full_name']}'),
                      ),
                  ],
                  onChanged: usable && approvers.isNotEmpty
                      ? (v) => setState(() => managerWorker = v)
                      : null,
                ),
                if (approvers.isEmpty)
                  Text(
                    t(
                      'لا يوجد مدير مخول نشط برمز لهذا الفرع. يضبط المالك الصلاحية والرمز من إدارة الموظفين.',
                      'No active manager with the required approval permission and PIN is available for this branch. The owner can configure it in staff management.',
                    ),
                  ),
                TextField(
                  key: const ValueKey('points_manager_pin'),
                  controller: managerPin,
                  enabled: usable && managerWorker != null,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 6,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: t('PIN المدير المخول', 'Authorized manager PIN'),
                  ),
                ),
                FilledButton(
                  key: const ValueKey('points_approve_redemption'),
                  onPressed:
                      usable &&
                          identityChecked &&
                          customerAccepted &&
                          customerSignature != null &&
                          managerWorker != null &&
                          RegExp(r'^\d{6}$').hasMatch(managerPin.text)
                      ? () => act('approve')
                      : null,
                  child: Text(
                    t(
                      'تسجيل الموافقة والتحقق من اعتماد المدير',
                      'Record consent and verify manager approval',
                    ),
                  ),
                ),
              ] else
                Text(
                  t(
                    'سُجل توقيع العميل واعتماد المدير لهذه العملية فقط. لا تخصم النقاط حتى إصدار الفاتورة والتحصيل المؤكد.',
                    'Customer signature and manager approval are bound to this transaction only. Points are not committed until invoice issuance and confirmed collection.',
                  ),
                ),
              OutlinedButton(
                onPressed: usable ? () => act('release') : null,
                child: Text(
                  t(
                    'إلغاء الاستبدال قبل إصدار الفاتورة',
                    'Cancel redemption before invoice issuance',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
