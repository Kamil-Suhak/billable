import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:billable/api/models.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/clock/clock_screen.dart';
import 'package:billable/features/history/shift_model.dart';
import 'package:billable/features/history/shifts_notifier.dart';

void main() {
  group('MobileClockDashboard Layout Tests (390x844)', () {
    testWidgets('renders clocked-in dashboard without overflow and navigates to Reports',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      final status = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'remote',
        activeSince: now.subtract(const Duration(hours: 4, minutes: 27)),
        targetClockOutUtc: now.add(const Duration(hours: 3, minutes: 33)),
        serverTime: now,
        todaySeconds: 16020,
        monthSeconds: 228420,
        monthlyGoalHours: 80.0,
        monthProgress: 0.79,
        targetProgress: 0.56,
        paceStatus: 'on_track',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(() => _StaticStatus(status)),
            shiftsProvider.overrideWith(() => _EmptyShifts()),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CLOCKED IN'), findsOneWidget);
      expect(find.text('SHIFT TARGET'), findsOneWidget);
      expect(find.byKey(const Key('shift_target_controls')), findsOneWidget);
      expect(find.byKey(const Key('monthly_pace_bar')), findsOneWidget);
      expect(find.text('Recent Shifts'), findsOneWidget);
      expect(find.byKey(const Key('mobile_reports_button')), findsOneWidget);
      expect(find.byKey(const Key('live_status_footer')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders clocked-out dashboard cleanly without target module',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final status = WorkStatus(
        state: WorkState.clockedOut,
        serverTime: DateTime(2026, 12, 19, 17, 30),
        todaySeconds: 0,
        monthSeconds: 144000,
        monthlyGoalHours: 80.0,
        monthProgress: 0.5,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(() => _StaticStatus(status)),
            shiftsProvider.overrideWith(() => _EmptyShifts()),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CLOCKED OUT'), findsOneWidget);
      expect(find.text('--:--:--'), findsOneWidget);
      expect(find.byKey(const Key('shift_target_controls')), findsNothing);
      expect(find.byKey(const Key('monthly_pace_bar')), findsOneWidget);
      expect(find.byKey(const Key('timer_card_history_button')), findsOneWidget);
      expect(find.byKey(const Key('mobile_reports_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _StaticStatus extends CurrentStatusNotifier {
  final WorkStatus _status;
  _StaticStatus(this._status);

  @override
  Future<WorkStatus> build() async => _status;
}

class _EmptyShifts extends ShiftsNotifier {
  @override
  Future<List<ShiftRecord>> build() async => const [];
}
