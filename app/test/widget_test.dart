import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:billable/api/api_client.dart';
import 'package:billable/api/models.dart';
import 'package:billable/features/clock/clock_notifier.dart';
import 'package:billable/features/clock/clock_screen.dart';
import 'package:billable/features/settings/settings_notifier.dart';
import 'package:billable/features/settings/version_check_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ClockScreen Widget Tests', () {
    testWidgets(
        'displays clocked-out state with clock-in enabled and clock-out disabled',
        (WidgetTester tester) async {
      final mockStatus = WorkStatus(
        state: WorkState.clockedOut,
        activeSince: null,
        serverTime: DateTime.parse('2026-10-03T10:00:00Z'),
        todaySeconds: 14400, // 4 hours
        monthSeconds: 72000, // 20 hours
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(
              () => _MockStatusNotifier(AsyncValue.data(mockStatus)),
            ),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Billable'), findsOneWidget);
      expect(find.text('CLOCKED OUT'), findsOneWidget);
      expect(find.textContaining('4h 0m'), findsOneWidget);

      final clockInBtn = tester
          .widget<ElevatedButton>(find.byKey(const Key('clock_in_button')));
      final clockOutBtn = tester
          .widget<ElevatedButton>(find.byKey(const Key('clock_out_button')));

      expect(clockInBtn.enabled, isTrue);
      expect(clockOutBtn.enabled, isFalse);
    });

    testWidgets(
        'displays clocked-in state with clock-in disabled and clock-out enabled',
        (WidgetTester tester) async {
      final mockStatus = WorkStatus(
        state: WorkState.clockedIn,
        activeSince: DateTime.parse('2026-10-03T08:00:00Z'),
        serverTime: DateTime.parse('2026-10-03T10:00:00Z'),
        todaySeconds: 7200,
        monthSeconds: 7200,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(
              () => _MockStatusNotifier(AsyncValue.data(mockStatus)),
            ),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('CLOCKED IN'), findsOneWidget);
      expect(find.textContaining('Started at'), findsOneWidget);

      final clockInBtn = tester
          .widget<ElevatedButton>(find.byKey(const Key('clock_in_button')));
      final clockOutBtn = tester
          .widget<ElevatedButton>(find.byKey(const Key('clock_out_button')));

      expect(clockInBtn.enabled, isFalse);
      expect(clockOutBtn.enabled, isTrue);
    });

    testWidgets('renders error view with retry button on failure',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(
              () => _MockStatusNotifier(
                AsyncValue.error(
                    Exception('Network unreachable'), StackTrace.current),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );

      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Connection or Server Error'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets(
        'keeps cached content visible when subsequent refresh fails with error',
        (WidgetTester tester) async {
      bool shouldFail = false;
      final mockClient = MockClient((request) async {
        if (!shouldFail &&
            (request.url.path.endsWith('/api/v1/live') ||
                request.url.path.endsWith('/api/v1/status'))) {
          return http.Response(
            jsonEncode({
              'state': 'clocked_out',
              'serverTime': '2026-10-03T10:00:00Z',
              'todaySeconds': 14400,
              'monthSeconds': 72000,
            }),
            200,
          );
        }
        return http.Response('Service Unavailable', 503);
      });

      FlutterSecureStorage.setMockInitialValues({});

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            httpClientProvider.overrideWithValue(mockClient),
            settingsProvider.overrideWith(() => _StaticSettingsNotifier()),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('CLOCKED OUT'), findsOneWidget);
      expect(find.textContaining('4h 0m'), findsOneWidget);

      shouldFail = true;
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();

      // Cached content remains visible instead of being replaced by full-screen error
      expect(find.text('CLOCKED OUT'), findsOneWidget);
      expect(find.textContaining('4h 0m'), findsOneWidget);
      expect(find.text('Connection or Server Error'), findsNothing);
    });

    testWidgets(
        'displays undo button and opens confirmation dialog when within grace period',
        (WidgetTester tester) async {
      final now = DateTime.now().toUtc();
      final mockStatus = WorkStatus(
        state: WorkState.clockedIn,
        activeSince: now,
        serverTime: now,
        todaySeconds: 0,
        monthSeconds: 0,
        latestEvent: LatestEventSummary(
          id: 'evt-12345678-abcd',
          eventType: 'clock_in',
          occurredAtUtc: now.subtract(const Duration(minutes: 1)),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentStatusProvider.overrideWith(
              () => _MockStatusNotifier(AsyncValue.data(mockStatus)),
            ),
          ],
          child: const MaterialApp(
            home: ClockScreen(enableAnimations: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byKey(const Key('undo_button')), findsOneWidget);
      expect(find.text('Undo Clock In'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('undo_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('undo_button')));
      await tester.pumpAndSettle();

      expect(find.text('Revert Action'), findsOneWidget);
      expect(find.text('Confirm Undo'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });
  });

  group('ApiClient Timeout Tests', () {
    test('ApiClient throws TimeoutException when HTTP request hangs', () async {
      final hangingClient = MockClient((request) {
        return Completer<http.Response>().future;
      });

      final client = ApiClient(
        baseUrl: 'https://mock.work.com',
        token: 'tok',
        httpClient: hangingClient,
        requestTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        client.getStatus(),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('ApiClient sanitizes path traversal from Content-Disposition filenames', () async {
      expect(
        ApiClient.sanitizeReportFilename('../../secret.xlsx'),
        equals('secret.xlsx'),
      );
      expect(
        ApiClient.sanitizeReportFilename('..', fallback: 'fallback.xlsx'),
        equals('fallback.xlsx'),
      );
      expect(
        ApiClient.sanitizeReportFilename('.hidden', fallback: 'fallback.xlsx'),
        equals('fallback.xlsx'),
      );

      final client = ApiClient(
        baseUrl: 'https://mock.work.com',
        token: 'tok',
        httpClient: MockClient((request) async {
          return http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {
              'content-disposition':
                  'attachment; filename="../../outside/evil name?.xlsx"',
              'x-total-hours': '8',
              'x-total-shifts': '1',
            },
          );
        }),
      );

      final result = await client.generateReport();
      expect(result.filename, equals('evil_name_.xlsx'));
    });
  });
}

class _StaticSettingsNotifier extends SettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings(
        baseUrl: 'https://mock.work.com',
        deviceToken: 'tok-test',
        isConfigured: true,
      );
}

class _MockStatusNotifier extends CurrentStatusNotifier {
  final AsyncValue<WorkStatus> _initialState;
  _MockStatusNotifier(this._initialState);

  @override
  Future<WorkStatus> build() {
    if (_initialState.hasError) {
      return Future<WorkStatus>.error(
        _initialState.error!,
        _initialState.stackTrace,
      );
    }
    if (_initialState.isLoading) {
      return Completer<WorkStatus>().future;
    }
    return Future<WorkStatus>.value(_initialState.value!);
  }
}
