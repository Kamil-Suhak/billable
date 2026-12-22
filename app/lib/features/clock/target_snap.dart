class ClockSnapOption {
  final String label;      // e.g. "Nearest :30 (14:30)" or "Nearest Hour (15:00)"
  final DateTime endTime;
  final int targetMinutes; // From shift start

  const ClockSnapOption(this.label, this.endTime, this.targetMinutes);
}

/// Computes quick-snap target shift lengths from shift start (or now) so the shift
/// ends cleanly on the next :00 or :30 mark (minimum [minLeadMinutes] ahead of now).
List<ClockSnapOption> computeClockSnapOptions({
  required DateTime shiftStartLocal,
  required DateTime nowLocal,
  int minLeadMinutes = 30,
}) {
  final baseline = nowLocal.add(Duration(minutes: minLeadMinutes));
  final minsSinceHour = baseline.minute;

  final nextHalfDelta = minsSinceHour == 0
      ? 0
      : (minsSinceHour <= 30 ? 30 - minsSinceHour : 60 - minsSinceHour);
  final nextHalf = DateTime(
    baseline.year,
    baseline.month,
    baseline.day,
    baseline.hour,
    baseline.minute,
  ).add(Duration(minutes: nextHalfDelta));

  final nextWholeDelta = minsSinceHour == 0 ? 0 : 60 - minsSinceHour;
  final nextWhole = DateTime(
    baseline.year,
    baseline.month,
    baseline.day,
    baseline.hour,
    baseline.minute,
  ).add(Duration(minutes: nextWholeDelta));

  final options = <ClockSnapOption>[];
  void addOption(String prefix, DateTime targetEnd) {
    final totalMins = targetEnd.difference(shiftStartLocal).inMinutes;
    if (totalMins >= 30 && totalMins <= 1440) {
      final hh = targetEnd.hour.toString().padLeft(2, '0');
      final mm = targetEnd.minute.toString().padLeft(2, '0');
      options.add(ClockSnapOption('$prefix ($hh:$mm)', targetEnd, totalMins));
    }
  }

  addOption('Nearest :30', nextHalf);
  if (nextWhole != nextHalf) {
    addOption('Nearest Hour', nextWhole);
  } else {
    addOption('Next +30m', nextHalf.add(const Duration(minutes: 30)));
  }
  return options;
}
