import 'package:billable/api/api_client.dart';
import 'package:billable/api/mock_api_client.dart';
import 'package:billable/api/models.dart';
import 'package:billable/config/app_config.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/settings/settings_notifier.dart';
import 'package:billable/features/shell/app_shell.dart';
import 'package:billable/services/platform/platform_services.dart';
import 'package:billable/services/platform/widget_sync_service.dart';
import 'package:billable/theme/cobalt_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingWidgetSyncService implements WidgetSyncService {
  String? lastBaseUrl;
  String? lastToken;
  bool? lastClockedIn;

  @override
  Future<bool> syncCredentials({
    required String baseUrl,
    required String deviceToken,
    bool vibrationsEnabled = true,
  }) async {
    lastBaseUrl = baseUrl;
    lastToken = deviceToken;
    return true;
  }

  @override
  Future<Map<String, String>?> getWidgetCredentials() async {
    if (lastBaseUrl == null || lastToken == null) return null;
    return {'baseUrl': lastBaseUrl!, 'deviceToken': lastToken!};
  }

  @override
  Future<bool> syncWidgetStatus({
    required bool isClockedIn,
    String? syncTime,
  }) async {
    lastClockedIn = isClockedIn;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MockApiClient', () {
    test('seeds realistic completed shifts for the current month', () async {
      final now = DateTime.utc(2026, 4, 15, 10, 0);
      final client = MockApiClient(clock: () => now);

      final status = await client.getLiveStatus();
      expect(status.isClockedOut, isTrue);
      expect(status.monthSeconds, greaterThanOrEqualTo(55 * 3600));
      expect(status.monthSeconds, lessThanOrEqualTo(65 * 3600));
      expect(status.paceStatus, isNotNull);
      expect(status.monthProgress, isNotNull);

      final events = await client.getEvents(
        from: DateTime.utc(2026, 4, 1),
        to: now,
      );
      expect(events.length, 18); // 9 completed shifts
      expect(events.any((e) => e.location == 'remote'), isTrue);
      expect(events.any((e) => e.location == 'in-office'), isTrue);
    });

    test('supports clock-in, target adjust, clock-out, undo, and reset', () async {
      var now = DateTime.utc(2026, 4, 15, 10, 0);
      final client = MockApiClient(clock: () => now);

      // Clock in with 8h target
      final clockedIn = await client.clockIn(
        requestId: 'req-in-1',
        location: 'in-office',
        targetMinutes: 480,
      );
      expect(clockedIn.isClockedIn, isTrue);
      expect(clockedIn.activeLocation, 'in-office');
      expect(clockedIn.targetClockOutUtc, isNotNull);
      expect(clockedIn.latestEvent?.eventType, 'clock_in');
      expect(clockedIn.targetProgress, isNotNull);

      // Adjust target +30m
      final adjusted = await client.updateShiftTarget(deltaMinutes: 30);
      expect(
        adjusted.targetClockOutUtc,
        clockedIn.targetClockOutUtc!.add(const Duration(minutes: 30)),
      );

      // Set explicit target
      final setTarget = await client.updateShiftTarget(targetMinutes: 360);
      expect(
        setTarget.targetClockOutUtc,
        clockedIn.activeSince!.add(const Duration(minutes: 360)),
      );

      // Clear target
      final cleared = await client.updateShiftTarget(clearTarget: true);
      expect(cleared.targetClockOutUtc, isNull);

      // Advance 2 hours and clock out
      now = now.add(const Duration(hours: 2));
      final clockedOut = await client.clockOut(requestId: 'req-out-1');
      expect(clockedOut.isClockedOut, isTrue);
      expect(clockedOut.todaySeconds, 2 * 3600);
      final clockOutEventId = clockedOut.latestEvent!.id;

      // Undo within 5-minute grace period restores clocked_in state
      now = now.add(const Duration(minutes: 2));
      final undone = await client.undo(
        eventId: clockOutEventId,
        requestId: 'req-undo-1',
      );
      expect(undone.success, isTrue);
      expect(undone.undoneEventId, clockOutEventId);
      expect(undone.status.isClockedIn, isTrue);

      // Undo past 5-minute grace period throws 409
      now = now.add(const Duration(hours: 3));
      final lateClockOut = await client.clockOut(requestId: 'req-out-2');
      now = now.add(const Duration(minutes: 6));
      await expectLater(
        () => client.undo(
          eventId: lateClockOut.latestEvent!.id,
          requestId: 'req-undo-2',
        ),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'UNDO_WINDOW_EXPIRED')),
      );

      // Reset restores original seeded shifts and clocked_out state
      client.reset();
      final afterReset = await client.getStatus();
      expect(afterReset.isClockedOut, isTrue);
      final resetEvents = await client.getEvents(
        from: DateTime.utc(2026, 4, 1),
        to: now,
      );
      expect(resetEvents.length, 18);
    });

    test('returns synthetic contract profile and report data without network', () async {
      final client = MockApiClient(clock: () => DateTime.utc(2026, 4, 15, 12, 0));

      final profile = await client.getContractProfile();
      expect(profile['isDemo'], isTrue);
      expect(await client.getLatestReport(), isNull);

      final report = await client.generateReport(
        format: 'xlsx',
        preset: 'full',
      );
      expect(report.bytes, isNotEmpty);
      expect(report.filename, 'demo-report-full.xlsx');
      expect(report.totalShifts, 9);
      expect(report.totalHours, greaterThan(50));

      final latest = await client.getLatestReport();
      expect(latest, isNotNull);
      expect(latest!['filename'], 'demo-report-full.xlsx');
    });
  });

  group('Demo mode wiring', () {
    test('production mode uses regular ApiClient, demo mode uses MockApiClient without token', () async {
      final widgetSync = _RecordingWidgetSyncService();
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'production',
        AppConfig.prodDeviceTokenKey: 'prod-token',
      });

      final container = ProviderContainer(
        overrides: [
          widgetSyncServiceProvider.overrideWithValue(widgetSync),
        ],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.future);
      final prodClient = container.read(apiClientProvider);
      expect(prodClient, isA<ApiClient>());
      expect(prodClient, isNot(isA<MockApiClient>()));

      // Enter demo mode with no tokens configured
      await container.read(settingsProvider.notifier).enterDemoMode();
      final demoSettings = container.read(settingsProvider).value!;
      expect(demoSettings.environment, 'demo');
      expect(demoSettings.isConfigured, isTrue);
      expect(demoSettings.baseUrl, AppConfig.demoApiBaseUrl);
      expect(demoSettings.deviceToken, AppConfig.demoToken);
      expect(widgetSync.lastBaseUrl, AppConfig.demoApiBaseUrl);
      expect(widgetSync.lastToken, AppConfig.demoToken);

      final demoClient = container.read(apiClientProvider);
      expect(demoClient, isA<MockApiClient>());
    });

    testWidgets('renders Cobalt AppShell with DEMO badge and no BILLABLE wordmark in demo mode', (tester) async {
      final widgetSync = _RecordingWidgetSyncService();
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'demo',
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider.overrideWithValue(widgetSync),
          ],
          child: MaterialApp(
            theme: buildCobaltTheme(),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DEMO'), findsOneWidget);
      expect(find.text('BILLABLE'), findsNothing);
    });
  });
}
