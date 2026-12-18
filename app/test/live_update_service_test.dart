import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_updates/live_updates.dart';
import 'package:billable/api/models.dart';
import 'package:billable/config/app_config.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/clock/clock_screen.dart';
import 'package:billable/features/settings/settings_dialog.dart';
import 'package:billable/services/platform/live_update_service_android.dart';
import 'package:billable/services/platform/platform_services.dart';

class _FakeLiveUpdateService implements LiveUpdateService {
  final bool supported;
  final LiveUpdatePromotionState promotionState;
  final List<WorkStatus> syncedStatuses = [];
  int endCount = 0;
  int openSettingsCount = 0;
  int openFloatingCardCount = 0;
  WorkStatus? lastFloatingCardStatus;
  void Function(String actionId)? onForegroundAction;
  void Function(String route)? onTap;

  _FakeLiveUpdateService({
    this.supported = true,
    this.promotionState = const LiveUpdatePromotionState(
      isSupported: true,
      canPostPromoted: true,
      isPromoted: true,
      hasActiveUpdate: true,
    ),
  });

  @override
  bool get isSupportedPlatform => supported;

  @override
  Future<void> initialize({
    void Function(String actionId)? onForegroundAction,
    void Function(String route)? onTap,
  }) async {
    this.onForegroundAction = onForegroundAction;
    this.onTap = onTap;
  }

  @override
  Future<void> syncStatus(WorkStatus status) async {
    syncedStatuses.add(status);
  }

  @override
  Future<void> endActiveShift() async {
    endCount++;
  }

  @override
  Future<LiveUpdatePromotionState> getPromotionState() async => promotionState;

  @override
  Future<bool> isPromoted() async => promotionState.effectivePromoted;

  @override
  Future<bool> openSettings() async {
    openSettingsCount++;
    return true;
  }

  @override
  Future<bool> openFloatingCard({WorkStatus? status}) async {
    openFloatingCardCount++;
    lastFloatingCardStatus = status;
    return true;
  }

  @override
  void dispose() {}
}

class _FixedStatusNotifier extends CurrentStatusNotifier {
  final WorkStatus _status;
  _FixedStatusNotifier(this._status);

  @override
  Future<WorkStatus> build() async => _status;

  void emitStatus(WorkStatus next) {
    state = AsyncData(next);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiveShiftViewData & LiveUpdateContent Mapping Tests', () {
    test('maps active shift with future target to MetricStyle countdown without shortCriticalText', () {
      final now = DateTime.utc(2026, 12, 18, 12, 0);
      final activeSince = DateTime.utc(2026, 12, 18, 9, 0);
      final targetUtc = DateTime.utc(2026, 12, 18, 17, 0);

      final status = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'in-office',
        activeSince: activeSince,
        targetClockOutUtc: targetUtc,
        serverTime: now,
        todaySeconds: 10800,
        monthSeconds: 36000,
        targetProgress: 0.375,
      );

      final content = buildBillableLiveUpdateContent(status, now: now);

      expect(content.title, 'Active Shift');
      expect(content.caption, 'In-Office');
      expect(content.route, liveUpdateFloatingCardRoute);
      expect(content.progress, closeTo(0.375, 0.001));
      expect(content.timer?.countsDown, isTrue);
      expect(content.criticalMetric, 0);

      expect(content.metrics.length, 3);
      expect(content.metrics[0].label, 'Left');
      expect(content.metrics[0].kind, LiveUpdateMetricKind.timer);
      expect(content.metrics[1].label, 'Ends');
      expect(content.metrics[1].kind, LiveUpdateMetricKind.text);
      expect(content.metrics[2].label, 'Mode');
      expect(content.metrics[2].value, 'In-Office');

      expect(content.actions.length, 3);
      expect(content.actions[0].id, liveUpdateActionAdd30m);
      expect(content.actions[0].opensApp, isFalse);
      expect(content.actions[1].id, liveUpdateActionDetails);
      expect(content.actions[1].opensApp, isTrue);
      expect(content.actions[2].id, liveUpdateActionClockOut);
      expect(content.actions[2].opensApp, isFalse);
      expect(content.actions[2].requiresUnlock, isTrue);

      final android = content.android!;
      expect(android.shortCriticalText, isNull);
      expect(android.maxDuration, isNull);
      expect(android.removeAtCountdownEnd, isFalse);
      expect(android.mode, AndroidLiveUpdateMode.liveUpdate);
      expect(android.smallIcon, const LiveUpdateIcon.native('ic_stat_billable'));

      // Passes live_updates built-in cross-platform lint check with zero issues!
      expect(content.check(), isEmpty);
    });

    test('maps open shift (no target) to stopwatch metric with Ends=Open', () {
      final now = DateTime.utc(2026, 12, 18, 11, 30);
      final activeSince = DateTime.utc(2026, 12, 18, 9, 0);

      final status = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'remote',
        activeSince: activeSince,
        targetClockOutUtc: null,
        serverTime: now,
        todaySeconds: 9000,
        monthSeconds: 36000,
      );

      final content = buildBillableLiveUpdateContent(status, now: now);

      expect(content.title, 'Active Shift');
      expect(content.timer?.countsDown, isFalse);
      expect(content.progress, isNull);
      expect(content.metrics[0].label, 'Elapsed');
      expect(content.metrics[0].kind, LiveUpdateMetricKind.stopwatch);
      expect(content.metrics[1].value, 'Open');
      expect(content.metrics[2].value, 'Remote');
      expect(content.check(), isEmpty);
    });

    test('maps overtime shift (target in past) to caution stopwatch without dismissing', () {
      final now = DateTime.utc(2026, 12, 18, 18, 15);
      final activeSince = DateTime.utc(2026, 12, 18, 9, 0);
      final targetUtc = DateTime.utc(2026, 12, 18, 17, 0);

      final status = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'remote',
        activeSince: activeSince,
        targetClockOutUtc: targetUtc,
        serverTime: now,
        todaySeconds: 33300,
        monthSeconds: 72000,
      );

      final content = buildBillableLiveUpdateContent(status, now: now);

      expect(content.title, 'Target Reached');
      expect(content.timer?.countsDown, isFalse);
      expect(content.metrics[0].kind, LiveUpdateMetricKind.stopwatch);
      expect(content.metrics[0].semanticStyle, LiveUpdateSemanticStyle.caution);
      expect(content.android?.removeAtCountdownEnd, isFalse);
      expect(content.android?.maxDuration, isNull);
      expect(content.check(), isEmpty);
    });

    test('buildFloatingCardSnapshotArgs serializes active shift snapshot cleanly', () {
      final activeSince = DateTime.utc(2026, 12, 18, 9, 0);
      final targetUtc = DateTime.utc(2026, 12, 18, 17, 0);
      final status = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'in-office',
        activeSince: activeSince,
        targetClockOutUtc: targetUtc,
        serverTime: DateTime.utc(2026, 12, 18, 10, 0),
        todaySeconds: 3600,
        monthSeconds: 36000,
      );

      final args = buildFloatingCardSnapshotArgs(status);
      expect(args['isClockedIn'], isTrue);
      expect(args['activeSinceMs'], activeSince.millisecondsSinceEpoch);
      expect(args['targetEndMs'], targetUtc.millisecondsSinceEpoch);
      expect(args['location'], 'in-office');
      expect(args['todaySeconds'], 3600);
      expect(buildFloatingCardSnapshotArgs(null), isEmpty);
    });

    test('NoOpLiveUpdateService is safe no-op for Web and desktop', () async {
      const service = NoOpLiveUpdateService();
      expect(service.isSupportedPlatform, isFalse);
      expect(await service.isPromoted(), isFalse);
      expect(await service.openSettings(), isFalse);
      expect(await service.openFloatingCard(), isFalse);
      await service.initialize();
      await service.endActiveShift();
    });
  });

  group('SettingsDialog Live Updates Row Tests', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'production',
        AppConfig.prodDeviceTokenKey: 'prod-token-1234',
      });
    });

    testWidgets('shows Promoted status and triggers Notification Settings + Preview Floating Card',
        (tester) async {
      final fakeLiveUpdates = _FakeLiveUpdateService(
        supported: true,
        promotionState: const LiveUpdatePromotionState(
          isSupported: true,
          canPostPromoted: true,
          isPromoted: true,
          hasActiveUpdate: true,
        ),
      );
      final activeStatus = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'remote',
        activeSince: DateTime.utc(2026, 12, 18, 9, 0),
        targetClockOutUtc: DateTime.utc(2026, 12, 18, 17, 0),
        serverTime: DateTime.utc(2026, 12, 18, 12, 0),
        todaySeconds: 10800,
        monthSeconds: 36000,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            liveUpdateServiceProvider.overrideWithValue(fakeLiveUpdates),
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            currentStatusProvider.overrideWith(
              () => _FixedStatusNotifier(activeStatus),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  ref.watch(currentStatusProvider);
                  return const SettingsDialog();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('live_updates_settings_section')), findsOneWidget);
      expect(find.text('Live Updates'), findsOneWidget);
      expect(find.text('Promoted'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('live_updates_open_settings_button')),
      );
      await tester.tap(find.byKey(const Key('live_updates_open_settings_button')));
      await tester.pump();
      expect(fakeLiveUpdates.openSettingsCount, 1);

      await tester.ensureVisible(
        find.byKey(const Key('live_updates_preview_card_button')),
      );
      await tester.tap(find.byKey(const Key('live_updates_preview_card_button')));
      await tester.pump();
      expect(fakeLiveUpdates.openFloatingCardCount, 1);
      expect(fakeLiveUpdates.lastFloatingCardStatus?.isClockedIn, isTrue);
    });

    testWidgets('shows Not promoted when active shift is not promoted', (tester) async {
      final fakeLiveUpdates = _FakeLiveUpdateService(
        supported: true,
        promotionState: const LiveUpdatePromotionState(
          isSupported: true,
          canPostPromoted: true,
          isPromoted: false,
          hasActiveUpdate: true,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            liveUpdateServiceProvider.overrideWithValue(fakeLiveUpdates),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Not promoted'), findsOneWidget);
    });

    testWidgets('disables Preview Floating Card when device token is empty', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        AppConfig.environmentKey: 'production',
      });
      final fakeLiveUpdates = _FakeLiveUpdateService(supported: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            liveUpdateServiceProvider.overrideWithValue(fakeLiveUpdates),
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final previewFinder = find.byKey(const Key('live_updates_preview_card_button'));
      expect(previewFinder, findsOneWidget);
      final buttonBefore = tester.widget<TextButton>(previewFinder);
      expect(buttonBefore.onPressed, isNull);

      await tester.enterText(find.byType(TextFormField), 'valid-token-abc');
      await tester.pump();

      final buttonAfter = tester.widget<TextButton>(previewFinder);
      expect(buttonAfter.onPressed, isNotNull);
    });

    testWidgets('hides Live Updates section when unsupported (e.g. Web)', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            liveUpdateServiceProvider
                .overrideWithValue(const NoOpLiveUpdateService()),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('live_updates_settings_section')), findsNothing);
    });
  });

  group('ClockScreen LiveUpdateService Sync Tests', () {
    testWidgets('syncs active shift status and handles foreground Details tap', (tester) async {
      final fakeLiveUpdates = _FakeLiveUpdateService(supported: true);
      final activeStatus = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'remote',
        activeSince: DateTime.utc(2026, 12, 18, 9, 0),
        targetClockOutUtc: DateTime.utc(2026, 12, 18, 17, 0),
        serverTime: DateTime.utc(2026, 12, 18, 12, 0),
        todaySeconds: 10800,
        monthSeconds: 36000,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            liveUpdateServiceProvider.overrideWithValue(fakeLiveUpdates),
            widgetSyncServiceProvider
                .overrideWithValue(const NoOpWidgetSyncService()),
            currentStatusProvider.overrideWith(
              () => _FixedStatusNotifier(activeStatus),
            ),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fakeLiveUpdates.syncedStatuses.length, 1);
      expect(fakeLiveUpdates.syncedStatuses.first.isClockedIn, isTrue);

      // Simulate foreground Details button tap
      fakeLiveUpdates.onForegroundAction?.call(liveUpdateActionDetails);
      await tester.pump();
      expect(fakeLiveUpdates.openFloatingCardCount, 1);

      // Simulate foreground Live Update notification tap
      fakeLiveUpdates.onTap?.call(liveUpdateFloatingCardRoute);
      await tester.pump();
      expect(fakeLiveUpdates.openFloatingCardCount, 2);
    });

    testWidgets('re-syncs Live Update when quantized targetProgress or paceStatus changes',
        (tester) async {
      final fakeLiveUpdates = _FakeLiveUpdateService(supported: true);
      final baseSince = DateTime.utc(2026, 12, 18, 9, 0);
      final baseTarget = DateTime.utc(2026, 12, 18, 17, 0);
      final notifier = _FixedStatusNotifier(
        WorkStatus(
          state: WorkState.clockedIn,
          activeLocation: 'remote',
          activeSince: baseSince,
          targetClockOutUtc: baseTarget,
          serverTime: DateTime.utc(2026, 12, 18, 12, 0),
          todaySeconds: 10800,
          monthSeconds: 36000,
          targetProgress: 0.37,
          paceStatus: 'on_track',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            liveUpdateServiceProvider.overrideWithValue(fakeLiveUpdates),
            currentStatusProvider.overrideWith(() => notifier),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(fakeLiveUpdates.syncedStatuses.length, 1);

      // Tiny change within same 5% bucket (0.37 -> 0.374 both round to 7/20) should NOT re-sync
      notifier.emitStatus(
        WorkStatus(
          state: WorkState.clockedIn,
          activeLocation: 'remote',
          activeSince: baseSince,
          targetClockOutUtc: baseTarget,
          serverTime: DateTime.utc(2026, 12, 18, 12, 1),
          todaySeconds: 10860,
          monthSeconds: 36060,
          targetProgress: 0.374,
          paceStatus: 'on_track',
        ),
      );
      await tester.pump();
      expect(fakeLiveUpdates.syncedStatuses.length, 1);

      // Crossing a 5% bucket (0.374 -> 0.45 = 9/20) MUST re-sync
      notifier.emitStatus(
        WorkStatus(
          state: WorkState.clockedIn,
          activeLocation: 'remote',
          activeSince: baseSince,
          targetClockOutUtc: baseTarget,
          serverTime: DateTime.utc(2026, 12, 18, 12, 36),
          todaySeconds: 12960,
          monthSeconds: 38160,
          targetProgress: 0.45,
          paceStatus: 'on_track',
        ),
      );
      await tester.pump();
      expect(fakeLiveUpdates.syncedStatuses.length, 2);

      // Pace transition (on_track -> overtime) MUST re-sync
      notifier.emitStatus(
        WorkStatus(
          state: WorkState.clockedIn,
          activeLocation: 'remote',
          activeSince: baseSince,
          targetClockOutUtc: baseTarget,
          serverTime: DateTime.utc(2026, 12, 18, 17, 5),
          todaySeconds: 29100,
          monthSeconds: 54300,
          targetProgress: 1.0,
          paceStatus: 'overtime',
        ),
      );
      await tester.pump();
      expect(fakeLiveUpdates.syncedStatuses.length, 3);
    });
  });
}
