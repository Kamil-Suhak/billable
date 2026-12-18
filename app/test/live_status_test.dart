import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:billable/api/api_client.dart';
import 'package:billable/api/models.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/clock/clock_screen.dart';
import 'package:billable/features/clock/widgets/current_shift_timer_card.dart';
import 'package:billable/features/clock/widgets/live_status_footer.dart';

void main() {
  group('Billable 2.0 Live Status Model & API Tests', () {
    test('WorkStatus.fromJson parses full /api/v1/live payload', () {
      final status = WorkStatus.fromJson({
        'state': 'clocked_in',
        'activeLocation': 'in-office',
        'activeSince': '2026-10-12T08:00:00Z',
        'targetClockOutUtc': '2026-10-12T16:00:00Z',
        'serverTime': '2026-10-12T12:00:00Z',
        'version': 7,
        'elapsedSeconds': 14400,
        'remainingTargetSeconds': 14400,
        'targetProgress': 0.5,
        'todaySeconds': 14400,
        'monthSeconds': 210240, // 58.4h
        'monthlyGoalHours': 80,
        'monthProgress': 0.73,
        'paceStatus': 'on_track',
        'latestEvent': {
          'id': 'evt-1',
          'eventType': 'clock_in',
          'occurredAtUtc': '2026-10-12T08:00:00Z',
          'createdAtUtc': '2026-10-12T08:00:00Z',
          'location': 'in-office',
        },
      });

      expect(status.isClockedIn, isTrue);
      expect(status.activeLocation, 'in-office');
      expect(status.activeLocationLabel, 'In-Office');
      expect(status.version, 7);
      expect(status.elapsedSeconds, 14400);
      expect(status.remainingTargetSeconds, 14400);
      expect(status.targetProgress, 0.5);
      expect(status.monthlyGoalHours, 80.0);
      expect(status.monthProgress, 0.73);
      expect(status.effectiveMonthProgress, 0.73);
      expect(status.paceStatus, 'on_track');
      expect(status.latestEvent?.location, 'in-office');
    });

    test('WorkStatus.fromJson stays backwards compatible with legacy /api/v1/status payload', () {
      final status = WorkStatus.fromJson({
        'state': 'clocked_out',
        'activeSince': null,
        'targetClockOutUtc': null,
        'serverTime': '2026-10-12T12:00:00Z',
        'todaySeconds': 0,
        'monthSeconds': 144000, // 40h
      });

      expect(status.isClockedOut, isTrue);
      expect(status.activeLocation, isNull);
      expect(status.monthlyGoalHours, 80.0);
      expect(status.effectiveMonthProgress, closeTo(0.5, 0.001));
      expect(status.paceStatus, isNull);
    });

    test('ApiClient.getLiveStatus uses /api/v1/live and falls back to /api/v1/status on 404', () async {
      final visited = <String>[];
      final fallbackClient = MockClient((request) async {
        visited.add(request.url.path);
        if (request.url.path.endsWith('/api/v1/live')) {
          return http.Response(
            jsonEncode({'error': {'code': 'NOT_FOUND', 'message': 'Not found'}}),
            404,
          );
        }
        if (request.url.path.endsWith('/api/v1/status')) {
          return http.Response(
            jsonEncode({
              'state': 'clocked_in',
              'activeLocation': 'remote',
              'activeSince': '2026-10-12T08:00:00Z',
              'serverTime': '2026-10-12T10:00:00Z',
              'todaySeconds': 7200,
              'monthSeconds': 72000,
            }),
            200,
          );
        }
        return http.Response('Unexpected', 500);
      });

      final client = ApiClient(
        baseUrl: 'https://billable.test',
        token: 'tok-live',
        httpClient: fallbackClient,
      );

      final status = await client.getLiveStatus();
      expect(visited, ['/api/v1/live', '/api/v1/status']);
      expect(status.isClockedIn, isTrue);
      expect(status.activeLocationLabel, 'Remote');
      expect(status.monthlyGoalHours, 80.0);
    });
  });

  group('Billable 2.0 Live Status UI Tests', () {
    testWidgets('CurrentShiftTimerCard renders Monthly Contract Pace telemetry bar', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CurrentShiftTimerCard(
              isClockedIn: false,
              todaySeconds: 0,
              monthSeconds: 210240, // 58.4h
              monthlyGoalHours: 80.0,
              monthProgress: 0.73,
              paceStatus: 'idle',
              enablePeriodicTimer: false,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('monthly_pace_bar')), findsOneWidget);
      expect(find.text('MONTHLY PACE'), findsOneWidget);
      expect(find.text('58.4 / 80h · 73%'), findsOneWidget);
    });

    testWidgets('LiveStatusFooter renders active location and sync time when clocked in', (tester) async {
      final serverTime = DateTime(2026, 10, 12, 14, 35);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiveStatusFooter(
              isClockedIn: true,
              activeLocationLabel: 'In-Office',
              paceStatus: 'on_track',
              serverTime: serverTime,
              enableAnimation: false,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('live_status_footer')), findsOneWidget);
      expect(find.text('In-Office'), findsOneWidget);
      expect(find.text('Synced 14:35'), findsOneWidget);
    });

    testWidgets('ClockScreen integrates LiveStatusFooter and Monthly Pace bar cleanly', (tester) async {
      final mockStatus = WorkStatus(
        state: WorkState.clockedIn,
        activeLocation: 'remote',
        activeSince: DateTime.parse('2026-10-12T08:00:00Z'),
        targetClockOutUtc: DateTime.parse('2026-10-12T16:00:00Z'),
        serverTime: DateTime(2026, 10, 12, 11, 20),
        todaySeconds: 12000,
        monthSeconds: 144000, // 40.0h
        monthlyGoalHours: 80.0,
        monthProgress: 0.5,
        targetProgress: 0.42,
        paceStatus: 'on_track',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(
              () => _StaticStatusNotifier(mockStatus),
            ),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byKey(const Key('monthly_pace_bar')), findsOneWidget);
      expect(find.text('40.0 / 80h · 50%'), findsOneWidget);
      expect(find.byKey(const Key('live_status_footer')), findsOneWidget);
      expect(find.text('Remote'), findsOneWidget);
      expect(find.text('Synced 11:20'), findsOneWidget);
    });
  });
}

class _StaticStatusNotifier extends CurrentStatusNotifier {
  final WorkStatus _status;
  _StaticStatusNotifier(this._status);

  @override
  Future<WorkStatus> build() async => _status;
}
