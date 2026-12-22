import 'dart:math' as math;
import 'shift_model.dart';

class RhythmDayStat {
  final String letter;
  final double officeFraction;
  final double remoteFraction;

  const RhythmDayStat({
    required this.letter,
    required this.officeFraction,
    required this.remoteFraction,
  });
}

class WeekdayWindowStat {
  final String dayLabel;
  final double startHour; // e.g. 9.5
  final double endHour; // e.g. 17.0
  final bool hasData;
  final bool majorityOffice;

  const WeekdayWindowStat({
    required this.dayLabel,
    required this.startHour,
    required this.endHour,
    required this.hasData,
    required this.majorityOffice,
  });
}

class HeatmapCellStat {
  final DateTime date;
  final double hours;
  final String? location; // null | 'remote' | 'in-office'

  const HeatmapCellStat({
    required this.date,
    required this.hours,
    required this.location,
  });
}

class ShiftStatsSummary {
  final int totalShifts;
  final int avgShiftMinutes;
  final int avgStartMinutesOfDay;
  final String peakDayLabel;
  final int officePercent;
  final int remotePercent;
  final int longestStreakDays;
  final List<RhythmDayStat> weeklyRhythm;
  final List<WeekdayWindowStat> typicalWindows;
  final List<List<HeatmapCellStat>> heatmapWeeks;

  const ShiftStatsSummary({
    required this.totalShifts,
    required this.avgShiftMinutes,
    required this.avgStartMinutesOfDay,
    required this.peakDayLabel,
    required this.officePercent,
    required this.remotePercent,
    required this.longestStreakDays,
    required this.weeklyRhythm,
    required this.typicalWindows,
    required this.heatmapWeeks,
  });
}

const List<String> _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const List<String> _dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Aggregates pure 90-day analytics from [shifts] for the Cobalt Stats screen.
ShiftStatsSummary computeShiftStats(
  List<ShiftRecord> shifts, {
  DateTime? now,
}) {
  final todayLocal = now ?? DateTime.now();
  final todayDate = DateTime(todayLocal.year, todayLocal.month, todayLocal.day);
  final cutoff = todayDate.subtract(const Duration(days: 90));

  // Ignore <5m ghost shifts so averages stay accurate.
  final valid = shifts.where((s) {
    final start = s.startTime;
    return s.duration.inMinutes >= 5 && !start.isBefore(cutoff);
  }).toList();

  final totalShifts = valid.length;
  final totalMinutes = valid.fold<int>(0, (sum, s) => sum + s.duration.inMinutes);
  final avgShiftMinutes = totalShifts > 0 ? (totalMinutes / totalShifts).round() : 0;

  final totalStartMins = valid.fold<int>(
    0,
    (sum, s) => sum + s.startTime.hour * 60 + s.startTime.minute,
  );
  final avgStartMinutesOfDay =
      totalShifts > 0 ? (totalStartMins / totalShifts).round() : 9 * 60 + 30;

  int officeShifts = 0;
  final dowTotal = List<int>.filled(7, 0);
  final dowOffice = List<int>.filled(7, 0);
  final dowRemote = List<int>.filled(7, 0);
  final dowStarts = List<List<int>>.generate(7, (_) => []);
  final dowEnds = List<List<int>>.generate(7, (_) => []);

  final activeDates = <DateTime>{};
  final byDate = <DateTime, ({int mins, int officeMins, int remoteMins})>{};

  for (final s in valid) {
    final idx = s.startTime.weekday - 1; // Mon=0..Sun=6
    final mins = s.duration.inMinutes;
    dowTotal[idx] += mins;
    if (s.isInOffice) {
      officeShifts++;
      dowOffice[idx] += mins;
    } else {
      dowRemote[idx] += mins;
    }
    final startM = s.startTime.hour * 60 + s.startTime.minute;
    dowStarts[idx].add(startM);
    dowEnds[idx].add(math.min(24 * 60, startM + mins));

    final dayKey = DateTime(s.startTime.year, s.startTime.month, s.startTime.day);
    activeDates.add(dayKey);
    final prev = byDate[dayKey] ?? (mins: 0, officeMins: 0, remoteMins: 0);
    byDate[dayKey] = (
      mins: prev.mins + mins,
      officeMins: prev.officeMins + (s.isInOffice ? mins : 0),
      remoteMins: prev.remoteMins + (s.isInOffice ? 0 : mins),
    );
  }

  final officePct =
      totalShifts > 0 ? ((officeShifts / totalShifts) * 100).round() : 0;
  final remotePct = totalShifts > 0 ? (100 - officePct) : 0;

  // Peak day by total logged minutes
  int peakIdx = 0;
  for (var i = 1; i < 7; i++) {
    if (dowTotal[i] > dowTotal[peakIdx]) peakIdx = i;
  }
  final peakDayLabel = totalShifts > 0 ? _dayLabels[peakIdx] : '—';

  // Longest consecutive active-day streak
  final sortedDates = activeDates.toList()..sort();
  int longestStreak = 0;
  int currentStreak = 0;
  DateTime? prevDate;
  for (final d in sortedDates) {
    if (prevDate != null && d.difference(prevDate).inDays == 1) {
      currentStreak++;
    } else {
      currentStreak = 1;
    }
    if (currentStreak > longestStreak) longestStreak = currentStreak;
    prevDate = d;
  }

  // Weekly rhythm stacked fractions normalized to busiest weekday
  final maxDowMins = dowTotal.fold<int>(0, math.max);
  final rhythm = List<RhythmDayStat>.generate(7, (i) {
    if (maxDowMins == 0) {
      return RhythmDayStat(
        letter: _dayLetters[i],
        officeFraction: 0,
        remoteFraction: 0,
      );
    }
    return RhythmDayStat(
      letter: _dayLetters[i],
      officeFraction: dowOffice[i] / maxDowMins,
      remoteFraction: dowRemote[i] / maxDowMins,
    );
  });

  // Typical start/end windows per weekday
  final windows = List<WeekdayWindowStat>.generate(7, (i) {
    if (dowStarts[i].isEmpty) {
      return WeekdayWindowStat(
        dayLabel: _dayLabels[i],
        startHour: 9,
        endHour: 17,
        hasData: false,
        majorityOffice: false,
      );
    }
    final avgS = dowStarts[i].reduce((a, b) => a + b) / dowStarts[i].length;
    final avgE = dowEnds[i].reduce((a, b) => a + b) / dowEnds[i].length;
    return WeekdayWindowStat(
      dayLabel: _dayLabels[i],
      startHour: avgS / 60.0,
      endHour: math.max((avgS + 30) / 60.0, avgE / 60.0),
      hasData: true,
      majorityOffice: dowOffice[i] > dowRemote[i],
    );
  });

  // 12-week Mon–Sun heatmap ending on the current week's Sunday
  final thisWeekMonday =
      todayDate.subtract(Duration(days: todayDate.weekday - 1));
  final firstMonday = thisWeekMonday.subtract(const Duration(days: 7 * 11));
  final heatmapWeeks = List<List<HeatmapCellStat>>.generate(12, (w) {
    final weekMon = firstMonday.add(Duration(days: w * 7));
    return List<HeatmapCellStat>.generate(7, (d) {
      final date = weekMon.add(Duration(days: d));
      final entry = byDate[date];
      if (entry == null || entry.mins <= 0) {
        return HeatmapCellStat(date: date, hours: 0, location: null);
      }
      final loc = entry.officeMins >= entry.remoteMins ? 'in-office' : 'remote';
      return HeatmapCellStat(
        date: date,
        hours: entry.mins / 60.0,
        location: loc,
      );
    });
  });

  return ShiftStatsSummary(
    totalShifts: totalShifts,
    avgShiftMinutes: avgShiftMinutes,
    avgStartMinutesOfDay: avgStartMinutesOfDay,
    peakDayLabel: peakDayLabel,
    officePercent: officePct,
    remotePercent: remotePct,
    longestStreakDays: longestStreak,
    weeklyRhythm: rhythm,
    typicalWindows: windows,
    heatmapWeeks: heatmapWeeks,
  );
}
