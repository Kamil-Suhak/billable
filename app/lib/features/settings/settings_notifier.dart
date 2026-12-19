import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../config/app_config.dart';
import '../../services/platform/platform_services.dart';

const String defaultApiBaseUrl = AppConfig.defaultApiBaseUrl;

class AppSettings {
  final String baseUrl;
  final String deviceToken;
  final bool isConfigured;
  final bool vibrationsEnabled;
  final int shiftReminderMinutes;
  final String environment;
  final String prodUrl;
  final String prodToken;
  final int prodReminderMinutes;
  final bool prodVibrationsEnabled;

  const AppSettings({
    required this.baseUrl,
    required this.deviceToken,
    required this.isConfigured,
    this.vibrationsEnabled = true,
    this.shiftReminderMinutes = 0,
    this.environment = 'production',
    this.prodUrl = AppConfig.defaultApiBaseUrl,
    this.prodToken = '',
    this.prodReminderMinutes = 0,
    this.prodVibrationsEnabled = true,
  });

  AppSettings copyWith({
    String? baseUrl,
    String? deviceToken,
    bool? isConfigured,
    bool? vibrationsEnabled,
    int? shiftReminderMinutes,
    String? environment,
    String? prodUrl,
    String? prodToken,
    int? prodReminderMinutes,
    bool? prodVibrationsEnabled,
  }) {
    return AppSettings(
      baseUrl: baseUrl ?? this.baseUrl,
      deviceToken: deviceToken ?? this.deviceToken,
      isConfigured: isConfigured ?? this.isConfigured,
      vibrationsEnabled: vibrationsEnabled ?? this.vibrationsEnabled,
      shiftReminderMinutes: shiftReminderMinutes ?? this.shiftReminderMinutes,
      environment: environment ?? this.environment,
      prodUrl: prodUrl ?? this.prodUrl,
      prodToken: prodToken ?? this.prodToken,
      prodReminderMinutes: prodReminderMinutes ?? this.prodReminderMinutes,
      prodVibrationsEnabled:
          prodVibrationsEnabled ?? this.prodVibrationsEnabled,
    );
  }
}

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  static const String _tokenStorageKey = AppConfig.deviceTokenKey;
  static const String _baseUrlStorageKey = AppConfig.apiBaseUrlKey;
  static const String _prodTokenStorageKey = AppConfig.prodDeviceTokenKey;
  static const String _prodUrlStorageKey = AppConfig.prodApiBaseUrlKey;
  static const String _hapticsStorageKey = AppConfig.vibrationsEnabledKey;
  static const String _reminderStorageKey = AppConfig.shiftReminderMinutesKey;
  static const String _envStorageKey = AppConfig.environmentKey;

  static const String _legacyGenericWorkersDevUrl =
      'https://work-hours-api.workers.dev';

  @override
  Future<AppSettings> build() async {
    final store = ref.read(credentialStoreProvider);
    final widgetSync = ref.read(widgetSyncServiceProvider);

    final storedProdUrl = await store.read(_prodUrlStorageKey);
    final storedProdToken = await store.read(_prodTokenStorageKey);
    final storedUrl = await store.read(_baseUrlStorageKey);
    final storedToken = await store.read(_tokenStorageKey);
    final storedHaptics = await store.read(_hapticsStorageKey);
    final storedReminder = await store.read(_reminderStorageKey);
    final storedEnv = await store.read(_envStorageKey);

    final defaultUrl = store.defaultBaseUrl;

    // Resolve production base URL with legacy fallback and migration away from generic worker domain
    String prodUrl = (storedProdUrl != null &&
            storedProdUrl.trim().isNotEmpty &&
            storedProdUrl.trim() != _legacyGenericWorkersDevUrl)
        ? storedProdUrl.trim()
        : ((storedUrl != null &&
                storedUrl.trim().isNotEmpty &&
                storedUrl.trim() != _legacyGenericWorkersDevUrl)
            ? storedUrl.trim()
            : defaultUrl);

    if (prodUrl.isEmpty || prodUrl == _legacyGenericWorkersDevUrl) {
      prodUrl = AppConfig.defaultApiBaseUrl;
    }

    final storedProdReminder = await store.read(AppConfig.prodShiftReminderKey);
    final storedProdVibrations = await store.read(AppConfig.prodVibrationsKey);

    final prodReminderMinutes =
        int.tryParse(storedProdReminder ?? storedReminder ?? '0') ?? 0;

    final prodVibrationsEnabled =
        (storedProdVibrations ?? storedHaptics) != 'false';

    final prodToken = (storedProdToken != null && storedProdToken.trim().isNotEmpty)
        ? storedProdToken.trim()
        : (storedToken?.trim() ?? '');

    final rawEnv = storedEnv?.trim();
    final environment = rawEnv == 'demo' ? 'demo' : 'production';

    final String activeUrl;
    final String activeToken;
    final int activeReminderMinutes;
    final bool activeVibrationsEnabled;
    final bool isConfigured;

    if (environment == 'demo') {
      activeUrl = AppConfig.demoApiBaseUrl;
      activeToken = AppConfig.demoToken;
      activeReminderMinutes = prodReminderMinutes;
      activeVibrationsEnabled = prodVibrationsEnabled;
      isConfigured = true;
    } else {
      activeUrl = prodUrl;
      activeToken = prodToken;
      activeReminderMinutes = prodReminderMinutes;
      activeVibrationsEnabled = prodVibrationsEnabled;
      isConfigured = activeToken.isNotEmpty && activeUrl.isNotEmpty;
    }

    const legacyObsoleteKeys = [
      'admin_auth_token',
      'prod_admin_auth_token',
      'staging_admin_auth_token',
      'planned_shift_minutes',
    ];
    for (final legacyKey in legacyObsoleteKeys) {
      if ((await store.read(legacyKey)) != null) {
        await store.delete(legacyKey);
      }
    }

    if (isConfigured) {
      await widgetSync.syncCredentials(
        baseUrl: activeUrl,
        deviceToken: activeToken,
        vibrationsEnabled: activeVibrationsEnabled,
      );
    }

    return AppSettings(
      baseUrl: activeUrl,
      deviceToken: activeToken,
      isConfigured: isConfigured,
      vibrationsEnabled: activeVibrationsEnabled,
      shiftReminderMinutes: activeReminderMinutes,
      environment: environment,
      prodUrl: prodUrl,
      prodToken: prodToken,
      prodReminderMinutes: prodReminderMinutes,
      prodVibrationsEnabled: prodVibrationsEnabled,
    );
  }

  Future<void> saveSettings({
    required String prodToken,
    required String environment,
    bool prodVibrationsEnabled = true,
    int prodShiftReminderMinutes = 0,
    bool vibrationsEnabled = true,
    int shiftReminderMinutes = 0,
  }) async {
    final store = ref.read(credentialStoreProvider);
    final widgetSync = ref.read(widgetSyncServiceProvider);

    const cleanProdUrl = AppConfig.defaultApiBaseUrl;
    final cleanProdToken = prodToken.trim();

    final cleanEnv = environment == 'demo' ? 'demo' : 'production';
    final isDemo = cleanEnv == 'demo';
    final activeUrl = isDemo ? AppConfig.demoApiBaseUrl : cleanProdUrl;
    final activeToken = isDemo ? AppConfig.demoToken : cleanProdToken;
    final activeReminder = prodShiftReminderMinutes > 0
        ? prodShiftReminderMinutes
        : shiftReminderMinutes;
    final activeVibrations = prodVibrationsEnabled;
    final isConfigured = isDemo || (activeToken.isNotEmpty && activeUrl.isNotEmpty);

    // Persist environment configuration
    await store.write(_prodUrlStorageKey, cleanProdUrl);
    await store.write(_prodTokenStorageKey, cleanProdToken);
    await store.write(_envStorageKey, cleanEnv);

    await store.write(
        AppConfig.prodShiftReminderKey, prodShiftReminderMinutes.toString());
    await store.write(
        AppConfig.prodVibrationsKey, prodVibrationsEnabled.toString());

    // Also persist active credentials to legacy keys for widget & background readers
    await store.write(_baseUrlStorageKey, activeUrl);
    await store.write(_tokenStorageKey, activeToken);

    await store.write(_hapticsStorageKey, activeVibrations.toString());
    await store.write(_reminderStorageKey, activeReminder.toString());

    await widgetSync.syncCredentials(
      baseUrl: activeUrl,
      deviceToken: activeToken,
      vibrationsEnabled: activeVibrations,
    );

    state = AsyncValue.data(
      AppSettings(
        baseUrl: activeUrl,
        deviceToken: activeToken,
        isConfigured: isConfigured,
        vibrationsEnabled: activeVibrations,
        shiftReminderMinutes: activeReminder,
        environment: cleanEnv,
        prodUrl: cleanProdUrl,
        prodToken: cleanProdToken,
        prodReminderMinutes: prodShiftReminderMinutes,
        prodVibrationsEnabled: prodVibrationsEnabled,
      ),
    );
  }

  Future<void> enterDemoMode() async {
    final current = state.value;
    await saveSettings(
      prodToken: current?.prodToken ?? '',
      environment: 'demo',
      prodVibrationsEnabled: current?.prodVibrationsEnabled ?? true,
      prodShiftReminderMinutes: current?.prodReminderMinutes ?? 0,
      vibrationsEnabled: current?.vibrationsEnabled ?? true,
      shiftReminderMinutes: current?.shiftReminderMinutes ?? 0,
    );
  }
}

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
