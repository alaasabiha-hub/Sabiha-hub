// Operational customer/car selection only; never verifies identity or spends loyalty.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cashier_invoice_draft.dart' show CashierCartGateway;
import 'workflow.dart' show newOrderRequestId;

class CashierCustomerBinding extends StatefulWidget {
  const CashierCustomerBinding({
    super.key,
    required this.gateway,
    required this.branch,
    required this.draft,
    required this.version,
    required this.onMutationBusy,
  });
  final CashierCartGateway gateway;
  final String branch, draft;
  final int version;
  final ValueChanged<bool> onMutationBusy;
  @override
  State<CashierCustomerBinding> createState() => _CashierCustomerBindingState();
}

class _CashierCustomerBindingState extends State<CashierCustomerBinding> {
  final phone = TextEditingController();
  int epoch = 0, bindingVersion = 0;
  bool busy = true, loaded = false;
  bool noMatch = false;
  String? error, state;
  List<Map<String, dynamic>> candidates = [];
  Map<String, dynamic>? selected, pending, snapshot;
  Map<String, dynamic>? pendingIntake, createdProfile;
  bool get active => mounted && widget.gateway.current;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    epoch++;
    phone.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final generation = ++epoch;
    try {
      final result = await widget.gateway.call('get_cashier_draft_subject', {
        'p_branch': widget.branch,
        'p_draft': widget.draft,
      });
      if (!active || generation != epoch) return;
      bindingVersion = result['binding_version'] as int;
      state = result['state'] as String;
      if (result['subject'] is Map) {
        snapshot = Map<String, dynamic>.from(result['subject'] as Map);
        final car = Map<String, dynamic>.from(snapshot!['car'] as Map);
        selected = {
          'kind': snapshot!['kind'],
          'id': snapshot!['id'],
          'car_id': car['id'],
        };
      }
      loaded = true;
    } catch (_) {
      if (active && generation == epoch) {
        error = t(
          'تعذر قراءة ربط العميل والسيارة.',
          'Unable to read the customer and car selection.',
        );
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> search() async {
    if (!active || busy || pending != null || !loaded) return;
    final generation = ++epoch;
    setState(() {
      busy = true;
      error = null;
      noMatch = false;
      candidates = [];
      selected = null;
    });
    try {
      final result = await widget.gateway.call('find_cashier_customers', {
        'p_branch': widget.branch,
        'p_phone': phone.text.trim(),
      });
      if (!active || generation != epoch) return;
      if (result['automatic_account_link'] != false ||
          result['loyalty_redemption_authorized'] != false) {
        throw StateError('Unverified selection scope');
      }
      candidates = List<Map<String, dynamic>>.from(
        result['candidates'] as List,
      );
      if (candidates.isEmpty) {
        noMatch = true;
        error = t(
          'لا يوجد ملف مطابق لهذا الرقم.',
          'No matching customer profile was found.',
        );
      }
    } catch (_) {
      if (active && generation == epoch) {
        error = t(
          'تعذر البحث. أدخل رقم هاتف مصريًا كاملًا وتحقق من الصلاحيات.',
          'Search unavailable. Enter a complete Egyptian phone and check permissions.',
        );
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> createCustomerProfile() async {
    if (!active || busy || !loaded) return;
    Map<String, dynamic>? command = pendingIntake;
    if (command == null) {
      final input = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => _CashierCustomerIntakeDialog(
          ar: ar,
          initialPhone: phone.text.trim(),
        ),
      );
      if (input == null || !active) return;
      command = {
        'p_request': newOrderRequestId(),
        'p_branch': widget.branch,
        'p_name': input['name'],
        'p_phone': input['phone'],
        'p_country': 'EG',
        'p_consent': input['consent'],
      };
      pendingIntake = Map<String, dynamic>.from(command);
    }

    final generation = ++epoch;
    widget.onMutationBusy(true);
    setState(() {
      busy = true;
      noMatch = false;
      error = null;
    });
    var refreshAfterSave = false;
    try {
      final result = await widget.gateway.call(
        'register_cashier_customer_profile',
        Map<String, dynamic>.from(command),
      );
      if (!active || generation != epoch) return;
      if (result['status'] != 'created_unverified' ||
          result['identity_verified'] != false ||
          result['automatic_account_link'] != false ||
          result['loyalty_accrual_authorized'] != false ||
          result['loyalty_redemption_authorized'] != false ||
          result['vehicle_created'] != false ||
          result['auth_user_created'] != false) {
        throw StateError('Unexpected customer intake receipt.');
      }
      createdProfile = Map<String, dynamic>.from(result);
      pendingIntake = null;
      phone.text = '${command['p_phone']}';
      refreshAfterSave = true;
    } catch (e) {
      if (active && generation == epoch) {
        if (e is PostgrestException) pendingIntake = null;
        error = e is PostgrestException
            ? t(
                'تعذر إنشاء الملف أو يوجد رقم يحتاج مراجعة المالك. ابحث مجددًا وتحقق من البيانات.',
                'Profile creation failed or this number needs owner review. Search again and check the details.',
              )
            : t(
                'تعذر تأكيد الحفظ. أعد المحاولة بنفس الطلب لتجنب إنشاء ملف مكرر.',
                'Could not confirm the save. Retry the same request to avoid a duplicate profile.',
              );
      }
    } finally {
      if (active) {
        setState(() => busy = false);
        widget.onMutationBusy(pendingIntake != null);
      }
    }
    if (refreshAfterSave && active) await search();
  }

  Future<void> bind() async {
    if (!active || busy || !loaded || (selected == null && pending == null)) {
      return;
    }
    final generation = ++epoch;
    pending ??= {
      'p_request': newOrderRequestId(),
      'p_branch': widget.branch,
      'p_draft': widget.draft,
      'p_expected_draft_version': widget.version,
      'p_expected_binding_version': bindingVersion,
      'p_kind': selected!['kind'],
      'p_subject': selected!['id'],
      'p_car': selected!['car_id'],
    };
    widget.onMutationBusy(true);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.gateway.call(
        'bind_cashier_draft_subject',
        Map<String, dynamic>.from(pending!),
      );
      if (!active || generation != epoch) return;
      if (result['draft_id'] != widget.draft ||
          result['draft_version'] != widget.version ||
          result['binding_version'] != bindingVersion + 1 ||
          result['can_issue'] != false) {
        throw StateError('Unverified binding receipt');
      }
      snapshot = Map<String, dynamic>.from(result['subject'] as Map);
      bindingVersion = result['binding_version'] as int;
      state = 'bound';
      pending = null;
    } catch (e) {
      if (active && generation == epoch) {
        error = t(
          'تعذر تأكيد الربط. لا توجد فاتورة أو عملية خصم نقاط.',
          'Selection could not be confirmed. No invoice or loyalty debit occurred.',
        );
        if (e is PostgrestException) {
          pending = null;
          loaded = false;
        }
      }
    } finally {
      if (active && generation == epoch) {
        setState(() => busy = false);
        // An unknown ACK keeps the parent cart frozen until exact replay resolves it.
        widget.onMutationBusy(pending != null);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'العميل والسيارة لهذه المسودة',
              'Customer and car for this draft',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'اختيار ملف العميل لا يثبت الهوية ولا يسمح باستبدال نقاط الولاء.',
              'Selecting a customer does not verify identity or authorize loyalty redemption.',
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null) Text(error!),
          if (createdProfile != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  t(
                    'تم إنشاء ملف استقبال غير موثق (${createdProfile!['phone_masked']}). لم يُنشأ حساب دخول أو سيارة، ولم تُفعّل نقاط الولاء. إنشاء الملف لا يربطه بهذه الفاتورة.',
                    'Created an unverified service-contact profile (${createdProfile!['phone_masked']}). No login or vehicle was created and loyalty remains off. Creating the profile does not bind it to this invoice.',
                  ),
                ),
              ),
            ),
          if (!loaded && !busy)
            OutlinedButton(
              onPressed: () => setState(() {
                busy = true;
                unawaited(load());
              }),
              child: Text(t('إعادة قراءة الربط', 'Reload selection')),
            ),
          if (snapshot != null)
            Text(
              '${snapshot!['name']} — ${(snapshot!['car'] as Map)['plate_number']}',
            ),
          if (state == 'bound')
            Text(
              t(
                'العميل والسيارة مرتبطان بالنسخة المحفوظة.',
                'Customer and car are bound to this saved version.',
              ),
            ),
          if (state == 'stale')
            Text(
              t(
                'تغيرت بنود المسودة؛ أكد العميل والسيارة من جديد.',
                'Draft items changed; confirm the customer and car again.',
              ),
            ),
          TextField(
            controller: phone,
            enabled: !busy && loaded && pending == null,
            keyboardType: TextInputType.phone,
            onChanged: (_) => setState(() {
              selected = null;
              candidates = [];
              noMatch = false;
              createdProfile = null;
            }),
            decoration: InputDecoration(
              labelText: t('رقم هاتف العميل', 'Customer phone'),
            ),
          ),
          OutlinedButton(
            onPressed: !busy && loaded && pending == null ? search : null,
            child: Text(t('البحث عن العميل', 'Find customer')),
          ),
          if (noMatch || pendingIntake != null)
            OutlinedButton.icon(
              onPressed: !busy && loaded ? createCustomerProfile : null,
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: Text(
                pendingIntake == null
                    ? t(
                        'إضافة ملف عميل بعد الموافقة',
                        'Create customer profile with consent',
                      )
                    : t(
                        'إعادة محاولة إنشاء الملف',
                        'Retry customer profile creation',
                      ),
              ),
            ),
          for (final customer in candidates) ...[
            Text(
              '${customer['name']} — ${customer['kind'] == 'app_customer' ? t('حساب التطبيق', 'App account') : t('ملف بدون تطبيق', 'Offline profile')}',
            ),
            if ((customer['cars'] as List? ?? const []).isEmpty)
              Text(
                t(
                  'لا توجد سيارة مسجلة لهذا الملف؛ لا يمكن ربطه بهذه المسودة حتى اختيار سيارة حقيقية مسجلة.',
                  'This profile has no registered vehicle. It cannot be bound to this draft until an actual vehicle is registered.',
                ),
              ),
            for (final car in List<Map<String, dynamic>>.from(
              customer['cars'] as List,
            ))
              OutlinedButton(
                onPressed: !busy && pending == null
                    ? () => setState(
                        () => selected = {
                          'kind': customer['kind'],
                          'id': customer['id'],
                          'car_id': car['id'],
                        },
                      )
                    : null,
                child: Text(
                  '${car['plate_number']} — ${car['brand'] ?? ''} ${car['model'] ?? ''}${selected?['id'] == customer['id'] && selected?['car_id'] == car['id'] ? ' ✓' : ''}',
                ),
              ),
          ],
          FilledButton(
            onPressed: !busy && loaded && (selected != null || pending != null)
                ? bind
                : null,
            child: Text(
              pending != null
                  ? t(
                      'إعادة نفس طلب ربط العميل',
                      'Retry the same customer selection',
                    )
                  : t('تأكيد العميل والسيارة', 'Confirm customer and car'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _CashierCustomerIntakeDialog extends StatefulWidget {
  const _CashierCustomerIntakeDialog({
    required this.ar,
    required this.initialPhone,
  });
  final bool ar;
  final String initialPhone;

  @override
  State<_CashierCustomerIntakeDialog> createState() =>
      _CashierCustomerIntakeDialogState();
}

class _CashierCustomerIntakeDialogState
    extends State<_CashierCustomerIntakeDialog> {
  late final TextEditingController name = TextEditingController();
  late final TextEditingController phone = TextEditingController(
    text: widget.initialPhone,
  );
  bool consent = false;
  String? error;
  bool get ar => widget.ar;
  String t(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    super.dispose();
  }

  void submit() {
    final fullName = name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (fullName.length < 2 ||
        fullName.length > 120 ||
        phone.text.trim().isEmpty) {
      setState(
        () => error = t(
          'أدخل الاسم ورقم الهاتف كاملًا.',
          'Enter the customer name and complete phone number.',
        ),
      );
      return;
    }
    if (!consent) {
      setState(
        () => error = t(
          'يجب أن يوافق العميل على تسجيل بيانات التواصل لهذا الغرض.',
          'The customer must agree to this limited contact record.',
        ),
      );
      return;
    }
    final language = ar ? 'ar' : 'en';
    Navigator.of(context).pop({
      'name': fullName,
      'phone': phone.text.trim(),
      'consent': {
        'accepted': true,
        'version': 'cashier-contact-v1',
        'language': language,
        'text': ar
            ? 'أوافق على تسجيل اسمي ورقم هاتفي للتواصل بشأن استقبال الخدمة والفاتورة فقط. لا يشمل ذلك التسويق أو ربط حساب التطبيق أو استخدام نقاط الولاء.'
            : 'I agree to record my name and phone number only for service reception and receipt follow-up. This does not authorize marketing, app account linking, or loyalty use.',
      },
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('ملف عميل جديد', 'New customer profile')),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: t('اسم العميل', 'Customer name'),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: t('رقم الهاتف', 'Phone number'),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              t(
                'الغرض: استقبال الخدمة ومتابعة الإيصال فقط. لا تسويق، ولا إنشاء حساب دخول، ولا ربط تلقائي، ولا كسب أو استبدال نقاط قبل التحقق.',
                'Purpose: service reception and receipt follow-up only. No marketing, login account, automatic account link, or loyalty earning/redemption before verification.',
              ),
            ),
            CheckboxListTile(
              value: consent,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (value) => setState(() {
                consent = value == true;
                error = null;
              }),
              title: Text(
                t(
                  'أؤكد أن العميل اطّلع على الغرض أعلاه ووافق عليه.',
                  'I confirm the customer saw the notice above and agreed.',
                ),
              ),
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(t('إلغاء', 'Cancel')),
      ),
      FilledButton(
        onPressed: submit,
        child: Text(t('حفظ الملف', 'Save profile')),
      ),
    ],
  );
}
