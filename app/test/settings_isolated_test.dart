import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:billable/config/app_config.dart';
import 'package:billable/features/settings/settings_dialog.dart';
import 'package:billable/features/settings/settings_notifier.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Isolated Settings Tests', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'production',
        AppConfig.prodDeviceTokenKey: 'prod-token-1234',
        AppConfig.prodShiftReminderKey: '10',
        AppConfig.prodVibrationsKey: 'true',
        'admin_auth_token': 'legacy-admin',
        'prod_admin_auth_token': 'legacy-prod-admin',
        'staging_admin_auth_token': 'legacy-staging-admin',
        'planned_shift_minutes': '120',
      });
    });

    test('SettingsNotifier loads, persists production/demo settings, and cleans legacy keys', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final AppSettings initial =
          (await container.read(settingsProvider.future))!;

      expect(initial.environment, 'production');
      expect(initial.baseUrl, AppConfig.defaultApiBaseUrl);
      expect(initial.deviceToken, 'prod-token-1234');
      expect(initial.isConfigured, isTrue);
      expect(initial.shiftReminderMinutes, 10);
      expect(initial.vibrationsEnabled, isTrue);

      const storage = FlutterSecureStorage();
      expect(await storage.read(key: 'admin_auth_token'), isNull);
      expect(await storage.read(key: 'prod_admin_auth_token'), isNull);
      expect(await storage.read(key: 'staging_admin_auth_token'), isNull);
      expect(await storage.read(key: 'planned_shift_minutes'), isNull);

      // Save changes and switch to demo mode
      await container.read(settingsProvider.notifier).saveSettings(
            prodToken: 'updated-prod-token',
            environment: 'demo',
            prodShiftReminderMinutes: 15,
            prodVibrationsEnabled: false,
          );

      final AppSettings demoActive = container.read(settingsProvider).value!;
      expect(demoActive.environment, 'demo');
      expect(demoActive.deviceToken, AppConfig.demoToken);
      expect(demoActive.baseUrl, AppConfig.demoApiBaseUrl);
      expect(demoActive.isConfigured, isTrue);

      // Verify Production values were preserved in state
      expect(demoActive.prodToken, 'updated-prod-token');
      expect(demoActive.prodReminderMinutes, 15);
      expect(demoActive.prodVibrationsEnabled, isFalse);

      // Switch environment back to production
      await container.read(settingsProvider.notifier).saveSettings(
            prodToken: demoActive.prodToken,
            environment: 'production',
            prodShiftReminderMinutes: demoActive.prodReminderMinutes,
            prodVibrationsEnabled: demoActive.prodVibrationsEnabled,
          );

      final AppSettings prodActive = container.read(settingsProvider).value!;
      expect(prodActive.environment, 'production');
      expect(prodActive.deviceToken, 'updated-prod-token');
      expect(prodActive.shiftReminderMinutes, 15);
      expect(prodActive.vibrationsEnabled, isFalse);
      expect(prodActive.baseUrl, AppConfig.defaultApiBaseUrl);
    });

    test('SettingsNotifier falls back to production when stored environment is staging', () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'staging',
        AppConfig.prodDeviceTokenKey: 'prod-token-fallback',
      });

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final AppSettings loaded = await container.read(settingsProvider.future);
      expect(loaded.environment, 'production');
      expect(loaded.baseUrl, AppConfig.defaultApiBaseUrl);
      expect(loaded.deviceToken, 'prod-token-fallback');
      expect(loaded.isConfigured, isTrue);
    });

    testWidgets('SettingsDialog renders locked API Base URL and 2-way Production/Demo selector', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SettingsDialog(),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Production'), findsOneWidget);
      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('Staging'), findsNothing);

      // Check that "API Base URL" is present as a label, not an editable text input with hint
      expect(find.text('API Base URL'), findsOneWidget);
      expect(find.text(AppConfig.defaultApiBaseUrl), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byTooltip('Copy API URL'), findsOneWidget);

      // Switch to Demo
      await tester.tap(find.text('Demo'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('demo_mode_info_card')), findsOneWidget);
      expect(find.byKey(const Key('reset_demo_data_button')), findsOneWidget);
    });
  });
}
