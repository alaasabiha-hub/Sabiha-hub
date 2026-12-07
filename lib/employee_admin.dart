import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef EmployeeMap = Map<String, dynamic>;

String cashierTerminalOwnerApprovalFailureMessage({
  required bool arabic,
  required Object error,
}) {
  String t(String a, String e) => arabic ? a : e;
  final message = error.toString().toLowerCase();
  if (message.contains('invalid refresh token') ||
      message.contains('refresh_token_not_found') ||
      message.contains('invalid_grant')) {
    return t(
      'انتهت جلسة المالك أو لم تعد صالحة. سجّل دخول المالك إلى QA من جديد، ثم أعد إصدار رمز الربط. لم يتم تجاوز التحقق.',
      'The owner session expired or is invalid. Sign in to QA again, then issue a new pairing code. Authentication was not bypassed.',
    );
  }
  if (message.contains('owner session expired') ||
      message.contains('owner sign-in required')) {
    return t(
      'انتهت جلسة المالك. سجّل الدخول إلى QA من جديد ثم أعد المحاولة.',
      'The owner session expired. Sign in to QA again, then retry.',
    );
  }
  return t(
    'تعذر إصدار رمز اعتماد الجهاز. تحقّق من جلسة المالك واتصال QA، ثم أعد المحاولة.',
    'Could not issue a device approval code. Check the owner session and QA connection, then retry.',
  );
}

abstract class EmployeeAdminGateway {
  Future<EmployeeMap> action(String action, EmployeeMap data);
  Future<String> uploadAvatar(String userId, Uint8List bytes, String extension);
}

class SupabaseEmployeeAdminGateway implements EmployeeAdminGateway {
  SupabaseEmployeeAdminGateway(this.client);
  final SupabaseClient client;

  @override
  Future<EmployeeMap> action(String action, EmployeeMap data) async {
    final pinAction = action.startsWith('pin_');
    final terminalAction = action.startsWith('terminal_');
    final result = await client.functions.invoke(
      pinAction
          ? 'cashier-pin'
          : terminalAction
          ? 'cashier-terminal'
          : 'staff-admin',
      body: {
        'action': pinAction
            ? action.substring(4)
            : terminalAction
            ? action.substring('terminal_'.length)
            : action,
        'data': data,
      },
    );
    if (result.status < 200 || result.status >= 300) {
      final body = result.data;
      final message = body is Map ? body['error'] : null;
      throw StateError(
        message?.toString() ?? 'Staff request failed (${result.status})',
      );
    }
    if (result.data is! Map) throw StateError('Invalid staff response');
    return Map<String, dynamic>.from(result.data as Map);
  }

  @override
  Future<String> uploadAvatar(
    String userId,
    Uint8List bytes,
    String extension,
  ) async {
    final safeExtension = extension.toLowerCase();
    if (!const {'jpg', 'jpeg', 'png', 'webp'}.contains(safeExtension)) {
      throw StateError('Choose a JPG, PNG, or WebP image.');
    }
    if (bytes.isEmpty || bytes.length > 3 * 1024 * 1024) {
      throw StateError('The image must be smaller than 3 MB.');
    }
    final id = client.auth.currentUser?.id;
    if (id == null) throw StateError('Please sign in again.');
    final uuid = _uuid();
    final path = '$userId/$uuid.$safeExtension';
    final mime = switch (safeExtension) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      _ => 'image/webp',
    };
    await client.storage
        .from('staff-profile-avatars')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mime, upsert: false),
        );
    return path;
  }

  String _uuid() {
    final random = Random.secure();
    final value = List<int>.generate(16, (_) => random.nextInt(256));
    value[6] = (value[6] & 15) | 64;
    value[8] = (value[8] & 63) | 128;
    final hex = value.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

const employeePermissionKeys = <String>[
  'booking_management',
  'cashier',
  'cancel',
  'financial_reports',
  'inventory',
  'invoice_discount',
  'loyalty_redemption_approval',
  'manage_expenses',
  'manager_discount_approval',
  'refunds',
  'service_quality_override',
  'vip_reception',
];

class EmployeeAdminScreen extends StatefulWidget {
  const EmployeeAdminScreen({super.key, required this.client, this.gateway});
  final SupabaseClient client;
  final EmployeeAdminGateway? gateway;

  @override
  State<EmployeeAdminScreen> createState() => _EmployeeAdminScreenState();
}

class _EmployeeAdminScreenState extends State<EmployeeAdminScreen> {
  late final EmployeeAdminGateway api =
      widget.gateway ?? SupabaseEmployeeAdminGateway(widget.client);
  List<EmployeeMap> employees = [], operationalWorkers = [], branches = [];
  List<EmployeeMap> workerPins = [];
  List<EmployeeMap> terminals = [];
  bool loading = true, busy = false;
  String filter = '';
  String? error, notice;

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String arabic, String english) => ar ? arabic : english;

  Future<void> _enrollOwnerAuthenticator() async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    String? pendingFactorId;
    try {
      final factors = await widget.client.auth.mfa.listFactors();
      if (factors.all.any((factor) => factor.status == FactorStatus.verified)) {
        setState(
          () => notice = t(
            'عامل المصادقة موجود بالفعل. تظل المصادقة الإضافية اختيارية ولا تلزم لإدارة الأجهزة أو PIN.',
            'An authenticator is already enrolled. Additional MFA remains optional and is not required to manage terminals or PINs.',
          ),
        );
        return;
      }
      final enrollment = await widget.client.auth.mfa.enroll(
        factorType: FactorType.totp,
        issuer: 'Sabiha Hub',
        friendlyName: 'Sabiha Hub owner',
      );
      pendingFactorId = enrollment.id;
      final totp = enrollment.totp;
      if (totp == null) {
        throw StateError('Authenticator setup was not returned.');
      }
      if (!mounted) return;
      final qrData = totp.qrCode;
      final svg = qrData.startsWith('data:image/svg+xml;utf-8,')
          ? Uri.decodeComponent(
              qrData.substring('data:image/svg+xml;utf-8,'.length),
            )
          : qrData;
      final challenge = await widget.client.auth.mfa.challenge(
        factorId: enrollment.id,
      );
      if (!mounted) return;
      final code = TextEditingController();
      final entered = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(t('تفعيل تحقق المالك', 'Enable owner verification')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t(
                    'امسح الرمز بتطبيق مصادقة تملكه، ثم أدخل الرمز الحالي. احتفظ بالمفتاح سريًا.',
                    'Scan with an authenticator app you control, then enter its current code. Keep the setup key private.',
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                SizedBox.square(
                  dimension: 190,
                  child: SvgPicture.string(svg, fit: BoxFit.contain),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  totp.secret,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: code,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: t('رمز تطبيق المصادقة', 'Authenticator code'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, code.text.trim()),
              child: Text(t('تأكيد التفعيل', 'Verify setup')),
            ),
          ],
        ),
      );
      code.dispose();
      if (entered == null || entered.isEmpty) {
        await widget.client.auth.mfa.unenroll(enrollment.id);
        pendingFactorId = null;
        return;
      }
      await widget.client.auth.mfa.verify(
        factorId: enrollment.id,
        challengeId: challenge.id,
        code: entered,
      );
      pendingFactorId = null;
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      setState(
        () => notice = t(
          'تم إعداد المصادقة الإضافية اختياريًا. لا يمكن استرجاع PIN الحالي؛ أصدر رمزًا بديلًا عند فقده.',
          'Optional additional authentication was set up. Existing PIN values cannot be recovered; issue a replacement if one is lost.',
        ),
      );
    } catch (e) {
      if (pendingFactorId != null) {
        try {
          await widget.client.auth.mfa.unenroll(pendingFactorId);
        } catch (_) {
          // An unverified factor is harmless and can be removed in account security.
        }
      }
      if (mounted) setState(() => error = _friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final result = await api.action('list', {});
      EmployeeMap pinResult = {};
      try {
        pinResult = await api.action('pin_list', {});
      } catch (_) {
        // Keep the employee roster useful if PIN management is unavailable.
      }
      EmployeeMap terminalResult = {};
      try {
        terminalResult = await api.action('terminal_list', {});
      } catch (_) {
        // Keep the roster useful if terminal inventory is temporarily unavailable.
      }
      if (!mounted) return;
      setState(() {
        employees = _maps(result['staff']);
        operationalWorkers = _maps(result['operational_workers']);
        branches = _maps(result['branches']);
        workerPins = _maps((pinResult['result'] as Map?)?['pins']);
        terminals = _maps(terminalResult['terminals']);
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  List<EmployeeMap> _maps(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
      : <EmployeeMap>[];

  List<EmployeeMap> get visibleEmployees {
    final q = filter.trim().toLowerCase();
    if (q.isEmpty) return employees;
    return employees
        .where(
          (e) => [
            e['full_name'],
            e['email'],
            e['job_title'],
            e['role'],
          ].any((v) => '$v'.toLowerCase().contains(q)),
        )
        .toList();
  }

  List<EmployeeMap> get visibleOperationalWorkers {
    final q = filter.trim().toLowerCase();
    if (q.isEmpty) return operationalWorkers;
    return operationalWorkers
        .where(
          (worker) => [
            worker['full_name'],
            worker['job_title'],
            worker['phone'],
          ].any((value) => '$value'.toLowerCase().contains(q)),
        )
        .toList();
  }

  String _newRequestId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final h = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  String _roleLabel(String? role) => switch (role) {
    'manager' => t('مدير', 'Manager'),
    _ => t('موظف', 'Employee'),
  };

  String _permissionLabel(String key) => switch (key) {
    'booking_management' => t(
      'إدارة الحجوزات والمهام',
      'Manage bookings & work',
    ),
    'cashier' => t('الكاشير والبيع', 'Cashier & sales'),
    'cancel' => t('إلغاء الخدمات', 'Cancel services'),
    'financial_reports' => t('التقارير المالية', 'Financial reports'),
    'inventory' => t('المخزون', 'Inventory'),
    'invoice_discount' => t('خصومات الفواتير', 'Invoice discounts'),
    'loyalty_redemption_approval' => t(
      'اعتماد استبدال نقاط الولاء',
      'Approve loyalty point redemption',
    ),
    'manage_expenses' => t('إدارة المصروفات', 'Manage expenses'),
    'manager_discount_approval' => t(
      'اعتماد خصومات الكاشير',
      'Approve cashier discounts',
    ),
    'refunds' => t('المرتجعات', 'Refunds'),
    'service_quality_override' => t(
      'تجاوز خطوات جودة غير متعلقة بالسلامة',
      'Override non-safety quality steps',
    ),
    'vip_reception' => t('استقبال VIP', 'VIP reception'),
    _ => key,
  };

  String _friendlyError(Object error) {
    final message = error.toString().toLowerCase();
    if (message.contains('manager discount approval requires')) {
      return t(
        'لا يمكن إصدار PIN اعتماد الخصم لهذا العامل: يجب ربطه بحساب موظف نشط، ومنحه صلاحية اعتماد الخصومات، وإتاحة الفرع له من لوحة المالك.',
        'This worker cannot receive a discount-approval PIN. Link an active staff account, grant “Approve cashier discounts,” and allow access to this branch in Owner settings.',
      );
    }
    if (message.contains('loyalty approval requires')) {
      return t(
        'لا يمكن إصدار PIN اعتماد الولاء لهذا العامل: يجب ربطه بحساب مدير نشط، ومنحه صلاحية اعتماد الولاء، وإتاحة الفرع له من لوحة المالك.',
        'This worker cannot receive a loyalty-approval PIN. Link an active manager account, grant loyalty approval, and allow access to this branch in Owner settings.',
      );
    }
    if (message.contains('no pin capability selected')) {
      return t(
        'حدد صلاحية واحدة على الأقل لهذا PIN قبل الإصدار.',
        'Select at least one permission for this PIN before issuing it.',
      );
    }
    if (message.contains('unsupported pin permission fields')) {
      return t(
        'رفض الخادم مجموعة الصلاحيات أو حدود الخصم. تحقق من الخيارات والحدود، ثم أعد المحاولة.',
        'The server rejected the PIN permissions or discount limits. Review the selected options and limits, then retry.',
      );
    }
    if (message.contains('pin is already assigned')) {
      return t(
        'هذا PIN مستخدم بالفعل في الفرع. أعد المحاولة لإصدار رمز مختلف.',
        'This PIN is already in use in the branch. Retry to issue a different code.',
      );
    }
    if (message.contains('pin request could not be completed')) {
      return t(
        'تعذر تأكيد نتيجة إصدار PIN من QA. لم يُعرض رمز؛ افحص حالة PIN قبل إعادة الإصدار.',
        'QA could not confirm the PIN result. No code was shown; check PIN status before issuing a replacement.',
      );
    }
    if (message.contains('pending auth invitation already exists')) {
      return t(
        'توجد دعوة سابقة معلّقة ولم نرسل دعوة مكررة. راجع حسابات الموظفين أو أكمل الدعوة الموجودة قبل المحاولة مجددًا.',
        'A prior invitation is still pending; no duplicate was sent. Review employee accounts or complete the existing invitation before retrying.',
      );
    }
    if (message.contains('employee account already exists') ||
        message.contains('auth account already uses this email')) {
      return t(
        'هذا الحساب موجود بالفعل؛ لم تُرسل دعوة جديدة. راجع قائمة الموظفين قبل إعادة المحاولة.',
        'This account already exists; no new invitation was sent. Check Employee Management before retrying.',
      );
    }
    if (message.contains('phone_key') ||
        message.contains('database error saving new user')) {
      return t(
        'تعذر إنشاء الدعوة بسبب تعارض رقم الهاتف مع محفّز تسجيل العملاء. لم يُحفظ حساب جزئي. تم إصلاح المسار؛ تحقق من قائمة الموظفين قبل إعادة الإرسال.',
        'The invitation failed on the old customer-profile trigger. No partial account was retained. The invite path is fixed; check Employee Management before resending.',
      );
    }
    if (message.contains('already in use') ||
        message.contains('already registered') ||
        message.contains('duplicate key')) {
      return t('هذا البريد مسجل بالفعل.', 'This email is already registered.');
    }
    if (message.contains('email address not authorized')) {
      return t(
        'خدمة البريد التجريبية لا تسمح بإرسال الدعوة إلى هذا العنوان. استخدم بريدًا معتمدًا في QA أو تحقّق من SMTP.',
        'QA email delivery does not authorize this recipient. Use a QA-approved address or check SMTP.',
      );
    }
    if (message.contains('over_email_send_rate_limit') ||
        message.contains('rate limit') ||
        message.contains('too many')) {
      return t(
        'تم بلوغ حد رسائل البريد في بيئة QA. لم تُؤكد الدعوة؛ انتظر تجدد الحد أو تحقّق من SMTP.',
        'The QA email limit was reached. The invitation is not confirmed; wait for the limit to reset or check SMTP.',
      );
    }
    if (message.contains('invitation may still exist')) {
      return t(
        'لم يتأكد حفظ ملف الموظف وقد تكون الدعوة موجودة. افحص قائمة الموظفين في QA قبل إعادة المحاولة.',
        'The employee profile was not confirmed and the invitation may exist. Check the QA employee list before retrying.',
      );
    }
    if (message.contains('active owner') || message.contains('unauthorized')) {
      return t(
        'تحتاج هذه العملية إلى جلسة مالك نشطة في QA.',
        'This action requires an active QA Owner session.',
      );
    }
    if (message.contains('activate the qa worker profile')) {
      return t(
        'فعّل ملف العامل التجريبي من لوحة الموظفين أولًا، ثم أعد إصدار PIN.',
        'Activate the QA worker profile in Employee Management before issuing a PIN.',
      );
    }
    if (message.contains('choose an operational worker')) {
      return t(
        'تعذر تحديد ملف العامل. لم يصدر PIN؛ أغلق النافذة وافتحها من سجل المدير نفسه.',
        'The operational worker could not be identified. No PIN was issued; reopen the form from the manager row.',
      );
    }
    if (message.contains('pin must contain exactly six digits')) {
      return t(
        'يجب أن يتكون PIN من ستة أرقام بالضبط.',
        'The PIN must contain exactly six digits.',
      );
    }
    if (message.contains('choose supported employee permissions')) {
      return t(
        'رفض الخادم صلاحيات PIN أو حدود الخصم. لم يصدر الرمز؛ راجع صلاحية اعتماد الخصومات والحدين ثم أعد المحاولة.',
        'The server rejected the PIN permissions or discount limits. No code was issued; review discount approval and both limits, then retry.',
      );
    }
    if (message.contains('invalid_permissions')) {
      return t(
        'رفض الخادم صلاحيات PIN أو حدود الخصم. لم يصدر الرمز؛ راجع الصلاحيات والحدود ثم أعد المحاولة.',
        'The server rejected the PIN permissions or discount limits. No code was issued; review them and retry.',
      );
    }
    if (message.contains('invalid_worker_id')) {
      return t(
        'لم يتعرف الخادم على ملف العامل. لم يصدر PIN؛ أعد فتح الإعداد من سجل المدير.',
        'The server did not recognize this worker record. No PIN was issued; reopen PIN setup from the manager row.',
      );
    }
    if (message.contains('invalid_pin_length')) {
      return t(
        'يجب أن يتكون PIN من ستة أرقام بالضبط.',
        'The PIN must contain exactly six digits.',
      );
    }
    if (message.contains('server did not confirm both the saved pin')) {
      return t(
        'لم يؤكد الخادم حفظ الرمز وقيمته معًا؛ لم يُعرض PIN. تحقق من حالة الرمز قبل أي إعادة إصدار.',
        'The server did not confirm both the saved PIN and its value, so no code was shown. Check the PIN status before issuing another one.',
      );
    }
    if (message.contains('pin request could not be completed')) {
      return t(
        'تعذر إصدار PIN من خادم QA. لم يُعرض أو يُعتمد رمز جديد؛ أعد المحاولة بعد تحديث الصفحة، وإذا تكرر الخطأ راجع سجل الخدمة.',
        'The QA server could not issue a PIN. No new code was shown or confirmed; refresh and retry, then check the service log if it repeats.',
      );
    }
    if (message.contains('branch')) {
      return t(
        'اختر فرعًا نشطًا ثم أعد المحاولة.',
        'Choose an active branch and try again.',
      );
    }
    if (message.contains('sign in') ||
        message.contains('jwt') ||
        message.contains('401')) {
      return t(
        'انتهت جلسة الدخول. سجّل الدخول إلى QA ثم أعد المحاولة.',
        'Your session expired. Sign in to QA and try again.',
      );
    }
    return t(
      'لم يتأكد إكمال الدعوة. راجع قائمة الموظفين أولًا قبل إعادة المحاولة لتجنب دعوة مكررة؛ إذا لم يظهر الحساب، راجع سجل Auth وإعدادات التسليم في QA.',
      'The invitation could not be confirmed. Check Employee Management before retrying to avoid a duplicate; if no account appears, review QA Auth and delivery settings.',
    );
  }

  Future<void> _run(
    String action,
    EmployeeMap payload, {
    String? success,
  }) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final result = await api.action(action, payload);
      if (!mounted) return;
      final warning = result['warning']?.toString();
      setState(() {
        notice =
            warning ??
            success ??
            result['message']?.toString() ??
            t('تم حفظ التغييرات.', 'Changes saved.');
        busy = false;
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      debugPrint('staff-admin $action failed (${e.runtimeType})');
      setState(() {
        error = _friendlyError(e);
        busy = false;
      });
    }
  }

  Future<void> _edit([EmployeeMap? employee]) async {
    if (branches.isEmpty) {
      setState(
        () => error = t(
          'لا توجد فروع نشطة لإسناد الموظف إليها.',
          'No active branch is available for this employee.',
        ),
      );
      return;
    }
    final name = TextEditingController(
      text: employee?['full_name']?.toString() ?? '',
    );
    final email = TextEditingController(
      text: employee?['email']?.toString() ?? '',
    );
    final phone = TextEditingController(
      text: employee?['phone']?.toString() ?? '',
    );
    final title = TextEditingController(
      text: employee?['job_title']?.toString() ?? '',
    );
    final employment = employee?['employment'] is Map
        ? Map<String, dynamic>.from(employee!['employment'])
        : <String, dynamic>{};
    final oldPermissions = employee?['permissions'] is Map
        ? Map<String, dynamic>.from(employee!['permissions'])
        : <String, dynamic>{};
    final salary = TextEditingController(
      text: employment['salary']?.toString() ?? '0',
    );
    final commission = TextEditingController(
      text: employment['commission_percent']?.toString() ?? '0',
    );
    final initialBranches = _maps(employee?['branches'])
        .map((b) => b['branch_id'])
        .toSet();
    final selectedBranchIds = <String>{
      for (final id in initialBranches)
        if (id != null) id.toString(),
    };
    if (selectedBranchIds.isEmpty) {
      selectedBranchIds.add(branches.first['branch_id'].toString());
    }
    String role = employee?['role']?.toString() == 'manager'
        ? 'manager'
        : 'employee';
    final permissions = <String, bool>{
      for (final key in employeePermissionKeys)
        key: oldPermissions[key] == true,
    };
    bool attestEmail = false;
    bool submitting = false;
    String? validationError;
    Uint8List? imageBytes;
    String imageExtension = 'png';
    bool imageBusy = false;
    String? imageError;

    Future<dynamic>? dialogRouteCompleted;
    final saved = await showDialog<EmployeeMap>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        dialogRouteCompleted = ModalRoute.of(dialogContext)?.completed;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> pickImage() async {
              try {
                final picked = await FilePicker.pickFiles(type: FileType.image);
                if (!context.mounted || picked.isEmpty) return;
                final file = picked.first;
                final ext = (file.extension ?? '').toLowerCase();
                final size = await file.length();
                if (!const {'jpg', 'jpeg', 'png', 'webp'}.contains(ext) ||
                    size == null ||
                    size == 0 ||
                    size > 3 * 1024 * 1024) {
                  setDialogState(
                    () => imageError = t(
                      'اختر صورة JPG أو PNG أو WebP حتى 3 ميجابايت.',
                      'Choose a JPG, PNG, or WebP image up to 3 MB.',
                    ),
                  );
                  return;
                }
                final bytes = await file.readAsBytes();
                if (!context.mounted) return;
                setDialogState(() {
                  imageBytes = bytes;
                  imageExtension = ext;
                  imageError = null;
                });
              } catch (_) {
                if (!context.mounted) return;
                setDialogState(
                  () => imageError = t(
                    'تعذر قراءة الصورة. جرّب ملفًا آخر.',
                    'Could not read the image. Try another file.',
                  ),
                );
              }
            }

            return AlertDialog(
              title: Text(
                employee == null
                    ? t('إضافة موظف جديد', 'Add employee')
                    : t('تعديل الموظف', 'Edit employee'),
              ),
              content: SizedBox(
                width: 580,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (validationError != null)
                      Container(
                        key: const Key('employee-validation-error'),
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          validationError!,
                          style: TextStyle(color: Colors.red.shade900),
                        ),
                      ),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextField(
                              key: const Key('employee-name'),
                              controller: name,
                              decoration: InputDecoration(
                                labelText: t('الاسم الكامل', 'Full name'),
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('employee-email'),
                              controller: email,
                              keyboardType: TextInputType.emailAddress,
                              decoration: InputDecoration(
                                labelText: t(
                                  'البريد الإلكتروني',
                                  'Email address',
                                ),
                              ),
                            ),
                            if (employee != null)
                              CheckboxListTile(
                                key: const Key('employee-email-attestation'),
                                contentPadding: EdgeInsets.zero,
                                value: attestEmail,
                                onChanged: (v) => setDialogState(
                                  () => attestEmail = v ?? false,
                                ),
                                title: Text(
                                  t(
                                    'تحققت من وصول الموظف إلى البريد الجديد',
                                    'I verified the employee can access the new email',
                                  ),
                                ),
                                subtitle: Text(
                                  t(
                                    'تغيير Auth إداري مباشر؛ لا يُرسل تحقق تلقائي من Supabase.',
                                    'This is a direct Auth admin update; Supabase does not send a confirmation automatically.',
                                  ),
                                ),
                              ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('employee-phone'),
                              controller: phone,
                              keyboardType: TextInputType.phone,
                              decoration: InputDecoration(
                                labelText: t('رقم الهاتف', 'Phone number'),
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('employee-job-title'),
                              controller: title,
                              decoration: InputDecoration(
                                labelText: t('الوظيفة / المسمى', 'Job title'),
                              ),
                            ),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                              initialValue: role,
                              decoration: InputDecoration(
                                labelText: t('الدور', 'Role'),
                              ),
                              items: [
                                DropdownMenuItem(
                                  value: 'employee',
                                  child: Text(t('موظف', 'Employee')),
                                ),
                                DropdownMenuItem(
                                  value: 'manager',
                                  child: Text(
                                    t(
                                      'مدير — وصول أوسع',
                                      'Manager — broader access',
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: (v) => setDialogState(() {
                                role = v ?? 'employee';
                                if (role != 'manager') {
                                  permissions['service_quality_override'] =
                                      false;
                                }
                              }),
                            ),
                            if (role == 'manager')
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  t(
                                    'الدور وحده لا يمنح التقارير أو المصروفات أو الخصم أو الاسترداد أو الإلغاء؛ فعّل كل صلاحية بشكل مستقل.',
                                    'The role alone grants no reports, expenses, discounts, refunds, or cancellations; enable each permission separately.',
                                  ),
                                  style: const TextStyle(
                                    color: Colors.deepOrange,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 10),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                t('الفروع المسموح بها', 'Authorized branches'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              children: [
                                for (final branch in branches)
                                  FilterChip(
                                    label: Text(
                                      '${branch[ar ? 'name_ar' : 'name_en'] ?? branch['name_ar']}',
                                    ),
                                    selected: selectedBranchIds.contains(
                                      branch['branch_id']?.toString(),
                                    ),
                                    onSelected: (selected) =>
                                        setDialogState(() {
                                          final id = branch['branch_id']
                                              .toString();
                                          if (selected) {
                                            selectedBranchIds.add(id);
                                          } else if (selectedBranchIds.length >
                                              1) {
                                            selectedBranchIds.remove(id);
                                          }
                                        }),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const Key('employee-salary'),
                                    controller: salary,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText: t(
                                        'الراتب الأساسي EGP',
                                        'Base salary EGP',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    key: const Key('employee-commission'),
                                    controller: commission,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText: t('العمولة %', 'Commission %'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                t(
                                  'الصلاحيات الفعلية المدعومة من الخادم',
                                  'Server-enforced permissions',
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            for (final key in employeePermissionKeys)
                              if (key != 'service_quality_override' ||
                                  role == 'manager')
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: permissions[key] == true,
                                  title: Text(_permissionLabel(key)),
                                  subtitle: key == 'service_quality_override'
                                      ? Text(
                                          t(
                                            'للمالك أو المدير المخول فقط؛ لا يتجاوز خطوات السلامة، والسبب وهوية المعتمد يُسجلان في سجل التدقيق.',
                                            'Owner or explicitly authorized manager only. Safety steps cannot be overridden; the reason and approver are audited.',
                                          ),
                                        )
                                      : key == 'manager_discount_approval'
                                      ? Text(
                                          t(
                                            'صلاحية مستقلة؛ لا تمنح التقارير أو المصروفات أو إدارة الموظفين. يلزم PIN منفصل.',
                                            'Separate capability. It grants no reports, expenses, or staff administration; a PIN must also be configured.',
                                          ),
                                        )
                                      : key == 'booking_management'
                                      ? Text(
                                          t(
                                            'تمنح إدارة حجوزات ومهام الفروع المصرح بها فقط؛ لا تفتح المالية أو التقارير.',
                                            'Grants booking and work management only within authorized branches; it does not open finance or reports.',
                                          ),
                                        )
                                      : null,
                                  onChanged: (v) => setDialogState(
                                    () => permissions[key] = v,
                                  ),
                                ),
                            OutlinedButton.icon(
                              onPressed: imageBusy
                                  ? null
                                  : () async {
                                      setDialogState(() => imageBusy = true);
                                      await pickImage();
                                      if (context.mounted) {
                                        setDialogState(() => imageBusy = false);
                                      }
                                    },
                              icon: const Icon(
                                Icons.photo_camera_back_outlined,
                              ),
                              label: Text(
                                imageBytes == null
                                    ? t(
                                        'اختيار صورة شخصية (اختياري)',
                                        'Choose profile photo (optional)',
                                      )
                                    : t('تم اختيار الصورة', 'Photo selected'),
                              ),
                            ),
                            if (imageBytes != null)
                              const Text('JPG, PNG, WebP · ≤ 3 MB'),
                            if (imageError != null)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: Text(
                                  imageError!,
                                  style: const TextStyle(color: Colors.red),
                                ),
                              ),
                            if (employee == null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  t(
                                    'سيُرسل رابط دعوة إلى البريد؛ لا تضف كلمة مرور هنا.',
                                    'An invitation link will be sent. No password is entered here.',
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: imageBusy || submitting
                      ? null
                      : () => Navigator.pop(dialogContext),
                  child: Text(t('إلغاء', 'Cancel')),
                ),
                FilledButton(
                  onPressed: imageBusy || submitting
                      ? null
                      : () {
                          final s = num.tryParse(salary.text.trim()),
                              c = num.tryParse(commission.text.trim());
                          final normalizedEmail = email.text
                              .trim()
                              .toLowerCase();
                          final existingEmail = employees.any((row) {
                            if (employee != null &&
                                row['user_id'] == employee['user_id']) {
                              return false;
                            }
                            return '${row['email']}'.trim().toLowerCase() ==
                                normalizedEmail;
                          });
                          String? invalidMessage;
                          if (name.text.trim().length < 2) {
                            invalidMessage = t(
                              'أدخل الاسم الكامل (حرفان على الأقل).',
                              'Enter a full name with at least 2 characters.',
                            );
                          } else if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                              .hasMatch(normalizedEmail)) {
                            invalidMessage = t(
                              'أدخل بريدًا إلكترونيًا صحيحًا.',
                              'Enter a valid email address.',
                            );
                          } else if (existingEmail) {
                            invalidMessage = t(
                              'هذا البريد مسجل لموظف آخر.',
                              'This email is already assigned to another employee.',
                            );
                          } else if (title.text.trim().isEmpty) {
                            invalidMessage = t(
                              'أدخل الوظيفة أو المسمى الوظيفي.',
                              'Enter the employee job title.',
                            );
                          } else if (selectedBranchIds.isEmpty) {
                            invalidMessage = t(
                              'اختر فرعًا نشطًا واحدًا على الأقل.',
                              'Choose at least one active branch.',
                            );
                          } else if (s == null || s < 0) {
                            invalidMessage = t(
                              'أدخل راتبًا صحيحًا يساوي صفرًا أو أكثر.',
                              'Enter a valid salary of zero or more.',
                            );
                          } else if (c == null || c < 0 || c > 100) {
                            invalidMessage = t(
                              'أدخل نسبة عمولة بين 0 و100.',
                              'Enter a commission rate between 0 and 100.',
                            );
                          } else if (employee != null &&
                              normalizedEmail !=
                                  '${employee['email']}'.trim().toLowerCase() &&
                              !attestEmail) {
                            invalidMessage = t(
                              'أكد أولًا أن الموظف يستطيع الوصول إلى البريد الجديد.',
                              'Confirm that the employee can access the new email.',
                            );
                          }
                          if (invalidMessage != null) {
                            setDialogState(
                              () => validationError = invalidMessage,
                            );
                            return;
                          }
                          setDialogState(() {
                            validationError = null;
                            submitting = true;
                          });
                          Navigator.pop(dialogContext, {
                            'full_name': name.text.trim(),
                            'email': email.text.trim(),
                            'phone': phone.text.trim(),
                            'job_title': title.text.trim(),
                            'role': role,
                            'permissions': {
                              for (final entry in permissions.entries)
                                entry.key:
                                    entry.key == 'service_quality_override'
                                    ? role == 'manager' && entry.value
                                    : entry.value,
                            },
                            'branch_ids': selectedBranchIds.toList(),
                            'salary': s,
                            'commission_percent': c,
                            'starts_on': DateTime.now()
                                .toIso8601String()
                                .substring(0, 10),
                            'verified_new_email': attestEmail,
                            'user_id': employee?['user_id'],
                            '_avatar_bytes': imageBytes,
                            '_avatar_extension': imageExtension,
                          });
                        },
                  child: submitting
                      ? SizedBox(
                          key: const Key('employee-submit-progress'),
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        )
                      : Text(
                          employee == null
                              ? t('إرسال الدعوة', 'Send invite')
                              : t('حفظ التعديلات', 'Save changes'),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
    // showDialog completes when pop starts. Wait until the reverse animation
    // removes the route before disposing controllers still attached to fields.
    await dialogRouteCompleted;
    name.dispose();
    email.dispose();
    phone.dispose();
    title.dispose();
    salary.dispose();
    commission.dispose();
    if (saved == null || !mounted) return;
    final payload = Map<String, dynamic>.from(saved)
      ..remove('_avatar_bytes')
      ..remove('_avatar_extension');
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    final wasNew = employee == null;
    var inviteCreated = false;
    try {
      final result = await api.action(wasNew ? 'invite' : 'update', payload);
      inviteCreated = wasNew;
      final avatarBytes = saved['_avatar_bytes'] as Uint8List?;
      if (avatarBytes != null) {
        final id = wasNew
            ? ((result['result'] as Map)['user_id'] as String)
            : employee['user_id'] as String;
        final path = await api.uploadAvatar(
          id,
          avatarBytes,
          saved['_avatar_extension'] as String,
        );
        await api.action('update', {
          ...payload,
          'user_id': id,
          'avatar_path': path,
          'email': employee?['email'] ?? saved['email'],
          'verified_new_email': false,
        });
      }
      if (!mounted) return;
      setState(() {
        notice =
            result['warning']?.toString() ??
            result['message']?.toString() ??
            (wasNew
                ? t(
                    'أُرسلت الدعوة. سيظهر الحساب بعد تأكيد البريد.',
                    'Invitation sent. The account appears after email confirmation.',
                  )
                : t('تم حفظ بيانات الموظف.', 'Employee details saved.'));
        busy = false;
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      if (inviteCreated) await _load();
      if (!mounted) return;
      debugPrint('staff-admin invite/update failed (${e.runtimeType})');
      setState(() {
        error = inviteCreated
            ? t(
                'أُرسلت الدعوة وأُنشئ الموظف، لكن تعذر حفظ الصورة. لا تعِد إرسال الدعوة؛ افتح تعديل الموظف لإضافة الصورة.',
                'The invitation was sent and the employee was created, but the photo could not be saved. Do not resend the invitation; edit the employee to add the photo.',
              )
            : _friendlyError(e);
        busy = false;
      });
    }
  }

  Future<void> _editOperational([EmployeeMap? worker]) async {
    if (branches.isEmpty) {
      setState(
        () => error = t(
          'لا يوجد فرع نشط لإنشاء العامل التشغيلي.',
          'No active branch is available for an operational worker.',
        ),
      );
      return;
    }
    final name = TextEditingController(
      text: worker?['full_name']?.toString() ?? '',
    );
    final title = TextEditingController(
      text: worker?['job_title']?.toString() ?? '',
    );
    final phone = TextEditingController(
      text: worker?['phone']?.toString() ?? '',
    );
    final salary = TextEditingController(
      text: worker?['salary']?.toString() ?? '0',
    );
    final commission = TextEditingController(
      text: worker?['commission_percent']?.toString() ?? '0',
    );
    String branchId =
        worker?['branch_id']?.toString() ??
        branches.first['branch_id'].toString();
    String? validationError;
    Future<dynamic>? dialogRouteCompleted;
    final saved = await showDialog<EmployeeMap>(
      context: context,
      builder: (dialogContext) {
        dialogRouteCompleted = ModalRoute.of(dialogContext)?.completed;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(
              worker == null
                  ? t(
                      'إضافة عامل تشغيلي دون حساب دخول',
                      'Add operational worker without login',
                    )
                  : t('تعديل العامل التشغيلي', 'Edit operational worker'),
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (validationError != null)
                      Container(
                        key: const Key('operational-worker-validation-error'),
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        color: Colors.red.shade50,
                        child: Text(
                          validationError!,
                          style: TextStyle(color: Colors.red.shade900),
                        ),
                      ),
                    TextField(
                      key: const Key('operational-worker-name'),
                      controller: name,
                      decoration: InputDecoration(
                        labelText: t('اسم العامل', 'Worker name'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('operational-worker-title'),
                      controller: title,
                      decoration: InputDecoration(
                        labelText: t('الوظيفة', 'Job title'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('operational-worker-phone'),
                      controller: phone,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        labelText: t('الهاتف (اختياري)', 'Phone (optional)'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: branchId,
                      decoration: InputDecoration(
                        labelText: t('الفرع', 'Branch'),
                      ),
                      items: [
                        for (final branch in branches)
                          DropdownMenuItem(
                            value: branch['branch_id'].toString(),
                            child: Text(
                              (branch[ar ? 'name_ar' : 'name_en'] ??
                                      branch['name_ar'] ??
                                      branch['name_en'])
                                  .toString(),
                            ),
                          ),
                      ],
                      onChanged: (value) => setDialogState(() {
                        if (value != null) branchId = value;
                      }),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('operational-worker-salary'),
                      controller: salary,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: t('الراتب الأساسي EGP', 'Base salary EGP'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('operational-worker-commission'),
                      controller: commission,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: t('عمولة العامل %', 'Worker commission %'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        t(
                          'لا يُنشأ حساب Auth ولا تُرسل دعوة. يمكن ربط حساب موظف موجود لاحقًا.',
                          'No Auth account or invitation is created. An existing employee login can be linked later.',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(t('إلغاء', 'Cancel')),
              ),
              FilledButton(
                key: const Key('operational-worker-save'),
                onPressed: () {
                  final base = num.tryParse(salary.text.trim());
                  final rate = num.tryParse(commission.text.trim());
                  if (name.text.trim().length < 2) {
                    setDialogState(
                      () => validationError = t(
                        'أدخل اسمًا من حرفين على الأقل.',
                        'Enter a name with at least 2 characters.',
                      ),
                    );
                  } else if (title.text.trim().isEmpty) {
                    setDialogState(
                      () => validationError = t(
                        'أدخل الوظيفة.',
                        'Enter the job title.',
                      ),
                    );
                  } else if (base == null || base < 0) {
                    setDialogState(
                      () => validationError = t(
                        'أدخل راتبًا صحيحًا.',
                        'Enter a valid salary.',
                      ),
                    );
                  } else if (rate == null || rate < 0 || rate > 100) {
                    setDialogState(
                      () => validationError = t(
                        'أدخل عمولة بين 0 و100%.',
                        'Enter a commission between 0 and 100%.',
                      ),
                    );
                  } else {
                    Navigator.pop(dialogContext, {
                      'full_name': name.text.trim(),
                      'job_title': title.text.trim(),
                      'phone': phone.text.trim().isEmpty
                          ? null
                          : phone.text.trim(),
                      'branch_id': branchId,
                      'salary': base,
                      'commission_percent': rate,
                    });
                  }
                },
                child: Text(t('حفظ', 'Save')),
              ),
            ],
          ),
        );
      },
    );
    await dialogRouteCompleted;
    name.dispose();
    title.dispose();
    phone.dispose();
    salary.dispose();
    commission.dispose();
    if (saved == null || !mounted) return;
    await _run(
      worker == null ? 'operational_create' : 'operational_update',
      {
        ...saved,
        'request_id': _newRequestId(),
        if (worker != null) 'worker_id': worker['worker_id'],
        'is_test_fixture': worker?['is_test_fixture'] == true,
      },
      success: worker == null
          ? t(
              'تم حفظ العامل التشغيلي دون إنشاء حساب دخول.',
              'Operational worker saved without creating a login.',
            )
          : t('تم حفظ تعديلات العامل.', 'Worker changes saved.'),
    );
  }

  EmployeeMap? _pinFor(String workerId) => workerPins
      .where((row) => row['worker_id']?.toString() == workerId)
      .firstOrNull;

  bool _branchHasActiveCashierPin(String branchId) => workerPins.any((pin) {
    if (pin['branch_id']?.toString() != branchId ||
        pin['is_active'] != true ||
        (pin['permissions'] as Map?)?['cashier'] != true) {
      return false;
    }
    return operationalWorkers.any(
      (worker) =>
          worker['worker_id']?.toString() == pin['worker_id']?.toString() &&
          worker['branch_id']?.toString() == branchId &&
          worker['is_active'] == true,
    );
  });

  List<EmployeeMap> get terminalsMissingActiveCashierPin => terminals
      .where((terminal) => terminal['is_active'] == true)
      .where((terminal) {
        final branchId = terminal['branch_id']?.toString();
        return branchId == null || !_branchHasActiveCashierPin(branchId);
      })
      .toList();

  Future<void> _editTerminalIdleTimeout(EmployeeMap terminal) async {
    final terminalId = terminal['terminal_id']?.toString();
    if (terminalId == null ||
        terminalId.isEmpty ||
        terminal['is_active'] != true) {
      return;
    }
    const presetMinutes = <int>[5, 15, 30, 60];
    final current = int.tryParse('${terminal['idle_timeout_seconds']}') ?? 300;
    final preset = current == 0
        ? 'never'
        : presetMinutes.contains(current ~/ 60) && current % 60 == 0
        ? '${current ~/ 60}'
        : 'custom';
    var selected = preset;
    var customMinutesText = current > 0 ? '${(current / 60).ceil()}' : '';
    String? customError;
    final confirmed = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(t('قفل الخمول للجهاز', 'Terminal inactivity lock')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  key: const Key('cashier-terminal-idle-timeout'),
                  initialValue: selected,
                  decoration: InputDecoration(
                    labelText: t('مدة الخمول', 'Idle duration'),
                  ),
                  items: <DropdownMenuItem<String>>[
                    DropdownMenuItem(
                      value: 'never',
                      child: Text(t('بدون قفل تلقائي (Never)', 'Never')),
                    ),
                    ...presetMinutes.map(
                      (minutes) => DropdownMenuItem(
                        value: '$minutes',
                        child: Text(
                          t('بعد $minutes دقيقة', 'After $minutes minutes'),
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'custom',
                      child: Text(t('مدة مخصصة', 'Custom duration')),
                    ),
                  ],
                  onChanged: (value) => setDialogState(() {
                    selected = value ?? selected;
                    customError = null;
                  }),
                ),
                if (selected == 'custom') ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('cashier-terminal-idle-timeout-custom'),
                    initialValue: customMinutesText,
                    keyboardType: TextInputType.number,
                    onChanged: (value) => setDialogState(() {
                      customMinutesText = value;
                      customError = null;
                    }),
                    decoration: InputDecoration(
                      labelText: t('المدة بالدقائق (1–60)', 'Minutes (1–60)'),
                      errorText: customError,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  t(
                    'تعطيل القفل لا يمدد جلسة PIN على الخادم؛ تظل مدة الجلسة والصلاحيات كما هي. يسجل النظام التغيير في سجل التدقيق، ويظل القفل اليدوي متاحًا.',
                    'Disabling the idle lock does not extend the server PIN session. Session expiry and permission checks remain unchanged. The change is audited, and manual locking remains available.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              key: const Key('cashier-terminal-idle-timeout-save'),
              onPressed: () {
                final minutes = int.tryParse(customMinutesText.trim());
                final seconds = switch (selected) {
                  'never' => 0,
                  'custom'
                      when minutes != null && minutes >= 1 && minutes <= 60 =>
                    minutes * 60,
                  'custom' => null,
                  _ => (int.tryParse(selected) ?? 5) * 60,
                };
                if (seconds == null) {
                  setDialogState(
                    () => customError = t(
                      'أدخل عددًا صحيحًا من 1 إلى 60 دقيقة.',
                      'Enter a whole number from 1 to 60 minutes.',
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext, seconds);
              },
              child: Text(t('حفظ الإعداد', 'Save setting')),
            ),
          ],
        ),
      ),
    );
    if (confirmed == null || !mounted) return;
    if (confirmed == 0) {
      final acceptsNoIdleLock = await _confirm(
        t('تعطيل قفل الخمول؟', 'Disable the inactivity lock?'),
        t(
          'من لديه وصول فعلي للجهاز قد يستخدم جلسة PIN الحالية حتى انتهاء مدتها على الخادم. سيظل اعتماد الجهاز والصلاحيات ساريين.',
          'Anyone with physical access could use the current PIN session until its server expiry. Device approval and permissions remain enforced.',
        ),
      );
      if (!acceptsNoIdleLock || !mounted) return;
    }
    await _run(
      'terminal_set_idle_timeout',
      {'terminal_id': terminalId, 'idle_timeout_seconds': confirmed},
      success: t(
        'تم حفظ إعداد قفل الخمول بعد التحقق؛ لم تتغير مدة جلسة PIN أو صلاحياتها.',
        'Inactivity-lock setting saved after verification. PIN session duration and permissions are unchanged.',
      ),
    );
  }

  bool _workerProfileAllows(String workerId, String permission) {
    final worker = operationalWorkers
        .where((row) => row['worker_id']?.toString() == workerId)
        .firstOrNull;
    final linkedUser = worker?['linked_auth_user_id']?.toString();
    if (linkedUser == null || linkedUser.isEmpty) return false;
    final profile = employees
        .where((row) => row['user_id']?.toString() == linkedUser)
        .firstOrNull;
    if (profile?['is_active'] != true ||
        (profile?['permissions'] as Map?)?[permission] != true) {
      return false;
    }
    if (permission != 'booking_management') return true;

    // The PIN is issued for one operational worker and one branch. Keep the
    // owner-facing control consistent with the server's branch-membership
    // requirement instead of presenting a grant that can only be rejected.
    final branchId = worker?['branch_id']?.toString();
    if (branchId == null || branchId.isEmpty) return false;
    return _maps(profile?['branches'])
        .any((branch) => branch['branch_id']?.toString() == branchId);
  }

  Future<void> _issueCashierTerminalPairing() async {
    if (branches.isEmpty || widget.gateway != null) return;
    final label = TextEditingController();
    String branchId = branches.first['branch_id']?.toString() ?? '';
    final details = await showDialog<EmployeeMap>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(t('اعتماد جهاز كاشير', 'Approve cashier terminal')),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: branchId,
                  decoration: InputDecoration(labelText: t('الفرع', 'Branch')),
                  items: branches
                      .map(
                        (row) => DropdownMenuItem(
                          value: row['branch_id'].toString(),
                          child: Text(
                            '${row[ar ? 'name_ar' : 'name_en'] ?? row['name_en'] ?? row['name_ar']}',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => branchId = value ?? branchId),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('cashier-terminal-label'),
                  controller: label,
                  maxLength: 80,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: InputDecoration(
                    labelText: t('اسم الجهاز', 'Terminal name'),
                    hintText: t(
                      'مثال: كاشير الاستقبال',
                      'Example: Front desk POS',
                    ),
                  ),
                ),
                Text(
                  t(
                    'سيصدر رمز ربط لمرة واحدة وصالح لعشر دقائق. يتطلب الإصدار جلسة مالك نشطة، ويسجل في سجل التدقيق.',
                    'A one-use pairing code expires in ten minutes. Issuing it requires an active owner session and is audited.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              key: const Key('cashier-terminal-continue'),
              onPressed: label.text.trim().length < 2
                  ? null
                  : () => Navigator.pop(dialogContext, {
                      'branch_id': branchId,
                      'device_label': label.text.trim(),
                    }),
              child: Text(t('متابعة التحقق', 'Continue to verification')),
            ),
          ],
        ),
      ),
    );
    label.dispose();
    if (details == null || !mounted) return;
    try {
      final result = await api.action('terminal_issue_pairing', details);
      final pairingCode = result['pairing_code']?.toString() ?? '';
      if (!RegExp(r'^[A-Za-z0-9_-]{40,50}$').hasMatch(pairingCode) ||
          result['pairing'] is! Map) {
        throw StateError(
          t(
            'لم يؤكد الخادم إصدار رمز الربط. لم يُعرض أي رمز.',
            'The server did not confirm the pairing code. No code was shown.',
          ),
        );
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(t('رمز اعتماد الجهاز', 'Terminal pairing code')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t(
                  'أدخل هذا الرمز على جهاز الكاشير المسمى «${details['device_label']}». يعمل مرة واحدة وينتهي بعد عشر دقائق.',
                  'Enter this code on the cashier terminal “${details['device_label']}”. It works once and expires in ten minutes.',
                ),
              ),
              const SizedBox(height: 14),
              SelectableText(
                pairingCode,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(letterSpacing: 1.2),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: pairingCode));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              icon: const Icon(Icons.copy),
              label: Text(t('نسخ', 'Copy')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('تم', 'Done')),
            ),
          ],
        ),
      );
      await _load();
    } catch (e) {
      final message = e.toString().toLowerCase();
      if (message.contains('invalid refresh token') ||
          message.contains('refresh_token_not_found') ||
          message.contains('invalid_grant')) {
        try {
          await widget.client.auth.signOut(scope: SignOutScope.local);
        } catch (_) {
          // Supabase removes the invalid local session before remote sign-out.
        }
      }
      if (mounted) {
        setState(
          () => error = cashierTerminalOwnerApprovalFailureMessage(
            arabic: ar,
            error: e,
          ),
        );
      }
    }
  }

  Future<void> _manageWorkerPin(EmployeeMap worker) async {
    final workerId = worker['worker_id']?.toString() ?? '';
    if (workerId.isEmpty || worker['is_active'] != true) {
      return;
    }
    final existing = _pinFor(workerId);
    if (existing?['is_active'] == true) {
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t('إدارة رمز الكاشير', 'Manage cashier PIN')),
          content: Text(
            t(
              'لا يمكن استرجاع PIN الحالي. يمكنك إصدار رمز بديل أو تعطيله. تغيير الرمز ينهي الجلسات الحالية.',
              'The current PIN cannot be recovered. Issue a replacement or disable it. Resetting revokes active sessions.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'disable'),
              child: Text(t('تعطيل', 'Disable')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'reset'),
              child: Text(t('تغيير PIN', 'Reset PIN')),
            ),
          ],
        ),
      );
      if (action == 'disable') {
        await _run(
          'pin_disable',
          {'worker_id': workerId},
          success: t(
            'تم تعطيل الرمز وإنهاء جلساته.',
            'PIN disabled and sessions revoked.',
          ),
        );
        return;
      }
      if (action != 'reset') return;
    }
    if (!mounted) return;
    final existingPermissions = Map<String, dynamic>.from(
      (existing?['permissions'] as Map?) ?? const {},
    );
    final profileAllowsManagerApproval = _workerProfileAllows(
      workerId,
      'manager_discount_approval',
    );
    final profileAllowsLoyaltyApproval = _workerProfileAllows(
      workerId,
      'loyalty_redemption_approval',
    );
    final profileAllowsBookingManagement = _workerProfileAllows(
      workerId,
      'booking_management',
    );
    final profileAllowsCashier = _workerProfileAllows(workerId, 'cashier');
    // Booking PIN access is part of the cashier surface. The linked profile
    // must grant both capabilities; approval-only managers stay non-cashiers.
    final profileAllowsPinBooking =
        profileAllowsBookingManagement && profileAllowsCashier;
    final selected = <String>{
      for (final key in const [
        'cashier',
        'booking_management',
        'invoice_discount',
        'discount_order',
        'refunds',
        'cancel',
        'price_edit',
        'manager_discount_approval',
        'loyalty_redemption_approval',
      ])
        if (existingPermissions[key] == true &&
            (key != 'manager_discount_approval' ||
                profileAllowsManagerApproval) &&
            (key != 'loyalty_redemption_approval' ||
                profileAllowsLoyaltyApproval) &&
            (key != 'booking_management' || profileAllowsPinBooking))
          key,
    };
    if (existing == null) {
      if (profileAllowsCashier) selected.add('cashier');
      if (profileAllowsPinBooking) selected.add('booking_management');
      if (profileAllowsManagerApproval) {
        selected.add('manager_discount_approval');
      }
      if (profileAllowsLoyaltyApproval) {
        selected.add('loyalty_redemption_approval');
      }
    }
    var maxPercentValue = '${existingPermissions['max_discount_percent'] ?? 0}';
    var maxAmountValue = '${existingPermissions['max_discount_amount'] ?? 0}';
    var manualPinMode = false;
    var manualPinValue = '';
    String? manualPinError;
    String? requestError;
    var submitting = false;
    final setup = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            t(
              'PIN للموظف ${worker['full_name']} — الصلاحيات والحدود',
              'PIN for ${worker['full_name']} — permissions and limits',
            ),
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in const [
                    ('cashier', 'الكاشير والبيع', 'Cashier & sales'),
                    (
                      'booking_management',
                      'إدارة حجوزات الكاشير',
                      'Cashier booking management',
                    ),
                    ('invoice_discount', 'الخصم', 'Discount'),
                    (
                      'discount_order',
                      'خصم الطلب بالكامل',
                      'Whole-order discount',
                    ),
                    ('refunds', 'الاسترداد', 'Refunds'),
                    ('cancel', 'الإلغاء', 'Cancellation'),
                    ('price_edit', 'تعديل الأسعار', 'Price edits'),
                    (
                      'manager_discount_approval',
                      'اعتماد خصومات الكاشير',
                      'Approve cashier discounts',
                    ),
                    (
                      'loyalty_redemption_approval',
                      'اعتماد استبدال نقاط الولاء',
                      'Approve loyalty redemption',
                    ),
                  ])
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(t(row.$2, row.$3)),
                      value: selected.contains(row.$1),
                      subtitle:
                          row.$1 == 'manager_discount_approval' ||
                              row.$1 == 'loyalty_redemption_approval' ||
                              row.$1 == 'booking_management'
                          ? Text(
                              t(
                                row.$1 == 'booking_management'
                                    ? 'يتطلب صلاحية الكاشير وإدارة الحجوزات في الملف المرتبط والفرع نفسه.'
                                    : 'يتطلب تفعيل الصلاحية المستقلة في ملف الموظف وحسابًا مرتبطًا.',
                                row.$1 == 'booking_management'
                                    ? 'Requires cashier and booking-management permissions on the linked profile and same branch.'
                                    : 'Requires the separate employee permission, linked staff account and branch access.',
                              ),
                            )
                          : null,
                      onChanged:
                          row.$1 == 'manager_discount_approval' &&
                                  !profileAllowsManagerApproval ||
                              row.$1 == 'loyalty_redemption_approval' &&
                                  !profileAllowsLoyaltyApproval ||
                              row.$1 == 'booking_management' &&
                                  !profileAllowsPinBooking
                          ? null
                          : (value) => update(() {
                              if (value == true) {
                                selected.add(row.$1);
                              } else {
                                selected.remove(row.$1);
                              }
                            }),
                    ),
                  if (!profileAllowsManagerApproval)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        t(
                          'فعّل «اعتماد خصومات الكاشير» في ملف الموظف أولًا.',
                          'Enable “Approve cashier discounts” in this employee profile first.',
                        ),
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                  if (!profileAllowsBookingManagement)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        t(
                          'فعّل «إدارة الحجوزات» في ملف الموظف أولًا.',
                          'Enable “Booking management” in this employee profile first.',
                        ),
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                  TextFormField(
                    initialValue: maxPercentValue,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (value) => maxPercentValue = value,
                    decoration: InputDecoration(
                      labelText: t(
                        'الحد الأقصى للخصم (%)',
                        'Maximum discount (%)',
                      ),
                    ),
                  ),
                  TextFormField(
                    initialValue: maxAmountValue,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (value) => maxAmountValue = value,
                    decoration: InputDecoration(
                      labelText: t(
                        'الحد الأقصى للمبلغ (جنيه)',
                        'Maximum discount amount (EGP)',
                      ),
                    ),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(t('تعيين PIN يدويًا', 'Set PIN manually')),
                    subtitle: Text(
                      t(
                        'اتركه مغلقًا لتوليد رمز عشوائي آمن من الخادم.',
                        'Leave off to generate a secure random code on the server.',
                      ),
                    ),
                    value: manualPinMode,
                    onChanged: (value) => update(() {
                      manualPinMode = value;
                      manualPinValue = '';
                      manualPinError = null;
                    }),
                  ),
                  if (manualPinMode)
                    TextFormField(
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      autofillHints: const [],
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      onChanged: (value) => update(() {
                        manualPinValue = value;
                        manualPinError = null;
                      }),
                      decoration: InputDecoration(
                        labelText: t(
                          'PIN جديد (6 أرقام)',
                          'New PIN (6 digits)',
                        ),
                        errorText: manualPinError,
                      ),
                    ),
                  if (requestError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        key: const Key('worker-pin-issue-error'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          requestError!,
                          style: TextStyle(color: Colors.red.shade900),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(ctx),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      double? percent = double.tryParse(
                        maxPercentValue.trim().replaceAll(',', '.'),
                      );
                      double? amount = double.tryParse(
                        maxAmountValue.trim().replaceAll(',', '.'),
                      );
                      if (percent == null ||
                          amount == null ||
                          percent < 0 ||
                          percent > 100 ||
                          amount < 0) {
                        return;
                      }
                      if (manualPinMode &&
                          !RegExp(r'^\d{6}$').hasMatch(manualPinValue)) {
                        update(() {
                          manualPinError = t(
                            'أدخل ستة أرقام بالضبط.',
                            'Enter exactly six digits.',
                          );
                        });
                        return;
                      }
                      final allowed = <String, dynamic>{
                        for (final key in const [
                          'cashier',
                          'booking_management',
                          'invoice_discount',
                          'discount_order',
                          'refunds',
                          'cancel',
                          'price_edit',
                          'manager_discount_approval',
                          'loyalty_redemption_approval',
                        ])
                          key:
                              selected.contains(key) &&
                              (key != 'manager_discount_approval' ||
                                  profileAllowsManagerApproval) &&
                              (key != 'loyalty_redemption_approval' ||
                                  profileAllowsLoyaltyApproval) &&
                              (key != 'booking_management' ||
                                  profileAllowsPinBooking),
                        'max_discount_percent': percent,
                        'max_discount_amount': amount,
                      };
                      final manualPin = manualPinMode ? manualPinValue : null;
                      update(() {
                        submitting = true;
                        requestError = null;
                      });
                      if (mounted) {
                        setState(() {
                          busy = true;
                          error = null;
                          notice = null;
                        });
                      }
                      try {
                        final result = await api.action('pin_set', {
                          'worker_id': workerId,
                          'permissions': allowed,
                          if (manualPin != null && manualPin.isNotEmpty)
                            'pin': manualPin,
                        });
                        final oneTimePin =
                            result['one_time_pin']?.toString() ?? '';
                        final persisted =
                            result['result'] is Map &&
                            (result['result'] as Map)['ok'] == true;
                        if (!persisted ||
                            !RegExp(r'^\d{6}$').hasMatch(oneTimePin)) {
                          throw StateError(
                            'The server did not confirm both the saved PIN and its value.',
                          );
                        }
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx, {
                          'permissions': allowed,
                          'one_time_pin': oneTimePin,
                        });
                      } catch (e) {
                        if (ctx.mounted) {
                          update(() => requestError = _friendlyError(e));
                        }
                      } finally {
                        if (ctx.mounted) update(() => submitting = false);
                        if (mounted) setState(() => busy = false);
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      t(
                        'حفظ الصلاحيات وإصدار PIN',
                        'Save permissions and issue PIN',
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
    if (setup == null) return;
    final allowed = Map<String, dynamic>.from(
      (setup['permissions'] as Map?) ?? const {},
    );
    final oneTimePin = setup['one_time_pin']?.toString() ?? '';
    String? actionError;
    try {
      setState(() {
        busy = true;
        error = null;
        notice = null;
      });
      // The PIN was issued and persisted before the permissions dialog closed.
      // Never make a second request here: doing so rotated the PIN again and
      // could leave the owner holding no code for the active hash.
      if (!RegExp(r'^\d{6}$').hasMatch(oneTimePin)) {
        throw StateError(
          t(
            'لم يتوفر رمز إصدار مؤكد. لم يتم عرض PIN؛ أعد فتح النموذج وتحقق من حالة الرمز قبل إعادة الإصدار.',
            'No confirmed one-time PIN was returned. No code was shown; reopen the form and check PIN status before issuing another.',
          ),
        );
      }
      if (!mounted) return;
      final approvalOnly =
          allowed['manager_discount_approval'] == true &&
          allowed['cashier'] != true;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(
            approvalOnly
                ? t('رمز اعتماد خصومات المدير', 'Manager discount approval PIN')
                : t('رمز الكاشير', 'Cashier PIN'),
          ),
          content: SelectableText(
            '$oneTimePin\n\n${t('يظهر هذا الرمز مرة واحدة. شاركه مع الموظف المعني فقط؛ عند فقده أصدر رمزًا بديلًا.', 'This code is shown once. Share it only with the assigned worker; issue a replacement if it is lost.')}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: oneTimePin));
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(t('تم نسخ PIN', 'PIN copied'))),
                  );
                }
              },
              icon: const Icon(Icons.copy),
              label: Text(t('نسخ', 'Copy')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('تم الحفظ', 'Done')),
            ),
          ],
        ),
      );
      if (mounted) {
        setState(
          () => notice = t(
            'تم حفظ PIN وتأكيده. يمكنك نسخه الآن؛ إذا فُقد فأصدر رمزًا بديلًا.',
            'PIN was saved and confirmed. Copy it now; issue a replacement if it is lost.',
          ),
        );
      }
    } catch (e) {
      actionError = _friendlyError(e);
    } finally {
      if (mounted) setState(() => busy = false);
      await _load();
      if (mounted && actionError != null) {
        setState(() => error = actionError);
      }
    }
  }

  Future<void> _operationalArchive(
    EmployeeMap worker, {
    required bool active,
  }) async {
    final ok = await _confirm(
      active
          ? t('أرشفة العامل؟', 'Archive worker?')
          : t('إعادة تفعيل العامل؟', 'Reactivate worker?'),
      active
          ? t(
              'سيُوقف ظهوره للاختيار في الأعمال الجديدة، مع الاحتفاظ بتاريخ الفواتير والعمولات.',
              'The worker will be unavailable for new assignments; invoice and commission history is retained.',
            )
          : t(
              'سيظهر العامل مجددًا للاختيار في الفرع.',
              'The worker will become available for new assignments at this branch.',
            ),
    );
    if (!ok) return;
    await _run(
      active ? 'operational_archive' : 'operational_reactivate',
      {'request_id': _newRequestId(), 'worker_id': worker['worker_id']},
      success: active
          ? t('تمت أرشفة العامل.', 'Worker archived.')
          : t('تمت إعادة تفعيل العامل.', 'Worker reactivated.'),
    );
  }

  Future<void> _linkOperationalLogin(EmployeeMap worker) async {
    final email = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          t('ربط حساب موظف موجود', 'Link an existing employee login'),
        ),
        content: SizedBox(
          width: 440,
          child: TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: t(
                'البريد الإلكتروني للحساب الموجود',
                'Email of existing login',
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, email.text.trim()),
            child: Text(t('تحقق واربط', 'Verify and link')),
          ),
        ],
      ),
    );
    email.dispose();
    if (value == null || !mounted) return;
    await _run(
      'operational_link',
      {
        'request_id': _newRequestId(),
        'worker_id': worker['worker_id'],
        'email': value,
      },
      success: t(
        'تم ربط سجل العامل بحساب موجود. احتفظ سجل العامل ومعاملاته.',
        'The worker record was linked to an existing login; its history is preserved.',
      ),
    );
  }

  Future<void> _operationalCommissionReport(EmployeeMap worker) async {
    final now = DateTime.now().toUtc();
    final start = DateTime.utc(now.year, now.month, 1);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final raw = await widget.client.rpc(
        'operational_commission_report',
        params: {
          'p_from': start.toIso8601String(),
          'p_to': now.toIso8601String(),
          'p_branch': worker['branch_id'],
          'p_worker': worker['worker_id'],
        },
      );
      if (!mounted) return;
      final rows = _maps(raw);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            t(
              'عمولات الشهر · ${worker['full_name']}',
              'Month commissions · ${worker['full_name']}',
            ),
          ),
          content: SizedBox(
            width: 620,
            child: rows.isEmpty
                ? Text(
                    t(
                      'لا توجد عمولات مكتسبة خلال هذه الفترة.',
                      'No earned commissions in this period.',
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final row in rows)
                        ListTile(
                          dense: true,
                          title: Text(
                            '${row['invoice_id']} · ${row['base_before_discount']} EGP',
                          ),
                          subtitle: Text(
                            '${row['worker_name']} · ${row['commission_rate']}%',
                          ),
                          trailing: Text('${row['earned_amount']} EGP'),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('إغلاق', 'Close')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = _friendlyError(e));
    }
    if (mounted) setState(() => busy = false);
  }

  Widget _operationalWorkerCard(EmployeeMap worker) {
    final branch = branches
        .where(
          (row) =>
              row['branch_id']?.toString() == worker['branch_id']?.toString(),
        )
        .firstOrNull;
    final branchName =
        branch?[ar ? 'name_ar' : 'name_en'] ??
        branch?['name_ar'] ??
        branch?['name_en'] ??
        worker['branch_id'];
    final active = worker['is_active'] == true;
    return Card(
      key: Key('operational-worker-${worker['worker_id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            SizedBox(
              width: 235,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${worker['full_name']}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text('${worker['job_title']} · $branchName'),
                  if (worker['is_test_fixture'] == true)
                    Text(
                      t('بيانات QA تجريبية', 'QA test fixture'),
                      style: TextStyle(color: Colors.orange.shade900),
                    ),
                ],
              ),
            ),
            Text('${worker['salary']} EGP · ${worker['commission_percent']}%'),
            Chip(
              label: Text(active ? t('نشط', 'Active') : t('مؤرشف', 'Archived')),
              backgroundColor: active
                  ? Colors.green.shade100
                  : Colors.grey.shade300,
            ),
            Wrap(
              spacing: 0,
              children: [
                OutlinedButton.icon(
                  key: Key('worker-pin-${worker['worker_id']}'),
                  onPressed: busy || !active
                      ? null
                      : () => _manageWorkerPin(worker),
                  icon: Icon(
                    _pinFor(
                              worker['worker_id']?.toString() ?? '',
                            )?['is_active'] ==
                            true
                        ? Icons.password
                        : Icons.password_outlined,
                    color:
                        _pinFor(
                              worker['worker_id']?.toString() ?? '',
                            )?['is_active'] ==
                            true
                        ? Colors.green.shade800
                        : null,
                  ),
                  label: Text(t('تعيين أو إعادة ضبط PIN', 'Set or reset PIN')),
                ),
                IconButton(
                  tooltip: t('تعديل', 'Edit'),
                  onPressed: busy ? null : () => _editOperational(worker),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: t('تقرير العمولات', 'Commission report'),
                  onPressed: busy
                      ? null
                      : () => _operationalCommissionReport(worker),
                  icon: const Icon(Icons.assessment_outlined),
                ),
                if (worker['linked_auth_user_id'] == null)
                  IconButton(
                    tooltip: t('ربط حساب موجود', 'Link existing account'),
                    onPressed: busy
                        ? null
                        : () => _linkOperationalLogin(worker),
                    icon: const Icon(Icons.link),
                  ),
                IconButton(
                  tooltip: active
                      ? t('أرشفة', 'Archive')
                      : t('إعادة التفعيل', 'Reactivate'),
                  onPressed: busy
                      ? null
                      : () => _operationalArchive(worker, active: active),
                  icon: Icon(active ? Icons.archive_outlined : Icons.restore),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(t('تأكيد', 'Confirm')),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _reset(EmployeeMap employee) async {
    if (!await _confirm(
      t('إرسال استعادة كلمة المرور؟', 'Send password reset?'),
      t(
        'سيصل رابط استعادة إلى بريد الموظف. لن تظهر كلمة المرور أو الرمز هنا.',
        'A reset link will be sent to the employee email. The password and token will not be shown.',
      ),
    )) {
      return;
    }
    await _run(
      'reset_password',
      {'user_id': employee['user_id']},
      success: t('تم طلب رسالة الاستعادة.', 'Password reset email requested.'),
    );
  }

  Future<void> _deactivate(EmployeeMap employee) async {
    if (!await _confirm(
      t('تعطيل الموظف؟', 'Deactivate employee?'),
      t(
        'سيُمنع من وظائف النظام فورًا، ويُحتفظ بسجلاته.',
        'App access will be blocked and their records retained.',
      ),
    )) {
      return;
    }
    await _run('deactivate', {
      'user_id': employee['user_id'],
    }, success: t('تم تعطيل الموظف.', 'Employee deactivated.'));
  }

  Future<void> _reactivate(EmployeeMap employee) async {
    if (!await _confirm(
      t('إعادة تفعيل الموظف؟', 'Reactivate employee?'),
      t(
        'سيُعاد تفعيل الوصول بالحساب والصلاحيات الحالية.',
        'Access will be restored with the current account and permissions.',
      ),
    )) {
      return;
    }
    await _run('reactivate', {
      'user_id': employee['user_id'],
    }, success: t('تمت إعادة التفعيل.', 'Employee reactivated.'));
  }

  Future<void> _archive(EmployeeMap employee) async {
    if (!await _confirm(
      t('أرشفة الموظف؟', 'Archive employee?'),
      t(
        'تُحفظ الفواتير والرواتب والعمولات؛ لن يُحذف سجل Auth نهائيًا.',
        'Invoices, payroll and commissions are retained; the Auth record will not be permanently deleted.',
      ),
    )) {
      return;
    }
    await _run(
      'delete',
      {'user_id': employee['user_id']},
      success: t(
        'تمت الأرشفة مع حفظ السجلات.',
        'Employee archived; history preserved.',
      ),
    );
  }

  Widget _status(EmployeeMap employee) {
    final active = employee['is_active'] == true;
    final confirmed = employee['email_confirmed'] == true;
    final banned = employee['auth_banned'] == true;
    final text = !confirmed
        ? t('بانتظار تأكيد البريد', 'Email pending')
        : active && !banned
        ? t('نشط', 'Active')
        : t('معطّل', 'Disabled');
    return Chip(
      label: Text(text),
      backgroundColor: !confirmed
          ? Colors.amber.shade100
          : active && !banned
          ? Colors.green.shade100
          : Colors.grey.shade300,
    );
  }

  Widget _actions(EmployeeMap employee) => Wrap(
    spacing: 2,
    children: [
      IconButton(
        tooltip: t('تعديل', 'Edit'),
        onPressed: busy ? null : () => _edit(employee),
        icon: const Icon(Icons.edit_outlined),
      ),
      IconButton(
        tooltip: t('إرسال استعادة كلمة المرور', 'Send password reset'),
        onPressed: busy ? null : () => _reset(employee),
        icon: const Icon(Icons.lock_reset),
      ),
      IconButton(
        tooltip: employee['is_active'] == true
            ? t('تعطيل', 'Deactivate')
            : t('إعادة التفعيل', 'Reactivate'),
        onPressed: busy
            ? null
            : () => employee['is_active'] == true
                  ? _deactivate(employee)
                  : _reactivate(employee),
        icon: Icon(
          employee['is_active'] == true
              ? Icons.block
              : Icons.check_circle_outline,
        ),
      ),
      IconButton(
        tooltip: t('حذف / أرشفة آمنة', 'Delete / safe archive'),
        onPressed: busy ? null : () => _archive(employee),
        icon: const Icon(Icons.archive_outlined),
      ),
    ],
  );

  Widget _employeeCard(EmployeeMap employee) {
    final avatar = employee['avatar_url']?.toString() ?? '';
    final perms = employeePermissionKeys
        .where((key) => (employee['permissions'] as Map?)?[key] == true)
        .map(_permissionLabel)
        .join(' · ');
    final branchRows = _maps(employee['branches']);
    final branchNames = branchRows
        .map((row) {
          final branch = branches
              .where(
                (b) =>
                    b['branch_id']?.toString() == row['branch_id']?.toString(),
              )
              .firstOrNull;
          return branch == null
              ? ''
              : '${branch[ar ? 'name_ar' : 'name_en'] ?? branch['name_ar']}';
        })
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar),
                  child: avatar.isEmpty ? const Icon(Icons.person) : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${employee['full_name'] ?? ''}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text('${employee['email'] ?? ''}'),
                      Text(
                        '${employee['phone'] ?? ''} · ${employee['job_title'] ?? ''}',
                      ),
                    ],
                  ),
                ),
                _status(employee),
              ],
            ),
            const SizedBox(height: 8),
            Text('${_roleLabel(employee['role']?.toString())} · $branchNames'),
            Text(
              perms.isEmpty
                  ? t('لا توجد صلاحيات إضافية', 'No additional permissions')
                  : perms,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _actions(employee),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = visibleEmployees;
    final filteredOperational = visibleOperationalWorkers;
    final terminalsWithoutPin = terminalsMissingActiveCashierPin;
    return Scaffold(
      backgroundColor: const Color(0xfff1f3f5),
      appBar: AppBar(
        backgroundColor: const Color(0xff071a36),
        foregroundColor: Colors.white,
        title: Text(t('إدارة الموظفين', 'Employee management')),
        actions: [
          IconButton(
            onPressed: loading || busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1320),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: const Color(0xffeaf1fa),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    t(
                      'يمكن إضافة موظف بحساب دخول ودعوة آمنة، أو إضافة عامل تشغيلي دون Auth. العامل التشغيلي يرتبط بفرع ويُسجل تدقيقه، ويمكن ربط حساب موجود لاحقًا مع الاحتفاظ بسجله.',
                      'Add an employee with a login invitation, or an operational worker without Auth. Operational workers are branch-scoped and audited; an existing account can be linked later without losing history.',
                    ),
                  ),
                ),
              ),
              if (terminalsWithoutPin.isNotEmpty)
                Card(
                  key: const Key('owner-terminal-missing-cashier-pin'),
                  color: Colors.amber.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t(
                            'لا يوجد عامل نشط لديه PIN دخول للكاشير لهذا الفرع. ستظل لوحة PIN ظاهرة على الجهاز، لكن لن يتمكن أي عامل من الدخول حتى تفعّل عاملًا وتصدر له PIN بصلاحية الكاشير.',
                            'No active worker has a cashier PIN for this branch. The kiosk will still show the PIN keypad, but sign-in will fail until you activate a worker and issue a cashier-enabled PIN.',
                          ),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        for (final terminal in terminalsWithoutPin)
                          Text(
                            '${terminal['device_label'] ?? t('جهاز كاشير', 'Cashier terminal')} · ${t('الفرع', 'Branch')}: ${terminal['branch_id'] ?? '—'}',
                          ),
                      ],
                    ),
                  ),
                ),
              if (error != null)
                Card(
                  color: Colors.red.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(error!, key: const Key('employee-admin-error')),
                  ),
                ),
              if (notice != null)
                Card(
                  color: Colors.green.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      notice!,
                      key: const Key('employee-admin-notice'),
                    ),
                  ),
                ),
              if (widget.gateway == null || terminals.isNotEmpty)
                Card(
                  color: const Color(0xffe8eef8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.security,
                              color: Color(0xff123b70),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                t(
                                  'حماية حساب المالك وPIN',
                                  'Owner account and PIN security',
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const Key('owner-mfa-enroll'),
                              onPressed: busy
                                  ? null
                                  : _enrollOwnerAuthenticator,
                              icon: const Icon(Icons.qr_code_2),
                              label: Text(
                                t(
                                  'إعداد اختياري للمصادقة الإضافية',
                                  'Optional additional authentication',
                                ),
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 32,
                            top: 4,
                            bottom: 8,
                          ),
                          child: Text(
                            t(
                              'الدخول بالبريد وكلمة المرور كافٍ. لا يُطلب رمز MFA لإدارة الموظفين أو PIN أو أجهزة الكاشير. PIN يُعرض مرة واحدة فقط، وتظل صلاحيات المالك والتحقق على الخادم فعالين.',
                              'Email and password are sufficient to sign in. MFA is not required for employee, PIN, or terminal administration. A PIN is shown only once; owner authorization and server-side checks remain active.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        Row(
                          children: [
                            const Icon(
                              Icons.point_of_sale,
                              color: Color(0xff123b70),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                t(
                                  'أجهزة الكاشير المعتمدة',
                                  'Approved cashier terminals',
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const Key('cashier-terminal-approve'),
                              onPressed: busy || loading
                                  ? null
                                  : _issueCashierTerminalPairing,
                              icon: const Icon(Icons.add_link),
                              label: Text(t('اعتماد جهاز', 'Approve device')),
                            ),
                          ],
                        ),
                        if (terminals.isEmpty)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 32,
                              top: 4,
                            ),
                            child: Text(
                              t(
                                'لا توجد أجهزة معتمدة بعد. رمز الربط صالح لمرة واحدة وينتهي خلال عشر دقائق.',
                                'No approved terminals yet. Pairing codes are single-use and expire after ten minutes.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          )
                        else
                          ...terminals.map(
                            (terminal) => ListTile(
                              dense: true,
                              contentPadding: const EdgeInsetsDirectional.only(
                                start: 28,
                                end: 4,
                              ),
                              leading: Icon(
                                terminal['is_active'] == true
                                    ? Icons.devices
                                    : Icons.devices_other,
                                size: 18,
                              ),
                              title: Text(
                                '${terminal['device_label'] ?? t('جهاز كاشير', 'Cashier terminal')} · ${terminal['is_active'] == true ? t('نشط', 'Active') : t('ملغى', 'Revoked')}',
                              ),
                              subtitle: Text(
                                '${t('الفرع', 'Branch')}: ${terminal['branch_id'] ?? '—'} · ${t('قفل الخمول', 'Idle lock')}: ${terminal['idle_timeout_seconds'] == 0 ? t('معطل', 'Disabled') : '${(int.tryParse('${terminal['idle_timeout_seconds']}') ?? 300) ~/ 60} ${t('دقيقة', 'min')}'} · ${t('آخر اتصال', 'Last active')}: ${terminal['last_seen_at'] ?? '—'}',
                              ),
                              trailing: terminal['is_active'] == true
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          key: Key(
                                            'cashier-terminal-idle-${terminal['terminal_id']}',
                                          ),
                                          tooltip: t(
                                            'إعداد قفل الخمول',
                                            'Inactivity-lock settings',
                                          ),
                                          onPressed: busy
                                              ? null
                                              : () => _editTerminalIdleTimeout(
                                                  terminal,
                                                ),
                                          icon: const Icon(
                                            Icons.timer_outlined,
                                          ),
                                        ),
                                        IconButton(
                                          key: Key(
                                            'cashier-terminal-revoke-${terminal['terminal_id']}',
                                          ),
                                          tooltip: t(
                                            'إلغاء اعتماد الجهاز',
                                            'Revoke terminal',
                                          ),
                                          onPressed: busy
                                              ? null
                                              : () async {
                                                  final accepted = await _confirm(
                                                    t(
                                                      'إلغاء اعتماد الجهاز؟',
                                                      'Revoke this terminal?',
                                                    ),
                                                    t(
                                                      'سيتوقف هذا الجهاز عن فتح الكاشير.',
                                                      'This device will immediately lose cashier access.',
                                                    ),
                                                  );
                                                  if (accepted) {
                                                    await _run(
                                                      'terminal_revoke',
                                                      {
                                                        'terminal_id':
                                                            terminal['terminal_id'],
                                                      },
                                                      success: t(
                                                        'تم إلغاء اعتماد الجهاز.',
                                                        'Terminal approval revoked.',
                                                      ),
                                                    );
                                                  }
                                                },
                                          icon: const Icon(
                                            Icons.remove_circle_outline,
                                          ),
                                        ),
                                      ],
                                    )
                                  : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (busy) const LinearProgressIndicator(),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: MediaQuery.sizeOf(context).width < 520
                        ? MediaQuery.sizeOf(context).width - 48
                        : 380,
                    child: TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: t(
                          'ابحث بالاسم أو البريد أو الوظيفة',
                          'Search name, email, or job title',
                        ),
                      ),
                      onChanged: (v) => setState(() => filter = v),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: busy || loading ? null : () => _edit(),
                    icon: const Icon(Icons.person_add_alt_1),
                    label: Text(t('إضافة موظف جديد', 'Add employee')),
                  ),
                  OutlinedButton.icon(
                    key: const Key('add-operational-worker'),
                    onPressed: busy || loading
                        ? null
                        : () => _editOperational(),
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(
                      t('إضافة عامل دون دخول', 'Add worker without login'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (loading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: CircularProgressIndicator(),
                  ),
                ),
              if (!loading &&
                  error == null &&
                  filtered.isEmpty &&
                  filteredOperational.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Center(
                      child: Text(
                        filter.isEmpty
                            ? t(
                                'لا يوجد موظفون بعد. أضف أول موظف لإرسال دعوته.',
                                'No employees yet. Add the first employee to send an invitation.',
                              )
                            : t(
                                'لا توجد نتائج مطابقة.',
                                'No matching employees.',
                              ),
                      ),
                    ),
                  ),
                ),
              if (!loading &&
                  filtered.isNotEmpty &&
                  MediaQuery.sizeOf(context).width < 760) ...[
                for (final employee in filtered) _employeeCard(employee),
              ],
              if (!loading &&
                  filtered.isNotEmpty &&
                  MediaQuery.sizeOf(context).width >= 760)
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columns: [
                        DataColumn(
                          label: Text(t('الاسم / الوظيفة', 'Name / job')),
                        ),
                        DataColumn(
                          label: Text(t('البريد والهاتف', 'Email / phone')),
                        ),
                        DataColumn(label: Text(t('الدور', 'Role'))),
                        DataColumn(label: Text(t('الفرع', 'Branch'))),
                        DataColumn(
                          label: Text(
                            t('الراتب / العمولة', 'Salary / commission'),
                          ),
                        ),
                        DataColumn(label: Text(t('الصلاحيات', 'Permissions'))),
                        DataColumn(label: Text(t('الحالة', 'Status'))),
                        DataColumn(label: Text(t('الإجراءات', 'Actions'))),
                      ],
                      rows: [
                        for (final employee in filtered)
                          DataRow(
                            cells: [
                              DataCell(
                                Text(
                                  '${employee['full_name'] ?? ''}\n${employee['job_title'] ?? ''}',
                                ),
                              ),
                              DataCell(
                                Text(
                                  '${employee['email'] ?? ''}\n${employee['phone'] ?? ''}',
                                ),
                              ),
                              DataCell(
                                Text(_roleLabel(employee['role']?.toString())),
                              ),
                              DataCell(
                                Text(
                                  _maps(employee['branches'])
                                      .map(
                                        (row) => branches
                                            .where(
                                              (b) =>
                                                  b['branch_id']?.toString() ==
                                                  row['branch_id']?.toString(),
                                            )
                                            .map(
                                              (b) =>
                                                  b[ar
                                                      ? 'name_ar'
                                                      : 'name_en'] ??
                                                  b['name_ar'],
                                            )
                                            .firstOrNull,
                                      )
                                      .where((x) => x != null)
                                      .join('\n'),
                                ),
                              ),
                              DataCell(
                                Text(
                                  '${(employee['employment'] as Map?)?['salary'] ?? 0} EGP\n${(employee['employment'] as Map?)?['commission_percent'] ?? 0}%',
                                ),
                              ),
                              DataCell(
                                SizedBox(
                                  width: 200,
                                  child: Text(
                                    employeePermissionKeys
                                        .where(
                                          (key) =>
                                              (employee['permissions']
                                                  as Map?)?[key] ==
                                              true,
                                        )
                                        .map(_permissionLabel)
                                        .join(' · '),
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              DataCell(_status(employee)),
                              DataCell(_actions(employee)),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              if (filteredOperational.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 18, bottom: 4),
                  child: Text(
                    t(
                      'عمال تشغيليون دون حساب دخول',
                      'Operational workers without login',
                    ),
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                for (final worker in filteredOperational)
                  _operationalWorkerCard(worker),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
