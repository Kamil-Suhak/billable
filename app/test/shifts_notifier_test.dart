import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:work_hours_mobile/api/models.dart';
import 'package:work_hours_mobile/features/clock/clock_notifier.dart';
import 'package:work_hours_mobile/features/clock/time_tracking_repository.dart';
import 'package:work_hours_mobile/features/history/shifts_notifier.dart';

class _FakeHistoryRepository implements TimeTrackingRepository {
  final List<({DateTime from, DateTime to})> requestedRanges = [];
  final List<TrackingEvent> allEvents;

  _FakeHistoryRepository(this.allEvents);

  @override
  Future<List<TrackingEvent>> fetchEvents(DateTime from, DateTime to) async {
    requestedRanges.add((from: from, to: to));
    return allEvents
        .where((e) =>
            !e.occurredAtUtc.isBefore(from) && !e.occurredAtUtc.isAfter(to))
        .toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('computeShiftHistoryWindow', () {
    test('includes full October range when called in December', () {
      final dec11 = DateTime.utc(2026, 12, 11, 12, 0);
      final window = computeShiftHistoryWindow(dec11);

      // Oct 1 00:00 Warsaw CEST is Sep 30 22:00 UTC
      expect(window.from, DateTime.utc(2026, 9, 30, 22, 0));
      expect(window.to, DateTime.utc(2026, 12, 11, 15, 0));
      expect(window.to.difference(window.from).inDays, lessThanOrEqualTo(92));
    });

    test('clamps span to <= 92 days on 31-day boundary dates', () {
      for (final date in [
        DateTime.utc(2026, 12, 31, 23, 0),
        DateTime.utc(2026, 10, 31, 23, 0),
        DateTime.utc(2026, 8, 31, 23, 0),
        DateTime.utc(2026, 1, 31, 23, 0),
      ]) {
        final window = computeShiftHistoryWindow(date);
        expect(
          window.to.difference(window.from),
          lessThanOrEqualTo(const Duration(days: 92)),
        );
      }
    });
  });

  group('ShiftsNotifier.loadEarlierShifts', () {
    test('fetches preceding 90-day chunk and merges shifts without duplicates',
        () async {
      final now = DateTime.now().toUtc();
      final recentStart = now.subtract(const Duration(days: 2, hours: 8));
      final recentEnd = now.subtract(const Duration(days: 2));
      final olderStart = now.subtract(const Duration(days: 110, hours: 8));
      final olderEnd = now.subtract(const Duration(days: 110));

      final repo = _FakeHistoryRepository([
        TrackingEvent(
          id: 'old-in',
          requestId: 'r1',
          userId: 'u',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: olderStart,
          createdAtUtc: olderStart,
        ),
        TrackingEvent(
          id: 'old-out',
          requestId: 'r2',
          userId: 'u',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: olderEnd,
          createdAtUtc: olderEnd,
        ),
        TrackingEvent(
          id: 'new-in',
          requestId: 'r3',
          userId: 'u',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: recentStart,
          createdAtUtc: recentStart,
        ),
        TrackingEvent(
          id: 'new-out',
          requestId: 'r4',
          userId: 'u',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: recentEnd,
          createdAtUtc: recentEnd,
        ),
      ]);

      final container = ProviderContainer(
        overrides: [
          timeTrackingRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(shiftsProvider.future);
      expect(initial.length, 1);
      expect(initial.first.clockIn.id, 'new-in');

      final added =
          await container.read(shiftsProvider.notifier).loadEarlierShifts();
      expect(added, 2);

      final updated = container.read(shiftsProvider).value!;
      expect(updated.length, 2);
      expect(updated.map((s) => s.clockIn.id), ['new-in', 'old-in']);
      expect(repo.requestedRanges.length, 2);
      expect(
        repo.requestedRanges[1].to
            .difference(repo.requestedRanges[1].from)
            .inDays,
        90,
      );
    });
  });
}
