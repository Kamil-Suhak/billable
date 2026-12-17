import 'package:flutter_test/flutter_test.dart';
import 'package:billable/api/models.dart';
import 'package:billable/features/history/shift_model.dart';

void main() {
  group('Shift Pairing Logic', () {
    test('correctly pairs consecutive clock_in and clock_out events', () {
      final events = [
        TrackingEvent(
          id: 'evt-1',
          requestId: 'req-1',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T08:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T08:00:00Z'),
        ),
        TrackingEvent(
          id: 'evt-2',
          requestId: 'req-2',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T16:30:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T16:30:00Z'),
        ),
      ];

      final shifts = pairEventsIntoShifts(events);

      expect(shifts.length, equals(1));
      expect(shifts[0].duration, equals(const Duration(hours: 8, minutes: 30)));
      expect(shifts[0].durationFormatted, equals('8h 30m'));
    });

    test('ignores seconds so 17:00:45 to 21:00:12 is exactly 4h 0m', () {
      final events = [
        TrackingEvent(
          id: 'evt-1',
          requestId: 'req-1',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T17:00:45.123Z'),
          createdAtUtc: DateTime.parse('2026-10-01T17:00:45.123Z'),
        ),
        TrackingEvent(
          id: 'evt-2',
          requestId: 'req-2',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T21:00:12.987Z'),
          createdAtUtc: DateTime.parse('2026-10-01T21:00:12.987Z'),
        ),
      ];

      final shifts = pairEventsIntoShifts(events);

      expect(shifts.length, equals(1));
      expect(shifts[0].duration, equals(const Duration(hours: 4)));
      expect(shifts[0].durationFormatted, equals('4h 0m'));
      expect(shifts[0].startTime.second, equals(0));
      expect(shifts[0].endTime.second, equals(0));
    });

    test('ignores trailing clock_in without clock_out', () {
      final events = [
        TrackingEvent(
          id: 'evt-1',
          requestId: 'req-1',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T08:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T08:00:00Z'),
        ),
        TrackingEvent(
          id: 'evt-2',
          requestId: 'req-2',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T12:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T12:00:00Z'),
        ),
        TrackingEvent(
          id: 'evt-3',
          requestId: 'req-3',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T13:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T13:00:00Z'),
        ),
      ];

      final shifts = pairEventsIntoShifts(events);

      expect(shifts.length, equals(1));
      expect(shifts[0].duration, equals(const Duration(hours: 4)));
    });

    test('breaks same-minute occurredAtUtc ties using createdAtUtc', () {
      final events = [
        TrackingEvent(
          id: 'evt-in-1',
          requestId: 'req-1',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T09:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T09:00:05Z'),
        ),
        // Placed out of chronological creation order in raw list:
        TrackingEvent(
          id: 'evt-in-2',
          requestId: 'req-3',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T12:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T12:00:30Z'),
        ),
        TrackingEvent(
          id: 'evt-out-1',
          requestId: 'req-2',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T12:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T12:00:05Z'),
        ),
        TrackingEvent(
          id: 'evt-out-2',
          requestId: 'req-4',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T14:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T14:00:05Z'),
        ),
      ];

      final shifts = pairEventsIntoShifts(events);

      expect(shifts.length, equals(2));
      expect(shifts[0].clockIn.id, equals('evt-in-2'));
      expect(shifts[0].clockOut.id, equals('evt-out-2'));
      expect(shifts[0].duration, equals(const Duration(hours: 2)));
      expect(shifts[1].clockIn.id, equals('evt-in-1'));
      expect(shifts[1].clockOut.id, equals('evt-out-1'));
      expect(shifts[1].duration, equals(const Duration(hours: 3)));
    });

    test('orders shifts newest first', () {
      final events = [
        TrackingEvent(
          id: 'evt-1',
          requestId: 'req-1',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T08:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T08:00:00Z'),
        ),
        TrackingEvent(
          id: 'evt-2',
          requestId: 'req-2',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-01T12:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-01T12:00:00Z'),
        ),
        TrackingEvent(
          id: 'evt-3',
          requestId: 'req-3',
          userId: 'user-1',
          eventType: 'clock_in',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-02T09:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-02T09:00:00Z'),
        ),
        TrackingEvent(
          id: 'evt-4',
          requestId: 'req-4',
          userId: 'user-1',
          eventType: 'clock_out',
          source: 'flutter_app',
          occurredAtUtc: DateTime.parse('2026-10-02T17:00:00Z'),
          createdAtUtc: DateTime.parse('2026-10-02T17:00:00Z'),
        ),
      ];

      final shifts = pairEventsIntoShifts(events);

      expect(shifts.length, equals(2));
      // First item should be the Oct 2 shift (8h)
      expect(shifts[0].duration, equals(const Duration(hours: 8)));
      // Second item should be the Oct 1 shift (4h)
      expect(shifts[1].duration, equals(const Duration(hours: 4)));
    });
  });

  group('LatestEventSummary.isWithinGracePeriod', () {
    test('tolerates slight forward server clock skew when device is behind server', () {
      final serverTime = DateTime.parse('2026-10-04T12:00:00Z');
      final event = LatestEventSummary(
        id: 'evt-1',
        eventType: 'clock_in',
        occurredAtUtc: serverTime,
      );

      // Phone clock is 500ms behind server
      final deviceNow500msBehind = serverTime.subtract(const Duration(milliseconds: 500));
      expect(event.isWithinGracePeriod(now: deviceNow500msBehind), isTrue);

      // Phone clock is 30 seconds behind server
      final deviceNow30sBehind = serverTime.subtract(const Duration(seconds: 30));
      expect(event.isWithinGracePeriod(now: deviceNow30sBehind), isTrue);

      // Phone clock is 1 minute behind server
      final deviceNow1mBehind = serverTime.subtract(const Duration(minutes: 1));
      expect(event.isWithinGracePeriod(now: deviceNow1mBehind), isTrue);
    });

    test('returns true within normal 5-minute grace window', () {
      final serverTime = DateTime.parse('2026-10-04T12:00:00Z');
      final event = LatestEventSummary(
        id: 'evt-1',
        eventType: 'clock_out',
        occurredAtUtc: serverTime,
      );

      // 2 minutes after event
      final deviceNow2m = serverTime.add(const Duration(minutes: 2));
      expect(event.isWithinGracePeriod(now: deviceNow2m), isTrue);

      // Exactly 5 minutes after event
      final deviceNow5m = serverTime.add(const Duration(minutes: 5));
      expect(event.isWithinGracePeriod(now: deviceNow5m), isTrue);
    });

    test('returns false when 5-minute grace period has expired', () {
      final serverTime = DateTime.parse('2026-10-04T12:00:00Z');
      final event = LatestEventSummary(
        id: 'evt-1',
        eventType: 'clock_out',
        occurredAtUtc: serverTime,
      );

      // 5 minutes and 1 second after event
      final deviceNowExpired = serverTime.add(const Duration(minutes: 5, seconds: 1));
      expect(event.isWithinGracePeriod(now: deviceNowExpired), isFalse);
    });

    test('returns true for retroactive (-5m offset) event created recently', () {
      final now = DateTime.parse('2026-10-04T12:00:00Z');
      final occurred5mAgo = now.subtract(const Duration(minutes: 5));
      final event = LatestEventSummary(
        id: 'evt-retro',
        eventType: 'clock_in',
        occurredAtUtc: occurred5mAgo,
        createdAtUtc: now,
      );

      // Immediately after action (diff on createdAtUtc is 0s)
      expect(event.isWithinGracePeriod(now: now), isTrue);

      // 4 minutes after action
      expect(event.isWithinGracePeriod(now: now.add(const Duration(minutes: 4))), isTrue);

      // 6 minutes after action (expired)
      expect(event.isWithinGracePeriod(now: now.add(const Duration(minutes: 6))), isFalse);
    });

    test('returns true for post-dated (+5m offset) event created recently', () {
      final now = DateTime.parse('2026-10-04T12:00:00Z');
      final occurred5mInFuture = now.add(const Duration(minutes: 5));
      final event = LatestEventSummary(
        id: 'evt-future',
        eventType: 'clock_in',
        occurredAtUtc: occurred5mInFuture,
        createdAtUtc: now,
      );

      // Immediately after action
      expect(event.isWithinGracePeriod(now: now), isTrue);

      // 4 minutes after action
      expect(event.isWithinGracePeriod(now: now.add(const Duration(minutes: 4))), isTrue);

      // 6 minutes after action (expired)
      expect(event.isWithinGracePeriod(now: now.add(const Duration(minutes: 6))), isFalse);
    });
  });
}
