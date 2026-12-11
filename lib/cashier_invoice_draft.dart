import 'cashier_workspace_layout.dart';
import 'cashier_open_drafts.dart';
import 'catalog_media.dart';
import 'cashier_catalog_buttons.dart';

// Reviewed drafts and immutable server-issued checkout commands.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api_retry_backoff.dart';
import 'app_config.dart';
import 'cashier_session_binding.dart';
import 'cashier_customer_binding.dart';
import 'cashier_fleet_draft_binding.dart';
import 'cashier_branding.dart';
import 'cashier_pin_entry.dart';
import 'cashier_checkout.dart';
import 'cashier_shifts.dart';
import 'service_work.dart';
import 'owner_reports.dart';
import 'invoices.dart'
    show
        AutoPrintOutcome,
        CashierPrintQueueScreen,
        InvoiceDocumentsScreen,
        autoPrintCommittedPayment,
        cashierPrintErrorDescription,
        cashierPrintRetryRequiresPhysicalCheck,
        dispatchCashierPrintQueueJob,
        buildInvoicePdf;
import 'workflow.dart' show newOrderRequestId;

String cashierEmptyDraftCancellationFailure(
  Object failure, {
  required bool arabic,
}) {
  final code = failure is PostgrestException ? failure.code : null;
  if (code == '42501') {
    return arabic
        ? 'تعذر إغلاق المسودة من جلسة الكاشير أو الفرع الحالي. بقيت محفوظة دون تحصيل.'
        : 'The draft cannot be closed from the current cashier session or branch. It remains saved and unpaid.';
  }
  if (code == '40001') {
    return arabic
        ? 'تغير إصدار المسودة أثناء الإلغاء. بقيت محفوظة؛ حدّث الطلب وحاول مجددًا.'
        : 'The draft changed during cancellation. It remains saved; refresh it and retry.';
  }
  if (code == 'PGRST301' || code == '401') {
    return arabic
        ? 'انتهت جلسة الجهاز. بقيت المسودة محفوظة؛ أعد تسجيل PIN ثم حاول مجددًا.'
        : 'The device session expired. The draft remains saved; sign in with PIN and retry.';
  }
  if (code != null && code.startsWith('PGRST')) {
    return arabic
        ? 'تعذر الاتصال بالخادم مؤقتًا. بقيت المسودة محفوظة؛ أعد المحاولة بعد عودة الاتصال.'
        : 'The server is temporarily unavailable. The draft remains saved; retry after reconnection.';
  }
  return arabic
      ? 'تعذر إغلاق المسودة الفارغة. بقيت محفوظة دون تحصيل؛ تحقق من الاتصال ثم أعد المحاولة.'
      : 'The empty draft could not be closed. It remains saved and unpaid; check the connection and retry.';
}

abstract class CashierCartGateway {
  bool get current;
  Stream<void> get changes;
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> params);
}

/// Explicit client-side command surface for the authenticated cashier lane.
/// Keep this allowlist in sync with public RPC wrappers; a missing command is
/// rejected before any network request and must never be treated as uncertain.
const Set<String> cashierCartRpcCommands = {
  'get_cashier_checkout_state',
  'get_cashier_mixed_points_context',
  'get_cashier_mixed_visits_context',
  'reserve_cashier_mixed_visits',
  'confirm_cashier_mixed_visits_verbal',
  'release_cashier_mixed_visits',
  'issue_cashier_visit_invoice',
  'reserve_cashier_mixed_points',
  'confirm_cashier_mixed_points_verbal',
  'submit_cashier_mixed_points_signed_consent',
  'release_cashier_mixed_points',
  'issue_cashier_points_invoice',
  'resolve_cashier_start_time',
  'issue_cashier_invoice',
  'issue_cashier_mixed_invoice',
  'cashier_checkout_draft_with_cash',
  'get_cashier_checkout_request_status',
  'confirm_cashier_cash_payment',
  'confirm_cashier_cash_payment_with_tender',
  'record_cashier_installment',
  'get_cashier_cash_tender',
  'confirm_cashier_terminal_payment',
  'confirm_cashier_terminal_refund',
  'confirm_cashier_adjusted_cash',
  'cancel_unpaid_cashier_service',
  'preview_cashier_refund_lines',
  'confirm_cashier_refund',
  'cancel_cashier_service',
  'get_invoice_refund_document',
  'get_cashier_reviewed_context',
  'get_cashier_catalogue_review',
  'get_cashier_vehicle_service_prices',
  'get_cashier_vehicle_class_catalog',
  'find_cashier_customers',
  'bind_cashier_draft_subject',
  'get_cashier_draft_subject',
  'apply_cashier_coupon_to_draft',
  'list_cashier_fleet_contract_options',
  'bind_cashier_fleet_draft',
  'get_cashier_fleet_draft_binding',
  'seal_cashier_loyalty_draft',
  'get_cashier_loyalty_draft_intent',
  'get_cashier_reviewed_draft',
  'start_cashier_reviewed_draft',
  'list_cashier_open_drafts',
  'cancel_cashier_draft',
  'save_cashier_reviewed_draft',
  'save_cashier_classified_reviewed_draft',
  'save_cashier_classified_reviewed_draft_with_reason',
  'save_cashier_classified_reviewed_draft_with_manager_approval',
  'save_cashier_preliminary_draft',
};

bool cashierCartRpcCommandAllowed(String name) =>
    cashierCartRpcCommands.contains(name);

/// A reviewed quote remains a draft until issuance, but can still tell the
/// cashier whether the guarded issue RPC is ready. ETA delivery is separate.
bool reviewedCashierQuoteReadyToIssue(Map<String, dynamic>? quote) {
  if (quote?['quote_only'] != true ||
      quote?['can_issue'] != true ||
      quote?['earned_commission'] != false) {
    return false;
  }
  if (quote?['kind'] == 'cashier_cart_reviewed_quote_v2') return true;
  if (quote?['kind'] != 'cashier_fleet_reviewed_quote_v1' ||
      quote?['eta_submission_enabled'] != false ||
      quote?['contract_tax_override'] != false ||
      quote?['vehicle_pricing_ready'] != true ||
      quote?['staff_configuration_complete'] != true) {
    return false;
  }
  final fleet = quote?['fleet_contract_snapshot'];
  return fleet is Map &&
      fleet['tax_configuration'] == 'use_branch_policy_at_invoice_time' &&
      fleet['invoice_snapshot_required'] == true &&
      fleet['terms_immutable'] == true &&
      !fleet.containsKey('credit_limit_egp') &&
      !quote!.containsKey('credit_limit_egp');
}

bool _cashierQuoteHasReviewedPrices(Map<String, dynamic>? quote) =>
    (quote?['kind'] == 'cashier_cart_reviewed_quote_v2' ||
        quote?['kind'] == 'cashier_fleet_reviewed_quote_v1') &&
    quote?['vehicle_pricing_ready'] == true;

bool cashierTaxClassificationBlocksIssue(Map<String, dynamic>? quote) =>
    quote?['business_tax_status'] != 'not_registered' &&
    (quote?['unconfigured_tax_items'] as num? ?? 0) > 0;

bool cashierTaxRegistrationReviewRequired(Object failure) =>
    failure is PostgrestException &&
    failure.code == '55000' &&
    failure.message.contains(
      'Owner must review and save the branch VAT registration status',
    );

String cashierTaxRegistrationReviewMessage({required bool arabic}) => arabic
    ? 'لم يكتمل اعتماد المعاينة: على المالك مراجعة حالة التسجيل الضريبي لهذا الفرع وحفظها من إعدادات الضرائب والفواتير. هذا الإعداد مستقل عن ETA، ولم تُسجل فاتورة أو دفعة.'
    : 'The quote was not approved: the owner must review and save this branch’s VAT registration status in Tax and invoice settings. This is separate from ETA; no invoice or payment was recorded.';

String cashierQuoteUnavailableMessage({
  required String? serverFailure,
  required bool arabic,
}) => serverFailure?.trim().isNotEmpty == true
    ? serverFailure!.trim()
    : arabic
    ? 'لم تصل معاينة سعر من الخادم. حدّث الطلب؛ لم يُسجل تحصيل.'
    : 'The server did not return a reviewed quote. Refresh the order; no payment was recorded.';

bool cashierQaBadgeVisibleFor({
  String appEnvironment = AppConfig.environment,
  String supabaseUrl = AppConfig.supabaseUrl,
}) =>
    AppConfig.isQaStagingFor(url: supabaseUrl, appEnvironment: appEnvironment);

abstract class CashierCatalogUpdates {
  Stream<void> catalogChanges(String branch);
}

const cashierCatalogRealtimeRefreshMinimumInterval = Duration(seconds: 30);

bool cashierCatalogRealtimeRefreshAllowed({
  required DateTime now,
  required DateTime? lastRefresh,
}) =>
    lastRefresh == null ||
    now.difference(lastRefresh) >= cashierCatalogRealtimeRefreshMinimumInterval;

abstract class CashierManagerApprovalGateway {
  Future<List<Map<String, dynamic>>> discountApprovers(String branch);
  Future<Map<String, dynamic>> requestDiscountApproval(
    Map<String, dynamic> data,
  );
}

abstract class CashierPointsSupervisorGateway {
  Future<List<Map<String, dynamic>>> loyaltyApprovers(String branch);
  Future<Map<String, dynamic>> approveLoyaltyRedemption(
    Map<String, dynamic> data,
  );
}

class SupabaseCashierCartGateway
    implements
        CashierCartGateway,
        CashierCatalogUpdates,
        CashierManagerApprovalGateway,
        CashierPointsSupervisorGateway {
  SupabaseCashierCartGateway(this.client)
    : session = client.auth.currentSession,
      _sessionBinding = CashierSessionBinding(
        userId: client.auth.currentSession?.user.id,
        accessToken: client.auth.currentSession?.accessToken,
      ) {
    _authSubscription = client.auth.onAuthStateChange.listen((state) {
      final invalidated = _sessionBinding.accept(
        transition: _cashierAuthTransition(state.event),
        userId: state.session?.user.id,
        accessToken: state.session?.accessToken,
      );
      if (invalidated && !_changes.isClosed) _changes.add(null);
    });
  }
  final SupabaseClient client;
  final Session? session;
  final CashierSessionBinding _sessionBinding;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  late final StreamSubscription<AuthState> _authSubscription;
  bool _disposed = false;
  @override
  bool get current =>
      !_disposed &&
      session != null &&
      _sessionBinding.isCurrent(
        userId: client.auth.currentUser?.id,
        accessToken: client.auth.currentSession?.accessToken,
      );
  @override
  Stream<void> get changes => _changes.stream;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_authSubscription.cancel());
    unawaited(_changes.close());
  }

  CashierAuthTransition _cashierAuthTransition(AuthChangeEvent event) =>
      switch (event) {
        AuthChangeEvent.initialSession => CashierAuthTransition.initialSession,
        AuthChangeEvent.signedIn => CashierAuthTransition.signedIn,
        AuthChangeEvent.tokenRefreshed => CashierAuthTransition.tokenRefreshed,
        AuthChangeEvent.userUpdated => CashierAuthTransition.userUpdated,
        AuthChangeEvent.signedOut => CashierAuthTransition.signedOut,
        AuthChangeEvent.passwordRecovery =>
          CashierAuthTransition.passwordRecovery,
        _ => CashierAuthTransition.other,
      };
  @override
  Stream<void> catalogChanges(String branch) {
    late StreamController<void> events;
    RealtimeChannel? channel;
    DateTime? lastRealtimeRefreshSignal;
    events = StreamController<void>(
      onListen: () {
        channel = client
            .channel('cashier-catalog-$branch-${identityHashCode(events)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'cashier_catalog_revisions',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'branch_id',
                value: branch,
              ),
              callback: (_) {
                final now = DateTime.now();
                if (!events.isClosed &&
                    current &&
                    cashierCatalogRealtimeRefreshAllowed(
                      now: now,
                      lastRefresh: lastRealtimeRefreshSignal,
                    )) {
                  lastRealtimeRefreshSignal = now;
                  events.add(null);
                }
              },
            )
            .subscribe((_, _) {
              // Subscription acknowledgements and reconnects are not data
              // changes. Initial load plus the bounded poll cover reconnects;
              // only actual revision rows may schedule a refresh.
            });
      },
      onCancel: () async {
        if (channel != null) await client.removeChannel(channel!);
      },
    );
    return events.stream;
  }

  @override
  Future<List<Map<String, dynamic>>> discountApprovers(String branch) async {
    if (!current) throw StateError('Unavailable cashier session');
    final value = await client.rpc(
      'cashier_pin_discount_approval_roster',
      params: {'p_branch': branch},
    );
    if (!current || value is! List) {
      throw StateError('Manager list unavailable');
    }
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> requestDiscountApproval(
    Map<String, dynamic> data,
  ) async {
    if (!current) throw StateError('Unavailable cashier session');
    final cashierToken = client.headers['x-cashier-pin-session'];
    if (cashierToken == null || cashierToken.length < 40) {
      throw StateError('The active cashier PIN session is required.');
    }
    final response = await client.functions.invoke(
      'cashier-pin',
      headers: {'x-cashier-pin-session': cashierToken},
      body: {'action': 'approve_discount', 'data': data},
    );
    if (!current) throw StateError('Session changed');
    if (response.status < 200 ||
        response.status >= 300 ||
        response.data is! Map) {
      final message = response.data is Map
          ? '${response.data['error'] ?? ''}'
          : '';
      throw StateError(message.isEmpty ? 'Manager approval failed.' : message);
    }
    return Map<String, dynamic>.from(response.data as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> loyaltyApprovers(String branch) async {
    if (!current) throw StateError('Unavailable cashier session');
    final value = await client.rpc(
      'cashier_pin_loyalty_approval_roster',
      params: {'p_branch': branch},
    );
    if (!current || value is! List) {
      throw StateError('Loyalty approver list unavailable');
    }
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> approveLoyaltyRedemption(
    Map<String, dynamic> data,
  ) async {
    if (!current) throw StateError('Unavailable cashier session');
    final cashierToken = client.headers['x-cashier-pin-session'];
    if (cashierToken == null || cashierToken.length < 40) {
      throw StateError('The active cashier PIN session is required.');
    }
    final response = await client.functions.invoke(
      'cashier-pin',
      headers: {'x-cashier-pin-session': cashierToken},
      body: {'action': 'approve_loyalty_redemption', 'data': data},
    );
    if (!current) throw StateError('Session changed');
    if (response.status < 200 ||
        response.status >= 300 ||
        response.data is! Map) {
      final detail = response.data is Map
          ? (response.data as Map)['error']
          : null;
      throw StateError(
        detail is String ? detail : 'Loyalty approval was rejected.',
      );
    }
    return Map<String, dynamic>.from(response.data as Map);
  }

  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (!current) {
      throw const CashierCommandNotSent(
        'انتهت جلسة PIN؛ أعد تسجيل الدخول. لم تُرسل العملية.',
      );
    }
    if (!cashierCartRpcCommandAllowed(name)) {
      throw CashierCommandNotSent(
        'عملية الكاشير غير متاحة في هذه النسخة؛ لم تُرسل العملية.',
      );
    }
    final value = await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 25));
    if (!current) throw StateError('Session changed');
    final result = Map<String, dynamic>.from(value as Map);
    if (name == 'get_cashier_reviewed_context') {
      final items = List<Map<String, dynamic>>.from(result['items'] ?? []);
      try {
        await enrichCatalogImages(client, items);
      } catch (_) {
        /* Existing local schemas can still display HTTPS images. */
      }
      result['items'] = items;
      final staff = List<Map<String, dynamic>>.from(result['staff'] ?? []);
      try {
        if (staff.isNotEmpty) {
          final photos = await client
              .from('employee_public_profiles')
              .select('user_id,photo_path')
              .inFilter('user_id', staff.map((s) => s['staff_id']).toList())
              .eq('is_published', true)
              .eq('photo_consent', true)
              .not('photo_approved_by', 'is', null);
          await Future.wait(
            photos.map((photo) async {
              if (photo['photo_path'] is! String) return;
              try {
                final url = await client.storage
                    .from('staff-photos')
                    .createSignedUrl(photo['photo_path'], 300);
                for (final s in staff) {
                  if (s['staff_id'] == photo['user_id']) s['photo_url'] = url;
                }
              } catch (_) {
                /* A missing approved photo uses an avatar. */
              }
            }),
          );
        }
      } catch (_) {
        /* Photo availability never changes eligible workers. */
      }
      result['staff'] = staff;
    }
    if (!current) throw StateError('Session changed');
    return result;
  }
}

class CashierInvoiceDraftScreen extends StatefulWidget {
  const CashierInvoiceDraftScreen({
    super.key,
    required this.gateway,
    required this.branch,
    this.onLock,
    this.initialDraftId,
    this.onPersistedDraftChanged,
    this.onPinSessionRejected,
    this.onPinSessionRenewed,
    this.cashierName,
    this.catalogRefreshInterval = const Duration(minutes: 2),
    this.onOpenServiceQueue,
    this.onLanguageChanged,
  });
  final CashierCartGateway gateway;
  final String branch;
  final VoidCallback? onLock;
  final String? initialDraftId;
  final ValueChanged<String?>? onPersistedDraftChanged;
  final VoidCallback? onPinSessionRejected;
  final ValueChanged<String>? onPinSessionRenewed;
  final String? cashierName;
  final Duration catalogRefreshInterval;
  final Future<void> Function()? onOpenServiceQueue;
  final Future<void> Function(String languageCode)? onLanguageChanged;
  @override
  State<CashierInvoiceDraftScreen> createState() =>
      _CashierInvoiceDraftScreenState();
}

class _CashierManagerDiscountApprovalDialog extends StatefulWidget {
  const _CashierManagerDiscountApprovalDialog({
    required this.gateway,
    required this.managers,
    required this.request,
    required this.branch,
    required this.arabic,
    required this.onApproved,
  });
  final CashierManagerApprovalGateway gateway;
  final List<Map<String, dynamic>> managers;
  final Map<String, dynamic> request;
  final String branch;
  final bool arabic;
  final ValueChanged<String> onApproved;

  @override
  State<_CashierManagerDiscountApprovalDialog> createState() =>
      _CashierManagerDiscountApprovalDialogState();
}

class _CashierManagerDiscountApprovalDialogState
    extends State<_CashierManagerDiscountApprovalDialog> {
  final pin = TextEditingController();
  late String managerId = '${widget.managers.first['worker_id']}';
  String dialogError = '';
  bool dialogBusy = false;

  String t(String arabic, String english) => widget.arabic ? arabic : english;

  void enterPinDigit(String digit) {
    if (dialogBusy || pin.text.length >= 6) return;
    final next = '${pin.text}$digit';
    pin.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() {});
  }

  void removePinDigit() {
    if (dialogBusy || pin.text.isEmpty) return;
    final next = pin.text.substring(0, pin.text.length - 1);
    pin.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() {});
  }

  @override
  void dispose() {
    pin.clear();
    pin.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (pin.text.length < 4) {
      setState(
        () => dialogError = t(
          'أدخل رمز PIN من 4 إلى 6 أرقام.',
          'Enter a 4 to 6 digit PIN.',
        ),
      );
      return;
    }
    setState(() {
      dialogBusy = true;
      dialogError = '';
    });
    try {
      final request = widget.request;
      final approved = await widget.gateway.requestDiscountApproval({
        'branch_id': widget.branch,
        'draft_id': request['p_draft'],
        'draft_version': request['p_expected_version'],
        'items': request['p_items'],
        'vehicle_class_code': request['p_vehicle_class_code'],
        'discount_mode': request['p_discount_mode'],
        'discount_value': num.tryParse('${request['p_discount_value']}') ?? 0,
        'reason': request['p_discount_reason'],
        'manager_worker_id': managerId,
        'pin': pin.text,
      });
      final token = approved['approval_token'];
      if (token is! String || token.length < 40) {
        throw StateError('Invalid approval receipt.');
      }
      pin.clear();
      if (mounted) widget.onApproved(token);
    } catch (_) {
      pin.clear();
      if (!mounted) return;
      setState(() {
        dialogBusy = false;
        dialogError = t(
          'تعذر اعتماد الخصم. تحقق من صلاحية المدير والرمز وحالة الطلب.',
          'Unable to approve the discount. Check the manager permission, PIN and order status.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('موافقة المدير', 'Manager approval')),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'اختر المدير ليُدخل رمز PIN بنفسه.',
              'Select the manager so they can enter their own PIN.',
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const ValueKey('cashier_manager_approval_worker'),
            initialValue: managerId,
            items: widget.managers
                .map(
                  (manager) => DropdownMenuItem<String>(
                    value: '${manager['worker_id']}',
                    child: Text('${manager['full_name'] ?? ''}'),
                  ),
                )
                .toList(),
            onChanged: dialogBusy
                ? null
                : (value) => setState(() => managerId = value ?? managerId),
            decoration: InputDecoration(labelText: t('المدير', 'Manager')),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('cashier_manager_approval_pin'),
            controller: pin,
            enabled: !dialogBusy,
            autofocus: true,
            obscureText: true,
            maxLength: 6,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmitted: (_) {
              if (!dialogBusy) unawaited(submit());
            },
            decoration: InputDecoration(
              labelText: t('رمز PIN للمدير', 'Manager PIN'),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final digit in const [
                '1',
                '2',
                '3',
                '4',
                '5',
                '6',
                '7',
                '8',
                '9',
              ])
                OutlinedButton(
                  key: ValueKey('cashier_manager_pin_digit_$digit'),
                  onPressed: dialogBusy ? null : () => enterPinDigit(digit),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(72, 42),
                    padding: EdgeInsets.zero,
                  ),
                  child: Text(digit),
                ),
              OutlinedButton(
                key: const ValueKey('cashier_manager_pin_clear_digit'),
                onPressed: dialogBusy ? null : removePinDigit,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(72, 42),
                  padding: EdgeInsets.zero,
                ),
                child: const Icon(Icons.backspace_outlined, size: 19),
              ),
              OutlinedButton(
                key: const ValueKey('cashier_manager_pin_digit_0'),
                onPressed: dialogBusy ? null : () => enterPinDigit('0'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(72, 42),
                  padding: EdgeInsets.zero,
                ),
                child: const Text('0'),
              ),
              OutlinedButton(
                key: const ValueKey('cashier_manager_pin_clear'),
                onPressed: dialogBusy
                    ? null
                    : () {
                        pin.clear();
                        setState(() {});
                      },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(72, 42),
                  padding: EdgeInsets.zero,
                ),
                child: Text(t('مسح', 'Clear')),
              ),
            ],
          ),
          if (dialogError.isNotEmpty)
            Text(
              dialogError,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: dialogBusy ? null : () => Navigator.pop(context),
        child: Text(t('إلغاء', 'Cancel')),
      ),
      FilledButton(
        key: const ValueKey('cashier_manager_approval_submit'),
        onPressed: dialogBusy ? null : submit,
        child: Text(t('اعتماد الخصم', 'Approve discount')),
      ),
    ],
  );
}

class _CashierInvoiceDraftScreenState extends State<CashierInvoiceDraftScreen>
    with WidgetsBindingObserver {
  final search = TextEditingController(),
      discount = TextEditingController(text: '0'),
      discountReason = TextEditingController(),
      couponCode = TextEditingController();
  final cart = <String, Map<String, dynamic>>{};
  final quantities = <String, TextEditingController>{};
  StreamSubscription<void>? subscription, catalogSubscription;
  Timer? catalogPoll;
  final ApiRetryBackoff _catalogRetryBackoff = ApiRetryBackoff();
  DateTime? _lastCatalogRecoveryHintAt;
  DateTime? _lastManualCatalogRefreshAt;
  bool _catalogPinSessionRejected = false;
  bool refreshingCatalog = false, catalogOffline = false;
  String? catalogNotice;
  final catalogPriceChanges = <String, String>{};
  final catalogueOriginalPrices = <String, num>{};
  Map<String, dynamic>? contextData, quote, pending;
  String? pendingSaveRpc;
  bool pendingStockShortage = false;
  Map<String, dynamic>? startPending;
  List<Map<String, dynamic>> catalogue = [];
  List<Map<String, dynamic>> vehicleClasses = [];
  Map<String, dynamic> classServicePrices = const {};
  String? selectedVehicleClassCode,
      selectedVehicleClassNameAr,
      selectedVehicleClassNameEn;
  Timer? autosaveTimer;
  String draft = newOrderRequestId(), mode = 'fixed';
  int version = 0, epoch = 0;
  bool busy = false, invalid = false, dirty = true, bindingBusy = false;
  bool checkoutBusy = false, issued = false;
  bool pinSessionReauthRequired = false, pinReauthBusy = false;
  String? issuedPaymentStatus;
  bool paymentDialogOpen = false;
  bool couponBusy = false;
  String? appliedCouponCode;
  StateSetter? paymentDialogSetState;
  bool showCustomerBinding = false;
  int bindingRevision = 0;
  final GlobalKey customerBindingAnchor = GlobalKey();
  final GlobalKey<CashierWorkspaceLayoutState> workspaceLayoutKey =
      GlobalKey<CashierWorkspaceLayoutState>();
  final GlobalKey discountAnchor = GlobalKey();
  final GlobalKey loyaltyAnchor = GlobalKey();
  String? error, saveNotice;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  bool get active => mounted && !invalid && widget.gateway.current;
  num? quotedUnitPrice(Map<String, dynamic> item) {
    final lines = quote?['lines'];
    if (!_cashierQuoteHasReviewedPrices(quote) || lines is! List) return null;
    final line = lines
        .cast<Map>()
        .where(
          (x) =>
              x['item_id'] == item['item_id'] &&
              x['vehicle_class_code'] == item['vehicle_class_code'],
        )
        .firstOrNull;
    final value = line?['unit_price'];
    return value is num && value.isFinite ? value : null;
  }

  num? displayedUnitPrice(Map<String, dynamic> item) {
    if (dirty && item['vehicle_price_verified'] == true) {
      final price = item['price'];
      return price is num && price.isFinite ? price : null;
    }
    if (quote?['kind'] == 'cashier_preliminary_draft_v1') {
      final id = item['item_id'];
      if (item['item_type'] == 'service') {
        final lineClass = item['vehicle_class_code'] as String?;
        final classPrice = lineClass == null
            ? null
            : (vehicleClass(lineClass)?['prices'] as Map?)?[id];
        return classPrice is num && classPrice.isFinite ? classPrice : null;
      }
      final catalogPrice = catalogue
          .where((row) => row['item_id'] == id)
          .firstOrNull?['price'];
      return catalogPrice is num && catalogPrice.isFinite ? catalogPrice : null;
    }
    return quotedUnitPrice(item) ??
        (item['item_type'] == 'service' &&
                item['vehicle_price_verified'] != true
            ? null
            : item['price'] as num?);
  }

  /// A live, display-only estimate. Final tax and invoice totals always come
  /// from the reviewed server quote; this never enables issuance or payment.
  Widget pricingSummary() {
    if (cart.isEmpty) return const SizedBox.shrink();
    var subtotal = 0.0;
    var complete = true;
    for (final entry in cart.entries) {
      final price = displayedUnitPrice(entry.value);
      final quantity = int.tryParse(
        numericInput(quantities[entry.key]?.text ?? ''),
      );
      if (price == null || quantity == null || quantity < 1) {
        complete = false;
        continue;
      }
      subtotal += price * quantity;
    }
    final discountValue = double.tryParse(numericInput(discount.text)) ?? 0;
    final rawDiscount = mode == 'percentage'
        ? subtotal * discountValue / 100
        : discountValue;
    final discountAmount = rawDiscount.clamp(0, subtotal).toDouble();
    final beforeTax = (subtotal - discountAmount)
        .clamp(0, double.infinity)
        .toDouble();
    final exact =
        !dirty &&
        _cashierQuoteHasReviewedPrices(quote) &&
        quote?['subtotal_before_discount_exact'] is num &&
        quote?['invoice_discount_exact'] is num &&
        quote?['tax_amount_exact'] is num &&
        quote?['total'] is num;
    final exactSubtotal = exact
        ? quote!['subtotal_before_discount_exact'] as num
        : subtotal;
    final exactDiscount = exact
        ? quote!['invoice_discount_exact'] as num
        : discountAmount;
    final exactTax = exact ? quote!['tax_amount_exact'] as num : null;
    final exactTotal = exact ? quote!['total'] as num : null;
    return Card(
      key: const ValueKey('cashier_live_pricing_summary'),
      color: exact ? const Color(0xffe9f1f7) : const Color(0xfffff4db),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('تفاصيل السعر', 'Price details'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              '${t('السعر الأصلي للبنود', exact ? 'Original line subtotal' : 'Known line subtotal')}: ${money(exactSubtotal)} EGP',
            ),
            Text('${t('الخصم', 'Discount')}: ${money(exactDiscount)} EGP'),
            if (!exact || (exactTax ?? 0) > 0)
              Text(
                exact
                    ? '${t('الضريبة المعتمدة', 'Reviewed tax')}: ${money(exactTax)} EGP'
                    : '${t('الضريبة', 'Tax')}: ${t('بانتظار اعتماد التصنيف ومراجعة الخادم', 'Pending classification approval and server review')}',
              ),
            Text(
              exact
                  ? '${t('الإجمالي النهائي من الخادم', 'Final server total')}: ${money(exactTotal)} EGP'
                  : '${t('الإجمالي التقديري قبل الضريبة', 'Estimated total before tax')}: ${complete ? money(beforeTax) : t('غير مكتمل — اختر فئة السيارة أو تحقق من السعر', 'Incomplete — choose a vehicle class or check the price')} EGP',
              key: const ValueKey('cashier_live_pricing_total'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (!exact)
              Text(
                t(
                  'هذا تقدير للعرض وحفظ المسودة فقط. لا يصدر فاتورة ضريبية ولا يفعّل الدفع قبل اكتمال التصنيف ومراجعة السعر من الخادم.',
                  'Display estimate for the draft only. Tax invoice issuance and payment remain locked until classification and server pricing review are complete.',
                ),
              ),
          ],
        ),
      ),
    );
  }

  bool get canStartNew =>
      active &&
      !pinSessionReauthRequired &&
      !busy &&
      !bindingBusy &&
      !checkoutBusy &&
      pending == null &&
      startPending == null;
  bool get canStartDraft =>
      active &&
      !pinSessionReauthRequired &&
      !busy &&
      !bindingBusy &&
      !checkoutBusy &&
      !issued &&
      cart.isEmpty &&
      (quote == null || startPending != null);
  bool get editable =>
      canStartNew && !issued && !catalogOffline && appliedCouponCode == null;
  bool get canResumeIssuedPayment =>
      issued &&
      const {'unpaid', 'partially_paid'}.contains(issuedPaymentStatus);
  void attachPreliminaryDisplayPrices() {
    for (final entry in cart.entries) {
      final item = entry.value;
      if (item['item_type'] != 'service' ||
          item['vehicle_price_verified'] == true) {
        continue;
      }
      final lineClass = item['vehicle_class_code'] as String?;
      final price = lineClass == null
          ? null
          : (vehicleClass(lineClass)?['prices'] as Map?)?[item['item_id']];
      if (price is num && price.isFinite) {
        item['price'] = price;
        item['vehicle_price_verified'] = true;
      }
    }
  }

  void scheduleAutosave() {
    autosaveTimer?.cancel();
    saveNotice = null;
    if (pinSessionReauthRequired ||
        cart.isEmpty ||
        version == 0 ||
        issued ||
        appliedCouponCode != null) {
      return;
    }
    // A discount is an approval-bearing command. Do not autosave it as soon
    // as the amount is typed: the cashier must be able to enter the reason
    // first, otherwise the manager PIN dialog interrupts the form and sends
    // an incomplete request. Once a valid reason is present, the normal
    // autosave path resumes.
    final discountValue = double.tryParse(numericInput(discount.text)) ?? 0;
    if (discountValue > 0 && discountReason.text.trim().length < 5) return;
    autosaveTimer = Timer(const Duration(milliseconds: 700), () {
      if (active && dirty && cart.isNotEmpty) unawaited(save());
    });
  }

  String _pinReauthenticationMessage() => t(
    'انتهت جلسة PIN. بقي الطلب كما هو ولم يُسجل تحصيل. أعد إدخال PIN للمتابعة؛ ستظل التعديلات الحالية في هذه الشاشة.',
    'The cashier PIN session expired. The order is preserved and no payment was recorded. Re-enter the PIN to continue; current edits remain on this screen.',
  );

  Future<void> _reauthenticatePinAndRetry() async {
    if (!active || pinReauthBusy || !pinSessionReauthRequired) return;
    final gateway = widget.gateway;
    if (gateway is! SupabaseCashierCartGateway) {
      widget.onPinSessionRejected?.call();
      return;
    }
    setState(() => pinReauthBusy = true);
    try {
      final verified = await Navigator.of(context).push<Map<String, String>>(
        MaterialPageRoute(
          builder: (routeContext) => CashierPinEntryScreen(
            client: gateway.client,
            onLanguageChanged: widget.onLanguageChanged,
            onVerified: (token, workerName) =>
                Navigator.of(routeContext)
                    .pop({'token': token, 'worker_name': workerName}),
          ),
        ),
      );
      if (!mounted || !active || verified == null) return;
      final token = verified['token'];
      final workerName = verified['worker_name'];
      if (token == null || token.isEmpty || workerName == null) return;
      gateway.client.headers = {
        ...gateway.client.headers,
        'x-cashier-pin-session': token,
      };
      widget.onPinSessionRenewed?.call(workerName);
      setState(() {
        pinSessionReauthRequired = false;
        pinReauthBusy = false;
        _catalogPinSessionRejected = false;
        error = null;
      });
      // `pending` retains the exact idempotent write rejected for missing PIN;
      // retrying it after fresh verification cannot create a second draft.
      await save();
    } catch (_) {
      if (mounted) {
        setState(() {
          pinSessionReauthRequired = true;
          error = _pinReauthenticationMessage();
        });
      }
    } finally {
      if (mounted && pinReauthBusy) setState(() => pinReauthBusy = false);
    }
  }

  Future<void> removeCartLine(String key) async {
    if (!editable) return;
    final removed = cart[key];
    if (removed == null) return;
    final quantity = quantities[key]?.text ?? '1';
    final closesPersistedDraft = cart.length == 1 && version > 0;
    autosaveTimer?.cancel();
    setState(() {
      cart.remove(key);
      quantities.remove(key)?.dispose();
      dirty = true;
      error = null;
    });
    if (!closesPersistedDraft) {
      scheduleAutosave();
      return;
    }

    // An empty cart is intentionally not autosaved. When its last line is
    // removed from a server-backed draft, close that draft through the
    // audited cancellation RPC so it cannot reappear after refresh.
    setState(() => busy = true);
    try {
      final result = await widget.gateway.call('cancel_cashier_draft', {
        'p_request': newOrderRequestId(),
        'p_branch': widget.branch,
        'p_draft': draft,
        'p_version': version,
        'p_reason': t(
          'حذف آخر بند وإغلاق المسودة الفارغة',
          'Last line removed; empty draft closed',
        ),
      });
      if (result['draft_id'] != draft ||
          result['state'] != 'cancelled' ||
          result['financial_operation'] != false) {
        throw StateError('Invalid empty draft cancellation receipt');
      }
      if (!active || !mounted) return;
      widget.onPersistedDraftChanged?.call(null);
      setState(() {
        draft = newOrderRequestId();
        version = 0;
        issued = false;
        quote = null;
        pending = null;
        pendingSaveRpc = null;
        startPending = null;
        dirty = false;
        discount.text = '0';
        discountReason.clear();
        couponCode.clear();
        appliedCouponCode = null;
        mode = 'fixed';
        error = null;
        saveNotice = t(
          'أُغلق الطلب الفارغ وسُجل الإلغاء؛ لم تُسجل عملية مالية.',
          'The empty ticket was closed and audited; no financial operation was recorded.',
        );
      });
    } catch (failure) {
      if (!active || !mounted) return;
      // Keep the on-screen cart consistent with the still-open server draft.
      quantities[key] = TextEditingController(text: quantity);
      final failureMessage = cashierEmptyDraftCancellationFailure(
        failure,
        arabic: Localizations.localeOf(context).languageCode == 'ar',
      );
      setState(() {
        cart[key] = removed;
        dirty = false;
        error = failureMessage;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failureMessage)));
    } finally {
      if (active && mounted) setState(() => busy = false);
    }
  }

  String money(dynamic n) => n is num ? n.toStringAsFixed(2) : '—';
  void rememberPersistedDraft() {
    if (version > 0) widget.onPersistedDraftChanged?.call(draft);
  }

  bool get quoteIssueAllowed => reviewedCashierQuoteReadyToIssue(quote);

  String quoteIssueBlocker() {
    // A failed save can leave the last approved quote on screen (often the
    // empty quote created when the draft starts). Never let that stale quote
    // hide the exact server rejection for the current cart.
    if (error?.trim().isNotEmpty == true) return error!.trim();
    if (quote == null) {
      return cashierQuoteUnavailableMessage(
        serverFailure: error,
        arabic: Localizations.localeOf(context).languageCode == 'ar',
      );
    }
    if (quote?['kind'] == 'cashier_preliminary_draft_v1') {
      return t(
        'هذه مسودة أولية فقط وليست عرضًا معتمدًا للدفع. راجع سبب التعليق الظاهر أعلى الطلب؛ لم تُصدر فاتورة ولم يُسجل تحصيل.',
        'This is a preliminary draft, not an approved payment quote. Review the hold reason shown above; no invoice or payment was created.',
      );
    }
    if (quote?['kind'] != 'cashier_cart_reviewed_quote_v2' &&
        quote?['kind'] != 'cashier_fleet_reviewed_quote_v1') {
      return t(
        'لم يعتمد الخادم معاينة البيع الحالية. حدّث الطلب وراجع سبب الرفض؛ لم يُسجل تحصيل.',
        'The server did not approve the current sale quote. Refresh the order and review the rejection reason; no payment was recorded.',
      );
    }
    if (!_cashierQuoteHasReviewedPrices(quote)) {
      final lines = quote?['lines'] as List? ?? const [];
      final hasService = lines.any(
        (line) => line is Map && line['item_type'] == 'service',
      );
      final hasVehicleClass =
          (quote?['vehicle_class_code'] as String?)?.isNotEmpty == true ||
          lines.any(
            (line) =>
                line is Map &&
                (line['vehicle_class_code'] as String?)?.isNotEmpty == true,
          );
      if (hasService && !hasVehicleClass) {
        return t(
          'اختر فئة السيارة للخدمة أولًا. لم يُسجل تحصيل.',
          'Select a vehicle class for the service first. No payment was recorded.',
        );
      }
      if (!hasService) {
        return t(
          'لم يعتمد الخادم معاينة البنود الحالية. احفظ الطلب وحدّث المعاينة قبل الدفع؛ لم يُسجل تحصيل.',
          'The server has not approved a quote for the current lines. Save the order and refresh the quote before payment; no payment was recorded.',
        );
      }
      return t(
        'لا يوجد سعر خدمة معتمد لفئة السيارة في هذا الفرع. اختر فئة لها سعر أو اطلب من المالك ضبط السعر.',
        'No reviewed service price exists for this vehicle class at this branch. Choose a priced class or ask the owner to configure the price.',
      );
    }
    if (cashierTaxClassificationBlocksIssue(quote)) {
      return t(
        'توجد بنود بلا تصنيف ضريبي راجعه المالك. راجع تصنيف البنود؛ الاتصال بـETA وحده لا يحدد المعالجة الضريبية.',
        'Some items lack owner-reviewed tax classifications. Review item treatment; ETA connectivity alone does not determine tax treatment.',
      );
    }
    if (quote?['staff_configuration_complete'] != true &&
        (quote?['lines'] as List? ?? const []).any(
          (line) => line is Map && line['item_type'] == 'service',
        )) {
      return t(
        'عيّن عاملًا نشطًا ومؤهلًا لكل خدمة من زر «اختيار موظفي البند»، ثم احفظ الطلب وأعد مراجعة السعر. المنتجات لا تحتاج إلى تعيين عامل.',
        'Assign an active eligible worker to each service with “Choose line workers,” then save and refresh the quote. Products do not require worker assignment.',
      );
    }
    if (quote?['inventory_policy'] == 'block' &&
        (quote?['inventory_shortages'] as List? ?? const []).isNotEmpty) {
      return t(
        'البيع متوقف حسب سياسة المخزون التي اختارها المالك لهذا الفرع؛ الكمية المتاحة غير كافية. لم يُسجل تحصيل.',
        'Sale is blocked by the owner’s stock policy for this branch because available quantity is insufficient. No payment was recorded.',
      );
    }
    return t(
      'الخادم سمح بمعاينة السعر فقط ولم يسمح بإصدار الفاتورة. حدّث المعاينة واطلب من المالك مراجعة حالة الفرع والتصنيفات؛ لن يتم تجاوز القيد من الكاشير.',
      'The server allowed a price quote but not invoice issuance. Refresh the quote and ask the owner to review branch status and classifications; cashier cannot override this control.',
    );
  }

  String numericInput(String value) => value
      .trim()
      .replaceAll('٫', '.')
      .replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
        final c = m[0]!.runes.single;
        return '${c >= 0x6f0 ? c - 0x6f0 : c - 0x660}';
      });
  @override
  void initState() {
    super.initState();
    subscription = widget.gateway.changes.listen((_) => invalidate());
    WidgetsBinding.instance.addObserver(this);
    final gateway = widget.gateway;
    if (gateway is CashierCatalogUpdates) {
      catalogSubscription = (gateway as CashierCatalogUpdates)
          .catalogChanges(widget.branch)
          .listen(
            (_) => unawaited(refreshCatalog(recoveryHint: catalogOffline)),
          );
    }
    catalogPoll = Timer.periodic(
      widget.catalogRefreshInterval,
      (_) => unawaited(refreshCatalog()),
    );
    unawaited(load(recover: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refreshCatalog());
  }

  void applyCatalogueReview(Map<String, dynamic> review) {
    if (issued || review['needs_review'] != true) return;
    dirty = true;
    for (final change in List<Map<String, dynamic>>.from(
      review['changes'] ?? [],
    )) {
      final id = change['item_id'] as String;
      final previous = change['previous_price'];
      if (previous is num) {
        catalogueOriginalPrices.putIfAbsent(id, () => previous);
      }
      catalogPriceChanges[id] =
          '${ar ? change['name'] : change['name_en'] ?? change['name']}: ${money(catalogueOriginalPrices[id])} → ${money(change['current_price'])} EGP${change['active'] == false ? t(' (غير متاح)', ' (unavailable)') : ''}';
    }
    catalogNotice =
        '${t('تغير الكتالوج. راجع الأسعار وتوفر البنود، ثم أعد حفظ المسودة قبل الإصدار.', 'Catalogue changed. Review prices and item availability, then save the draft again before issuing.')} ${catalogPriceChanges.values.join(' · ')}';
  }

  Map<String, dynamic>? vehicleClass(String? code) =>
      vehicleClasses.where((entry) => entry['class_code'] == code).firstOrNull;

  String quantityWidgetKey(String cartKey, Map<String, dynamic> item) {
    final itemId = '${item['item_id']}';
    final duplicateServiceLines = cart.values
        .where(
          (row) => row['item_type'] == 'service' && row['item_id'] == itemId,
        )
        .length;
    final suffix = item['item_type'] == 'service' && duplicateServiceLines > 1
        ? ':${item['vehicle_class_code']}'
        : '';
    return 'quantity-$itemId$suffix';
  }

  bool serviceHasClassPrice(String itemId) => vehicleClasses.any(
    (entry) => (entry['prices'] as Map?)?.containsKey(itemId) == true,
  );

  Future<String?> chooseVehicleClass(Map<String, dynamic> item) async {
    final itemId = item['item_id'] as String;
    final eligible = vehicleClasses
        .where(
          (entry) => (entry['prices'] as Map?)?.containsKey(itemId) == true,
        )
        .toList();
    if (eligible.isEmpty) {
      if (mounted) {
        setState(
          () => error = t(
            'لا يوجد سعر مضبوط لهذه الخدمة حسب فئة السيارة في هذا الفرع.',
            'No class-specific price is configured for this service at this branch.',
          ),
        );
      }
      return null;
    }
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('اختر فئة السيارة', 'Choose vehicle class')),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in eligible)
                ListTile(
                  key: ValueKey('pos_class_${option['class_code']}'),
                  title: Text('${ar ? option['name_ar'] : option['name_en']}'),
                  subtitle: Text(
                    '${money((option['prices'] as Map)[itemId])} EGP',
                  ),
                  onTap: () => Navigator.pop(
                    dialogContext,
                    option['class_code'] as String,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('إلغاء', 'Cancel')),
          ),
        ],
      ),
    );
    if (!active || selected == null) return null;
    final option = vehicleClass(selected);
    if (option == null) return null;
    setState(() {
      // Kept only as a compatibility fallback for legacy single-class
      // drafts. Every new service line persists its own class below.
      selectedVehicleClassCode = selected;
      selectedVehicleClassNameAr = option['name_ar'] as String?;
      selectedVehicleClassNameEn = option['name_en'] as String?;
      classServicePrices = Map<String, dynamic>.from(option['prices'] as Map);
    });
    return selected;
  }

  Future<void> changeLineVehicleClass(String key) async {
    final current = cart[key];
    if (current == null || current['item_type'] != 'service' || !editable) {
      return;
    }
    final selected = await chooseVehicleClass(current);
    if (!active || selected == null || !cart.containsKey(key)) return;
    final option = vehicleClass(selected);
    final prices = option?['prices'] as Map?;
    final price = prices?[current['item_id']];
    if (price is! num || !price.isFinite) return;
    final nextKey = '${current['item_id']}:$selected';
    setState(() {
      if (nextKey != key && cart.containsKey(nextKey)) {
        final oldQty = int.tryParse(quantities[nextKey]!.text) ?? 0;
        final addQty = int.tryParse(quantities[key]!.text) ?? 0;
        quantities[nextKey]!.text = '${oldQty + addQty}';
        cart.remove(key);
        quantities.remove(key)?.dispose();
      } else {
        final next = Map<String, dynamic>.from(current)
          ..['vehicle_class_code'] = selected
          ..['vehicle_class_name_ar'] = option?['name_ar']
          ..['vehicle_class_name_en'] = option?['name_en']
          ..['price'] = price
          ..['vehicle_price_verified'] = true;
        cart.remove(key);
        final quantity = quantities.remove(key)!;
        cart[nextKey] = next;
        quantities[nextKey] = quantity;
      }
      dirty = true;
    });
    scheduleAutosave();
  }

  Future<bool> ensureServerDraftStarted() async {
    if (!active || busy || bindingBusy || checkoutBusy || issued) return false;
    if (version > 0 && quote != null) return true;
    startPending ??= {
      'p_request': newOrderRequestId(),
      'p_draft': draft,
      'p_branch': widget.branch,
    };
    final generation = epoch;
    setState(() {
      busy = true;
      error = null;
      saveNotice = null;
    });
    try {
      final result = await widget.gateway.call(
        'start_cashier_reviewed_draft',
        Map<String, dynamic>.from(startPending!),
      );
      if (!active || generation != epoch) return false;
      final next = Map<String, dynamic>.from(result['quote'] as Map);
      if (result['draft_id'] != draft ||
          result['version'] != 1 ||
          result['quote_only'] != true ||
          result['can_issue'] != false ||
          next['kind'] != 'cashier_cart_reviewed_quote_v2' ||
          next['can_issue'] != false ||
          next['quote_only'] != true ||
          (next['lines'] as List?)?.isNotEmpty != false) {
        throw StateError('Unverified empty draft receipt');
      }
      setState(() {
        version = 1;
        quote = next;
        dirty = false;
        startPending = null;
      });
      return true;
    } catch (e) {
      if (active && generation == epoch) setState(() => error = failure(e));
      return false;
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> refreshCatalog({
    bool recoveryHint = false,
    bool manual = false,
  }) async {
    if (!active ||
        (_catalogPinSessionRejected && !manual) ||
        refreshingCatalog ||
        busy ||
        pending != null ||
        bindingBusy ||
        checkoutBusy ||
        paymentDialogOpen) {
      return;
    }
    final now = DateTime.now();
    final manualRetryAllowed =
        manual &&
        (_lastManualCatalogRefreshAt == null ||
            now.difference(_lastManualCatalogRefreshAt!) >=
                const Duration(seconds: 10));
    final connectivityRetryAllowed =
        recoveryHint &&
        (_lastCatalogRecoveryHintAt == null ||
            now.difference(_lastCatalogRecoveryHintAt!) >=
                const Duration(seconds: 30));
    if (!_catalogRetryBackoff.canAttempt(now) &&
        !manualRetryAllowed &&
        !connectivityRetryAllowed) {
      return;
    }
    if (manualRetryAllowed) _lastManualCatalogRefreshAt = now;
    if (connectivityRetryAllowed) _lastCatalogRecoveryHintAt = now;
    refreshingCatalog = true;
    final generation = epoch;
    try {
      final refreshed = <Map<String, dynamic>>[];
      Map<String, dynamic>? data;
      String? after;
      final pages = ((catalogue.length + 99) ~/ 100).clamp(1, 1000000);
      for (var page = 0; page < pages; page++) {
        data = await widget.gateway.call('get_cashier_reviewed_context', {
          'p_branch': widget.branch,
          'p_search': search.text.trim(),
          'p_after': after,
        });
        if (!active || generation != epoch || paymentDialogOpen) return;
        if (data['quote_only'] != true || data['can_issue'] != false) {
          throw StateError('Unverified catalogue');
        }
        final items = List<Map<String, dynamic>>.from(data['items']);
        refreshed.addAll(items);
        if (data['has_more'] != true || items.isEmpty) break;
        after = items.last['item_id'] as String;
      }
      if (!active ||
          generation != epoch ||
          data == null ||
          pending != null ||
          bindingBusy ||
          checkoutBusy ||
          busy ||
          paymentDialogOpen) {
        return;
      }
      Map<String, dynamic>? review;
      final preliminaryDraft = quote?['kind'] == 'cashier_preliminary_draft_v1';
      final changed =
          jsonEncode([
            catalogue,
            contextData?['pos_categories'],
            contextData?['pos_layout_version'],
          ]) !=
          jsonEncode([
            refreshed,
            data['pos_categories'],
            data['pos_layout_version'],
          ]);
      if (!issued &&
          !preliminaryDraft &&
          quote != null &&
          data['catalogue_review_supported'] == true &&
          manual) {
        // A saved-draft version can change in another authorized cashier tab.
        // Do not run this versioned RPC on automatic background refreshes:
        // repeated stale-version conflicts would add load to a degraded Data
        // API. Explicit refresh remains available, and the checkout RPC
        // independently revalidates the latest server terms before issue.
        review = await widget.gateway.call('get_cashier_catalogue_review', {
          'p_branch': widget.branch,
          'p_draft': draft,
          'p_version': version,
        });
        if (!active ||
            generation != epoch ||
            pending != null ||
            checkoutBusy ||
            bindingBusy ||
            busy ||
            paymentDialogOpen) {
          return;
        }
      }
      setState(() {
        _catalogPinSessionRejected = false;
        final wasOffline = catalogOffline;
        catalogOffline = false;
        if (wasOffline) {
          catalogNotice = catalogPriceChanges.isEmpty
              ? null
              : '${t('تغير الكتالوج. راجع الأسعار وتوفر البنود، ثم أعد حفظ المسودة قبل الإصدار.', 'Catalogue changed. Review prices and item availability, then save the draft again before issuing.')} ${catalogPriceChanges.values.join(' · ')}';
        }
        if (changed && !issued && cart.isNotEmpty && !preliminaryDraft) {
          for (final row in cart.values) {
            final updated = refreshed
                .where((i) => i['item_id'] == row['item_id'])
                .firstOrNull;
            if (updated == null) continue;
            final previous = row['price'] ?? row['unit_price'];
            if (previous is num && previous != updated['price']) {
              final id = row['item_id'] as String;
              catalogueOriginalPrices.putIfAbsent(id, () => previous);
              catalogPriceChanges[id] =
                  '${updated['name']}: ${money(catalogueOriginalPrices[id])} → ${money(updated['price'])} EGP';
            }
            for (final key in ['name', 'name_en', 'price', 'image_url']) {
              if (updated.containsKey(key)) row[key] = updated[key];
            }
          }
          dirty = true;
          catalogNotice =
              '${t('تغير الكتالوج. راجع الأسعار وتوفر البنود، ثم أعد حفظ المسودة قبل الإصدار.', 'Catalogue changed. Review prices and item availability, then save the draft again before issuing.')} ${catalogPriceChanges.values.join(' · ')}';
        }
        if (preliminaryDraft) {
          // Preliminary drafts store item identities, quantities and discount,
          // not a reviewed quote. Catalogue refreshes update display prices
          // above, but must not turn this safe draft into a blocking stale
          // quote or prevent opening the drafts list.
          dirty = false;
          catalogNotice = null;
          catalogPriceChanges.clear();
          catalogueOriginalPrices.clear();
        }
        if (review != null) applyCatalogueReview(review);
        catalogue = refreshed;
        contextData = data;
      });
      _catalogRetryBackoff.reset();
      final classes = await widget.gateway.call(
        'get_cashier_vehicle_class_catalog',
        {'p_branch': widget.branch},
      );
      if (!active || generation != epoch || paymentDialogOpen) return;
      if (classes['quote_only'] != true || classes['can_issue'] != false) {
        throw StateError('Unverified vehicle class catalogue');
      }
      setState(() {
        vehicleClasses = List<Map<String, dynamic>>.from(
          classes['classes'] as List? ?? const [],
        );
        if (selectedVehicleClassCode != null) {
          final selected = vehicleClass(selectedVehicleClassCode);
          classServicePrices = Map<String, dynamic>.from(
            selected?['prices'] as Map? ?? const {},
          );
        }
      });
    } catch (catalogError) {
      if (!active || generation != epoch) return;
      if (cashierPinSessionRejected(catalogError)) {
        // A rejected PIN is an authorization result, not a transient network
        // outage. Stop periodic/realtime catalogue polls until a cashier
        // explicitly retries or re-enters PIN; otherwise a stale PIN can
        // generate an unbounded stream of 42501 responses every poll interval.
        _catalogPinSessionRejected = true;
        // This is an authentication/session response, not a catalogue outage.
        // A clean persisted draft can be safely reopened after PIN renewal.
        if (widget.onPinSessionRejected != null &&
            (cart.isEmpty || (!dirty && version > 0))) {
          setState(() {
            catalogOffline = false;
            catalogNotice = null;
          });
          widget.onPinSessionRejected!.call();
          return;
        }
        setState(() {
          catalogOffline = false;
          pinSessionReauthRequired = true;
          error = _pinReauthenticationMessage();
          catalogNotice = null;
        });
        return;
      }
      if (active && generation == epoch) {
        _catalogRetryBackoff.recordFailure(DateTime.now());
        setState(() {
          catalogOffline = true;
          catalogNotice = t(
            'تعذر تحديث الكتالوج. الإضافة متوقفة حتى إعادة الاتصال والتحقق.',
            'Catalogue sync unavailable. Adding items is paused until reconnection and verification.',
          );
        });
      }
    } finally {
      refreshingCatalog = false;
    }
  }

  void invalidate() {
    if (!mounted) return;
    epoch++;
    for (final c in quantities.values) {
      c.dispose();
    }
    quantities.clear();
    setState(() {
      invalid = true;
      bindingBusy = false;
      checkoutBusy = false;
      issued = false;
      busy = false;
      cart.clear();
      catalogue = [];
      contextData = quote = pending = startPending = null;
      classServicePrices = const {};
      selectedVehicleClassCode = null;
      selectedVehicleClassNameAr = null;
      selectedVehicleClassNameEn = null;
      discount.clear();
      discountReason.clear();
      couponCode.clear();
      appliedCouponCode = null;
      couponBusy = false;
      search.clear();
    });
  }

  @override
  void didUpdateWidget(covariant CashierInvoiceDraftScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway ||
        oldWidget.branch != widget.branch) {
      invalidate();
    }
  }

  @override
  void dispose() {
    epoch++;
    autosaveTimer?.cancel();
    subscription?.cancel();
    catalogSubscription?.cancel();
    catalogPoll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    search.dispose();
    discount.dispose();
    discountReason.dispose();
    couponCode.dispose();
    for (final c in quantities.values) {
      c.dispose();
    }
    super.dispose();
  }

  bool isPreliminarySaveCase(Object e) =>
      e is PostgrestException &&
      e.code == '55000' &&
      (e.message.contains(
            'Active owner-reviewed item tax classification required',
          ) ||
          e.message.contains('Insufficient actual stock'));

  String failure(Object e) => cashierPinSessionRejected(e)
      ? _pinReauthenticationMessage()
      : e is PostgrestException && e.code == '40001'
      ? t(
          'تغيرت المسودة أو الأسعار أو إعدادات الضريبة. راجع النسخة المحفوظة قبل إعادة الحفظ.',
          'Draft, prices or tax settings changed. Review the saved version before saving again.',
        )
      : cashierTaxRegistrationReviewRequired(e)
      ? cashierTaxRegistrationReviewMessage(
          arabic: Localizations.localeOf(context).languageCode == 'ar',
        )
      : e is PostgrestException &&
            e.code == '55000' &&
            e.message.contains('Insufficient actual stock')
      ? t(
          'الكمية المطلوبة تتجاوز المخزون المتاح. حُفظ الطلب كمسودة أولية للمراجعة؛ لم تُصدر فاتورة ولم يُسجل دفع.',
          'Requested quantity exceeds available stock. The request was saved as a preliminary draft for review; no invoice or payment was created.',
        )
      : e is PostgrestException &&
            e.code == '55000' &&
            e.message.contains(
              'Active owner-reviewed item tax classification required',
            )
      ? t(
          'التصنيف الضريبي لم يعتمد بعد. حُفظ الطلب كمسودة أولية فقط؛ لا توجد فاتورة ضريبية أو دفعة.',
          'Tax classification is not approved yet. The request was saved as a preliminary draft only; no tax invoice or payment exists.',
        )
      : e is TimeoutException || e is SocketException
      ? t(
          'انقطع الاتصال قبل تأكيد الحفظ. بقيت البنود في الشاشة؛ أعد المحاولة للتحقق من المسودة نفسها.',
          'Connection ended before save was confirmed. Your lines remain on screen; retry to verify the same draft.',
        )
      : t(
          'تعذر التنفيذ. تحقق من الصلاحيات والكميات والمخزون والضريبة.',
          'Unable to continue. Check permissions, quantities, stock and tax rules.',
        );
  Future<void> load({bool recover = false, bool more = false}) async {
    if (!active || busy || pending != null || pinSessionReauthRequired) return;
    final generation = ++epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await widget.gateway.call('get_cashier_reviewed_context', {
        'p_branch': widget.branch,
        'p_search': search.text.trim(),
        'p_after': more && catalogue.isNotEmpty
            ? catalogue.last['item_id']
            : null,
      });
      if (!active || generation != epoch) return;
      if (data['quote_only'] != true || data['can_issue'] != false) {
        throw StateError('Unverified draft capability');
      }
      final items = List<Map<String, dynamic>>.from(data['items'] as List);
      contextData = data;
      catalogue = more ? [...catalogue, ...items] : items;
      final classResult = await widget.gateway.call(
        'get_cashier_vehicle_class_catalog',
        {'p_branch': widget.branch},
      );
      if (!active || generation != epoch) return;
      if (classResult['quote_only'] != true ||
          classResult['can_issue'] != false) {
        throw StateError('Unverified vehicle class catalogue');
      }
      vehicleClasses = List<Map<String, dynamic>>.from(
        classResult['classes'] as List? ?? const [],
      );
      if (recover) {
        final saved = await widget.gateway.call('get_cashier_reviewed_draft', {
          'p_branch': widget.branch,
          'p_draft': widget.initialDraftId,
        });
        if (!active || generation != epoch) return;
        final savedState = saved['state']?.toString();
        if (!{'draft', 'issued'}.contains(savedState) &&
            widget.initialDraftId != null) {
          throw StateError('Requested draft unavailable');
        }
        if (savedState == 'draft' || savedState == 'issued') {
          final payload = Map<String, dynamic>.from(saved['payload'] as Map);
          draft = saved['draft_id'] as String;
          version = saved['version'] as int;
          issued = savedState == 'issued';
          issuedPaymentStatus = saved['payment_status']?.toString();
          rememberPersistedDraft();
          quote = Map<String, dynamic>.from(saved['quote'] as Map);
          saveNotice = issued
              ? t(
                  'الفاتورة ${saved['invoice_number'] ?? ''} صادرة وغير قابلة لتعديل البنود. حالة التحصيل: ${issuedPaymentStatus ?? 'غير متاحة'} — المتبقي ${saved['amount_outstanding'] ?? 'غير متاح'} جنيه.',
                  'Invoice ${saved['invoice_number'] ?? ''} is issued and its lines are locked. Payment status: ${issuedPaymentStatus ?? 'unavailable'} — balance ${saved['amount_outstanding'] ?? 'unavailable'} EGP.',
                )
              : t(
                  'المسودة $draft مفتوحة — الإصدار $version. لا يوجد دفع مسجل.',
                  'Draft $draft is open — version $version. No payment recorded.',
                );
          for (final line in List<Map<String, dynamic>>.from(
            quote!['lines'] as List,
          )) {
            final id = line['item_id'] as String;
            final lineClass = line['vehicle_class_code'] as String?;
            final key = line['item_type'] == 'service'
                ? '$id:$lineClass'
                : (cart.containsKey(id) ? '$id:${cart.length}' : id);
            cart[key] = Map<String, dynamic>.from(line);
            quantities[key] = TextEditingController(
              text: '${line['quantity']}',
            );
          }
          mode = payload['discount_mode'] as String;
          discount.text = '${payload['discount_value']}';
          appliedCouponCode = switch (payload['cashier_coupon_code']) {
            final String value when value.trim().isNotEmpty => value,
            _ => null,
          };
          couponCode.text = appliedCouponCode ?? '';
          selectedVehicleClassCode =
              payload['vehicle_class_code'] as String? ??
              quote!['vehicle_class_code'] as String?;
          final savedClass = vehicleClass(selectedVehicleClassCode);
          selectedVehicleClassNameAr = savedClass?['name_ar'] as String?;
          selectedVehicleClassNameEn = savedClass?['name_en'] as String?;
          classServicePrices = Map<String, dynamic>.from(
            savedClass?['prices'] as Map? ?? const {},
          );
          dirty = false;
          // Do not auto-run the versioned catalogue-review RPC while
          // recovering a saved draft. Several open terminals can legitimately
          // observe the same draft, and an older tab would otherwise repeat
          // 40001 conflicts on every remount. The server's checkout/issue RPC
          // remains the authoritative price, stock, tax and permission gate.
          // Manual refresh still offers an explicit review when needed.
          dirty = false;
          catalogNotice = null;
        }
      }
    } catch (e) {
      if (active && generation == epoch) {
        if (cashierPinSessionRejected(e) &&
            widget.onPinSessionRejected != null &&
            (cart.isEmpty || (!dirty && version > 0))) {
          widget.onPinSessionRejected!.call();
          return;
        }
        if (cashierPinSessionRejected(e)) {
          pinSessionReauthRequired = true;
          _catalogPinSessionRejected = true;
          error = _pinReauthenticationMessage();
        } else {
          error = failure(e);
        }
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> add(Map<String, dynamic> row) async {
    if (!editable) return;
    final itemId = row['item_id'] as String;
    var effectiveRow = Map<String, dynamic>.from(row);
    if (row['item_type'] == 'service') {
      // A class belongs to this service line, not to the whole invoice. This
      // lets one order contain Sedan and SUV services without cross-pricing.
      final selection = await chooseVehicleClass(row);
      if (!active || selection == null) return;
      final option = vehicleClass(selection);
      final price = (option?['prices'] as Map?)?[itemId];
      if (price is! num || !price.isFinite) {
        if (mounted) {
          setState(
            () => error = t(
              'لا يوجد سعر لهذه الخدمة ضمن فئة السيارة المختارة.',
              'This service has no price for the selected vehicle class.',
            ),
          );
        }
        return;
      }
      effectiveRow = {
        ...effectiveRow,
        'price': price,
        'vehicle_price_verified': true,
        'vehicle_price_available': true,
        'vehicle_class_code': selection,
        'vehicle_class_name_ar': option?['name_ar'],
        'vehicle_class_name_en': option?['name_en'],
      };
    }
    if (!await ensureServerDraftStarted() || !active || !editable) return;
    final lineClass = effectiveRow['vehicle_class_code'] as String?;
    final id = row['item_type'] == 'service' ? '$itemId:$lineClass' : itemId;
    setState(() {
      if (cart.containsKey(id)) {
        final n = int.tryParse(quantities[id]!.text) ?? 0;
        quantities[id]!.text = '${n + 1}';
      } else {
        cart[id] = {...effectiveRow, 'staff_ids': <String>[]};
        quantities[id] = TextEditingController(text: '1');
      }
      dirty = true;
    });
    scheduleAutosave();
  }

  Future<bool> staffFor(String id) async {
    if (!editable) return false;
    final selected = Set<String>.from(cart[id]!['staff_ids'] as List);
    final generation = epoch;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            t('موظفو هذا البند', 'Workers for this line'),
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
          ),
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          content: SizedBox(
            width: 420,
            height: MediaQuery.sizeOf(ctx).height * .42,
            child: ListView(
              children: [
                for (final s in List<Map<String, dynamic>>.from(
                  contextData!['staff'] as List,
                ))
                  CheckboxListTile(
                    title: Text(
                      '${s['name']}',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: Color(0xff071a36),
                      ),
                    ),
                    secondary: CircleAvatar(
                      radius: 28,
                      backgroundColor: const Color(0xffe8edf4),
                      child: s['photo_url'] is String
                          ? ClipOval(
                              child: Image.network(
                                s['photo_url'] as String,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                                errorBuilder: (_, error, stack) => const Icon(
                                  Icons.person,
                                  size: 32,
                                  color: Color(0xff174b83),
                                ),
                              ),
                            )
                          : const Icon(
                              Icons.person,
                              size: 32,
                              color: Color(0xff174b83),
                            ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    activeColor: const Color(0xff174b83),
                    value: selected.contains(s['staff_id']),
                    onChanged: (v) => update(() {
                      v == true
                          ? selected.add(s['staff_id'] as String)
                          : selected.remove(s['staff_id']);
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('رجوع', 'Back')),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(t('حفظ الاختيار', 'Save selection')),
            ),
          ],
        ),
      ),
    );
    if (!active || generation != epoch || ok != true || !cart.containsKey(id)) {
      return false;
    }
    setState(() {
      cart[id]!['staff_ids'] = selected.toList()..sort();
      dirty = true;
    });
    scheduleAutosave();
    return true;
  }

  Future<bool> staffForAllServices() async {
    if (!editable) return false;
    final serviceIds = cart.entries
        .where((entry) => entry.value['item_type'] == 'service')
        .map((entry) => entry.key)
        .toList(growable: false);
    if (serviceIds.isEmpty) return false;

    final selected = Set<String>.from(
      cart[serviceIds.first]!['staff_ids'] as List,
    );
    for (final id in serviceIds.skip(1)) {
      selected.retainAll(Set<String>.from(cart[id]!['staff_ids'] as List));
    }
    final generation = epoch;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            t('موظفون لجميع الخدمات', 'Workers for all services'),
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
          ),
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          content: SizedBox(
            width: 420,
            height: MediaQuery.sizeOf(ctx).height * .42,
            child: ListView(
              children: [
                for (final worker in List<Map<String, dynamic>>.from(
                  contextData!['staff'] as List,
                ))
                  CheckboxListTile(
                    title: Text(
                      '${worker['name']}',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: Color(0xff071a36),
                      ),
                    ),
                    secondary: CircleAvatar(
                      radius: 28,
                      backgroundColor: const Color(0xffe8edf4),
                      child: worker['photo_url'] is String
                          ? ClipOval(
                              child: Image.network(
                                worker['photo_url'] as String,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                                errorBuilder: (_, error, stack) => const Icon(
                                  Icons.person,
                                  size: 32,
                                  color: Color(0xff174b83),
                                ),
                              ),
                            )
                          : const Icon(
                              Icons.person,
                              size: 32,
                              color: Color(0xff174b83),
                            ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    activeColor: const Color(0xff174b83),
                    value: selected.contains(worker['staff_id']),
                    onChanged: (value) => update(() {
                      value == true
                          ? selected.add(worker['staff_id'] as String)
                          : selected.remove(worker['staff_id'] as String);
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('رجوع', 'Back')),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(t('تطبيق على الخدمات', 'Apply to services')),
            ),
          ],
        ),
      ),
    );
    if (!active || generation != epoch || ok != true) return false;
    setState(() {
      final assignments = selected.toList()..sort();
      for (final id in serviceIds) {
        if (cart.containsKey(id)) {
          cart[id]!['staff_ids'] = List<String>.from(assignments);
        }
      }
      dirty = true;
    });
    scheduleAutosave();
    return true;
  }

  Future<void> downloadRefund(String request, String paper) async {
    final generation = epoch;
    final arabic = ar;
    try {
      final document = await widget.gateway.call(
        'get_invoice_refund_document',
        {'p_request': request},
      );
      if (!active || generation != epoch) return;
      final receipt = Map<String, dynamic>.from(
        document['refund_receipt'] as Map,
      );
      if (receipt['refund_id'] != request ||
          receipt['refund_number'] is! String) {
        throw StateError('Invalid owned refund document');
      }
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
      final bytes = await buildInvoicePdf(
        document,
        font.buffer.asUint8List(),
        logo.buffer.asUint8List(),
        paper: paper,
        arabic: arabic,
      );
      if (!active || generation != epoch) return;
      await FilePicker.saveFile(
        dialogTitle: t('إيصال الاسترداد', 'Refund receipt'),
        fileName: '${receipt['refund_number']}.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
    } catch (e) {
      if (active && generation == epoch) setState(() => error = failure(e));
    }
  }

  Future<void> openDrafts() async {
    if (!canStartNew) return;
    if (dirty && cart.isNotEmpty) {
      await save();
      if (!active || dirty || pending != null) return;
    }
    if (!mounted || !active) return;
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => CashierOpenDraftsScreen(
          gateway: widget.gateway,
          branch: widget.branch,
          onPinSessionRejected: widget.onPinSessionRejected,
        ),
      ),
    );
    if (!mounted || !active || id == null) return;
    widget.onPersistedDraftChanged?.call(id);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CashierInvoiceDraftScreen(
          gateway: widget.gateway,
          branch: widget.branch,
          onLock: widget.onLock,
          initialDraftId: id,
          onPersistedDraftChanged: widget.onPersistedDraftChanged,
          onPinSessionRejected: widget.onPinSessionRejected,
          onPinSessionRenewed: widget.onPinSessionRenewed,
          cashierName: widget.cashierName,
          onLanguageChanged: widget.onLanguageChanged,
        ),
      ),
    );
  }

  Future<void> startNew({bool afterCommittedPayment = false}) async {
    if (!afterCommittedPayment && !canStartNew) return;
    if (!afterCommittedPayment && dirty && cart.isNotEmpty) {
      await save();
      if (!active || dirty || pending != null) return;
    }
    for (final c in quantities.values) {
      c.dispose();
    }
    quantities.clear();
    widget.onPersistedDraftChanged?.call(null);
    setState(() {
      cart.clear();
      draft = newOrderRequestId();
      version = 0;
      issued = false;
      bindingRevision = 0;
      quote = null;
      startPending = null;
      selectedVehicleClassCode = null;
      selectedVehicleClassNameAr = null;
      selectedVehicleClassNameEn = null;
      classServicePrices = const {};
      dirty = true;
      discount.text = '0';
      discountReason.clear();
      couponCode.clear();
      appliedCouponCode = null;
      couponBusy = false;
      mode = 'fixed';
      error = null;
      saveNotice = null;
      catalogNotice = null;
      catalogPriceChanges.clear();
      catalogueOriginalPrices.clear();
    });
  }

  Future<void> save() async {
    if (!active ||
        pinSessionReauthRequired ||
        busy ||
        bindingBusy ||
        checkoutBusy ||
        issued ||
        appliedCouponCode != null ||
        (!dirty && quote?['kind'] != 'cashier_preliminary_draft_v1') ||
        cart.isEmpty) {
      return;
    }
    autosaveTimer?.cancel();
    final generation = epoch;
    if (pending == null) {
      final items = <Map<String, dynamic>>[];
      for (final entry in cart.entries) {
        final value = numericInput(quantities[entry.key]!.text);
        if (!RegExp(r'^[1-9][0-9]{0,8}$').hasMatch(value)) {
          setState(
            () => error = t(
              'أدخل كمية صحيحة موجبة.',
              'Enter a positive integer quantity.',
            ),
          );
          return;
        }
        items.add({
          'item_id': entry.value['item_id'],
          'quantity': int.parse(value),
          'staff_ids': List<String>.from(entry.value['staff_ids'] as List),
          if (entry.value['item_type'] == 'service')
            'vehicle_class_code': entry.value['vehicle_class_code'],
        });
      }
      if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(numericInput(discount.text))) {
        setState(
          () => error = t(
            'أدخل خصمًا صحيحًا بمنزلتين عشريتين كحد أقصى.',
            'Enter a valid discount with at most two decimal places.',
          ),
        );
        return;
      }
      pending = Map<String, dynamic>.from(
        jsonDecode(
          jsonEncode({
            'p_request': newOrderRequestId(),
            'p_draft': draft,
            'p_expected_version': version,
            'p_branch': widget.branch,
            'p_items': items,
            'p_discount_mode': mode,
            'p_discount_value': numericInput(discount.text),
            'p_vehicle_class_code': selectedVehicleClassCode,
          }),
        ) as Map,
      );
      final discountValue = double.tryParse(numericInput(discount.text)) ?? 0;
      if (discountValue > 0) {
        pending!['p_discount_reason'] = discountReason.text.trim();
        pendingSaveRpc = 'save_cashier_classified_reviewed_draft_with_reason';
      } else {
        pendingSaveRpc = 'save_cashier_classified_reviewed_draft';
      }
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      Map<String, dynamic> result;
      try {
        result = await widget.gateway.call(
          pendingSaveRpc ?? 'save_cashier_classified_reviewed_draft',
          pending!,
        );
      } catch (saveError) {
        if (!_requiresManagerDiscountApproval(saveError) || pending == null) {
          rethrow;
        }
        final approval = await requestManagerDiscountApproval(pending!);
        if (!active || generation != epoch || approval == null) rethrow;
        pending!['p_manager_approval_token'] = approval;
        pendingSaveRpc =
            'save_cashier_classified_reviewed_draft_with_manager_approval';
        result = await widget.gateway.call(pendingSaveRpc!, pending!);
      }
      if (!active || generation != epoch) return;
      if (pendingSaveRpc == 'save_cashier_preliminary_draft') {
        final next = Map<String, dynamic>.from(result['quote'] as Map);
        if (result['draft_id'] != draft ||
            result['version'] != version + 1 ||
            next['kind'] != 'cashier_preliminary_draft_v1' ||
            next['quote_only'] != true ||
            next['can_issue'] != false ||
            next['payment_enabled'] != false ||
            next.containsKey('total') ||
            next.containsKey('tax_amount_exact')) {
          throw StateError('Unverified preliminary draft retry receipt');
        }
        quote = next;
        version = result['version'] as int;
        selectedVehicleClassCode =
            next['vehicle_class_code'] as String? ??
            pending!['p_vehicle_class_code'] as String?;
        final savedClass = vehicleClass(selectedVehicleClassCode);
        classServicePrices = Map<String, dynamic>.from(
          savedClass?['prices'] as Map? ?? const {},
        );
        attachPreliminaryDisplayPrices();
        dirty = false;
        pending = null;
        pendingSaveRpc = null;
        rememberPersistedDraft();
        saveNotice = t(
          'حُفظت المسودة الأولية $draft — الإصدار $version. ${pendingStockShortage ? 'الكمية تتجاوز المخزون المتاح.' : 'التصنيف الضريبي بانتظار الاعتماد.'} لا توجد فاتورة أو دفعة.',
          'Preliminary draft $draft saved — version $version. ${pendingStockShortage ? 'Quantity exceeds available stock.' : 'Tax classification is awaiting approval.'} No invoice or payment exists.',
        );
        pendingStockShortage = false;
        error = null;
        return;
      }
      if (result['draft_id'] != draft || result['version'] != version + 1) {
        throw StateError('Unverified draft receipt');
      }
      final next = Map<String, dynamic>.from(result['quote'] as Map);
      if (next['kind'] != 'cashier_cart_reviewed_quote_v2' ||
          next['quote_only'] != true ||
          next['can_issue'] is! bool ||
          next['earned_commission'] != false) {
        throw StateError('Not a draft quote');
      }
      quote = next;
      version = result['version'] as int;
      selectedVehicleClassCode = next['vehicle_class_code'] as String?;
      selectedVehicleClassNameAr = next['vehicle_class_name_ar'] as String?;
      selectedVehicleClassNameEn = next['vehicle_class_name_en'] as String?;
      final savedClass = vehicleClass(selectedVehicleClassCode);
      classServicePrices = Map<String, dynamic>.from(
        savedClass?['prices'] as Map? ?? const {},
      );
      if (next['vehicle_pricing_ready'] == true) {
        try {
          final pricing = await widget.gateway.call(
            'get_cashier_vehicle_service_prices',
            {'p_branch': widget.branch, 'p_draft': draft, 'p_version': version},
          );
          if (!active || generation != epoch) return;
          if (pricing['ready'] == true &&
              pricing['draft_version'] == version &&
              pricing['binding_version'] != null) {
            classServicePrices = Map<String, dynamic>.from(
              pricing['prices'] ?? const {},
            );
            selectedVehicleClassCode = pricing['vehicle_class_code'] as String?;
            selectedVehicleClassNameAr =
                pricing['vehicle_class_name_ar'] as String?;
            selectedVehicleClassNameEn =
                pricing['vehicle_class_name_en'] as String?;
          }
        } catch (_) {
          // Display prices from the reviewed line only; this optional list
          // never participates in checkout authorization.
        }
      }
      dirty = false;
      catalogNotice = null;
      catalogPriceChanges.clear();
      catalogueOriginalPrices.clear();
      pending = null;
      pendingSaveRpc = null;
      rememberPersistedDraft();
      saveNotice = t(
        'حُفظت المسودة $draft — الإصدار $version. الحالة: مفتوحة، ولا يوجد دفع مسجل.',
        'Draft $draft saved — version $version. Status: open; no payment recorded.',
      );
    } catch (e) {
      if (active && generation == epoch) {
        // A missing owner-reviewed classification must not make an unfinished
        // request impossible to save. The fallback stores only the selected
        // catalogue identities and quantities; it returns no totals and does
        // not unlock invoice issuance or payment.
        if (isPreliminarySaveCase(e)) {
          try {
            final source = Map<String, dynamic>.from(pending!);
            final preliminary = Map<String, dynamic>.from(source)
              ..['p_request'] = newOrderRequestId();
            // Keep the exact fallback nonce and payload so a lost ACK retries
            // the same safe draft write instead of creating another request.
            pending = preliminary;
            pendingSaveRpc = 'save_cashier_preliminary_draft';
            pendingStockShortage =
                e is PostgrestException &&
                e.message.contains('Insufficient actual stock');
            final saved = await widget.gateway.call(
              'save_cashier_preliminary_draft',
              preliminary,
            );
            if (!active || generation != epoch) return;
            final next = Map<String, dynamic>.from(saved['quote'] as Map);
            if (saved['draft_id'] != draft ||
                saved['version'] != version + 1 ||
                next['kind'] != 'cashier_preliminary_draft_v1' ||
                next['quote_only'] != true ||
                next['can_issue'] != false ||
                next['payment_enabled'] != false ||
                next.containsKey('total') ||
                next.containsKey('tax_amount_exact')) {
              throw StateError('Unverified preliminary draft receipt');
            }
            quote = next;
            version = saved['version'] as int;
            selectedVehicleClassCode =
                next['vehicle_class_code'] as String? ??
                source['p_vehicle_class_code'] as String?;
            attachPreliminaryDisplayPrices();
            final savedClass = vehicleClass(selectedVehicleClassCode);
            selectedVehicleClassNameAr = savedClass?['name_ar'] as String?;
            selectedVehicleClassNameEn = savedClass?['name_en'] as String?;
            classServicePrices = Map<String, dynamic>.from(
              savedClass?['prices'] as Map? ?? const {},
            );
            dirty = false;
            pending = null;
            pendingSaveRpc = null;
            catalogNotice = null;
            saveNotice = t(
              'حُفظت المسودة الأولية ${saved['draft_id']} — الإصدار ${saved['version']}. ${pendingStockShortage ? 'الكمية تتجاوز المخزون المتاح.' : 'التصنيف الضريبي بانتظار الاعتماد.'} لا توجد فاتورة أو دفعة.',
              'Preliminary draft ${saved['draft_id']} saved — version ${saved['version']}. ${pendingStockShortage ? 'Quantity exceeds available stock.' : 'Tax classification is awaiting approval.'} No invoice or payment exists.',
            );
            pendingStockShortage = false;
            error = null;
            return;
          } catch (saveError) {
            if (active && generation == epoch) {
              if (cashierPinSessionRejected(saveError)) {
                _catalogPinSessionRejected = true;
                pinSessionReauthRequired = true;
                error = _pinReauthenticationMessage();
                saveNotice = null;
                // Keep the same idempotency request and preliminary payload;
                // it is safe to retry after PIN verification.
                pendingSaveRpc = 'save_cashier_preliminary_draft';
              } else {
                error = failure(saveError);
              }
              if (saveError is PostgrestException &&
                  !cashierPinSessionRejected(saveError)) {
                pending = null;
                pendingSaveRpc = null;
              }
              return;
            }
          }
        }
        error = failure(e);
        saveNotice = null;
        if (cashierPinSessionRejected(e)) {
          _catalogPinSessionRejected = true;
          pinSessionReauthRequired = true;
        } else if (e is PostgrestException) {
          pending = null; // Definitive rejection; no automatic rebase.
          pendingSaveRpc = null;
        }
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  bool _requiresManagerDiscountApproval(Object error) =>
      error is PostgrestException &&
      error.code == '42501' &&
      (error.message.contains('Discount authorization required') ||
          error.message.contains('Discount exceeds employee permission') ||
          error.message.contains('Manager approval required'));

  Future<String?> requestManagerDiscountApproval(
    Map<String, dynamic> request,
  ) async {
    final gateway = widget.gateway;
    if (gateway is! CashierManagerApprovalGateway) return null;
    final approvalGateway = gateway as CashierManagerApprovalGateway;
    final managers = await approvalGateway.discountApprovers(widget.branch);
    if (!mounted || !active || managers.isEmpty) {
      showPosNotice(
        t(
          'لا يوجد مدير مفعّل لاعتماد الخصم.',
          'No manager is enabled to approve discounts.',
        ),
      );
      return null;
    }
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _CashierManagerDiscountApprovalDialog(
        gateway: approvalGateway,
        managers: managers,
        request: request,
        branch: widget.branch,
        arabic: ar,
        onApproved: (token) => Navigator.of(dialogContext).pop(token),
      ),
    );
  }

  Future<void> startDraftForVehicleSelection() async {
    if (!active ||
        busy ||
        bindingBusy ||
        checkoutBusy ||
        issued ||
        cart.isNotEmpty) {
      return;
    }
    startPending ??= {
      'p_request': newOrderRequestId(),
      'p_draft': draft,
      'p_branch': widget.branch,
    };
    final generation = epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.gateway.call(
        'start_cashier_reviewed_draft',
        Map<String, dynamic>.from(startPending!),
      );
      if (!active || generation != epoch) return;
      final next = Map<String, dynamic>.from(result['quote'] as Map);
      if (result['draft_id'] != draft ||
          result['version'] != 1 ||
          result['quote_only'] != true ||
          result['can_issue'] != false ||
          next['kind'] != 'cashier_cart_reviewed_quote_v2' ||
          next['can_issue'] != false ||
          next['quote_only'] != true ||
          (next['lines'] as List?)?.isNotEmpty != false) {
        throw StateError('Unverified empty draft receipt');
      }
      setState(() {
        version = 1;
        quote = next;
        dirty = false;
        startPending = null;
      });
    } catch (e) {
      if (active && generation == epoch) {
        setState(() => error = failure(e));
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> refreshVehiclePrices() async {
    if (!active || quote == null || version < 1) return;
    final generation = epoch;
    try {
      final pricing = await widget.gateway.call(
        'get_cashier_vehicle_service_prices',
        {'p_branch': widget.branch, 'p_draft': draft, 'p_version': version},
      );
      if (!active || generation != epoch) return;
      if (pricing['ready'] == true && pricing['draft_version'] == version) {
        setState(() {
          classServicePrices = Map<String, dynamic>.from(
            pricing['prices'] ?? const {},
          );
          selectedVehicleClassCode = pricing['vehicle_class_code'] as String?;
          selectedVehicleClassNameAr =
              pricing['vehicle_class_name_ar'] as String?;
          selectedVehicleClassNameEn =
              pricing['vehicle_class_name_en'] as String?;
          dirty = false;
        });
      }
    } catch (_) {
      // Missing class prices remain visible as unavailable; never use a base
      // catalogue price as a silent fallback for a service.
    }
  }

  bool get canViewReports {
    if (contextData?['role'] == 'owner') return true;
    final permissions = contextData?['permissions'];
    return permissions is Map &&
        (permissions['financial_reports'] == true ||
            permissions['reports'] == true);
  }

  void showPosNotice(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Future<void> openPrintQueueFromNav() async {
    if (!active ||
        checkoutBusy ||
        widget.gateway is! SupabaseCashierCartGateway) {
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CashierPrintQueueScreen(
          client: (widget.gateway as SupabaseCashierCartGateway).client,
        ),
      ),
    );
  }

  Future<void> showCommittedPaymentPrinterError(
    SupabaseClient client,
    String paymentId,
  ) async {
    Map<String, dynamic>? job;
    String? printerName;
    try {
      final rows = List<Map<String, dynamic>>.from(
        await client
            .from('business_print_jobs')
            .select('job_id,invoice_id,branch_id,printer_id,last_error,status')
            .eq('payment_id', paymentId)
            .inFilter('status', ['failed', 'pending'])
            .order('created_at', ascending: false)
            .limit(1),
      );
      if (rows.isNotEmpty) {
        job = rows.first;
        final profile = await client
            .from('business_printers')
            .select('name')
            .eq('printer_id', job['printer_id'])
            .eq('branch_id', job['branch_id'])
            .maybeSingle();
        printerName = profile?['name']?.toString();
      }
    } catch (_) {
      // Never hide the committed invoice if print status cannot be read.
    }
    if (!mounted) return;
    final langAr = ar;
    final action = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('خطأ في الطابعة', 'Printer Error')),
        content: Text(
          '${printerName ?? t('الطابعة المعتمدة', 'Configured printer')}\n'
          '${job == null ? t('تعذر تأكيد حالة الطباعة. الفاتورة والتحصيل محفوظان.', 'Could not confirm print status. The invoice and payment are saved.') : cashierPrintErrorDescription('${job['last_error'] ?? ''}', arabic: langAr)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'cancel'),
            child: Text(t('إلغاء', 'Cancel')),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialog, 'redirect'),
            child: Text(t('تحويل', 'Redirect')),
          ),
          FilledButton(
            onPressed: job == null
                ? null
                : () => Navigator.pop(dialog, 'retry'),
            child: Text(t('إعادة المحاولة', 'Retry')),
          ),
        ],
      ),
    );
    if (!mounted || action == null || action == 'cancel') return;
    if (action == 'redirect') {
      await openPrintQueueFromNav();
      return;
    }
    if (job == null) return;
    if (cashierPrintRetryRequiresPhysicalCheck('${job['last_error'] ?? ''}')) {
      showPosNotice(
        t(
          'تحقق من الطابعة قبل الإعادة؛ قد يكون الأمر السابق وصل إليها.',
          'Check the printer before retrying; the previous command may have reached it.',
        ),
      );
      return;
    }
    try {
      final outcome = await dispatchCashierPrintQueueJob(
        client,
        '${job['job_id']}',
      );
      showPosNotice(
        outcome == AutoPrintOutcome.submitted
            ? t(
                'أُعيد إرسال الفاتورة للطباعة. لم يتغير التحصيل.',
                'Invoice print retried. Payment is unchanged.',
              )
            : t(
                'لم تكتمل إعادة الطباعة. الفاتورة والتحصيل محفوظان.',
                'Print retry did not complete. Invoice and payment remain saved.',
              ),
        action: SnackBarAction(
          label: t('طابور الطباعة', 'Print queue'),
          onPressed: () => unawaited(openPrintQueueFromNav()),
        ),
      );
    } catch (_) {
      showPosNotice(
        t(
          'تعذرت إعادة الطباعة؛ التحصيل محفوظ.',
          'Retry failed; payment is saved.',
        ),
      );
    }
  }

  Future<void> openCustomerBindingFromNav() async {
    if (quote == null || dirty) {
      if (cart.isEmpty) {
        showPosNotice(
          t(
            'أضف بندًا للطلب أولًا، ثم اربط العميل اختياريًا.',
            'Add an item first, then optionally link a customer.',
          ),
        );
        return;
      }
      await save();
      if (!mounted) return;
      if (!active || dirty || quote == null) return;
    }
    if (!mounted) return;
    setState(() => showCustomerBinding = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = customerBindingAnchor.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 220),
          alignment: .05,
        );
      }
    });
  }

  Widget buildCheckoutPanel() => CashierCheckoutPanel(
    key: ValueKey('checkout-$draft-$version'),
    gateway: widget.gateway,
    branch: widget.branch,
    draft: draft,
    version: version,
    draftTotal: (quote?['total'] as num?) ?? 0,
    bindingRevision: bindingRevision,
    issueAllowed: quoteIssueAllowed,
    issueBlockedMessageAr: quoteIssueBlocker(),
    issueBlockedMessageEn: quoteIssueBlocker(),
    inventoryShortageWarning:
        quote?['inventory_policy'] == 'warn' &&
        (quote?['inventory_shortages'] as List? ?? const []).isNotEmpty,
    loyaltyAnchor: loyaltyAnchor,
    hasServices: (quote?['lines'] as List? ?? []).any(
      (e) => e['item_type'] == 'service',
    ),
    externalBusy:
        bindingBusy || busy || catalogOffline || pinSessionReauthRequired,
    compactPayment: true,
    onMutationBusy: (value) {
      if (active) {
        setState(() => checkoutBusy = value);
        paymentDialogSetState?.call(() {});
      }
    },
    onIssued: () {
      if (active && !issued) {
        setState(() => issued = true);
        widget.onPersistedDraftChanged?.call(null);
      }
    },
    onInvoicePaymentUpdated: (invoice) {
      if (!active) return;
      setState(() {
        issuedPaymentStatus = invoice['payment_status']?.toString();
        if (invoice['id'] != null) issued = true;
      });
    },
    onPinSessionRejected: widget.onPinSessionRejected,
    cashSaleHandledByParent: true,
    onCashSaleCompleted: (receipt) {
      // Dismiss the modal before resetting the parent ticket. Otherwise the
      // dialog rebuilds around the new empty draft (total 0) and its checkout
      // state can surface a misleading payment error after a committed sale.
      if (paymentDialogOpen && mounted) {
        paymentDialogSetState = null;
        Navigator.of(context, rootNavigator: true).pop();
      }
      final paymentId = receipt['payment_id'];
      final changeGiven = receipt['change_given'];
      final cashTendered = receipt['cash_tendered'];
      final collectedAmount = receipt['collected_amount'];
      final invoiceNumber = receipt['invoice_number']?.toString();
      unawaited(() async {
        if (!mounted) return;
        // The server has confirmed the invoice and cash collection. Reset the
        // completed ticket even if a background catalogue refresh is running.
        await startNew(afterCommittedPayment: true);
        if (!mounted) return;
        final paymentSummary = ar
            ? '${invoiceNumber == null ? '' : 'الفاتورة $invoiceNumber · '}تم التحصيل ${money(collectedAmount)} جنيه · المستلم ${money(cashTendered)} · الباقي ${money(changeGiven)} جنيه'
            : '${invoiceNumber == null ? '' : 'Invoice $invoiceNumber · '}Payment received ${money(collectedAmount)} EGP · Received ${money(cashTendered)} · Change ${money(changeGiven)} EGP';
        showPosNotice(
          paymentSummary,
          action: invoiceNumber == null
              ? null
              : SnackBarAction(
                  label: t('عرض الفاتورة', 'View invoice'),
                  onPressed: () =>
                      unawaited(openPaidInvoicesFromNav(search: invoiceNumber)),
                ),
        );
        final gateway = widget.gateway;
        if (paymentId is String && gateway is SupabaseCashierCartGateway) {
          final outcome = await autoPrintCommittedPayment(
            gateway.client,
            paymentId,
          );
          if (!mounted || outcome == AutoPrintOutcome.submitted) return;
          if (outcome == AutoPrintOutcome.noJob) {
            showPosNotice(
              '$paymentSummary · ${t('الطباعة التلقائية غير مفعلة لهذا الجهاز.', 'Automatic printing is not enabled for this device.')}',
              action: invoiceNumber == null
                  ? null
                  : SnackBarAction(
                      label: t('عرض الفاتورة', 'View invoice'),
                      onPressed: () => unawaited(
                        openPaidInvoicesFromNav(search: invoiceNumber),
                      ),
                    ),
            );
            return;
          }
          await showCommittedPaymentPrinterError(gateway.client, paymentId);
        } else if (invoiceNumber != null && mounted) {
          showPosNotice(
            t(
              '$paymentSummary. الطباعة التلقائية غير متاحة لهذا الاتصال؛ الفاتورة محفوظة في الفواتير المدفوعة.',
              '$paymentSummary. Automatic printing is unavailable for this connection; the invoice is in Paid invoices.',
            ),
            action: SnackBarAction(
              label: t('عرض الفاتورة', 'View invoice'),
              onPressed: () =>
                  unawaited(openPaidInvoicesFromNav(search: invoiceNumber)),
            ),
          );
        }
      }());
    },
    onOpenInvoice: widget.gateway is SupabaseCashierCartGateway
        ? (token, role) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => InvoiceDocumentsScreen(
                  client: (widget.gateway as SupabaseCashierCartGateway).client,
                  initialToken: token,
                  role: role,
                ),
              ),
            );
          }
        : null,
    onOpenWork: widget.gateway is SupabaseCashierCartGateway
        ? (order) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ServiceWorkScreen.forOrder(
                  client: (widget.gateway as SupabaseCashierCartGateway).client,
                  order: order,
                ),
              ),
            );
          }
        : null,
    onManageShifts: widget.gateway is SupabaseCashierCartGateway
        ? (role) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CashierShiftsScreen(
                  client: (widget.gateway as SupabaseCashierCartGateway).client,
                  role: role,
                ),
              ),
            );
          }
        : null,
    onDownloadRefund: downloadRefund,
  );

  Future<void> openPaymentFromNav() async {
    if (paymentDialogOpen || checkoutBusy) return;
    if (!active) {
      showPosNotice(
        t(
          'انتهت جلسة الكاشير. سجّل الدخول بالـPIN مرة أخرى.',
          'The cashier session expired. Sign in with PIN again.',
        ),
      );
      return;
    }
    if (issued && !canResumeIssuedPayment) {
      showPosNotice(
        t(
          'هذه الفاتورة لا يظهر عليها رصيد قابل للتحصيل. راجع حالتها من قائمة الفواتير المكتملة.',
          'This invoice has no collectible balance. Review its status in Completed invoices.',
        ),
      );
      return;
    }
    if (catalogOffline) {
      showPosNotice(
        t(
          'تعذر تحديث قائمة الفرع. أعد الاتصال وحدّث القائمة قبل متابعة الدفع.',
          'The branch catalogue is unavailable. Restore the connection and refresh it before checkout.',
        ),
      );
      return;
    }
    if (dirty && cart.isNotEmpty) {
      await save();
      if (!active) return;
      if (dirty || quote == null) {
        showPosNotice(
          quote == null
              ? error ??
                    t(
                      'لم تصل معاينة سعر من الخادم. حدّث الطلب وأعد مراجعة السعر قبل المتابعة.',
                      'The server price review did not return. Refresh the order and review the quote before continuing.',
                    )
              : quoteIssueBlocker(),
        );
        return;
      }
    }
    if (cart.isEmpty && quote == null) {
      showPosNotice(t('أضف بندًا أولًا.', 'Add an item first.'));
      return;
    }
    if (quote == null) {
      showPosNotice(
        t(
          'لا توجد معاينة سعر معتمدة من الخادم. حدّث بيانات البيع أولًا.',
          'There is no server-reviewed price quote. Refresh checkout first.',
        ),
      );
      return;
    }
    if (!issued &&
        (!_cashierQuoteHasReviewedPrices(quote) || !quoteIssueAllowed)) {
      showPosNotice(quoteIssueBlocker());
      return;
    }
    if (!mounted) return;
    setState(() => paymentDialogOpen = true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, updateDialog) {
            paymentDialogSetState = updateDialog;
            return PopScope(
              canPop: !checkoutBusy,
              child: Focus(
                autofocus: false,
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.escape &&
                      !checkoutBusy) {
                    Navigator.of(dialogContext).pop();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Dialog(
                  insetPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 700,
                      maxHeight: min(
                        640.0,
                        MediaQuery.sizeOf(dialogContext).height * .98,
                      ).toDouble(),
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
                          child: Row(
                            children: [
                              const Icon(Icons.point_of_sale_outlined),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  t(
                                    'الدفع وإصدار الإيصال',
                                    'Payment and receipt',
                                  ),
                                  style: Theme.of(dialogContext)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                              IconButton(
                                key: const ValueKey('cashier_payment_close'),
                                tooltip: t('إغلاق', 'Close'),
                                onPressed: checkoutBusy
                                    ? null
                                    : () => Navigator.of(dialogContext).pop(),
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                            child: buildCheckoutPanel(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      paymentDialogSetState = null;
      if (mounted) setState(() => paymentDialogOpen = false);
    }
  }

  Future<void> openDiscountFromTicket() async {
    if (cart.isEmpty) {
      showPosNotice(
        t(
          'أضف بندًا قبل تطبيق الخصم.',
          'Add an item before applying a discount.',
        ),
      );
      return;
    }
    final target = discountAnchor.currentContext;
    if (target != null) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 220),
        alignment: .1,
      );
    }
  }

  Future<void> applyDiscountNow() async {
    if (!editable || cart.isEmpty || appliedCouponCode != null) return;
    final value = double.tryParse(numericInput(discount.text)) ?? 0;
    if (value <= 0 || discountReason.text.trim().length < 5) {
      showPosNotice(
        t(
          'أدخل قيمة خصم موجبة وسببًا من 5 أحرف على الأقل.',
          'Enter a positive discount and a reason with at least 5 characters.',
        ),
      );
      return;
    }
    await save();
  }

  Future<void> applyCashierCoupon() async {
    if (!active || issued || checkoutBusy || couponBusy || version <= 0) return;
    final normalizedCode = couponCode.text.trim();
    if ((normalizedCode.isNotEmpty && dirty) ||
        pending != null ||
        bindingBusy) {
      showPosNotice(
        t(
          'احفظ مراجعة الطلب أولًا قبل تطبيق كوبون التسويق.',
          'Save the reviewed draft before applying a marketing coupon.',
        ),
      );
      return;
    }
    if (cart.isEmpty ||
        cart.values.any((line) => line['item_type'] != 'product')) {
      showPosNotice(
        t(
          'الكوبونات الحالية تطبق على طلبات المنتجات فقط. استخدم مسار الخصم المعتمد للخدمات.',
          'Current marketing coupons apply to product-only orders. Use the approved discount flow for services.',
        ),
      );
      return;
    }
    if (normalizedCode.isNotEmpty &&
        appliedCouponCode == null &&
        (double.tryParse(numericInput(discount.text)) ?? 0) > 0) {
      showPosNotice(
        t(
          'أزل الخصم اليدوي قبل تطبيق كوبون التسويق.',
          'Remove the manual discount before applying a marketing coupon.',
        ),
      );
      return;
    }
    final requestDraft = draft;
    final requestVersion = version;
    final generation = epoch;
    setState(() {
      couponBusy = true;
      error = null;
      saveNotice = null;
    });
    try {
      final result = await widget.gateway.call(
        'apply_cashier_coupon_to_draft',
        {
          'p_request': newOrderRequestId(),
          'p_branch': widget.branch,
          'p_draft': requestDraft,
          'p_expected_version': requestVersion,
          'p_coupon_code': normalizedCode,
        },
      );
      if (!active || generation != epoch || requestDraft != draft) return;
      final next = Map<String, dynamic>.from(result['quote'] as Map);
      if (result['draft_id'] != requestDraft ||
          result['version'] != requestVersion + 1 ||
          next['kind'] != 'cashier_cart_reviewed_quote_v2' ||
          next['quote_only'] != true ||
          next['can_issue'] != true ||
          next['earned_commission'] != false) {
        throw StateError('Unverified cashier coupon quote');
      }
      quote = next;
      version = result['version'] as int;
      mode = 'fixed';
      final code = result['coupon_code'] as String?;
      appliedCouponCode = code;
      couponCode.text = code ?? '';
      discount.text = '${result['discount_amount'] ?? 0}';
      discountReason.clear();
      dirty = false;
      rememberPersistedDraft();
      saveNotice = code == null
          ? t(
              'أزيل الكوبون وأعيد حساب الإجمالي من الخادم.',
              'Coupon removed; the server recalculated the total.',
            )
          : t(
              'طُبق كوبون $code بخصم ${money(result['discount_amount'])} EGP. سيُعاد التحقق من صلاحيته عند إصدار الفاتورة.',
              'Coupon $code applied for ${money(result['discount_amount'])} EGP. Eligibility will be rechecked when the invoice is issued.',
            );
      setState(() {});
    } catch (e) {
      if (!active || generation != epoch) return;
      setState(() {
        error = e is PostgrestException
            ? '${t('تعذر تطبيق الكوبون: ', 'Coupon could not be applied: ')}${e.message}'
            : t(
                'تعذر تطبيق الكوبون. تحقق من ربط العميل وصلاحية الرمز وشروطه.',
                'Coupon could not be applied. Check the customer, code and coupon terms.',
              );
      });
    } finally {
      if (mounted) setState(() => couponBusy = false);
    }
  }

  Future<void> openCustomerFromTicket() async {
    if (!active || issued || checkoutBusy) return;
    if (cart.isEmpty) {
      showPosNotice(
        t(
          'أضف بندًا واحفظ المسودة قبل ربط العميل والسيارة.',
          'Add an item and save the draft before linking a customer and car.',
        ),
      );
      return;
    }
    if (dirty) {
      await save();
      if (!active || dirty || quote == null) return;
    }
    if (!showCustomerBinding) setState(() => showCustomerBinding = true);
    await WidgetsBinding.instance.endOfFrame;
    final target = customerBindingAnchor.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 220),
        alignment: .05,
      );
    }
  }

  Future<void> openRedeemPointsFromTicket() async {
    if (!active || issued || checkoutBusy) return;
    if (cart.isEmpty) {
      showPosNotice(t('أضف خدمة أولًا.', 'Add a service first.'));
      return;
    }
    if (dirty) {
      await save();
      if (!active || dirty || quote == null) return;
    }
    final hasServices = (quote?['lines'] as List? ?? const []).any(
      (line) => line is Map && line['item_type'] == 'service',
    );
    if (!hasServices) {
      showPosNotice(
        t(
          'استبدال النقاط متاح للخدمات المؤهلة بعد ربط حساب العميل وسيارته.',
          'Points redemption is available for eligible services after linking the customer account and car.',
        ),
      );
      return;
    }
    final target = loyaltyAnchor.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 240),
        alignment: .05,
      );
      return;
    }
    await openCustomerFromTicket();
    if (!active) return;
    showPosNotice(
      t(
        'اربط حساب العميل وسيارته المسجلين أولًا. رقم الهاتف وحده لا يثبت ملكية النقاط.',
        'Link the customer’s registered account and car first. A phone number alone does not verify points ownership.',
      ),
    );
  }

  Future<void> openReportsFromNav() async {
    if (!canViewReports) {
      showPosNotice(
        t(
          'لا تملك صلاحية التقارير على هذا الجهاز.',
          'You do not have report access on this terminal.',
        ),
      );
      return;
    }
    if (widget.gateway is! SupabaseCashierCartGateway) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OwnerReportsScreen(
          client: (widget.gateway as SupabaseCashierCartGateway).client,
        ),
      ),
    );
  }

  Future<void> openPaidInvoicesFromNav({String? search}) async {
    if (!active || widget.gateway is! SupabaseCashierCartGateway) return;
    final gateway = widget.gateway as SupabaseCashierCartGateway;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InvoiceDocumentsScreen(
          client: gateway.client,
          role: '${contextData?['role'] ?? 'cashier'}',
          initialRegisterFilter: 'paid',
          initialSearch: search,
        ),
      ),
    );
  }

  Future<void> openShiftsFromNav() async {
    if (widget.gateway is! SupabaseCashierCartGateway) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CashierShiftsScreen(
          client: (widget.gateway as SupabaseCashierCartGateway).client,
          role: '${contextData?['role'] ?? 'cashier'}',
        ),
      ),
    );
  }

  Future<void> openServiceQueueFromNav() async {
    if (!active || checkoutBusy) return;
    if (widget.onOpenServiceQueue case final open?) {
      await open();
      return;
    }
    if (widget.gateway is! SupabaseCashierCartGateway) return;
    final gateway = widget.gateway as SupabaseCashierCartGateway;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CashierExistingBookingQueueScreen(
          client: gateway.client,
          branch: widget.branch,
        ),
      ),
    );
  }

  Widget navAction(IconData icon, String label, VoidCallback? onPressed) =>
      SizedBox(
        width: 76,
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: onPressed == null
                        ? const Color(0xff9aa7b8)
                        : const Color(0xff174b83),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xff30445f),
                      fontSize: 10,
                      height: 1.1,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget cashierNavigation() => SafeArea(
    top: false,
    child: Container(
      height: 60,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xffd7dee8))),
        boxShadow: [
          BoxShadow(
            color: Color(0x12071a36),
            blurRadius: 8,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            navAction(
              Icons.receipt_long_outlined,
              t('الطلبات', 'Orders'),
              canStartNew ? openDrafts : null,
            ),
            navAction(
              Icons.add_box_outlined,
              t('طلب جديد', 'New order'),
              canStartNew ? startNew : null,
            ),
            navAction(
              Icons.person_search_outlined,
              t('العملاء', 'Customers'),
              editable ? openCustomerBindingFromNav : null,
            ),
            navAction(
              Icons.car_repair_outlined,
              t('حجوزات اليوم', 'Appointments'),
              active &&
                      !checkoutBusy &&
                      (widget.onOpenServiceQueue != null ||
                          widget.gateway is SupabaseCashierCartGateway)
                  ? openServiceQueueFromNav
                  : null,
            ),
            navAction(
              Icons.payments_outlined,
              t('الدفع', 'Payment'),
              !checkoutBusy &&
                      (!issued || canResumeIssuedPayment) &&
                      !paymentDialogOpen
                  ? openPaymentFromNav
                  : null,
            ),
            if (canViewReports)
              navAction(
                Icons.bar_chart_rounded,
                t('التقارير', 'Reports'),
                openReportsFromNav,
              ),
            navAction(
              Icons.point_of_sale_outlined,
              t('الوردية', 'Shift'),
              openShiftsFromNav,
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff5f7fa),
    appBar: AppBar(
      toolbarHeight: 60,
      elevation: 0,
      backgroundColor: const Color(0xff071a36),
      foregroundColor: Colors.white,
      titleSpacing: 12,
      title: Row(
        children: [
          const CashierBrandLogo(width: 60, height: 48, padding: 2, radius: 5),
          const SizedBox(width: 9),
          Text(
            t('نقطة البيع', 'Point of sale'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 10),
          if (cashierQaBadgeVisibleFor())
            Container(
              key: const ValueKey('cashier-qa-environment-badge'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xff173a64),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xffd4af37)),
              ),
              child: const Text(
                'QA',
                style: TextStyle(
                  color: Color(0xfff3d66d),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          if (widget.cashierName != null && widget.cashierName!.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                widget.cashierName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),
          ],
        ],
      ),
      actions: [
        CashierLanguageToggle(
          arabic: ar,
          onLanguageChanged: widget.onLanguageChanged,
        ),
        if (widget.onLock != null)
          IconButton(
            key: const ValueKey('cashier-kiosk-lock'),
            tooltip: t('قفل الكاشير', 'Lock cashier'),
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock_outline_rounded, size: 20),
          ),
        const SizedBox(width: 6),
      ],
    ),
    body: invalid || !widget.gateway.current
        ? Center(
            child: Text(
              t(
                'أعد تسجيل الدخول لعرض المسودة.',
                'Sign in again to view the draft.',
              ),
            ),
          )
        : CashierWorkspaceLayout(
            key: workspaceLayoutKey,
            children: [
              Text(
                t(
                  'اختر خدمة أو منتجًا لإضافته إلى التذكرة.',
                  'Select a service or product to add it to the ticket.',
                ),
                style: const TextStyle(fontSize: 13, color: Color(0xff526176)),
              ),
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (pinSessionReauthRequired)
                FilledButton.icon(
                  key: const ValueKey('cashier_pin_reentry'),
                  onPressed: pinReauthBusy
                      ? null
                      : () => unawaited(_reauthenticatePinAndRetry()),
                  icon: pinReauthBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.lock_open_outlined),
                  label: Text(t('إعادة إدخال PIN', 'Re-enter PIN')),
                ),
              if (catalogNotice != null) Text(catalogNotice!),
              if (catalogOffline)
                TextButton.icon(
                  key: const ValueKey('cashier_catalog_retry'),
                  onPressed: refreshingCatalog
                      ? null
                      : () => unawaited(refreshCatalog(manual: true)),
                  icon: const Icon(Icons.sync),
                  label: Text(t('إعادة المحاولة', 'Retry catalogue')),
                ),
              TextField(
                controller: search,
                enabled: editable,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                    tooltip: t('بحث', 'Search'),
                    onPressed: editable ? () => load() : null,
                    icon: const Icon(Icons.arrow_forward),
                  ),
                  labelText: t(
                    'بحث في الخدمات والمنتجات',
                    'Search services and products',
                  ),
                ),
                onSubmitted: (_) => load(),
              ),
              CashierCatalogButtons(
                items: catalogue.map((item) {
                  if (item['item_type'] != 'service') {
                    return item;
                  }
                  return {
                    ...item,
                    'price': null,
                    'vehicle_price_verified': false,
                    'vehicle_price_available': false,
                    'vehicle_class_pick_required': true,
                    'vehicle_price_available_for_some_class':
                        serviceHasClassPrice(item['item_id'] as String),
                  };
                }).toList(),
                categories: List<Map<String, dynamic>>.from(
                  contextData?['pos_categories'] ?? [],
                ),
                arabic: ar,
                enabled: editable,
                onAdd: (item) => unawaited(add(item)),
              ),
              if (contextData?['has_more'] == true)
                OutlinedButton(
                  onPressed: editable ? () => load(more: true) : null,
                  child: Text(t('تحميل المزيد', 'Load more')),
                ),
              const Divider(key: ValueKey('pos_draft_divider')),
              Container(
                key: const ValueKey('cashier_ticket_action_bar'),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: Color(0xffd7dee8))),
                ),
                child: Wrap(
                  spacing: 7,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('cashier_new_order_action'),
                      onPressed: canStartNew ? startNew : null,
                      icon: const Icon(Icons.add, size: 18),
                      label: Text(t('طلب جديد', 'New order')),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xff174b83),
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_orders_action'),
                      onPressed: canStartNew ? openDrafts : null,
                      icon: const Icon(Icons.receipt_long_outlined, size: 18),
                      label: Text(t('الطلبات', 'Orders')),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_paid_invoices_action'),
                      onPressed: active && !checkoutBusy
                          ? openPaidInvoicesFromNav
                          : null,
                      icon: const Icon(Icons.task_alt_outlined, size: 18),
                      label: Text(t('الفواتير المدفوعة', 'Paid invoices')),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_print_queue_action'),
                      onPressed: active && !checkoutBusy
                          ? openPrintQueueFromNav
                          : null,
                      icon: const Icon(Icons.print_disabled_outlined, size: 18),
                      label: Text(t('طابور الطباعة', 'Print queue')),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_discount_action'),
                      onPressed: openDiscountFromTicket,
                      icon: const Icon(Icons.percent, size: 19),
                      label: Text(t('خصم', 'Discount')),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xff174b83),
                        minimumSize: const Size(0, 52),
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        side: const BorderSide(color: Color(0xffb18a16)),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_redeem_points_action'),
                      onPressed: openRedeemPointsFromTicket,
                      icon: const Icon(Icons.stars_outlined, size: 19),
                      label: Text(t('استبدال النقاط', 'Redeem points')),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xff174b83),
                        minimumSize: const Size(0, 52),
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        side: const BorderSide(color: Color(0xffb18a16)),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_customer_action'),
                      onPressed: openCustomerFromTicket,
                      icon: const Icon(Icons.person_search_outlined, size: 19),
                      label: Text(t('العميل', 'Customer')),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xff174b83),
                        minimumSize: const Size(0, 52),
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_hold_order_action'),
                      onPressed:
                          !busy &&
                              !checkoutBusy &&
                              !issued &&
                              active &&
                              cart.isNotEmpty &&
                              dirty
                          ? save
                          : null,
                      icon: const Icon(Icons.pause_circle_outline, size: 18),
                      label: Text(t('تعليق الطلب', 'Hold order')),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xff174b83),
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('cashier_payment_action'),
                      onPressed: !checkoutBusy && !issued && !paymentDialogOpen
                          ? openPaymentFromNav
                          : null,
                      icon: const Icon(Icons.payments_outlined, size: 18),
                      label: Text(t('الدفع', 'Payment')),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xffb18a16),
                        foregroundColor: const Color(0xff071a36),
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.receipt_long_outlined,
                      color: Color(0xff174b83),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('تذكرة الطلب', 'Current ticket'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xff071a36),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xffe8eef5),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${cart.length} ${t('بنود', 'items')}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (cart.values.any((item) => item['item_type'] == 'service'))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    key: const ValueKey('cashier_assign_workers_all_services'),
                    onPressed: editable ? staffForAllServices : null,
                    icon: const Icon(Icons.groups_2_outlined),
                    label: Text(
                      t(
                        'تعيين عامل أو أكثر لجميع الخدمات',
                        'Assign worker(s) to all services',
                      ),
                    ),
                  ),
                ),
              if (quote?['kind'] == 'cashier_preliminary_draft_v1' ||
                  saveNotice != null)
                Card(
                  color: const Color(0xfffff4db),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          saveNotice ??
                              t(
                                'المسودة المحفوظة: $draft — الإصدار $version. ${dirty ? 'توجد تغييرات حالية لم تُحفظ بعد.' : 'لا توجد تغييرات معلقة.'} لا توجد فاتورة ضريبية أو دفعة أو عمولة مستحقة.',
                                'Saved draft: $draft — version $version. ${dirty ? 'Current edits are not saved yet.' : 'No pending edits.'} No tax invoice, payment, or earned commission exists.',
                              ),
                          key: const ValueKey(
                            'cashier_draft_save_confirmation',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (cart.isEmpty)
                Container(
                  key: const ValueKey('cashier_empty_ticket'),
                  height: 190,
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xffd7dee8)),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.receipt_long_outlined,
                        size: 42,
                        color: Color(0xff9aaabd),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        t('التذكرة جاهزة', 'Ticket is ready'),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Color(0xff071a36),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        t(
                          'اضغط على خدمة أو منتج لإضافته هنا.',
                          'Tap a service or product to add it here.',
                        ),
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xff526176),
                        ),
                      ),
                    ],
                  ),
                ),
              if (cart.isNotEmpty) pricingSummary(),
              if (dirty && cart.isNotEmpty)
                Text(
                  t(
                    'تُحفظ التغييرات تلقائيًا؛ ويمكنك أيضًا حفظ المسودة يدويًا.',
                    'Changes save automatically; you can also save the draft manually.',
                  ),
                  style: const TextStyle(
                    fontSize: 16,
                    color: Color(0xff174b83),
                  ),
                ),
              for (final entry in cart.entries)
                Card(
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xffd7dee8)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ar
                                        ? '${entry.value['name']}'
                                        : '${entry.value['name_en'] ?? entry.value['name']}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xff071a36),
                                    ),
                                  ),
                                  Text(
                                    entry.value['item_type'] == 'service' &&
                                            displayedUnitPrice(entry.value) ==
                                                null
                                        ? t(
                                            'اختر فئة السيارة لحساب السعر',
                                            'Choose vehicle class to price',
                                          )
                                        : '${t('سعر الوحدة', 'Unit price')}: ${money(displayedUnitPrice(entry.value))} EGP × ${numericInput(quantities[entry.key]?.text ?? '0')}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xff174b83),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (displayedUnitPrice(entry.value) != null)
                              Text(
                                '${money(displayedUnitPrice(entry.value)! * (int.tryParse(numericInput(quantities[entry.key]?.text ?? '')) ?? 0))} EGP',
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xff071a36),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 92,
                              child: TextField(
                                key: ValueKey(
                                  quantityWidgetKey(entry.key, entry.value),
                                ),
                                controller: quantities[entry.key],
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                                textAlign: TextAlign.center,
                                enabled: editable,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  isDense: true,
                                  labelText: t('الكمية', 'Qty'),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                                onChanged: (_) {
                                  setState(() => dirty = true);
                                  scheduleAutosave();
                                },
                              ),
                            ),
                            if (entry.value['item_type'] == 'service') ...[
                              OutlinedButton(
                                onPressed: editable
                                    ? () => changeLineVehicleClass(entry.key)
                                    : null,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                  ),
                                ),
                                child: Text(
                                  '${t('السيارة', 'Vehicle')}: ${ar ? entry.value['vehicle_class_name_ar'] ?? entry.value['vehicle_class_code'] : entry.value['vehicle_class_name_en'] ?? entry.value['vehicle_class_code']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              OutlinedButton(
                                onPressed: editable
                                    ? () => staffFor(entry.key)
                                    : null,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                  ),
                                ),
                                child: Text(
                                  t(
                                    (entry.value['staff_ids'] as List).isEmpty
                                        ? 'تعيين عامل للخدمة *'
                                        : 'تغيير عامل الخدمة',
                                    (entry.value['staff_ids'] as List).isEmpty
                                        ? 'Assign service worker *'
                                        : 'Change service worker',
                                  ),
                                ),
                              ),
                            ],
                            TextButton.icon(
                              onPressed: editable
                                  ? () => unawaited(removeCartLine(entry.key))
                                  : null,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 38),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              icon: const Icon(Icons.delete_outline, size: 18),
                              label: Text(t('حذف', 'Remove')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (cart.isNotEmpty) ...[
                Card(
                  key: const ValueKey('cashier_marketing_coupon_panel'),
                  color: const Color(0xfff5f8fc),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          t('كوبون التسويق', 'Marketing coupon'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        TextField(
                          key: const ValueKey('cashier_coupon_code'),
                          controller: couponCode,
                          enabled: !couponBusy && !issued && !checkoutBusy,
                          textCapitalization: TextCapitalization.characters,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: t('رمز الكوبون', 'Coupon code'),
                            helperText: t(
                              'يتحقق الخادم من الفرع والعميل والمدة وحدود الاستخدام عند التطبيق والإصدار.',
                              'The server checks branch, customer, dates and usage limits when applying and issuing.',
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            FilledButton.icon(
                              key: const ValueKey('cashier_apply_coupon'),
                              onPressed:
                                  couponBusy ||
                                      !active ||
                                      issued ||
                                      checkoutBusy ||
                                      bindingBusy ||
                                      dirty ||
                                      pending != null ||
                                      (couponCode.text.trim().isEmpty &&
                                          appliedCouponCode == null)
                                  ? null
                                  : applyCashierCoupon,
                              icon: couponBusy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.local_offer_outlined),
                              label: Text(
                                appliedCouponCode == null
                                    ? t('تحقق وطبق الكوبون', 'Validate & apply')
                                    : t('تحديث الكوبون', 'Update coupon'),
                              ),
                            ),
                            if (appliedCouponCode != null)
                              OutlinedButton.icon(
                                key: const ValueKey('cashier_remove_coupon'),
                                onPressed:
                                    couponBusy ||
                                        !active ||
                                        issued ||
                                        checkoutBusy ||
                                        pending != null
                                    ? null
                                    : () {
                                        couponCode.clear();
                                        setState(() {});
                                        unawaited(applyCashierCoupon());
                                      },
                                icon: const Icon(Icons.remove_circle_outline),
                                label: Text(
                                  t('إزالة الكوبون', 'Remove coupon'),
                                ),
                              ),
                          ],
                        ),
                        if (appliedCouponCode != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              t(
                                'الكوبون $appliedCouponCode مثبت للمسودة. أزله قبل تعديل البنود أو الخصم اليدوي.',
                                'Coupon $appliedCouponCode is bound to this draft. Remove it before changing items or manual discounts.',
                              ),
                              key: const ValueKey(
                                'cashier_coupon_applied_notice',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  key: discountAnchor,
                  padding: EdgeInsets.zero,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: t(
                        'خصم على الطلب بالكامل قبل الضريبة',
                        'Whole-order discount before tax',
                      ),
                    ),
                    initialValue: mode,
                    items: [
                      DropdownMenuItem(
                        value: 'fixed',
                        child: Text(t('مبلغ ثابت', 'Fixed amount')),
                      ),
                      DropdownMenuItem(
                        value: 'percentage',
                        child: Text(t('نسبة مئوية', 'Percentage')),
                      ),
                    ],
                    onChanged: editable
                        ? (v) => setState(() {
                            mode = v!;
                            dirty = true;
                            scheduleAutosave();
                          })
                        : null,
                  ),
                ),
                TextField(
                  key: const ValueKey('cashier_discount_value'),
                  controller: discount,
                  enabled: editable,
                  decoration: InputDecoration(
                    labelText: t('قيمة الخصم', 'Discount value'),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    setState(() => dirty = true);
                    scheduleAutosave();
                  },
                ),
                TextField(
                  key: const ValueKey('cashier_discount_reason'),
                  controller: discountReason,
                  enabled: editable,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: t('سبب الخصم', 'Discount reason'),
                    helperText: t(
                      'يُحفظ مع الموظف والطلب في سجل التدقيق.',
                      'Saved with the cashier and order in the audit log.',
                    ),
                  ),
                  onChanged: (_) {
                    setState(() => dirty = true);
                    scheduleAutosave();
                  },
                ),
                Align(
                  alignment: ar ? Alignment.centerLeft : Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: const ValueKey('cashier_apply_discount_action'),
                    onPressed: editable && cart.isNotEmpty
                        ? applyDiscountNow
                        : null,
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(t('تطبيق الخصم', 'Apply discount')),
                  ),
                ),
              ],
              FilledButton(
                key: const ValueKey('cashier_save_draft'),
                onPressed:
                    !busy &&
                        !bindingBusy &&
                        !checkoutBusy &&
                        !issued &&
                        active &&
                        appliedCouponCode == null &&
                        cart.isNotEmpty &&
                        (dirty ||
                            quote?['kind'] == 'cashier_preliminary_draft_v1')
                    ? save
                    : null,
                child: Text(
                  pending != null
                      ? t('إعادة محاولة نفس الحفظ', 'Retry the same save')
                      : quote?['kind'] == 'cashier_preliminary_draft_v1'
                      ? t(
                          'إعادة التحقق وحساب السعر',
                          'Recheck review and calculate price',
                        )
                      : t('حفظ المسودة', 'Save draft'),
                ),
              ),
              if (!dirty &&
                  quote != null &&
                  quote!['kind'] != 'cashier_preliminary_draft_v1' &&
                  !_cashierQuoteHasReviewedPrices(quote))
                Card(
                  color: const Color(0xfffff4db),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      t(
                        'الأسعار الظاهرة مؤقتة. اربط العميل وسيارته المصنفة، ثم احفظ المسودة لإعادة حساب سعر كل خدمة حسب الفئة. لا يمكن إصدار الخدمة قبل اعتماد سعر الفئة.',
                        'Prices are provisional. Bind the customer and classified vehicle, then save again to calculate every service by class. Service issuance stays blocked until the class rate is confirmed.',
                      ),
                    ),
                  ),
                ),
              if (!dirty &&
                  quote != null &&
                  _cashierQuoteHasReviewedPrices(quote)) ...[
                Text(
                  '${t('قبل الخصم والضريبة', 'Before discount and tax')}: ${money(quote!['subtotal_before_discount_exact'])} EGP',
                ),
                Text(
                  '${t('الخصم', 'Discount')}: ${money(quote!['invoice_discount_exact'])} EGP',
                ),
                Text(
                  '${t('الضريبة', 'Tax')}: ${money(quote!['tax_amount_exact'])} EGP',
                ),
                Text(
                  '${t('الإجمالي', 'Total')}: ${money(quote!['total'])} EGP',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: Color(0xff071a36),
                  ),
                ),
                Text(
                  t(
                    'عمولة الخدمة قبل الخصم مع استبعاد الضريبة؛ تقديرية ولا تستحق قبل تأكيد تنفيذ الخدمة.',
                    'Service commissions exclude tax and precede discounts; estimates are not earned until verified service completion.',
                  ),
                ),
              ],
              if (!dirty && quote != null && !issued && !checkoutBusy) ...[
                OutlinedButton.icon(
                  key: const ValueKey('cashier_optional_customer_binding'),
                  onPressed: !busy
                      ? () => setState(
                          () => showCustomerBinding = !showCustomerBinding,
                        )
                      : null,
                  icon: const Icon(Icons.person_search),
                  label: Text(
                    showCustomerBinding
                        ? t(
                            'إخفاء ربط العميل الاختياري',
                            'Hide optional customer binding',
                          )
                        : t('ربط عميل (اختياري)', 'Link customer (optional)'),
                  ),
                ),
                if (showCustomerBinding)
                  Padding(
                    key: customerBindingAnchor,
                    padding: EdgeInsets.zero,
                    child: CashierCustomerBinding(
                      key: ValueKey('binding-$draft-$version'),
                      gateway: widget.gateway,
                      branch: widget.branch,
                      draft: draft,
                      version: version,
                      onMutationBusy: (value) {
                        if (active) {
                          setState(() {
                            if (bindingBusy && !value) bindingRevision++;
                            bindingBusy = value;
                          });
                          if (!value) unawaited(refreshVehiclePrices());
                        }
                      },
                    ),
                  ),
                if (quote != null &&
                    (quote?['lines'] as List? ?? const []).any(
                      (line) => line is Map && line['item_type'] == 'service',
                    ))
                  CashierFleetDraftBinding(
                    key: ValueKey('fleet-binding-$draft-$version'),
                    call: widget.gateway.call,
                    branch: widget.branch,
                    draft: draft,
                    draftVersion: version,
                    serviceIds: {
                      for (final line in quote?['lines'] as List? ?? const [])
                        if (line is Map && line['item_type'] == 'service')
                          '${line['item_id']}',
                    },
                    onContractQuoteReady: (contractQuote) {
                      if (!active || !mounted) return;
                      setState(() {
                        quote = Map<String, dynamic>.from(contractQuote);
                        dirty = false;
                        error = null;
                        catalogNotice = null;
                        saveNotice = t(
                          'أُعيد احتساب أسعار العقد من الخادم. لا يوجد تحصيل مسجل.',
                          'Contract prices were recalculated by the server. No payment was recorded.',
                        );
                      });
                    },
                    enabled:
                        active &&
                        !busy &&
                        !pinSessionReauthRequired &&
                        !bindingBusy &&
                        !checkoutBusy &&
                        !issued &&
                        !dirty,
                  ),
              ],
            ],
          ),
    bottomNavigationBar: invalid || !widget.gateway.current
        ? null
        : cashierNavigation(),
  );
}

