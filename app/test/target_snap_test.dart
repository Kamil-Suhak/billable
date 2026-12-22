import 'package:billable/features/clock/target_snap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('computeClockSnapOptions', () {
    test('returns Nearest :30 and Nearest Hour when lead lands between :01 and :29', () {
      // Shift started 09:00, now is 13:45 -> baseline = 14:15 -> :30 is 14:30, Hour is 15:00
      final options = computeClockSnapOptions(
        shiftStartLocal: DateTime(2027, 1, 20, 9, 0),
        nowLocal: DateTime(2027, 1, 20, 13, 45),
      );
      expect(options, hasLength(2));
      expect(options[0].label, 'Nearest :30 (14:30)');
      expect(options[0].targetMinutes, 330);
      expect(options[1].label, 'Nearest Hour (15:00)');
      expect(options[1].targetMinutes, 360);
    });

    test('returns Nearest :30 and Next +30m when baseline lands on exact hour', () {
      // Shift started 09:00, now is 14:30 -> baseline = 15:00 -> nextHalf == nextWhole == 15:00
      final options = computeClockSnapOptions(
        shiftStartLocal: DateTime(2027, 1, 20, 9, 0),
        nowLocal: DateTime(2027, 1, 20, 14, 30),
      );
      expect(options, hasLength(2));
      expect(options[0].label, 'Nearest :30 (15:00)');
      expect(options[0].targetMinutes, 360);
      expect(options[1].label, 'Next +30m (15:30)');
      expect(options[1].targetMinutes, 390);
    });

    test('respects 24h upper bound', () {
      final options = computeClockSnapOptions(
        shiftStartLocal: DateTime(2027, 1, 19, 9, 0),
        nowLocal: DateTime(2027, 1, 20, 8, 50),
      );
      expect(options, isEmpty);
    });
  });
}
