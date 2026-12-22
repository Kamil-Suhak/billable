import 'package:intl/intl.dart';

/// Formatting helpers shared across all Cobalt screens.
class CobaltFormat {
  CobaltFormat._();

  static final DateFormat _monthYear = DateFormat('MMMM yyyy');
  static final DateFormat _shortMonthYear = DateFormat('MMM yyyy');
  static final DateFormat _shortDayDate = DateFormat('EEE, MMM d');
  static final DateFormat _hhmm = DateFormat('HH:mm');

  static String formatMonthYear(DateTime date) => _monthYear.format(date);
  static String formatShortMonthYear(DateTime date) =>
      _shortMonthYear.format(date);
  static String formatShortDayDate(DateTime date) => _shortDayDate.format(date);
  static String formatTime(DateTime date) => _hhmm.format(date);

  /// Formats `totalSeconds` into `HH:MM:SS` parts for the live chronometer.
  static ({String h, String m, String s}) splitHMS(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final h = (safe ~/ 3600).toString().padLeft(2, '0');
    final m = ((safe % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (safe % 60).toString().padLeft(2, '0');
    return (h: h, m: m, s: s);
  }

  static String formatHMS(int totalSeconds) {
    final p = splitHMS(totalSeconds);
    return '${p.h}:${p.m}:${p.s}';
  }

  /// Formats minutes into `Xh Ym` (clamped at 0).
  static String formatHoursMinutes(int totalMinutes) {
    final safe = totalMinutes < 0 ? 0 : totalMinutes;
    final h = safe ~/ 60;
    final m = safe % 60;
    return '${h}h ${m}m';
  }

  /// Formats minutes into compact `7.5h` / `6h` for narrow chips and bars.
  static String formatCompactHours(int totalMinutes) {
    if (totalMinutes <= 0) return '0h';
    final hrs = totalMinutes / 60;
    if (totalMinutes % 60 == 0) return '${hrs.toInt()}h';
    final rounded = (hrs * 10).round() / 10;
    return rounded == rounded.roundToDouble()
        ? '${rounded.toInt()}h'
        : '${rounded.toStringAsFixed(1)}h';
  }

  /// Formats currency amounts in PLN with comma thousands grouping (e.g. `6,000 PLN`).
  static String formatPln(num amount) {
    final rounded = amount.round();
    final str = rounded.toString();
    final buf = StringBuffer();
    for (var i = 0; i < str.length; i++) {
      final posFromEnd = str.length - i;
      buf.write(str[i]);
      if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write(',');
    }
    return '${buf.toString()} PLN';
  }

  /// Returns friendly location text (`Office` or `Remote`).
  static String locationLabel(String? location) {
    return location == 'in-office' ? 'Office' : 'Remote';
  }

  /// Returns `YYYY-MM` key for [date].
  static String monthKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

  /// Returns `YYYY-MM-DD` key for [date].
  static String dateKey(DateTime date) =>
      '${monthKey(date)}-${date.day.toString().padLeft(2, '0')}';

  /// Parses `YYYY-MM-DD` safely as a local calendar date.
  static DateTime? parseDateKey(String key) {
    final parts = key.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  /// Formats an ISO `YYYY-MM-DD` date into `From Jan 1, 2027`.
  static String formatEffectiveDate(String iso) {
    final dt = parseDateKey(iso);
    if (dt == null) return 'From $iso';
    return 'From ${DateFormat('MMM d, yyyy').format(dt)}';
  }

  /// Computes how far through the calendar month [now] is (0.0..1.0).
  static double monthElapsedFraction(DateTime now) {
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    return (now.day / daysInMonth).clamp(0.0, 1.0);
  }

  static String formatCountdown(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final m = safe ~/ 60;
    final s = (safe % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Formats integer minutes since midnight into `HH:MM`.
  static String formatMinutesOfDay(int minutesSinceMidnight) {
    final wrapped = ((minutesSinceMidnight % 1440) + 1440) % 1440;
    final h = (wrapped ~/ 60).toString().padLeft(2, '0');
    final m = (wrapped % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }
}
