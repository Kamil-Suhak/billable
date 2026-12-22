import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:billable/config/app_config.dart';
import 'package:billable/features/settings/settings_screen.dart';
import 'package:billable/features/settings/version_check_provider.dart';
import 'package:billable/services/platform/platform_services.dart';
import 'package:billable/services/platform/widget_sync_service.dart';
import 'package:billable/theme/cobalt_theme.dart';
import 'package:billable/theme/cobalt_tokens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VersionInfo unit tests', () {
    test('formats checking state correctly', () {
      const info = VersionInfo(
        currentVersion: '1.2.3',
        isChecking: true,
      );
      expect(info.latestDisplay, 'checking...');
      expect(info.currentDisplay, 'v1.2.3');
      expect(
        info.displayText,
        'Latest version: checking... | Current version: v1.2.3',
      );
    });

    test('formats error / unavailable state correctly', () {
      const info = VersionInfo(
        currentVersion: '1.2.3',
        isError: true,
      );
      expect(info.latestDisplay, 'unavailable');
      expect(
        info.displayText,
        'Latest version: unavailable | Current version: v1.2.3',
      );
      expect(info.isUpToDate, isFalse);
    });

    test('formats up-to-date version correctly', () {
      const info = VersionInfo(
        currentVersion: '1.2.3',
        latestVersion: 'v1.2.3',
        hasUpdate: false,
      );
      expect(info.latestDisplay, 'v1.2.3');
      expect(info.currentDisplay, 'v1.2.3');
      expect(info.isUpToDate, isTrue);
      expect(
        info.displayText,
        'Latest version: v1.2.3 | Current version: v1.2.3',
      );
      expect(info.hasUpdate, isFalse);
    });

    test('formats update available version correctly', () {
      const info = VersionInfo(
        currentVersion: '1.2.3',
        latestVersion: 'v1.2.4',
        hasUpdate: true,
      );
      expect(info.latestDisplay, 'v1.2.4');
      expect(info.isUpToDate, isFalse);
      expect(
        info.displayText,
        'Latest version: v1.2.4 | Current version: v1.2.3',
      );
      expect(info.hasUpdate, isTrue);
    });
  });

  group('versionCheckProvider integration tests', () {
    test('fetches latest version and detects available update', () async {
      final mockClient = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.github.com/repos/Kamil-Suhak/billable/releases/latest',
        );
        return http.Response(
          '{"tag_name": "v99.0.0", "name": "Billable v99.0.0"}',
          200,
        );
      });

      final container = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(mockClient),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(versionCheckProvider.future);
      expect(result.latestVersion, 'v99.0.0');
      expect(result.hasUpdate, isTrue);
      expect(result.isError, isFalse);
    });

    test('fetches latest version and detects match (no update)', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          '{"tag_name": "v${AppConfig.appVersion}"}',
          200,
        );
      });

      final container = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(mockClient),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(versionCheckProvider.future);
      expect(result.latestVersion, 'v${AppConfig.appVersion}');
      expect(result.hasUpdate, isFalse);
      expect(result.isError, isFalse);
    });

    test('handles HTTP errors gracefully', () async {
      final mockClient = MockClient((request) async {
        return http.Response('Rate limit exceeded', 403);
      });

      final container = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(mockClient),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(versionCheckProvider.future);
      expect(result.isError, isTrue);
      expect(result.latestVersion, isNull);
    });
  });

  group('SettingsScreen Version Footer Widget Test', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'production',
        AppConfig.prodDeviceTokenKey: 'test-token',
      });
    });

    testWidgets('renders update available status in amber without Cobalt Instrument suffix',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            versionCheckProvider.overrideWith((ref) => const VersionInfo(
                  currentVersion: '1.2.3',
                  latestVersion: 'v1.2.4',
                  hasUpdate: true,
                )),
          ],
          child: MaterialApp(
            theme: buildCobaltTheme(),
            home: Scaffold(
              body: SettingsScreen(
                onBack: () {},
                onOpenContracts: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Billable v${AppConfig.appVersion}'), findsOneWidget);
      expect(find.textContaining('Cobalt Instrument'), findsNothing);
      final updateFinder = find.text('Update v1.2.4');
      expect(updateFinder, findsOneWidget);
      expect(tester.widget<Text>(updateFinder).style?.color, CobaltColors.officeSoft);
    });

    testWidgets('renders up-to-date status in emerald when latest version matches current',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            versionCheckProvider.overrideWith((ref) => const VersionInfo(
                  currentVersion: '1.2.3',
                  latestVersion: 'v1.2.3',
                  hasUpdate: false,
                )),
          ],
          child: MaterialApp(
            theme: buildCobaltTheme(),
            home: Scaffold(
              body: SettingsScreen(
                onBack: () {},
                onOpenContracts: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final statusFinder = find.text('● Up to date');
      expect(statusFinder, findsOneWidget);
      expect(tester.widget<Text>(statusFinder).style?.color, CobaltColors.remoteSoft);
    });

    testWidgets('renders offline status gracefully on version check error',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            versionCheckProvider.overrideWith((ref) => const VersionInfo(
                  currentVersion: '1.2.3',
                  isError: true,
                )),
          ],
          child: MaterialApp(
            theme: buildCobaltTheme(),
            home: Scaffold(
              body: SettingsScreen(
                onBack: () {},
                onOpenContracts: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('● Offline'), findsOneWidget);
    });
  });
}
