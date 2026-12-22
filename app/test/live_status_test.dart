import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:billable/api/api_client.dart';
import 'package:billable/api/models.dart';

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
}
