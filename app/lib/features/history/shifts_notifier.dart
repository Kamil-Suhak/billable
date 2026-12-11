import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import '../clock/clock_notifier.dart';
import 'shift_model.dart';

const int _maxApiWindowDays = 92;
const int _olderChunkDays = 90;

/// Computes the initial UTC query window for shift history.
///
/// Covers the current calendar month plus [monthsBack] preceding months (default
/// 2, i.e. 3 calendar months total) with a 2-hour buffer before UTC midnight on
/// the 1st so Europe/Warsaw CEST (UTC+2) shifts starting between 00:00 and 01:59
/// are never dropped. Clamped to 92 days so requests always stay within the
/// Worker's 93-day `/api/v1/events` limit.
({DateTime from, DateTime to}) computeShiftHistoryWindow(
  DateTime nowUtc, {
  int monthsBack = 2,
}) {
  final utcNow = nowUtc.toUtc();
  final to = utcNow.add(const Duration(hours: 3));
  final targetMonthStartUtc =
      DateTime.utc(utcNow.year, utcNow.month - monthsBack, 1)
          .subtract(const Duration(hours: 2));
  final minAllowedFrom = to.subtract(const Duration(days: _maxApiWindowDays));
  final from = targetMonthStartUtc.isBefore(minAllowedFrom)
      ? minAllowedFrom
      : targetMonthStartUtc;
  return (from: from, to: to);
}

class ShiftsNotifier extends AsyncNotifier<List<ShiftRecord>> {
  final Map<String, TrackingEvent> _eventsById = {};
  DateTime? _oldestFetchedUtc;
  bool _isLoadingEarlier = false;

  bool get isLoadingEarlier => _isLoadingEarlier;
  DateTime? get oldestFetchedUtc => _oldestFetchedUtc;

  @override
  Future<List<ShiftRecord>> build() async {
    ref.watch(timeTrackingRepositoryProvider);
    return _fetchInitialShifts();
  }

  Future<List<ShiftRecord>> _fetchInitialShifts() async {
    final repository = ref.read(timeTrackingRepositoryProvider);
    final window = computeShiftHistoryWindow(DateTime.now().toUtc());

    final events = await repository.fetchEvents(window.from, window.to);
    _eventsById
      ..clear()
      ..addEntries(events.map((e) => MapEntry(e.id, e)));
    _oldestFetchedUtc = window.from;
    return pairEventsIntoShifts(_eventsById.values.toList());
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(_fetchInitialShifts);
  }

  /// Fetches the preceding 90-day chunk of events and merges them into history.
  Future<int> loadEarlierShifts() async {
    if (_isLoadingEarlier) return 0;
    final anchor = _oldestFetchedUtc ??
        computeShiftHistoryWindow(DateTime.now().toUtc()).from;
    final nextFrom = anchor.subtract(const Duration(days: _olderChunkDays));

    _isLoadingEarlier = true;
    try {
      final repository = ref.read(timeTrackingRepositoryProvider);
      final olderEvents = await repository.fetchEvents(nextFrom, anchor);
      final beforeCount = _eventsById.length;
      for (final event in olderEvents) {
        _eventsById[event.id] = event;
      }
      _oldestFetchedUtc = nextFrom;
      final addedCount = _eventsById.length - beforeCount;
      state = AsyncValue.data(pairEventsIntoShifts(_eventsById.values.toList()));
      return addedCount;
    } finally {
      _isLoadingEarlier = false;
    }
  }
}

final shiftsProvider =
    AsyncNotifierProvider<ShiftsNotifier, List<ShiftRecord>>(
  ShiftsNotifier.new,
);
