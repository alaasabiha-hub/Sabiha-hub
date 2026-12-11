import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/cashier_invoice_draft.dart';
import 'package:sabiha_hub/cashier_session_binding.dart';
import 'package:sabiha_hub/service_work.dart';

const branch = '10000000-0000-4000-8000-000000000001',
    service = '20000000-0000-4000-8000-000000000001',
    product = '30000000-0000-4000-8000-000000000001',
    worker = '40000000-0000-4000-8000-000000000001';

class Gateway implements CashierCartGateway, CashierManagerApprovalGateway {
  static const manager = '40000000-0000-4000-8000-000000000002';
  bool live = true,
      lose = false,
      owner = true,
      canDiscount = true,
      loseTax = false;
  bool rejectDiscountOnce = false;
  String? pinRequiredFor;
  bool missingTax = false, insufficientStock = false, losePreliminary = false;
  bool missingBranchTaxStatus = false;
  bool issueReady = false;
  bool enableCashSale = false;
  Map<String, dynamic>? cashSaleReceipt;
  String? taxStatus;
  bool bound = false;
  bool recoverEmptyDraft = false;
  int catalogueReviewCalls = 0;
  int taxVersion = 0;
  final taxCalls = <Map<String, dynamic>>[];
  Map<String, dynamic>? taxReceipt;
  final changed = StreamController<void>.broadcast(sync: true);
  final saves = <Map<String, dynamic>>[];
  final managerApprovalRequests = <Map<String, dynamic>>[];
  final preliminarySaves = <Map<String, dynamic>>[];
  final calls = <String>[];
  final preliminaryReceipts = <String, Map<String, dynamic>>{};
  final receipts = <String, Map<String, dynamic>>{};
  final storedDrafts = <String, Map<String, dynamic>>{};
  final cancelledDraftRequests = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>>? waiting;
  @override
  bool get current => live;
  @override
  Future<List<Map<String, dynamic>>> discountApprovers(String branch) async => [
    {'worker_id': manager, 'full_name': 'QA Manager'},
  ];
  @override
  Future<Map<String, dynamic>> requestDiscountApproval(
    Map<String, dynamic> data,
  ) async {
    managerApprovalRequests.add(Map<String, dynamic>.from(data));
    if (data['pin'] != '2468') {
      throw StateError('Manager PIN could not be verified.');
    }
    return {
      'approval_token': 'a' * 48,
      'approval_id': '70000000-0000-4000-8000-000000000001',
      'one_time': true,
    };
  }

  @override
  Stream<void> get changes => changed.stream;
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    calls.add(name);
    if (name == pinRequiredFor) {
      throw const PostgrestException(
        message: 'Cashier PIN required',
        code: '42501',
      );
    }
    if (name == 'start_cashier_reviewed_draft') {
      return {
        'draft_id': params['p_draft'],
        'version': 1,
        'quote_only': true,
        'can_issue': false,
        'quote': {
          'kind': 'cashier_cart_reviewed_quote_v2',
          'quote_only': true,
          'can_issue': false,
          'earned_commission': false,
          'vehicle_pricing_ready': false,
          'empty_draft': true,
          'lines': <dynamic>[],
        },
      };
    }
    if (name == 'get_cashier_reviewed_context') {
      return {
        'kind': 'cashier_cart_reviewed_quote_v2',
        'quote_only': true,
        'can_issue': false,
        'can_discount': canDiscount,
        'owner': owner,
        'has_more': false,
        'tax_rules': [],
        'tax_rules_version': taxVersion,
        'catalogue_review_supported': recoverEmptyDraft,
        'staff': [
          {'staff_id': worker, 'name': 'QA worker'},
        ],
        'items': [
          {
            'item_id': service,
            'name': 'خدمة اختبار',
            'name_en': 'QA service',
            'item_type': 'service',
            'price': 100.01,
          },
          {
            'item_id': product,
            'name': 'منتج اختبار',
            'name_en': 'QA product',
            'item_type': 'product',
            'price': 20.03,
          },
        ],
      };
    }
    if (name == 'get_cashier_vehicle_class_catalog') {
      return {
        'quote_only': true,
        'can_issue': false,
        'classes': [
          {
            'class_code': 'sedan',
            'name_ar': 'سيدان',
            'name_en': 'Sedan',
            'prices': {service: 125.0},
          },
          {
            'class_code': 'suv',
            'name_ar': 'دفع رباعي',
            'name_en': 'SUV',
            'prices': {service: 175.0},
          },
        ],
      };
    }
    if (name == 'get_cashier_checkout_state') {
      final saved = storedDrafts[params['p_draft'] as String?];
      return {
        'kind': 'cashier_checkout_state_v1',
        'branch_id': params['p_branch'],
        'draft_id': params['p_draft'],
        'draft_version': saved?['version'] ?? 1,
        'state': 'draft',
        'role': 'owner',
        'local_now': '2026-11-15T12:00:00',
        'local_today': '2026-11-15',
        'binding': {'state': 'unbound'},
        'open_shifts': enableCashSale
            ? [
                {
                  'id': 'qa-shift',
                  'cashier_name': 'QA cashier',
                  'opened_local': '2026-11-15T10:00:00',
                },
              ]
            : [],
        if (enableCashSale) ...{
          'current_shift_id': 'qa-shift',
          'can_collect': true,
          'terminal_manual_enabled': false,
          'split_tender_enabled': false,
        },
      };
    }
    if (name == 'cashier_checkout_draft_with_cash') {
      final amount = (params['p_collection_amount'] as num).toDouble();
      final tender = (params['p_cash_tendered'] as num).toDouble();
      final receipt = {
        'kind': 'cashier_draft_cash_checkout_v1',
        'issued': true,
        'invoice_id': '90000000-0000-4000-8000-000000000001',
        'invoice_number': 'QA-SH-000001',
        'payment_id': params['p_payment_request'],
        'sale_recorded': amount == 279.13,
        'payment_status': amount == 279.13 ? 'paid' : 'partially_paid',
        'cash_tendered': tender,
        'collected_amount': amount,
        'change_given': tender - amount,
        'remaining_amount': 279.13 - amount,
        'payment_gateway_invoked': false,
      };
      cashSaleReceipt = receipt;
      return receipt;
    }
    if (name == 'get_cashier_draft_subject') {
      return bound
          ? {
              'state': 'bound',
              'binding_version': 1,
              'subject': {
                'kind': 'app_customer',
                'id': '50000000-0000-4000-8000-000000000001',
                'name': 'QA customer',
                'car': {
                  'id': '60000000-0000-4000-8000-000000000001',
                  'plate_number': 'QA-1',
                  'brand': 'QA',
                  'model': 'Sedan',
                },
              },
            }
          : {'state': 'unbound', 'binding_version': 0};
    }
    if (name == 'get_cashier_vehicle_service_prices') {
      return {
        'ready': bound,
        'draft_version': params['p_version'],
        'binding_version': 1,
        'vehicle_class_code': 'sedan',
        'vehicle_class_name_ar': 'سيدان',
        'vehicle_class_name_en': 'Sedan',
        'prices': {service: 125.0},
      };
    }
    if (name == 'get_cashier_reviewed_draft') {
      final saved = storedDrafts[params['p_draft'] as String?];
      if (saved != null) return saved;
      if (!recoverEmptyDraft) return {'state': 'absent'};
      return {
        'state': 'draft',
        'draft_id': params['p_draft'],
        'version': 1,
        'payload': {'discount_mode': 'fixed', 'discount_value': 0},
        'quote': {
          'kind': 'cashier_cart_reviewed_quote_v2',
          'quote_only': true,
          'can_issue': issueReady,
          'earned_commission': false,
          'vehicle_pricing_ready': false,
          'empty_draft': true,
          'lines': <dynamic>[],
        },
      };
    }
    if (name == 'list_cashier_open_drafts') {
      final drafts = storedDrafts.values
          .where((row) => row['state'] == 'draft')
          .map((row) {
            final savedQuote = Map<String, dynamic>.from(row['quote'] as Map);
            return {
              'draft_id': row['draft_id'],
              'version': row['version'],
              'line_count': (savedQuote['lines'] as List).length,
              'updated_at': '2026-11-20T00:00:00Z',
              'state': 'open',
              'preliminary_unpriced':
                  savedQuote['kind'] == 'cashier_preliminary_draft_v1',
              'total': null,
            };
          })
          .toList();
      return {
        'scope': 'own_cashier_branch',
        'loyalty_authorized': false,
        'drafts': drafts,
        'has_more': false,
      };
    }
    if (name == 'cancel_cashier_draft') {
      final request = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(params)) as Map,
      );
      cancelledDraftRequests.add(request);
      final draftId = params['p_draft'] as String;
      final saved = storedDrafts[draftId];
      if (saved == null || saved['version'] != params['p_version']) {
        throw const PostgrestException(
          message: 'Draft version changed',
          code: '40001',
        );
      }
      saved['state'] = 'cancelled';
      return {
        'draft_id': draftId,
        'state': 'cancelled',
        'financial_operation': false,
      };
    }
    if (name == 'get_cashier_catalogue_review') {
      catalogueReviewCalls++;
      return {'needs_review': true, 'changes': <dynamic>[]};
    }
    if (name == 'find_cashier_customers') {
      return {
        'automatic_account_link': false,
        'loyalty_redemption_authorized': false,
        'candidates': [
          {
            'kind': 'app_customer',
            'id': '50000000-0000-4000-8000-000000000001',
            'name': 'QA customer',
            'cars': [
              {
                'id': '60000000-0000-4000-8000-000000000001',
                'plate_number': 'QA-1',
                'brand': 'QA',
                'model': 'Sedan',
              },
            ],
          },
        ],
      };
    }
    if (name == 'bind_cashier_draft_subject') {
      bound = true;
      return {
        'draft_id': params['p_draft'],
        'draft_version': params['p_expected_draft_version'],
        'binding_version': 1,
        'can_issue': false,
        'subject': {
          'kind': 'app_customer',
          'id': '50000000-0000-4000-8000-000000000001',
          'name': 'QA customer',
          'car': {
            'id': '60000000-0000-4000-8000-000000000001',
            'plate_number': 'QA-1',
            'brand': 'QA',
            'model': 'Sedan',
          },
        },
      };
    }
    if (name == 'save_cashier_preliminary_draft') {
      final requestId = params['p_request'] as String;
      final prior = preliminaryReceipts[requestId];
      if (prior != null) return prior;
      preliminarySaves.add(
        Map<String, dynamic>.from(jsonDecode(jsonEncode(params)) as Map),
      );
      final lines = List<Map<String, dynamic>>.from(params['p_items'] as List)
          .map((item) {
            final isService = item['item_id'] == service;
            return {
              'item_id': item['item_id'],
              'name': isService ? 'خدمة اختبار' : 'منتج اختبار',
              'name_en': isService ? 'QA service' : 'QA product',
              'item_type': isService ? 'service' : 'product',
              'quantity': item['quantity'],
              'staff_ids': item['staff_ids'],
              'vehicle_class_code': item['vehicle_class_code'],
              'price_pending': true,
            };
          })
          .toList();
      final quote = {
        'kind': 'cashier_preliminary_draft_v1',
        'quote_only': true,
        'can_issue': false,
        'payment_enabled': false,
        'tax_invoice_enabled': false,
        'earned_commission': false,
        'vehicle_pricing_ready': false,
        'vehicle_class_code': params['p_vehicle_class_code'],
        'lines': lines,
      };
      final receipt = {
        'draft_id': params['p_draft'],
        'version': (params['p_expected_version'] as int) + 1,
        'quote': quote,
      };
      storedDrafts[params['p_draft'] as String] = {
        'state': 'draft',
        'draft_id': params['p_draft'],
        'version': receipt['version'],
        'payload': {
          'discount_mode': params['p_discount_mode'],
          'discount_value': params['p_discount_value'],
          'vehicle_class_code': params['p_vehicle_class_code'],
        },
        'quote': quote,
      };
      preliminaryReceipts[requestId] = receipt;
      if (losePreliminary) {
        losePreliminary = false;
        throw TimeoutException('QA lost preliminary ACK');
      }
      return receipt;
    }
    if (name != 'save_cashier_classified_reviewed_draft' &&
        name != 'save_cashier_classified_reviewed_draft_with_reason' &&
        name !=
            'save_cashier_classified_reviewed_draft_with_manager_approval') {
      throw StateError('Unexpected RPC');
    }
    saves.add(Map<String, dynamic>.from(jsonDecode(jsonEncode(params)) as Map));
    if (rejectDiscountOnce &&
        (num.tryParse('${params['p_discount_value']}') ?? 0) > 0) {
      rejectDiscountOnce = false;
      throw const PostgrestException(
        message: 'Discount exceeds employee permission or configured limit',
        code: '42501',
      );
    }
    if (insufficientStock) {
      throw const PostgrestException(
        message: 'Insufficient actual stock',
        code: '55000',
      );
    }
    if (missingTax) {
      throw const PostgrestException(
        message: 'Active owner-reviewed item tax classification required',
        code: '55000',
      );
    }
    if (missingBranchTaxStatus) {
      throw const PostgrestException(
        message: 'Owner must review and save the branch VAT registration status before issuing a receipt',
        code: '55000',
      );
    }
    if (waiting != null) return waiting!.future;
    final receipt = receipts.putIfAbsent(
      params['p_request'] as String,
      () => {
        'draft_id': params['p_draft'],
        'version': (params['p_expected_version'] as int) + 1,
        'quote': {
          'kind': 'cashier_cart_reviewed_quote_v2',
          'quote_only': true,
          'can_issue': issueReady,
          'earned_commission': false,
          'vehicle_pricing_ready': true,
          'staff_configuration_complete': (params['p_items'] as List).every(
            (line) =>
                line['item_id'] != service ||
                (line['staff_ids'] as List).isNotEmpty,
          ),
          'vehicle_class_code': params['p_vehicle_class_code'],
          'unconfigured_tax_items': 0,
          if (taxStatus != null) 'tax_status': taxStatus,
          'subtotal_before_discount_exact': 300.03,
          'invoice_discount_exact': 40.09,
          'tax_amount_exact': 19.19,
          'total': 279.13,
          'lines': List<Map<String, dynamic>>.from(params['p_items'] as List)
              .map((item) {
                final itemId = item['item_id'] as String;
                final isService = itemId == service;
                final unitPrice = isService
                    ? (item['vehicle_class_code'] == 'suv' ? 175.0 : 125.0)
                    : 20.03;
                return {
                  'item_id': itemId,
                  'name': isService ? 'خدمة اختبار' : 'منتج اختبار',
                  'name_en': isService ? 'QA service' : 'QA product',
                  'item_type': isService ? 'service' : 'product',
                  'quantity': item['quantity'],
                  'unit_price': unitPrice,
                  'staff_ids': item['staff_ids'],
                  'vehicle_class_code': item['vehicle_class_code'],
                };
              })
              .toList(),
        },
      },
    );
    if (lose) {
      lose = false;
      throw TimeoutException('QA lost ACK');
    }
    storedDrafts[params['p_draft'] as String] = {
      'state': 'draft',
      'draft_id': params['p_draft'],
      'version': receipt['version'],
      'payload': {
        'discount_mode': params['p_discount_mode'],
        'discount_value': params['p_discount_value'],
        'vehicle_class_code': params['p_vehicle_class_code'],
      },
      'quote': receipt['quote'],
    };
    return receipt;
  }
}

class IssuedDraftGateway extends Gateway {
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (name == 'get_cashier_checkout_state') {
      return {
        'kind': 'cashier_checkout_state_v1',
        'branch_id': params['p_branch'],
        'draft_id': params['p_draft'],
        'draft_version': 2,
        'state': 'issued',
        'role': 'owner',
        'local_now': '2026-11-30T12:00:00',
        'local_today': '2026-11-30',
        'binding': {'state': 'unbound'},
        'current_shift_id': 'qa-shift',
        'open_shifts': [
          {
            'id': 'qa-shift',
            'cashier_name': 'QA cashier',
            'opened_local': '2026-11-30T10:00:00',
          },
        ],
        'can_collect': true,
        'terminal_manual_enabled': false,
        'split_tender_enabled': false,
        'invoice': {
          'id': 'QA-INV-OPEN-1',
          'number': 'SH-QA-000001',
          'payment_status': 'unpaid',
          'payable': 325,
          'total': 325,
          'remaining_amount': 325,
        },
      };
    }
    return super.call(name, params);
  }
}

class ExistingBookingGateway implements CashierExistingBookingGateway {
  final calls = <Map<String, dynamic>>[];
  final cardCalls = <Map<String, dynamic>>[];
  final discountApprovals = <Map<String, dynamic>>[];
  final appliedDiscounts = <Map<String, dynamic>>[];
  bool paid = false;
  bool rewardCovered = false;
  bool terminalManualEnabled = false;
  bool cashierCanApplyDiscount = true;
  double collectedAmount = 0;
  double refundableCashAmount = 0;
  bool canReturnCash = false;
  final returnCalls = <Map<String, dynamic>>[];
  bool canReturnService = false;
  final serviceReturnConfirmCalls = <Map<String, dynamic>>[];
  final serviceReturnPreviewCalls = <Map<String, dynamic>>[];
  int serviceHistoryReads = 0;
  String serviceReturnStatus = 'received';
  List<Map<String, dynamic>> serviceReturnHistoryRows = const [];

  @override
  Future<Map<String, dynamic>> list(String branch) async => {
    'branch_id': branch,
    'terminal_manual_enabled': terminalManualEnabled,
    'open_shifts': [
      {'id': '50000000-0000-4000-8000-000000000001'},
    ],
    'items': [
      {
        'booking_id': '60000000-0000-4000-8000-000000000001',
        'order_id': '70000000-0000-4000-8000-000000000001',
        'invoice_id': 'BOOKING-60000000-0000-4000-8000-000000000001',
        'booking_date': '2026-11-27',
        'booking_time': '10:00:00',
        'booking_status': 'confirmed',
        'work_status': serviceReturnStatus,
        'service_name': 'Wash',
        'customer_id': '80000000-0000-4000-8000-000000000001',
        'customer_name': 'A Customer',
        'customer_phone': '+201000000000',
        'vehicle_id': '90000000-0000-4000-8000-000000000001',
        'plate_number': 'QA-123',
        'assigned_staff_names': ['QA Tech'],
        'invoice_total': 150,
        'collected_amount': collectedAmount,
        'remaining_amount': 150 - collectedAmount,
        'refundable_cash_amount': refundableCashAmount,
        'can_return_cash': canReturnCash,
        'can_return_service': canReturnService,
        'reward_covered': rewardCovered,
        'paid': paid,
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> collect(Map<String, dynamic> request) async {
    calls.add(Map<String, dynamic>.from(request));
    collectedAmount += (request['p_amount'] as num).toDouble();
    paid = collectedAmount >= 150;
    return {
      'booking_id': request['p_booking'],
      'order_id': request['p_order'],
      'invoice_id': request['p_invoice'],
      'booking_created': false,
      'payment_status': paid ? 'paid' : 'partially_paid',
      'collected_amount': collectedAmount,
      'remaining_amount': 150 - collectedAmount,
      'sale_recorded': paid,
      'cash_tendered': request['p_cash_tendered'],
      'change_given':
          (request['p_cash_tendered'] as num).toDouble() -
          (request['p_amount'] as num).toDouble(),
    };
  }

  @override
  Future<Map<String, dynamic>> collectCard(Map<String, dynamic> request) async {
    cardCalls.add(Map<String, dynamic>.from(request));
    collectedAmount += (request['p_amount'] as num).toDouble();
    paid = collectedAmount >= 150;
    return {
      'booking_id': request['p_booking'],
      'order_id': request['p_order'],
      'invoice_id': request['p_invoice'],
      'booking_created': false,
      'payment_status': paid ? 'paid' : 'partially_paid',
      'collected_amount': collectedAmount,
      'remaining_amount': 150 - collectedAmount,
      'sale_recorded': paid,
    };
  }

  @override
  Future<Map<String, dynamic>> previewCashReturn(
    String invoice,
    double amount,
  ) async => {
    'quote_only': true,
    'financial_event_created': false,
    'booking_invoice_reused': true,
    'invoice_id': invoice,
    'amount': amount,
    'quote_hash': 'b' * 64,
    'remaining_balance_after': 150 - collectedAmount + amount,
  };

  @override
  Future<Map<String, dynamic>> returnCashInstallment(
    Map<String, dynamic> request,
  ) async {
    returnCalls.add(Map<String, dynamic>.from(request));
    collectedAmount -= (request['p_amount'] as num).toDouble();
    refundableCashAmount -= (request['p_amount'] as num).toDouble();
    return {
      'booking_invoice_reused': true,
      'invoice_id': request['p_invoice'],
      'event_type': 'collection_refund',
      'stock_reversed': false,
    };
  }

  @override
  Future<Map<String, dynamic>> serviceReturnUnits(String invoice) async => {
    'invoice_id': invoice,
    'invoice_status': 'active',
    'invoice_total': 150,
    'service_units': [
      {
        'order_id': '70000000-0000-4000-8000-000000000001',
        'booking_id': '60000000-0000-4000-8000-000000000001',
        'line_id': 'base-line',
        'service_name': 'Wash',
        'work_status': serviceReturnStatus,
        'booking_status': serviceReturnStatus == 'completed'
            ? 'completed'
            : 'confirmed',
        'line_amount': 100,
        'refund_amount': 100,
        'tax_amount_exact': 0,
        'discount_exact': 0,
        'points_spent': 10,
        'points_restored': 0,
        'commission_earned': 20,
        'commission_reversed': 0,
        'materials_used': false,
        'manager_approval_required': true,
        'required_permissions': ['booking_management', 'refunds', 'cancel'],
        'returnable': true,
        'already_returned': false,
      },
      {
        'order_id': '70000000-0000-4000-8000-000000000002',
        'line_id': 'used-line',
        'service_name': 'Polish',
        'work_status': 'completed',
        'line_amount': 50,
        'tax_amount_exact': 0,
        'discount_exact': 0,
        'points_spent': 0,
        'points_restored': 0,
        'commission_earned': 10,
        'commission_reversed': 0,
        'materials_used': true,
        'manager_approval_required': true,
        'required_permissions': ['booking_management', 'refunds'],
        'returnable': false,
        'already_returned': false,
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> serviceReturnHistory(String invoice) async {
    serviceHistoryReads++;
    return {
      'invoice_id': invoice,
      'invoice_status': 'active',
      'invoice_total': 150,
      'refunded_amount': 0,
      'refunded_tax_amount': 0,
      'service_returns': serviceReturnHistoryRows,
    };
  }

  @override
  Future<Map<String, dynamic>> previewServiceReturn(
    String invoice,
    String order,
    String expectedStatus,
    bool physicalClearance,
  ) async {
    serviceReturnPreviewCalls.add({
      'invoice': invoice,
      'order': order,
      'status': expectedStatus,
      'physical_clearance': physicalClearance,
    });
    return {
      'quote_only': true,
      'financial_event_created': false,
      'invoice_id': invoice,
      'order_id': order,
      'line_id': 'base-line',
      'refund_amount': 100,
      'tax_amount_exact': 0,
      'discount_exact': 0,
      'quote_hash': 'c' * 64,
      'card_refund_enabled': false,
      'provider_invoked': false,
    };
  }

  @override
  Future<Map<String, dynamic>> confirmServiceReturn(
    Map<String, dynamic> request,
  ) async {
    serviceReturnConfirmCalls.add(Map<String, dynamic>.from(request));
    return {
      'request_id': request['p_request'],
      'return_number': 'SH-SRV-RET-000001',
      'invoice_id': request['p_invoice'],
      'order_id': request['p_order'],
      'line_id': 'base-line',
      'refund_amount': 100,
      'payment_event_recorded': true,
      'provider_invoked': false,
      'tax_credit_note_issued': false,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> discountApprovers(String branch) async => [
    {'worker_id': 'manager-worker', 'full_name': 'QA Manager'},
  ];

  @override
  Future<Map<String, dynamic>> quoteBookingDiscount(
    String invoice,
    String mode,
    double value,
  ) async => {
    'invoice_id': invoice,
    'original_terms_hash': 'a' * 64,
    'discount_amount': mode == 'percentage' ? 15.0 : value,
    'cashier_can_apply': cashierCanApplyDiscount,
  };

  @override
  Future<Map<String, dynamic>> approveBookingDiscount(
    Map<String, dynamic> request,
  ) async {
    discountApprovals.add(Map<String, dynamic>.from(request));
    return {'ok': true, 'invoice_id': request['p_invoice']};
  }

  @override
  Future<Map<String, dynamic>> applyBookingDiscount(
    Map<String, dynamic> request,
  ) async {
    appliedDiscounts.add(Map<String, dynamic>.from(request));
    return {
      'invoice_id': request['p_invoice'],
      'booking_invoice_reused': true,
      'discount_amount': 15,
      'payment_recorded': false,
    };
  }
}

Future<void> mount(
  WidgetTester tester,
  Gateway gateway,
  String lang,
  double width, {
  String? initialDraftId,
  bool useTouchTabs = false,
  Duration catalogRefreshInterval = const Duration(minutes: 2),
  Future<void> Function()? onOpenServiceQueue,
  ValueChanged<String?>? onPersistedDraftChanged,
  VoidCallback? onPinSessionRejected,
}) async {
  // The suite below checks ticket mutations without exercising pane
  // navigation. Keep those workflows in the split layout; touch navigation
  // has its own narrow-screen integration case below.
  tester.view.physicalSize = Size(
    !useTouchTabs && width < 900 ? 900 : width,
    2600,
  );
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(gateway.changed.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(lang),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: CashierInvoiceDraftScreen(
        gateway: gateway,
        branch: branch,
        initialDraftId: initialDraftId,
        catalogRefreshInterval: catalogRefreshInterval,
        onPersistedDraftChanged: onPersistedDraftChanged,
        onPinSessionRejected: onPinSessionRejected,
        onOpenServiceQueue: onOpenServiceQueue,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _SwitchableCashierApp extends StatefulWidget {
  const _SwitchableCashierApp({required this.gateway});
  final Gateway gateway;

  @override
  State<_SwitchableCashierApp> createState() => _SwitchableCashierAppState();
}

class _SwitchableCashierAppState extends State<_SwitchableCashierApp> {
  Locale locale = const Locale('ar');
  final persistedLanguages = <String>[];

  Future<void> changeLanguage(String languageCode) async {
    persistedLanguages.add(languageCode);
    if (mounted) setState(() => locale = Locale(languageCode));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: CashierInvoiceDraftScreen(
      gateway: widget.gateway,
      branch: branch,
      onLanguageChanged: changeLanguage,
    ),
  );
}

Future<void> showTouchTicket(WidgetTester tester) async {
  await tester.tap(find.text('Current order').first);
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester, String text) async {
  final b = find.byKey(const ValueKey('cashier_save_draft'));
  await tester.ensureVisible(b);
  await tester.tap(b);
  await tester.pumpAndSettle();
}

Future<void> chooseWorker(WidgetTester tester, String lang) async {
  expect(
    tester
        .widget<FilledButton>(
          find.widgetWithText(
            FilledButton,
            lang == 'ar' ? 'حفظ الاختيار' : 'Save selection',
          ),
        )
        .onPressed,
    isNull,
  );
  await tester.tap(find.text('QA worker'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(lang == 'ar' ? 'حفظ الاختيار' : 'Save selection'));
  await tester.pumpAndSettle();
}

Future<void> bindQaSedan(
  WidgetTester tester,
  String lang, {
  bool saveAfterBind = true,
}) async {
  final phone = find.byWidgetPredicate(
    (w) =>
        w is TextField &&
        w.decoration?.labelText ==
            (lang == 'ar' ? 'رقم هاتف العميل' : 'Customer phone'),
  );
  await tester.enterText(phone, '+201000000001');
  await tester.tap(
    find.text(lang == 'ar' ? 'البحث عن العميل' : 'Find customer'),
  );
  await tester.pumpAndSettle();
  final car = find.textContaining('QA-1');
  final scrollable = find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .first;
  await tester.dragUntilVisible(car, scrollable, const Offset(0, -420));
  await tester.tap(car);
  await tester.pumpAndSettle();
  final confirm = find.text(
    lang == 'ar' ? 'تأكيد العميل والسيارة' : 'Confirm customer and car',
  );
  await tester.dragUntilVisible(confirm, scrollable, const Offset(0, -420));
  await tester.tap(confirm);
  await tester.pumpAndSettle();
  if (saveAfterBind) {
    await save(
      tester,
      lang == 'ar'
          ? 'حفظ الطلب / حساب السعر إن اكتملت المراجعة'
          : 'Save request / price after review is complete',
    );
  }
}

void main() {
  test('QA cashier badge is limited to the exact staging environment', () {
    expect(
      cashierQaBadgeVisibleFor(
        appEnvironment: 'staging',
        supabaseUrl: 'https://aspijgoujajgyfgvdcav.supabase.co',
      ),
      isTrue,
    );
    expect(
      cashierQaBadgeVisibleFor(
        appEnvironment: 'production',
        supabaseUrl: 'https://cujfeqsuanwxobtupxaz.supabase.co',
      ),
      isFalse,
    );
    expect(
      cashierQaBadgeVisibleFor(
        appEnvironment: 'staging',
        supabaseUrl: 'https://cujfeqsuanwxobtupxaz.supabase.co',
      ),
      isFalse,
    );
  });

  test('missing VAT review is not misreported as a missing vehicle price', () {
    final serverFailure = PostgrestException(
      message: 'Owner must review and save the branch VAT registration status before issuing a receipt',
      code: '55000',
    );
    expect(cashierTaxRegistrationReviewRequired(serverFailure), isTrue);
    final message = cashierTaxRegistrationReviewMessage(arabic: true);
    expect(message, contains('حالة التسجيل الضريبي'));
    expect(message, contains('مستقل عن ETA'));
    expect(message, isNot(contains('لا يوجد سعر خدمة')));
    expect(
      cashierQuoteUnavailableMessage(serverFailure: message, arabic: true),
      message,
    );
    expect(
      cashierQuoteUnavailableMessage(serverFailure: null, arabic: true),
      contains('لم تصل معاينة سعر من الخادم'),
    );
  });

  test(
    'last-line cancellation rejection does not claim a separate PIN grant',
    () {
      final denied = PostgrestException(
        message: 'Cashier PIN action permission required',
        code: '42501',
      );
      expect(
        cashierEmptyDraftCancellationFailure(denied, arabic: false),
        contains('current cashier session or branch'),
      );
      expect(
        cashierEmptyDraftCancellationFailure(denied, arabic: true),
        contains('جلسة الكاشير أو الفرع الحالي'),
      );
      expect(
        cashierEmptyDraftCancellationFailure(denied, arabic: false),
        isNot(contains('Cashier PIN action permission required')),
      );
    },
  );

  test('Realtime revision refresh signals are rate limited', () {
    final start = DateTime.utc(2026, 12, 4);
    expect(
      cashierCatalogRealtimeRefreshAllowed(now: start, lastRefresh: null),
      isTrue,
    );
    expect(
      cashierCatalogRealtimeRefreshAllowed(
        now: start.add(const Duration(seconds: 29)),
        lastRefresh: start,
      ),
      isFalse,
    );
    expect(
      cashierCatalogRealtimeRefreshAllowed(
        now: start.add(const Duration(seconds: 30)),
        lastRefresh: start,
      ),
      isTrue,
    );
  });

  testWidgets('cashier payment opens a modal and Escape preserves the draft', (
    tester,
  ) async {
    final gateway = Gateway()..issueReady = true;
    await mount(tester, gateway, 'en', 1024);
    await tester.tap(find.byKey(ValueKey('pos_item_$product')));
    await tester.pumpAndSettle();
    await save(tester, 'Recheck review and calculate price');

    await tester.tap(find.byKey(const ValueKey('cashier_payment_action')));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byKey(const ValueKey('cashier_payment_total')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('cashier_payment_confirm')),
      findsOneWidget,
    );
    for (final method in ['cash', 'card', 'split', 'pay_later']) {
      expect(
        find.byKey(ValueKey('cashier_payment_method_$method')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey('cashier_payment_key_backspace')),
      findsOneWidget,
    );
    expect(find.text('Refresh checkout'), findsNothing);
    expect(find.text('Choose date'), findsNothing);
    expect(find.text('Choose time'), findsNothing);
    expect(gateway.saves, hasLength(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(find.byKey(const ValueKey('quantity-$product')), findsOneWidget);
    expect(gateway.saves, hasLength(1));
    expect(gateway.calls, isNot(contains('cashier_checkout_draft_with_cash')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'committed cash sale closes payment modal before opening a blank ticket',
    (tester) async {
      final gateway = Gateway()
        ..issueReady = true
        ..enableCashSale = true;
      await mount(tester, gateway, 'en', 1024);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pumpAndSettle();
      await save(tester, 'Recheck review and calculate price');

      await tester.tap(find.byKey(const ValueKey('cashier_payment_action')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_new_cash_tender')),
        '300',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cashier_payment_confirm')));
      await tester.pumpAndSettle();

      expect(gateway.cashSaleReceipt, isNotNull);
      expect(gateway.cashSaleReceipt!['cash_tendered'], 300);
      expect(gateway.cashSaleReceipt!['change_given'], closeTo(20.87, .001));
      expect(find.byType(Dialog), findsNothing);
      expect(
        find.textContaining(
          'Invoice QA-SH-000001 · Payment received 279.13 EGP',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('quantity-$product')), findsNothing);
      expect(
        find.byKey(const ValueKey('cashier_payment_action')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('cashier RPC allowlist includes atomic draft cash checkout', () {
    expect(
      cashierCartRpcCommandAllowed('cashier_checkout_draft_with_cash'),
      isTrue,
    );
    expect(cashierCartRpcCommandAllowed('unreviewed_cashier_command'), isFalse);
    expect(cashierCartRpcCommandAllowed('cancel_cashier_draft'), isTrue);
  });

  test(
    'cashier coupons are applied only through the authorized server RPC',
    () {
      expect(
        cashierCartRpcCommandAllowed('apply_cashier_coupon_to_draft'),
        isTrue,
      );
      expect(
        cashierCartRpcCommandAllowed('cashier_coupon_direct_table_write'),
        isFalse,
      );
    },
  );

  test('a ready reviewed quote can be issued while it is still a draft', () {
    expect(
      reviewedCashierQuoteReadyToIssue({
        'kind': 'cashier_cart_reviewed_quote_v2',
        'quote_only': true,
        'can_issue': true,
        'earned_commission': false,
        'eta_submission_enabled': false,
      }),
      isTrue,
    );
    expect(
      reviewedCashierQuoteReadyToIssue({
        'kind': 'cashier_cart_reviewed_quote_v2',
        'quote_only': true,
        'can_issue': false,
        'earned_commission': false,
      }),
      isFalse,
    );
    expect(
      reviewedCashierQuoteReadyToIssue({
        'kind': 'cashier_cart_reviewed_quote_v2',
        'quote_only': false,
        'can_issue': true,
        'earned_commission': false,
      }),
      isFalse,
    );
    expect(
      reviewedCashierQuoteReadyToIssue({
        'kind': 'cashier_fleet_reviewed_quote_v1',
        'quote_only': true,
        'can_issue': true,
        'earned_commission': false,
        'eta_submission_enabled': false,
        'contract_tax_override': false,
        'vehicle_pricing_ready': true,
        'staff_configuration_complete': true,
        'fleet_contract_snapshot': {
          'tax_configuration': 'use_branch_policy_at_invoice_time',
          'invoice_snapshot_required': true,
          'terms_immutable': true,
        },
      }),
      isTrue,
    );
    expect(
      reviewedCashierQuoteReadyToIssue({
        'kind': 'cashier_fleet_reviewed_quote_v1',
        'quote_only': true,
        'can_issue': true,
        'earned_commission': false,
        'eta_submission_enabled': false,
        'contract_tax_override': false,
        'vehicle_pricing_ready': true,
        'staff_configuration_complete': true,
        'credit_limit_egp': 100000,
        'fleet_contract_snapshot': {
          'tax_configuration': 'use_branch_policy_at_invoice_time',
          'invoice_snapshot_required': true,
          'terms_immutable': true,
        },
      }),
      isFalse,
    );
    expect(
      reviewedCashierQuoteReadyToIssue({
        'kind': 'cashier_fleet_reviewed_quote_v1',
        'quote_only': true,
        'can_issue': true,
        'earned_commission': false,
        'eta_submission_enabled': false,
        'contract_tax_override': false,
        'vehicle_pricing_ready': true,
        'staff_configuration_complete': false,
        'fleet_contract_snapshot': {
          'tax_configuration': 'use_branch_policy_at_invoice_time',
          'invoice_snapshot_required': true,
          'terms_immutable': true,
        },
      }),
      isFalse,
    );
  });

  test('unreviewed tax classes block registered quotes but not owner-attested non-registration', () {
    expect(
      cashierTaxClassificationBlocksIssue({
        'business_tax_status': 'registered',
        'unconfigured_tax_items': 1,
      }),
      isTrue,
    );
    expect(
      cashierTaxClassificationBlocksIssue({
        'business_tax_status': 'not_registered',
        'tax_status': 'not_charged_owner_attested_not_registered',
        'unconfigured_tax_items': 1,
      }),
      isFalse,
    );
  });

  test(
    'only missing or expired cashier PIN sessions trigger reauthentication',
    () {
      expect(
        cashierPinSessionRejected(
          const PostgrestException(
            message: 'Cashier PIN required',
            code: '42501',
          ),
        ),
        isTrue,
      );
      expect(
        cashierPinSessionRejected(
          const PostgrestException(
            message: 'Cashier PIN session expired or invalid',
            code: '42501',
          ),
        ),
        isTrue,
      );
      expect(
        cashierPinSessionRejected(
          const PostgrestException(
            message: 'Cashier PIN permission required',
            code: '42501',
          ),
        ),
        isFalse,
        reason: 'Permission failures must remain authorization failures.',
      );
      expect(
        cashierPinSessionRejected(
          const PostgrestException(message: 'Denied', code: '42501'),
        ),
        isFalse,
      );
      expect(
        cashierPinSessionRejected(StateError('socket unavailable')),
        isFalse,
      );
    },
  );

  testWidgets(
    'saved draft identity is retained for safe PIN re-entry after lock',
    (tester) async {
      final gateway = Gateway();
      final persistedIds = <String?>[];
      await mount(
        tester,
        gateway,
        'en',
        1000,
        onPersistedDraftChanged: persistedIds.add,
      );
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      expect(gateway.saves, hasLength(1));
      expect(persistedIds, contains(gateway.saves.single['p_draft']));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'expired PIN session locks safely instead of reporting a branch outage',
    (tester) async {
      final gateway = Gateway()
        ..pinRequiredFor = 'get_cashier_reviewed_context';
      var renewPinRequested = 0;
      await mount(
        tester,
        gateway,
        'en',
        1000,
        onPinSessionRejected: () => renewPinRequested++,
      );

      expect(renewPinRequested, 1);
      expect(
        find.text(
          'Catalogue sync unavailable. Adding items is paused until reconnection and verification.',
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'expired PIN during a draft save shows re-entry and preserves the ticket',
    (tester) async {
      final gateway = Gateway()
        ..pinRequiredFor = 'save_cashier_classified_reviewed_draft';
      await mount(tester, gateway, 'en', 1000);

      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      expect(find.textContaining('PIN session expired'), findsOneWidget);
      expect(find.byKey(const ValueKey('cashier_pin_reentry')), findsOneWidget);
      expect(find.byKey(ValueKey('quantity-$product')), findsOneWidget);
      expect(
        find.textContaining('temporarily unreachable'),
        findsNothing,
        reason:
            'authorization expiry must not be reported as a connection outage',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a rejected PIN pauses automatic catalogue retries without losing the draft screen',
    (tester) async {
      final gateway = Gateway()
        ..pinRequiredFor = 'get_cashier_reviewed_context';
      await mount(
        tester,
        gateway,
        'en',
        1000,
        catalogRefreshInterval: const Duration(seconds: 1),
      );

      await tester.pump(const Duration(seconds: 2));
      final deniedCalls = gateway.calls
          .where((name) => name == 'get_cashier_reviewed_context')
          .length;
      expect(deniedCalls, greaterThanOrEqualTo(1));
      expect(deniedCalls, lessThanOrEqualTo(2));

      await tester.pump(const Duration(seconds: 8));
      expect(
        gateway.calls.where((name) => name == 'get_cashier_reviewed_context'),
        hasLength(deniedCalls),
        reason: 'authorization failures must not be retried by the poll timer',
      );
      expect(
        find.textContaining('PIN session expired'),
        findsAtLeastNWidgets(1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'language toggle keeps the current cashier order and is persisted by callback',
    (tester) async {
      final gateway = Gateway();
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(gateway.changed.close);
      await tester.pumpWidget(_SwitchableCashierApp(gateway: gateway));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quantity-$product')), findsOneWidget);
      expect(gateway.saves, hasLength(1));

      await tester.tap(find.byKey(const ValueKey('cashier-language-toggle')));
      await tester.pumpAndSettle();

      final state = tester.state<_SwitchableCashierAppState>(
        find.byType(_SwitchableCashierApp),
      );
      expect(state.persistedLanguages, ['en']);
      expect(find.text('Point of sale'), findsOneWidget);
      expect(find.text('QA product'), findsWidgets);
      expect(find.byKey(const ValueKey('quantity-$product')), findsOneWidget);
      expect(gateway.saves, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cashier can open the existing service booking queue', (
    tester,
  ) async {
    var opened = false;
    await mount(
      tester,
      Gateway(),
      'en',
      900,
      onOpenServiceQueue: () async => opened = true,
    );
    await tester.tap(find.text('Appointments'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cashier sees and collects the original app booking invoice', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final queue = ExistingBookingGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierExistingBookingQueueScreen(branch: branch, gateway: queue),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Wash · QA-123'), findsOneWidget);
    expect(find.textContaining('A Customer'), findsOneWidget);
    expect(find.text('Assigned: QA Tech'), findsOneWidget);
    expect(find.textContaining('BOOKING-60000000'), findsOneWidget);
    await tester.tap(find.text('Collect cash'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm collection'));
    await tester.pumpAndSettle();
    expect(queue.calls, hasLength(1));
    expect(
      queue.calls.single['p_booking'],
      '60000000-0000-4000-8000-000000000001',
    );
    expect(
      queue.calls.single['p_shift'],
      '50000000-0000-4000-8000-000000000001',
    );
    expect(queue.calls.single['p_amount'], 150.0);
    expect(queue.calls.single['p_cash_tendered'], 150.0);
    expect(find.text('Paid'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey('receipt_booking_60000000-0000-4000-8000-000000000001'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'existing booking records a partial collection on the same invoice',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final queue = ExistingBookingGateway();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collect cash'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('booking_collection_amount')),
        '50',
      );
      await tester.enterText(
        find.byKey(const ValueKey('booking_cash_tender')),
        '50',
      );
      await tester.tap(find.text('Confirm collection'));
      await tester.pumpAndSettle();
      expect(queue.calls, hasLength(1));
      expect(queue.calls.single['p_invoice'], contains('BOOKING-60000000'));
      expect(queue.calls.single['p_amount'], 50.0);
      expect(queue.calls.single['p_cash_tendered'], 50.0);
      expect(queue.paid, isFalse);
      expect(find.textContaining('Due: 100.0 EGP'), findsOneWidget);
      expect(find.text('Paid'), findsNothing);
      expect(find.text('View collections and balance'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cashier finishes the same booking invoice without duplicate sale',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final queue = ExistingBookingGateway()..collectedAmount = 50;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Due: 100.0 EGP'), findsOneWidget);
      await tester.tap(find.text('Collect cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm collection'));
      await tester.pumpAndSettle();
      expect(queue.calls, hasLength(1));
      expect(queue.calls.single['p_invoice'], contains('BOOKING-60000000'));
      expect(queue.calls.single['p_amount'], 100.0);
      expect(queue.paid, isTrue);
      expect(queue.collectedAmount, 150);
      expect(queue.cardCalls, isEmpty);
      expect(find.text('Paid'), findsOneWidget);
      expect(find.text('View / print receipt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cashier previews and confirms a partial cash return on the same booking invoice',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final queue = ExistingBookingGateway()
        ..collectedAmount = 50
        ..refundableCashAmount = 50
        ..canReturnCash = true;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final actionKey = const ValueKey(
        'return_booking_cash_60000000-0000-4000-8000-000000000001',
      );
      expect(find.byKey(actionKey), findsOneWidget);
      await tester.tap(find.byKey(actionKey));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('booking_return_amount')),
        '20',
      );
      await tester.enterText(
        find.byKey(const ValueKey('booking_return_reason')),
        'Customer changed mind',
      );
      await tester.tap(
        find.byKey(const ValueKey('booking_return_confirm_form')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('booking-cash-return-review')),
        findsOneWidget,
      );
      expect(
        queue.returnCalls,
        isEmpty,
        reason: 'quote review must precede the financial event',
      );
      await tester.tap(
        find.byKey(const ValueKey('booking-cash-return-confirm')),
      );
      await tester.pumpAndSettle();
      expect(queue.returnCalls, hasLength(1));
      expect(
        queue.returnCalls.single['p_invoice'],
        contains('BOOKING-60000000'),
      );
      expect(queue.returnCalls.single['p_amount'], 20.0);
      expect(queue.returnCalls.single['p_reason'], 'Customer changed mind');
      expect(
        find.textContaining(
          'Cash installment returned on the original invoice',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cashier applies a permitted discount to the original booking invoice',
    (tester) async {
      final queue = ExistingBookingGateway();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey(
            'discount_booking_60000000-0000-4000-8000-000000000001',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('booking-invoice-discount-reason')),
        'Synthetic courtesy',
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(queue.appliedDiscounts, hasLength(1));
      expect(
        queue.appliedDiscounts.single['p_invoice'],
        'BOOKING-60000000-0000-4000-8000-000000000001',
      );
      expect(queue.appliedDiscounts.single['p_manager_approval_token'], isNull);
      expect(
        find.textContaining('Discount applied to the original booking invoice'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('service return action is hidden unless server authorizes it', (
    tester,
  ) async {
    final queue = ExistingBookingGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierExistingBookingQueueScreen(branch: branch, gateway: queue),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey(
          'return_booking_service_60000000-0000-4000-8000-000000000001',
        ),
      ),
      findsNothing,
    );
    expect(queue.serviceHistoryReads, 0);
  });

  testWidgets(
    'authorized manager reviews original service return, requires reason and confirms once',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final queue = ExistingBookingGateway()..canReturnService = true;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = const ValueKey(
        'return_booking_service_60000000-0000-4000-8000-000000000001',
      );
      expect(find.byKey(action), findsOneWidget);
      await tester.tap(find.byKey(action));
      await tester.pumpAndSettle();
      expect(find.textContaining('Original invoice'), findsOneWidget);
      expect(
        find.textContaining('Points spent / restored: 10 / 0'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Commission earned / reversed'),
        findsNWidgets(2),
      );
      expect(
        find.textContaining('Recorded; action blocked for review'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(
                const ValueKey('booking_service_return_line_used-line'),
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('booking_service_return_line_base-line')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('booking-service-return-reason')),
        'Customer requested cancellation',
      );
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('booking-service-return-preview')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('booking-service-return-preview')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(queue.serviceReturnPreviewCalls, hasLength(1));
      expect(
        find.byKey(const ValueKey('booking-service-return-review')),
        findsOneWidget,
      );
      expect(queue.serviceReturnPreviewCalls, hasLength(1));
      expect(queue.serviceReturnConfirmCalls, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('booking-service-return-confirm')),
      );
      await tester.pumpAndSettle();
      expect(queue.serviceReturnConfirmCalls, hasLength(1));
      final request = queue.serviceReturnConfirmCalls.single;
      expect(request['p_invoice'], contains('BOOKING-60000000'));
      expect(request['p_order'], '70000000-0000-4000-8000-000000000001');
      expect(request['p_expected_status'], 'received');
      expect(request['p_reason'], 'Customer requested cancellation');
      expect(request['p_shift'], '50000000-0000-4000-8000-000000000001');
      expect(request['p_quote_hash'], 'c' * 64);
      expect(request['p_request'], isA<String>());
      expect(find.textContaining('SH-SRV-RET-000001'), findsOneWidget);
      expect(queue.serviceHistoryReads, greaterThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'service return history shows employee and full reconciliation details',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final queue = ExistingBookingGateway()
        ..canReturnService = true
        ..serviceReturnHistoryRows = [
          {
            'return_number': 'SH-SRV-RET-000014',
            'service_name': 'Wash',
            'service_name_en': 'Wash',
            'reason': 'Service cancelled before work',
            'refund_amount': 100,
            'tax_amount_exact': 10,
            'points_spent': 20,
            'points_restored': 20,
            'commission_reversed': 15,
            'inventory_restored': false,
            'inventory_note': 'No material use recorded',
            'actor_id': 'qa-actor-uuid',
            'actor_name': 'QA Manager',
            'manager_approval_required': true,
            'required_permissions': ['booking_management', 'refunds', 'cancel'],
            'physical_clearance_confirmed': true,
          },
        ];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey(
            'return_booking_service_60000000-0000-4000-8000-000000000001',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final historyNumber = find.textContaining('SH-SRV-RET-000014');
      final dialogScroll = find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .last;
      await tester.dragUntilVisible(
        historyNumber,
        dialogScroll,
        const Offset(0, -350),
      );
      expect(historyNumber, findsOneWidget);
      expect(
        find.textContaining('Service cancelled before work'),
        findsOneWidget,
      );
      expect(find.textContaining('100.00 EGP'), findsAtLeastNWidgets(1));
      expect(find.textContaining('10.00 EGP'), findsAtLeastNWidgets(1));
      expect(find.textContaining('20 / 20'), findsOneWidget);
      expect(find.textContaining('15.00 EGP'), findsOneWidget);
      expect(find.textContaining('No material use recorded'), findsOneWidget);
      expect(find.textContaining('QA Manager'), findsOneWidget);
      expect(
        find.textContaining('booking_management, refunds, cancel'),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.textContaining('Physical clearance was recorded'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'active service cancellation requires physical-clearance confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final queue = ExistingBookingGateway()
        ..canReturnService = true
        ..serviceReturnStatus = 'in_progress';
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey(
            'return_booking_service_60000000-0000-4000-8000-000000000001',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('booking_service_return_line_base-line')),
      );
      await tester.pumpAndSettle();
      final preview = find.byKey(
        const ValueKey('booking-service-return-preview'),
      );
      await tester.enterText(
        find.byKey(const ValueKey('booking-service-return-reason')),
        'Customer stopped active service',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      await tester.tap(
        find.byKey(const ValueKey('booking-service-return-physical-clearance')),
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(preview).onPressed, isNotNull);
      await tester.tap(preview);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(queue.serviceReturnPreviewCalls, hasLength(1));
      expect(
        queue.serviceReturnPreviewCalls.single['physical_clearance'],
        true,
      );
      expect(
        find.byKey(const ValueKey('booking-service-return-review')),
        findsOneWidget,
      );
      expect(queue.serviceReturnConfirmCalls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'booking discount over cashier authority asks manager to enter PIN and keeps original invoice',
    (tester) async {
      final queue = ExistingBookingGateway()..cashierCanApplyDiscount = false;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey(
            'discount_booking_60000000-0000-4000-8000-000000000001',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('booking-invoice-discount-reason')),
        'Synthetic courtesy',
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Manager enters their PIN'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('booking-manager-pin')),
        '654321',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('booking-manager-pin')),
            )
            .controller!
            .text,
        '654321',
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Verify and approve'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('Verify and approve'));
      await tester.pumpAndSettle();
      expect(queue.discountApprovals, hasLength(1));
      expect(
        queue.discountApprovals.single['p_invoice'],
        'BOOKING-60000000-0000-4000-8000-000000000001',
      );
      expect(queue.discountApprovals.single['p_manager_pin'], '654321');
      expect(queue.appliedDiscounts, hasLength(1));
      expect(
        queue.appliedDiscounts.single['p_invoice'],
        queue.discountApprovals.single['p_invoice'],
      );
      expect(
        queue.appliedDiscounts.single['p_manager_approval_token'],
        isA<String>(),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'booking card collection stays disabled until terminal approval',
    (tester) async {
      final queue = ExistingBookingGateway();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CashierExistingBookingQueueScreen(
            branch: branch,
            gateway: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = tester.widget<OutlinedButton>(
        find.byKey(
          const ValueKey(
            'collect_card_booking_60000000-0000-4000-8000-000000000001',
          ),
        ),
      );
      expect(button.onPressed, isNull);
      expect(find.textContaining('Card flow is prepared'), findsOneWidget);
      expect(queue.cardCalls, isEmpty);
      expect(queue.calls, isEmpty);
    },
  );

  testWidgets('reward-covered booking cannot be collected as cash', (
    tester,
  ) async {
    final queue = ExistingBookingGateway()..rewardCovered = true;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierExistingBookingQueueScreen(branch: branch, gateway: queue),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reward covered'), findsOneWidget);
    final action = tester.widget<FilledButton>(
      find.byKey(
        const ValueKey('collect_booking_60000000-0000-4000-8000-000000000001'),
      ),
    );
    expect(action.onPressed, isNull);
    expect(queue.calls, isEmpty);
  });

  testWidgets('touch catalog adds a line visible in Current order tab', (
    tester,
  ) async {
    final g = Gateway();
    await mount(tester, g, 'en', 390, useTouchTabs: true);
    await tester.tap(find.byKey(ValueKey('pos_item_$product')));
    await tester.pumpAndSettle();
    await showTouchTicket(tester);
    expect(find.byKey(const ValueKey('quantity-$product')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-registration is separate from issuance readiness', (
    tester,
  ) async {
    final g = Gateway()
      ..taxStatus = 'not_charged_owner_attested_not_registered';
    await mount(tester, g, 'en', 390, useTouchTabs: true);
    await tester.tap(find.byKey(ValueKey('pos_item_$product')));
    await tester.pumpAndSettle();
    await showTouchTicket(tester);
    expect(find.textContaining('VAT was not charged'), findsNothing);
    expect(find.textContaining('This is not a tax exemption'), findsNothing);
    expect(find.textContaining('ETA connectivity is separate'), findsNothing);
    await tester.tap(find.text('Payment').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('VAT'), findsNothing);
    expect(find.textContaining('ETA'), findsNothing);
    expect(
      find.textContaining('Payment is unavailable until pricing'),
      findsNothing,
    );
    expect(g.preliminarySaves, isEmpty);
    expect(g.saves, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unassigned service displays the exact worker blocker', (
    tester,
  ) async {
    final g = Gateway();
    await mount(tester, g, 'en', 390, useTouchTabs: true);
    await tester.tap(find.byKey(ValueKey('pos_item_$service')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
    await tester.pumpAndSettle();
    await showTouchTicket(tester);
    await save(tester, 'Save request / price after review is complete');
    await tester.tap(find.text('Payment').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Assign an active eligible worker to each service'),
      findsOneWidget,
    );
    expect(find.textContaining('VAT'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one worker can be assigned to every service in a mixed Sedan/SUV ticket',
    (tester) async {
      final g = Gateway();
      await mount(tester, g, 'en', 390, useTouchTabs: true);

      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_suv')));
      await tester.pumpAndSettle();
      await showTouchTicket(tester);

      final assignAll = find.byKey(
        const ValueKey('cashier_assign_workers_all_services'),
      );
      await tester.ensureVisible(assignAll);
      await tester.tap(assignAll);
      await tester.pumpAndSettle();
      await tester.tap(find.text('QA worker'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply to services'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      final savedLines = g.saves.last['p_items'] as List;
      expect(savedLines, hasLength(2));
      expect(
        savedLines.map((line) => line['staff_ids']),
        everyElement([worker]),
      );
      expect(
        savedLines.map((line) => line['vehicle_class_code']),
        unorderedEquals(['sedan', 'suv']),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reopening a persisted empty draft keeps customer and vehicle binding available',
    (tester) async {
      const persistedDraft = '70000000-0000-4000-8000-000000000001';
      final g = Gateway()..recoverEmptyDraft = true;
      await mount(tester, g, 'en', 390, initialDraftId: persistedDraft);

      expect(find.text('Link customer (optional)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cashier_start_vehicle_draft')),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Customer phone',
        ),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('cashier_optional_customer_binding')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Customer and car for this draft'), findsOneWidget);
      expect(g.catalogueReviewCalls, 0);
      expect(find.textContaining('Catalogue changed.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cashier can add service directly and choose a class without customer or car',
    (tester) async {
      final g = Gateway();
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      expect(find.text('Choose vehicle class'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quantity-$service')), findsOneWidget);
      expect(find.textContaining('125.00 EGP'), findsWidgets);
      expect(find.text('Customer and car for this draft'), findsNothing);
      expect(g.saves, hasLength(1));
      expect(g.saves.single['p_vehicle_class_code'], 'sedan');
      expect((g.saves.single['p_items'] as List).single['item_id'], service);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'one ticket prices repeated service lines independently for Sedan and SUV',
    (tester) async {
      final g = Gateway();
      await mount(tester, g, 'en', 1280);

      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_suv')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      final lines = g.saves.last['p_items'] as List;
      expect(lines, hasLength(2));
      expect(lines.map((line) => line['vehicle_class_code']).toSet(), {
        'sedan',
        'suv',
      });
      expect(
        find.byKey(const ValueKey('quantity-$service:sedan')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('quantity-$service:suv')),
        findsOneWidget,
      );
      expect(find.textContaining('Unit price: 125.00 EGP'), findsOneWidget);
      expect(find.textContaining('Unit price: 175.00 EGP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unreviewed tax is saved as an unpriced draft and reopens without checkout',
    (tester) async {
      final g = Gateway()..missingTax = true;
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      expect(g.saves, hasLength(1));
      expect(g.preliminarySaves, hasLength(1));
      final unpriced = g.preliminarySaves.single;
      expect(unpriced['p_items'], isA<List>());
      expect(unpriced['p_vehicle_class_code'], 'sedan');
      expect(
        find.byKey(const ValueKey('cashier_draft_save_confirmation')),
        findsOneWidget,
      );
      expect(find.textContaining('Total:'), findsNothing);
      expect(
        find.byKey(const ValueKey('cashier_checkout_panel')),
        findsNothing,
      );
      final draftId = unpriced['p_draft'] as String;

      await mount(tester, g, 'en', 390, initialDraftId: draftId);
      expect(find.byKey(const ValueKey('quantity-$service')), findsOneWidget);
      expect(find.text('QA service'), findsWidgets);
      expect(
        find.byKey(const ValueKey('cashier_draft_save_confirmation')),
        findsOneWidget,
      );
      expect(find.textContaining('Total:'), findsNothing);
      expect(
        find.byKey(const ValueKey('cashier_checkout_panel')),
        findsNothing,
      );
      expect(g.catalogueReviewCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'missing branch VAT review is shown instead of a false service-price error',
    (tester) async {
      final g = Gateway()..missingBranchTaxStatus = true;
      await mount(tester, g, 'en', 390);

      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'must review and save this branch’s VAT registration status',
        ),
        findsWidgets,
      );
      expect(
        find.textContaining('No reviewed service price exists'),
        findsNothing,
      );
      expect(g.saves, hasLength(1));
      expect(g.preliminarySaves, isEmpty);

      await tester.tap(find.text('Payment').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'must review and save this branch’s VAT registration status',
        ),
        findsWidgets,
      );
      expect(
        find.textContaining('No reviewed service price exists'),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cashier_payment_dialog')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live estimate updates immediately when quantity and discount change',
    (tester) async {
      final g = Gateway();
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        find.textContaining('Estimated total before tax: 20.03 EGP'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('quantity-$product')),
        '2',
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.textContaining('Estimated total before tax: 40.06 EGP'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Discount value',
        ),
        '10',
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.textContaining('Estimated total before tax: 30.06 EGP'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cashier_live_pricing_summary')),
        findsOneWidget,
      );
      expect(g.saves, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'preliminary draft stays open after catalogue refresh and remains reopenable',
    (tester) async {
      final g = Gateway()
        ..missingTax = true
        ..recoverEmptyDraft = true;
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      final draftId = g.preliminarySaves.single['p_draft'] as String;
      expect(g.storedDrafts[draftId]?['version'], 2);

      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      expect(g.catalogueReviewCalls, 0);
      final openButton = find.byKey(const ValueKey('cashier_orders_action'));
      expect(tester.widget<OutlinedButton>(openButton).onPressed, isNotNull);
      await tester.tap(openButton);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unpriced draft — tax review pending'),
        findsOneWidget,
      );
      expect(find.textContaining('1 lines'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stock rejection saves exact cart as preliminary draft and explains no payment',
    (tester) async {
      final g = Gateway()..insufficientStock = true;
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('quantity-$product')),
        '2',
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Discount value',
        ),
        '10',
      );
      await save(tester, 'Recheck review and calculate price');

      expect(g.preliminarySaves, isNotEmpty);
      final saved = g.preliminarySaves.last;
      expect(
        saved['p_items'],
        unorderedEquals([
          {
            'item_id': service,
            'quantity': 1,
            'staff_ids': <String>[],
            'vehicle_class_code': 'sedan',
          },
          {'item_id': product, 'quantity': 2, 'staff_ids': <String>[]},
        ]),
      );
      expect(saved['p_discount_value'], '10');
      expect(
        find.byKey(const ValueKey('cashier_draft_save_confirmation')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Known line subtotal: 165.06 EGP'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Tax: Pending classification approval'),
        findsOneWidget,
      );
      expect(find.textContaining('155.06 EGP'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cashier_checkout_panel')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'lost preliminary save acknowledgement retries the same RPC nonce',
    (tester) async {
      final g = Gateway()
        ..missingTax = true
        ..losePreliminary = true;
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$service')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(g.preliminarySaves, hasLength(1));
      final nonce = g.preliminarySaves.single['p_request'];
      expect(
        find.textContaining('Connection ended before save was confirmed'),
        findsOneWidget,
      );
      await save(tester, 'Retry the same save');
      expect(g.calls.last, 'save_cashier_preliminary_draft');
      expect(g.preliminarySaves, hasLength(1));
      expect(g.preliminaryReceipts, contains(nonce));
      expect(
        find.byKey(const ValueKey('cashier_draft_save_confirmation')),
        findsOneWidget,
      );
      expect(find.textContaining('Preliminary draft '), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('autosaved direct order survives 30 seconds and reopening', (
    tester,
  ) async {
    final g = Gateway();
    await mount(tester, g, 'en', 390);
    await tester.tap(find.byKey(ValueKey('pos_item_$product')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(g.saves, hasLength(1));
    final draftId = g.saves.single['p_draft'] as String;
    await tester.pump(const Duration(seconds: 30));
    g.recoverEmptyDraft = true;
    await mount(
      tester,
      g,
      'en',
      390,
      initialDraftId: draftId,
      catalogRefreshInterval: const Duration(seconds: 1),
    );
    expect(find.byKey(const ValueKey('quantity-$product')), findsOneWidget);
    expect(find.text('QA product'), findsWidgets);
    final reviewCallsBeforePoll = g.catalogueReviewCalls;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(
      g.catalogueReviewCalls,
      reviewCallsBeforePoll,
      reason: 'unchanged periodic refreshes must not re-review the same draft',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'saved draft recovery does not repeatedly review a stale version',
    (tester) async {
      const draftId = '80000000-0000-4000-8000-000000000009';
      final g = Gateway()..recoverEmptyDraft = true;
      g.storedDrafts[draftId] = {
        'state': 'draft',
        'draft_id': draftId,
        'version': 2,
        'payload': {
          'discount_mode': 'fixed',
          'discount_value': 0,
          'items': [
            {
              'item_id': product,
              'quantity': 1,
              'staff_ids': <String>[],
              'vehicle_class_code': null,
            },
          ],
        },
        'quote': {
          'kind': 'cashier_cart_reviewed_quote_v2',
          'quote_only': true,
          'can_issue': false,
          'earned_commission': false,
          'vehicle_pricing_ready': true,
          'lines': [
            {
              'item_id': product,
              'name': 'منتج اختبار',
              'name_en': 'QA product',
              'item_type': 'product',
              'quantity': 1,
              'unit_price': 20.03,
              'staff_ids': <String>[],
              'vehicle_class_code': null,
            },
          ],
        },
      };

      await mount(
        tester,
        g,
        'en',
        390,
        initialDraftId: draftId,
        catalogRefreshInterval: const Duration(seconds: 1),
      );
      expect(
        g.catalogueReviewCalls,
        0,
        reason: 'recovery must not repeatedly call the versioned review RPC',
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(
        g.catalogueReviewCalls,
        0,
        reason: 'background catalogue polling leaves review to server checkout',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('issued saved invoice reopens read-only for balance collection', (
    tester,
  ) async {
    final g = IssuedDraftGateway()..enableCashSale = true;
    const draftId = '80000000-0000-4000-8000-000000000001';
    g.storedDrafts[draftId] = {
      'state': 'issued',
      'draft_id': draftId,
      'version': 2,
      'payload': {
        'discount_mode': 'fixed',
        'discount_value': 0,
        'vehicle_class_code': null,
        'items': [
          {
            'item_id': product,
            'quantity': 1,
            'staff_ids': <String>[],
            'vehicle_class_code': null,
          },
        ],
      },
      'invoice_number': 'SH-QA-000001',
      'payment_status': 'unpaid',
      'amount_outstanding': 325,
      'quote': {
        'kind': 'cashier_cart_reviewed_quote_v2',
        'quote_only': true,
        'can_issue': false,
        'earned_commission': false,
        'vehicle_pricing_ready': true,
        'total': 325,
        'subtotal_before_discount_exact': 325,
        'invoice_discount_exact': 0,
        'tax_amount_exact': 0,
        'lines': [
          {
            'item_id': product,
            'name': 'منتج اختبار',
            'name_en': 'QA product',
            'item_type': 'product',
            'quantity': 1,
            'unit_price': 325,
            'staff_ids': <String>[],
          },
        ],
      },
    };
    await mount(tester, g, 'en', 900, initialDraftId: draftId);
    expect(find.textContaining('SH-QA-000001 is issued'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save draft'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Payment').last);
    await tester.pumpAndSettle();
    expect(find.text('Payment and receipt'), findsOneWidget);
    expect(find.byKey(const ValueKey('cashier_payment_close')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['ar', 'en']) {
    for (final width in [390.0, 1440.0]) {
      testWidgets(
        'cashier draft edits quantities removes line and uses server totals $lang $width',
        (tester) async {
          final g = Gateway();
          await mount(tester, g, lang, width);
          final add = find.byTooltip(lang == 'ar' ? 'إضافة بند' : 'Add line');
          await tester.tap(find.byKey(ValueKey('pos_item_$product')));
          await tester.pumpAndSettle();
          await save(
            tester,
            lang == 'ar'
                ? 'حفظ الطلب / حساب السعر إن اكتملت المراجعة'
                : 'Save request / price after review is complete',
          );
          await tester.tap(find.byKey(ValueKey('pos_item_$service')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('pos_class_sedan')));
          await tester.pumpAndSettle();
          final workerButton = find.widgetWithText(
            OutlinedButton,
            lang == 'ar' ? 'تعيين عامل للخدمة *' : 'Assign service worker *',
          );
          await tester.ensureVisible(workerButton);
          await tester.tap(workerButton);
          await tester.pumpAndSettle();
          await chooseWorker(tester, lang);
          await tester.tap(add.last);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('quantity-$service')),
            lang == 'ar' ? '٣' : '3',
          );
          final remove = find
              .widgetWithText(TextButton, lang == 'ar' ? 'حذف' : 'Remove')
              .first;
          await tester.ensureVisible(remove);
          await tester.tap(remove);
          await tester.pumpAndSettle();
          await save(
            tester,
            lang == 'ar'
                ? 'حفظ الطلب / حساب السعر إن اكتملت المراجعة'
                : 'Save request / price after review is complete',
          );
          final lines = g.saves.last['p_items'] as List;
          expect(lines, [
            {
              'item_id': service,
              'quantity': 3,
              'staff_ids': [worker],
              'vehicle_class_code': 'sedan',
            },
          ]);
          expect(lines.single.containsKey('unit_price'), isFalse);
          expect(
            find.textContaining('279.13 EGP'),
            findsNWidgets(2),
          ); // Summary and detailed server total.
          expect(g.saves.last['p_discount_value'], '0');
          expect(g.saves.last['p_vehicle_class_code'], 'sedan');
          await tester.ensureVisible(
            find.byKey(const ValueKey('quantity-$service')),
          );
          await tester.enterText(
            find.byKey(const ValueKey('quantity-$service')),
            '5',
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('279.13 EGP'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'cashier draft lost ACK freezes edits and retries exact nonce payload',
    (tester) async {
      final g = Gateway()..lose = true;
      await mount(tester, g, 'en', 390);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pumpAndSettle();
      expect(g.saves.length, 1);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('quantity-$product')))
            .enabled,
        isFalse,
      );
      await save(tester, 'Retry the same save');
      expect(g.saves.length, 2);
      expect(g.saves[0], g.saves[1]);
      expect(
        find.textContaining('279.13 EGP'),
        findsNWidgets(2),
      ); // Summary and detailed server total.
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cashier draft drops late results after account change', (
    tester,
  ) async {
    final g = Gateway()..waiting = Completer<Map<String, dynamic>>();
    await mount(tester, g, 'en', 390);
    await tester.tap(find.byKey(ValueKey('pos_item_$product')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    g.live = false;
    g.changed.add(null);
    await tester.pumpAndSettle();
    g.waiting!.complete({
      'draft_id': g.saves.single['p_draft'],
      'version': 1,
      'quote': {
        'kind': 'cashier_cart_reviewed_quote_v2',
        'quote_only': true,
        'can_issue': false,
        'earned_commission': false,
        'unconfigured_tax_items': 0,
        'total': 279.13,
      },
    });
    await tester.pumpAndSettle();
    expect(find.text('Sign in again to view the draft.'), findsOneWidget);
    expect(find.textContaining('279.13'), findsNothing);
    expect(find.byKey(const ValueKey('quantity-$product')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  for (final owner in [true, false]) {
    testWidgets('reviewed draft cannot override tax owner=$owner', (
      tester,
    ) async {
      final g = Gateway()..owner = owner;
      await mount(tester, g, 'ar', 390);
      // Ticket actions stay discoverable; server permission and tax gates are
      // enforced independently when the operator tries to apply them.
      expect(
        find.byKey(const ValueKey('cashier_discount_action')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cashier_redeem_points_action')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cashier_customer_action')),
        findsOneWidget,
      );
      expect(g.taxCalls, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('removing the last line cancels the saved draft immediately', (
    tester,
  ) async {
    final g = Gateway();
    await mount(tester, g, 'en', 900);
    await tester.tap(find.byKey(const ValueKey('pos_item_$product')));
    await tester.pumpAndSettle();
    await save(tester, 'Save draft');
    final savedDraftId = g.storedDrafts.keys.single;
    final remove = find.widgetWithText(TextButton, 'Remove');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();

    expect(g.cancelledDraftRequests, hasLength(1));
    expect(g.cancelledDraftRequests.single['p_draft'], savedDraftId);
    expect(g.cancelledDraftRequests.single['p_version'], 2);
    expect(
      g.cancelledDraftRequests.single['p_reason'],
      'Last line removed; empty draft closed',
    );
    expect(g.storedDrafts[savedDraftId]?['state'], 'cancelled');
    expect(find.text('Ticket is ready'), findsOneWidget);
    expect(find.textContaining('no financial operation'), findsOneWidget);
    expect(
      g.calls.where((call) => call == 'save_cashier_classified_reviewed_draft'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ticket customer and points actions are actionable', (
    tester,
  ) async {
    final g = Gateway();
    await mount(tester, g, 'en', 1024);
    await tester.tap(find.byKey(const ValueKey('cashier_customer_action')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Add an item and save the draft before linking a customer and car.',
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('cashier_redeem_points_action')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add a service first.'), findsOneWidget);
    expect(g.calls, isNot(contains('reserve_cashier_mixed_points')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'discount over cashier limit requires manager PIN and binds approval',
    (tester) async {
      final g = Gateway()
        ..canDiscount = false
        ..rejectDiscountOnce = true;
      await mount(tester, g, 'en', 1024);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      final discountAction = find.byKey(
        const ValueKey('cashier_discount_action'),
      );
      await tester.ensureVisible(discountAction);
      await tester.tap(discountAction);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey('cashier_discount_value')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('cashier_discount_value')),
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('cashier_discount_value')),
            )
            .enabled,
        isTrue,
        reason: 'calls: ${g.calls}; saves: ${g.saves}',
      );
      await tester.enterText(
        find.byKey(const ValueKey('cashier_discount_value')),
        '10',
      );
      await tester.enterText(
        find.byKey(const ValueKey('cashier_discount_reason')),
        'QA manager approved discount',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('cashier_discount_value')),
            )
            .controller
            ?.text,
        '10',
      );
      await tester.tap(
        find.byKey(const ValueKey('cashier_apply_discount_action')),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        find.text('Manager approval'),
        findsOneWidget,
        reason: 'calls: ${g.calls}; saves: ${g.saves}',
      );
      expect(g.managerApprovalRequests, isEmpty);
      for (final digit in ['1', '1', '1', '1']) {
        await tester.tap(
          find.byKey(ValueKey('cashier_manager_pin_digit_$digit')),
        );
      }
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('cashier_manager_approval_pin')),
            )
            .controller!
            .text,
        '1111',
      );
      await tester.tap(
        find.byKey(const ValueKey('cashier_manager_approval_submit')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        find.text(
          'Unable to approve the discount. Check the manager permission, PIN and order status.',
        ),
        findsOneWidget,
      );
      expect(g.saves, hasLength(1));
      expect(
        g.managerApprovalRequests.single['manager_worker_id'],
        Gateway.manager,
      );
      await tester.enterText(
        find.byKey(const ValueKey('cashier_manager_approval_pin')),
        '2468',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        find.text('Manager approval'),
        findsNothing,
        reason:
            'approval requests: ${g.managerApprovalRequests}; saves: ${g.saves}',
      );
      expect(g.saves, hasLength(2));
      expect(g.saves.last['p_manager_approval_token'], 'a' * 48);
      expect(
        g.managerApprovalRequests.last['draft_id'],
        g.saves.last['p_draft'],
      );
      expect(
        g.managerApprovalRequests.last['reason'],
        'QA manager approved discount',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manager approval waits for the discount reason before autosaving',
    (tester) async {
      final g = Gateway()
        ..canDiscount = false
        ..rejectDiscountOnce = true;
      await mount(tester, g, 'en', 1024);
      await tester.tap(find.byKey(ValueKey('pos_item_$product')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cashier_discount_action')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(
        find.byKey(const ValueKey('cashier_discount_value')),
        '10',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Manager approval'), findsNothing);
      expect(g.managerApprovalRequests, isEmpty);
      expect(g.saves, isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('cashier_discount_reason')),
        'QA manager approved discount',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('Manager approval'), findsOneWidget);
      expect(g.managerApprovalRequests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
