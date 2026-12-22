import 'package:billable/api/models.dart';
import 'package:billable/features/history/shift_model.dart';
import 'package:billable/features/history/shift_stats.dart';
import 'package:flutter_test/flutter_test.dart';

ShiftRecord _shift({
  required String id,
  required DateTime localStart,
  required int minutes,
  required String location,
}) {
  final startUtc = localStart.toUtc();
  final endUtc = localStart.add(Duration(minutes: minutes)).toUtc();
  return ShiftRecord(
    clockIn: TrackingEvent(
      id: '$id-in',
      requestId: '$id-req-in',
      userId: 'u1',
      eventType: 'clock_in',
      source: 'flutter_app',
      occurredAtUtc: startUtc,
      createdAtUtc: startUtc,
      location: location,
    ),
    clockOut: TrackingEvent(
      id: '$id-out',
      requestId: '$id-req-out',
      userId: 'u1',
      eventType: 'clock_out',
      source: 'flutter_app',
      occurredAtUtc: endUtc,
      createdAtUtc: endUtc,
      location: location,
    ),
    duration: Duration(minutes: minutes),
  );
}

void main() {
  group('computeShiftStats', () {
    test('returns clean empty defaults when no valid shifts exist', () {
      final summary = computeShiftStats(
        [
          // Ghost shift (<5m) must be ignored
          _shift(
            id: 'ghost',
            localStart: DateTime(2026, 12, 15, 9, 0),
            minutes: 3,
            location: 'remote',
          ),
        ],
        now: DateTime(2026, 12, 22, 12, 0),
      );

      expect(summary.totalShifts, 0);
      expect(summary.avgShiftMinutes, 0);
      expect(summary.avgStartMinutesOfDay, 9 * 60 + 30);
      expect(summary.peakDayLabel, '—');
      expect(summary.officePercent, 0);
      expect(summary.remotePercent, 0);
      expect(summary.longestStreakDays, 0);
      expect(summary.weeklyRhythm.length, 7);
      expect(summary.typicalWindows.length, 7);
      expect(summary.heatmapWeeks.length, 12);
      expect(summary.heatmapWeeks.every((w) => w.length == 7), isTrue);
    });

    test('computes KPIs, location split, streak, rhythm, windows, and heatmap', () {
      final now = DateTime(2026, 12, 22, 15, 0); // Tuesday
      final shifts = [
        // Mon Dec 14: 6h office (09:00–15:00)
        _shift(
          id: 's1',
          localStart: DateTime(2026, 12, 14, 9, 0),
          minutes: 360,
          location: 'in-office',
        ),
        // Tue Dec 15: 8h remote (10:00–18:00)
        _shift(
          id: 's2',
          localStart: DateTime(2026, 12, 15, 10, 0),
          minutes: 480,
          location: 'remote',
        ),
        // Wed Dec 16: 6h office (09:00–15:00) -> 3-day streak
        _shift(
          id: 's3',
          localStart: DateTime(2026, 12, 16, 9, 0),
          minutes: 360,
          location: 'in-office',
        ),
        // Mon Dec 21: 4h remote (11:00–15:00) -> makes Mon total 10h (peak day)
        _shift(
          id: 's4',
          localStart: DateTime(2026, 12, 21, 11, 0),
          minutes: 240,
          location: 'remote',
        ),
        // Ghost shift (<5m) -> ignored
        _shift(
          id: 'ghost',
          localStart: DateTime(2026, 12, 22, 9, 0),
          minutes: 4,
          location: 'in-office',
        ),
        // Out of 90-day window -> ignored
        _shift(
          id: 'old',
          localStart: DateTime(2026, 8, 1, 9, 0),
          minutes: 480,
          location: 'in-office',
        ),
      ];

      final summary = computeShiftStats(shifts, now: now);

      expect(summary.totalShifts, 4);
      // (360 + 480 + 360 + 240) / 4 = 360
      expect(summary.avgShiftMinutes, 360);
      // (540 + 600 + 540 + 660) / 4 = 585 (09:45)
      expect(summary.avgStartMinutesOfDay, 585);
      // Mon = 600m, Tue = 480m, Wed = 360m
      expect(summary.peakDayLabel, 'Mon');
      expect(summary.officePercent, 50);
      expect(summary.remotePercent, 50);
      expect(summary.longestStreakDays, 3);

      // Weekly rhythm normalized to Mon (600m): 360m office, 240m remote
      final monRhythm = summary.weeklyRhythm[0];
      expect(monRhythm.officeFraction, closeTo(0.6, 0.001));
      expect(monRhythm.remoteFraction, closeTo(0.4, 0.001));
      expect(summary.weeklyRhythm[1].remoteFraction, closeTo(0.8, 0.001));
      expect(summary.weeklyRhythm[6].officeFraction, 0);

      // Typical window for Monday: avg start 10:00, avg end 15:00
      final monWin = summary.typicalWindows[0];
      expect(monWin.hasData, isTrue);
      expect(monWin.startHour, closeTo(10.0, 0.001));
      expect(monWin.endHour, closeTo(15.0, 0.001));
      expect(monWin.majorityOffice, isTrue);
      expect(summary.typicalWindows[4].hasData, isFalse);

      // Heatmap ends on current week (12 weeks x 7 days), Mon Dec 21 is last week index 0
      expect(summary.heatmapWeeks.length, 12);
      final currentWeekMon = summary.heatmapWeeks.last[0];
      expect(currentWeekMon.date, DateTime(2026, 12, 21));
      expect(currentWeekMon.hours, closeTo(4.0, 0.001));
      expect(currentWeekMon.location, 'remote');
    });
  });
}
