import 'dart:convert';

class AppConfig {
  static const _localSupabaseHosts = {
    'localhost',
    '127.0.0.1',
    '::1',
    '10.0.2.2',
  };

  static const environment = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'local',
  );
  static const allowRemoteStaging = bool.fromEnvironment(
    'ALLOW_REMOTE_STAGING',
    defaultValue: false,
  );

  /// Opt-in routing for the isolated QA cashier ledger. This must remain
  /// disabled unless the build targets the dedicated QA Supabase project.
  static const qaPosSimulationMode = bool.fromEnvironment(
    'QA_POS_SIMULATION_MODE',
    defaultValue: false,
  );
  static const multiBranchEnabled = bool.fromEnvironment(
    'ENABLE_MULTI_BRANCH',
    defaultValue: false,
  );

  /// Builds a locked-down, dedicated cashier terminal shell. The shell still
  /// requires an owner-issued one-time pairing code and server-side Auth.
  static const cashierKioskMode = bool.fromEnvironment(
    'CASHIER_KIOSK_MODE',
    defaultValue: false,
  );
  static String cashierTerminalSessionStorageKeyFor(
    String supabaseUrl, {
    String? tabId,
  }) {
    final host = Uri.parse(supabaseUrl).host.toLowerCase();
    // Local Supabase has no hosted project ref. Give it a stable isolated
    // namespace so the local cashier can use the same terminal-auth flow
    // without colliding with a hosted project's persisted device session.
    final project = const {'localhost', '127.0.0.1', '::1'}.contains(host)
        ? 'local'
        : host.split('.').first;
    if (project.isEmpty) {
      throw const FormatException('Invalid cashier session project');
    }
    // Native terminals have one app instance and no browser tab namespace.
    if (tabId == null) return 'sb-v2-$project-cashier-kiosk-auth-token';
    if (!RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(tabId)) {
      throw const FormatException('Invalid cashier tab id');
    }
    return 'sb-v2-$project-cashier-kiosk-$tabId-auth-token';
  }

  /// The browser app contains both customer pages and the staff portal. Keep
  /// their Supabase sessions in distinct persistent storage slots so a token
  /// refresh or sign-in in another tab cannot replace the active identity.
  /// Staff keeps Supabase's established key for backward-compatible restore;
  /// customers receive a separate key. The standalone cashier already has a
  /// dedicated terminal key above.
  static String webAuthSessionStorageKeyFor(
    String supabaseUrl, {
    required Uri pageUri,
    required String tabId,
  }) {
    final project = Uri.parse(supabaseUrl).host.split('.').first;
    if (project.isEmpty || !RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(tabId)) {
      throw const FormatException('Invalid Supabase session project');
    }
    final surface = authSurfaceForUri(pageUri);
    // v2 intentionally separates new sessions from legacy builds that shared
    // a copied sessionStorage tab id. This prevents an open old tab from
    // overwriting the isolated session written by the fixed build.
    return 'sb-v2-$project-$surface-$tabId-auth-token';
  }

  static String authSurfaceForUri(Uri pageUri) {
    final fragment = Uri.tryParse(pageUri.fragment);
    final rawRoute = fragment?.path ?? '';
    final route = rawRoute.isEmpty || rawRoute.startsWith('/')
        ? rawRoute
        : '/$rawRoute';
    if (pageUri.queryParameters['auth'] == 'staff-invite' ||
        pageUri.queryParameters['auth'] == 'password-recovery' ||
        route == '/staff-invite' ||
        route == '/staff-home' ||
        route == '/staff-login' ||
        route.startsWith('/staff/') ||
        route.startsWith('/owner/') ||
        route.startsWith('/admin/')) {
      return 'staff';
    }
    return 'customer';
  }

  static bool shouldReloadForAuthSurfaceTransition({
    required Uri currentUri,
    required String targetRoute,
  }) {
    final currentSurface = authSurfaceForUri(currentUri);
    final nextSurface = authSurfaceForUri(
      currentUri.replace(fragment: targetRoute),
    );
    return currentSurface != nextSurface;
  }

  static bool useGenericWebRouter({
    required bool isWeb,
    required bool cashierKioskMode,
  }) => isWeb && !cashierKioskMode;
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'http://127.0.0.1:54321',
  );
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  static const _qaProjectHost = 'aspijgoujajgyfgvdcav.supabase.co';
  static const _productionProjectHost = 'cujfeqsuanwxobtupxaz.supabase.co';
  static const productionStaffRecoveryUrl =
      'https://sabiha-hub.pages.dev/?auth=password-recovery';
  static const _qaPasswordRecoveryHost =
      'sabiha-hub-qa-password-reset.pages.dev';
  static const qaPasswordRecoveryUrl = String.fromEnvironment(
    'QA_PASSWORD_RECOVERY_URL',
    defaultValue: 'https://sabiha-hub-qa-password-reset.pages.dev/',
  );

  /// The QA recovery page is used only by builds explicitly targeting the
  /// dedicated QA project. Production and local Supabase builds keep their
  /// existing recovery flow.
  static Uri? passwordRecoveryPageFor({
    String url = supabaseUrl,
    String appEnvironment = environment,
    String recoveryUrl = qaPasswordRecoveryUrl,
  }) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    final recovery = Uri.tryParse(recoveryUrl);
    if (appEnvironment != 'staging' ||
        host != _qaProjectHost ||
        recovery == null ||
        recovery.scheme != 'https' ||
        recovery.host.toLowerCase() != _qaPasswordRecoveryHost ||
        (recovery.path.isNotEmpty && recovery.path != '/') ||
        recovery.hasPort ||
        recovery.userInfo.isNotEmpty ||
        recovery.hasQuery ||
        recovery.hasFragment) {
      return null;
    }
    return recovery;
  }

  static bool isQaStagingFor({
    String url = supabaseUrl,
    String appEnvironment = environment,
  }) =>
      appEnvironment == 'staging' &&
      Uri.tryParse(url)?.host.toLowerCase() == _qaProjectHost;

  static bool get isQaStaging => isQaStagingFor();

  /// A standalone cashier may run against local Supabase for end-to-end QA,
  /// the explicitly approved hosted QA project, or the exact Production
  /// project. Every other remote host is rejected before Auth starts.
  static bool cashierKioskEnvironmentAllowedFor({
    String url = supabaseUrl,
    String appEnvironment = environment,
  }) {
    if (isQaStagingFor(url: url, appEnvironment: appEnvironment)) return true;
    if (appEnvironment == 'production' &&
        Uri.tryParse(url)?.host.toLowerCase() == _productionProjectHost) {
      return true;
    }
    final uri = Uri.tryParse(url);
    return appEnvironment == 'local' &&
        uri?.scheme == 'http' &&
        _localSupabaseHosts.contains(uri?.host.toLowerCase());
  }

  static bool qaPosSimulationEnabledFor({
    required bool enabled,
    String url = supabaseUrl,
    String appEnvironment = environment,
  }) => enabled && isQaStagingFor(url: url, appEnvironment: appEnvironment);

  static bool get qaPosSimulationEnabled =>
      qaPosSimulationEnabledFor(enabled: qaPosSimulationMode);

  static Uri? get qaPasswordRecoveryPage => passwordRecoveryPageFor();

  /// Use the exact Production callback only for the Production Supabase
  /// project. QA and local Auth remain isolated from the live owner account.
  static Uri? staffPasswordRecoveryRedirectFor({String url = supabaseUrl}) {
    if (Uri.tryParse(url)?.host.toLowerCase() != _productionProjectHost) {
      return null;
    }
    return Uri.parse(productionStaffRecoveryUrl);
  }

  static Uri? get staffPasswordRecoveryRedirect =>
      staffPasswordRecoveryRedirectFor();

  static String? validate({
    String url = supabaseUrl,
    String key = supabasePublishableKey,
    String appEnvironment = environment,
    bool remoteStagingAllowed = allowRemoteStaging,
  }) {
    final uri = Uri.tryParse(url);
    const localHosts = _localSupabaseHosts;
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.host.isEmpty) {
      return 'هذه نسخة تطوير محلية. استخدم عنوان Supabase المحلي.';
    }
    if (appEnvironment == 'local') {
      if (!localHosts.contains(uri.host)) {
        return 'هذه نسخة تطوير محلية. استخدم عنوان Supabase المحلي.';
      }
    } else if (appEnvironment == 'staging') {
      if (!remoteStagingAllowed ||
          uri.scheme != 'https' ||
          !uri.host.endsWith('.supabase.co') ||
          localHosts.contains(uri.host)) {
        return 'نسخة Staging تتطلب عنوان QA بعيدًا ومصرحًا به.';
      }
    } else if (appEnvironment == 'production') {
      if (uri.scheme != 'https' || uri.host != _productionProjectHost) {
        return 'نسخة Production تتطلب مشروع Supabase الرسمي فقط.';
      }
    } else {
      return 'بيئة التطبيق غير معروفة؛ تم إيقاف الاتصال بقاعدة البيانات.';
    }
    if (cashierKioskMode &&
        !cashierKioskEnvironmentAllowedFor(
          url: url,
          appEnvironment: appEnvironment,
        )) {
      return 'وضع جهاز الكاشير مفعّل لنسخة QA المعزولة فقط.';
    }
    if (key.trim().isEmpty) {
      return appEnvironment == 'staging'
          ? 'أضف مفتاح Supabase Publishable الخاص ببيئة QA.'
          : appEnvironment == 'production'
          ? 'أضف مفتاح Supabase Publishable الخاص ببيئة Production.'
          : 'أضف مفتاح Supabase المحلي إلى إعدادات التشغيل.';
    }
    if (appEnvironment == 'staging' && !_isPublishableClientKey(key)) {
      return 'استخدم مفتاح QA العام فقط؛ مفاتيح الخدمة مرفوضة.';
    }
    if (appEnvironment == 'production' && !_isPublishableClientKey(key)) {
      return 'استخدم مفتاح Production العام فقط؛ مفاتيح الخدمة مرفوضة.';
    }
    final segments = key.split('.');
    if (segments.length == 3) {
      try {
        final claims = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(segments[1]))),
        );
        if (claims is Map && claims['role'] == 'service_role') {
          return 'استخدم مفتاح العميل العام فقط في التطبيق.';
        }
      } catch (_) {
        return 'مفتاح Supabase المحلي غير صالح.';
      }
    }
    if (key.startsWith('sb_secret_')) {
      return 'استخدم مفتاح العميل العام فقط في التطبيق.';
    }
    return null;
  }

  static bool _isPublishableClientKey(String key) {
    if (key.startsWith('sb_publishable_')) return true;
    if (key.startsWith('sb_secret_')) return false;
    final segments = key.split('.');
    if (segments.length != 3) return false;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(segments[1]))),
      );
      return claims is Map && claims['role'] == 'anon';
    } catch (_) {
      return false;
    }
  }
}
