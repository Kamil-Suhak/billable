import 'package:billable/api/models.dart';
import 'package:billable/config/app_config.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/clock/sheets/switch_location_sheet.dart';
import 'package:billable/features/settings/settings_screen.dart';
import 'package:billable/features/settings/version_check_provider.dart';
import 'package:billable/features/shell/app_shell.dart';
import 'package:billable/services/platform/platform_services.dart';
import 'package:billable/services/platform/widget_sync_service.dart';
import 'package:billable/theme/cobalt_theme.dart';
import 'package:billable/widgets/ambient_flow_background.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixedStatusNotifier extends CurrentStatusNotifier {
  final WorkStatus _status;
  _FixedStatusNotifier(this._status);

  @override
  Future<WorkStatus> build() async => _status;
}

void _useMotoG86Viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ambientFlowDurationFor', () {
    test('returns standby Duration.zero and scaled active tiers', () {
      expect(
        ambientFlowDurationFor(isClockedIn: false, remainingMinutes: 120),
        Duration.zero,
      );
      expect(
        ambientFlowDurationFor(isClockedIn: true, remainingMinutes: 300),
        const Duration(seconds: 16),
      );
      expect(
        ambientFlowDurationFor(isClockedIn: true, remainingMinutes: 200),
        const Duration(seconds: 11),
      );
      expect(
        ambientFlowDurationFor(isClockedIn: true, remainingMinutes: 90),
        const Duration(milliseconds: 7500),
      );
      expect(
        ambientFlowDurationFor(isClockedIn: true, remainingMinutes: 30),
        const Duration(seconds: 5),
      );
      expect(
        ambientFlowDurationFor(isClockedIn: true, remainingMinutes: 0),
        const Duration(milliseconds: 3200),
      );
      expect(
        ambientFlowDurationFor(isClockedIn: true, remainingMinutes: -15),
        const Duration(milliseconds: 3200),
      );
    });
  });

  group('Cobalt Instrument UI on Motorola G86 viewport (412x915)', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'demo',
      });
    });

    testWidgets('standby Clock omits Ready to log and navigates cleanly across all tabs and pushed sub-pages',
        (tester) async {
      _useMotoG86Viewport(tester);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            versionCheckProvider.overrideWith(
              (ref) => const VersionInfo(
                currentVersion: AppConfig.appVersion,
                latestVersion: 'v${AppConfig.appVersion}',
                hasUpdate: false,
              ),
            ),
          ],
          child: MaterialApp(
            theme: buildCobaltTheme(),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Clock (Standby)
      expect(find.text('Ready to log'), findsNothing);
      expect(find.textContaining('Clock In'), findsOneWidget);
      expect(find.text('BILLABLE'), findsNothing);
      expect(find.text('DEMO'), findsOneWidget);

      // Plan tab
      await tester.tap(find.text('Plan'));
      await tester.pumpAndSettle();
      expect(find.text('Smart Autofill'), findsOneWidget);
      expect(find.textContaining('Bayesian'), findsNothing);
      expect(find.textContaining('23 rows'), findsNothing);
      expect(find.text('Frontload'), findsNothing);

      // Shifts tab + push Stats (bottom bar hidden)
      await tester.tap(find.text('Shifts'));
      await tester.pumpAndSettle();
      expect(find.text('Stats & Patterns'), findsOneWidget);

      await tester.tap(find.text('Stats & Patterns'));
      await tester.pumpAndSettle();
      expect(find.text('Plan'), findsNothing); // bottom nav hidden on sub-page
      await tester.tap(find.text('Shifts'));
      await tester.pumpAndSettle();
      expect(find.text('Plan'), findsOneWidget); // bottom nav restored

      // Reports tab (.docx and .xlsx)
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Generate & Download'), findsOneWidget);

      final xlsxOption = find.textContaining('Excel');
      if (xlsxOption.evaluate().isNotEmpty) {
        await tester.tap(xlsxOption.first);
        await tester.pumpAndSettle();
        expect(find.text('Generate & Download .xlsx'), findsOneWidget);
      }

      // Settings (bottom bar hidden, balanced header without Live pill)
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Reports'), findsNothing); // bottom nav hidden
      expect(find.text('Billable v${AppConfig.appVersion}'), findsOneWidget);
      expect(find.textContaining('Cobalt Instrument'), findsNothing);

      // Contracts & Profiles pushed from Settings
      await tester.tap(find.text('Contracts & Profiles'));
      await tester.pumpAndSettle();
      expect(find.text('Contracts & Profiles'), findsOneWidget);
      expect(find.text('Reports'), findsNothing);

      expect(tester.takeException(), isNull);
    });

    testWidgets('active Clock renders Undo Clock In below Clock Out and SwitchLocationSheet shows break chips',
        (tester) async {
      _useMotoG86Viewport(tester);
      final nowUtc = DateTime.now().toUtc();
      final activeStatus = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'in-office',
        activeSince: nowUtc.subtract(const Duration(minutes: 2)),
        targetClockOutUtc: nowUtc.add(const Duration(hours: 6)),
        serverTime: nowUtc,
        todaySeconds: 120,
        monthSeconds: 36000,
        monthlyGoalHours: 120,
        latestEvent: LatestEventSummary(
          id: 'evt-in-1',
          eventType: 'clock_in',
          occurredAtUtc: nowUtc.subtract(const Duration(seconds: 40)),
          createdAtUtc: nowUtc.subtract(const Duration(seconds: 40)),
          location: 'in-office',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            currentStatusProvider.overrideWith(
              () => _FixedStatusNotifier(activeStatus),
            ),
          ],
          child: MaterialApp(
            theme: buildCobaltTheme(),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      final clockOutFinder = find.text('Clock Out');
      final undoFinder = find.textContaining('Undo Clock In');
      expect(clockOutFinder, findsOneWidget);
      expect(undoFinder, findsOneWidget);

      // Undo Clock In must sit below Clock Out
      expect(
        tester.getTopLeft(undoFinder).dy,
        greaterThan(tester.getBottomLeft(clockOutFinder).dy - 1),
      );

      // Verify SwitchLocationSheet directly at 412x915
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCobaltTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => SwitchLocationSheet.show(
                  context,
                  currentLocation: 'in-office',
                  shiftStartLocal: DateTime(2026, 12, 22, 9, 0),
                  targetMinutes: 450,
                  onConfirm: (_, _) async {},
                ),
                child: const Text('Open Switch'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Switch'));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('None'), findsOneWidget);
      expect(find.text('15m'), findsOneWidget);
      expect(find.text('25m'), findsOneWidget);
      expect(find.text('30m'), findsOneWidget);
      expect(find.text('New Finish'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Settings keeps fixed 148dp env container height across Live and Demo and omits top-right Live badge',
        (tester) async {
      _useMotoG86Viewport(tester);
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'production',
        AppConfig.prodDeviceTokenKey: 'tok-live-1234',
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            versionCheckProvider.overrideWith(
              (ref) => const VersionInfo(
                currentVersion: AppConfig.appVersion,
                latestVersion: 'v${AppConfig.appVersion}',
                hasUpdate: false,
              ),
            ),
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

      // In Live mode, 'Live' appears ONLY once (inside the segmented control), NOT in the header
      expect(find.text('Live'), findsOneWidget);
      expect(find.text('Demo'), findsOneWidget);

      final envBoxLive = find.byWidgetPredicate(
        (w) => w is SizedBox && w.height == 148,
      );
      expect(envBoxLive, findsOneWidget);
      final liveHeight = tester.getSize(envBoxLive).height;

      await tester.tap(find.text('Demo'));
      await tester.pumpAndSettle();

      final envBoxDemo = find.byWidgetPredicate(
        (w) => w is SizedBox && w.height == 148,
      );
      expect(envBoxDemo, findsOneWidget);
      final demoHeight = tester.getSize(envBoxDemo).height;

      expect(demoHeight, equals(liveHeight));
      expect(find.text('Reset Demo Data'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
