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
  static const String _prodTokenStorageKey = AppConfig.prodDeviceTokenKey;
  static const String _prodUrlStorageKey = AppConfig.prodApiBaseUrlKey;
  static const String _envStorageKey = AppConfig.environmentKey;

  @override
  Future<AppSettings> build() async {
    final store = ref.read(credentialStoreProvider);
    final widgetSync = ref.read(widgetSyncServiceProvider);

    final storedProdUrl = await store.read(_prodUrlStorageKey);
    final storedProdToken = await store.read(_prodTokenStorageKey);
    final storedProdReminder = await store.read(AppConfig.prodShiftReminderKey);
    final storedProdVibrations = await store.read(AppConfig.prodVibrationsKey);
    final storedEnv = await store.read(_envStorageKey);

    final prodUrl = (storedProdUrl != null && storedProdUrl.trim().isNotEmpty)
        ? storedProdUrl.trim()
        : store.defaultBaseUrl;
    final prodToken = storedProdToken?.trim() ?? '';
    final prodReminderMinutes = int.tryParse(storedProdReminder ?? '0') ?? 0;
    final prodVibrationsEnabled = storedProdVibrations != 'false';
    final environment = storedEnv?.trim() == 'demo' ? 'demo' : 'production';
    final isDemo = environment == 'demo';

    final activeUrl = isDemo ? AppConfig.demoApiBaseUrl : prodUrl;
    final activeToken = isDemo ? AppConfig.demoToken : prodToken;
    final isConfigured =
        isDemo || (activeToken.isNotEmpty && activeUrl.isNotEmpty);

    if (isConfigured) {
      await widgetSync.syncCredentials(
        baseUrl: activeUrl,
        deviceToken: activeToken,
        vibrationsEnabled: prodVibrationsEnabled,
      );
    }

    return AppSettings(
      baseUrl: activeUrl,
      deviceToken: activeToken,
      isConfigured: isConfigured,
      vibrationsEnabled: prodVibrationsEnabled,
      shiftReminderMinutes: prodReminderMinutes,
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
    final isConfigured =
        isDemo || (activeToken.isNotEmpty && activeUrl.isNotEmpty);

    await store.write(_prodUrlStorageKey, cleanProdUrl);
    await store.write(_prodTokenStorageKey, cleanProdToken);
    await store.write(_envStorageKey, cleanEnv);
    await store.write(
        AppConfig.prodShiftReminderKey, activeReminder.toString());
    await store.write(
        AppConfig.prodVibrationsKey, prodVibrationsEnabled.toString());

    await widgetSync.syncCredentials(
      baseUrl: activeUrl,
      deviceToken: activeToken,
      vibrationsEnabled: prodVibrationsEnabled,
    );

    state = AsyncValue.data(
      AppSettings(
        baseUrl: activeUrl,
        deviceToken: activeToken,
        isConfigured: isConfigured,
        vibrationsEnabled: prodVibrationsEnabled,
        shiftReminderMinutes: activeReminder,
        environment: cleanEnv,
        prodUrl: cleanProdUrl,
        prodToken: cleanProdToken,
        prodReminderMinutes: activeReminder,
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
