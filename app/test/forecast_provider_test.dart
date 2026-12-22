import 'dart:convert';
import 'dart:typed_data';
import 'package:billable/api/api_client.dart';
import 'package:billable/api/mock_api_client.dart';
import 'package:billable/api/models.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/reports/forecast_provider.dart';
import 'package:billable/services/platform/platform_services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeWidgetSyncService implements WidgetSyncService {
  int syncCalls = 0;

  @override
  Future<bool> syncCredentials({
    required String baseUrl,
    required String deviceToken,
    bool vibrationsEnabled = true,
  }) async =>
      true;

  @override
  Future<Map<String, String>?> getWidgetCredentials() async => null;

  @override
  Future<bool> syncWidgetStatus({
    required bool isClockedIn,
    String? syncTime,
  }) async {
    syncCalls += 1;
    return true;
  }
}

void main() {
  group('Forecast DTOs & ApiClient HTTP contract', () {
    test('handles GET /api/v1/forecast/widget 200 and 304 Not Modified', () async {
      final mockHttp = MockClient((request) async {
        expect(request.url.path, '/api/v1/forecast/widget');
        if (request.headers['If-None-Match'] == 'W/"widget-1"') {
          return http.Response('', 304, headers: {'etag': 'W/"widget-1"'});
        }
        return http.Response(
          jsonEncode({
            'month': '2027-01',
            'state': 'clocked_out',
            'recordedMinutes': 4380,
            'goalMinutes': 7200,
            'recordedUniqueDays': 11,
            'maxZalacznikDays': 23,
            'goalHitProbability': 0.86,
            'projectedFinishDate': '2027-01-29',
            'planDriftMinutes': -90,
            'nextShift': {
              'date': '2027-01-20',
              'label': 'Wed, Jan 20',
              'minutes': 480,
              'location': 'in-office',
              'state': 'auto',
            },
            'upcomingWeek': [
              {
                'date': '2027-01-20',
                'dow': 'Wed',
                'minutes': 480,
                'location': 'in-office',
                'status': 'planned',
              },
            ],
            'generatedAtUtc': '2027-01-19T10:15:00Z',
          }),
          200,
          headers: {'etag': 'W/"widget-1"', 'content-type': 'application/json'},
        );
      });

      final client = ApiClient(
        baseUrl: 'https://example.com',
        token: 'tok',
        httpClient: mockHttp,
      );

      final first = await client.getWidgetForecast();
      expect(first.notModified, isFalse);
      expect(first.etag, 'W/"widget-1"');
      expect(first.snapshot?.recordedMinutes, 4380);
      expect(first.snapshot?.planDriftMinutes, -90);
      expect(first.snapshot?.upcomingWeek.first.location, 'in-office');

      final second = await client.getWidgetForecast(ifNoneMatch: first.etag);
      expect(second.notModified, isTrue);
      expect(second.snapshot, isNull);
    });

    test('parses SwitchLocationResult and uploads signature PNG bytes', () async {
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/v1/shift/switch-location') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['newLocation'], 'remote');
          expect(body['commuteMinutes'], 25);
          return http.Response(
            jsonEncode({
              'state': 'clocked_in',
              'changed': true,
              'previousLocation': 'in-office',
              'newLocation': 'remote',
              'commuteMinutes': 25,
              'clockOutAtUtc': '2027-01-19T17:00:00Z',
              'newClockInAtUtc': '2027-01-19T17:25:00Z',
              'activeSince': '2027-01-19T17:25:00Z',
              'targetClockOutUtc': '2027-01-19T21:25:00Z',
              'serverTime': '2027-01-19T17:00:00Z',
              'todaySeconds': 14400,
              'monthSeconds': 14400,
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/reports/assets/signature' &&
            request.method == 'PUT') {
          expect(request.headers['content-type'], 'image/png');
          expect(request.bodyBytes.length, 8);
          return http.Response(
            jsonEncode({'exists': true, 'sizeBytes': 8}),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final client = ApiClient(
        baseUrl: 'https://example.com',
        token: 'tok',
        httpClient: mockHttp,
      );

      final sw = await client.switchLocation(
        requestId: 'req-1',
        newLocation: 'remote',
        commuteMinutes: 25,
      );
      expect(sw.previousLocation, 'in-office');
      expect(sw.newLocation, 'remote');
      expect(sw.commuteMinutes, 25);
      expect(sw.status.targetClockOutUtc, DateTime.parse('2027-01-19T21:25:00Z'));

      final meta = await client.uploadSignatureAsset(
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );
      expect(meta.exists, isTrue);
      expect(meta.sizeBytes, 8);
    });
  });

  group('MockApiClient forecasting & switch-location', () {
    test('supports 120h upcoming regime, exact forecast sums, plan persistence, and switch-location', () async {
      final fixedNow = DateTime.utc(2026, 12, 22, 10, 0);
      final mock = MockApiClient(clock: () => fixedNow);

      final profile = await mock.getContractProfileModel();
      expect(profile.regimes, hasLength(2));
      expect(profile.assets?.signature.exists, isTrue);
      expect(profile.assets?.template.exists, isTrue);

      final janForecast = await mock.forecastMonth(
        month: '2027-01',
        strategy: ForecastStrategy.habit,
        roundingMinutes: 60,
      );
      expect(janForecast.regime.monthlyHours, 120);
      expect(janForecast.summary.goalMinutes, 7200);
      expect(janForecast.summary.totalMinutes, 7200);
      expect(janForecast.summary.isFeasible, isTrue);

      // Clock in at office with 8h target, walk home 25m after 4h
      await mock.clockIn(
        requestId: 'in-1',
        location: 'in-office',
        targetMinutes: 480,
      );
      final sw = await mock.switchLocation(
        requestId: 'sw-1',
        newLocation: 'remote',
        commuteMinutes: 25,
      );
      expect(sw.previousLocation, 'in-office');
      expect(sw.newLocation, 'remote');
      expect(
        sw.status.targetClockOutUtc,
        fixedNow.add(const Duration(minutes: 25 + 480)),
      );
    });
  });

  group('ForecastPlannerNotifier (headless Riverpod)', () {
    test('loads month, cycles states, pins with reflow, and saves + triggers widget sync', () async {
      final fixedNow = DateTime.utc(2026, 12, 22, 10, 0);
      final mock = MockApiClient(clock: () => fixedNow);
      final widgetSync = _FakeWidgetSyncService();

      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(mock),
          widgetSyncServiceProvider.overrideWithValue(widgetSync),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(forecastPlannerProvider.notifier);
      await notifier.loadMonth('2027-01');

      final initial = container.read(forecastPlannerProvider);
      expect(initial.forecast?.summary.totalMinutes, 7200);
      expect(initial.isDirty, isFalse);

      // Cycle Jan 20 auto -> excluded
      await notifier.cycleDayState('2027-01-20');
      final afterExclude = container.read(forecastPlannerProvider);
      expect(afterExclude.excludedDates.contains('2027-01-20'), isTrue);
      expect(afterExclude.isDirty, isTrue);
      final jan20 = afterExclude.forecast!.days.firstWhere((d) => d.date == '2027-01-20');
      expect(jan20.state, PlannerDayState.excluded);
      expect(jan20.minutes, 0);

      // Pin Jan 27 to 480m immediately
      notifier.pinDayMinutes('2027-01-27', 480, immediate: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final afterPin = container.read(forecastPlannerProvider);
      expect(afterPin.pinnedShifts['2027-01-27'], 480);

      // Save and verify widget sync trigger fired
      final saved = await notifier.saveAndSyncPlan();
      expect(saved, isNotNull);
      expect(container.read(forecastPlannerProvider).isDirty, isFalse);
      expect(widgetSync.syncCalls, 1);

      // Reload month verifies saved plan hydration
      await notifier.loadMonth('2027-01');
      final reloaded = container.read(forecastPlannerProvider);
      expect(reloaded.excludedDates.contains('2027-01-20'), isTrue);
      expect(reloaded.pinnedShifts['2027-01-27'], 480);
    });
  });
}
