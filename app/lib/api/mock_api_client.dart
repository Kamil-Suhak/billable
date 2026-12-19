import 'dart:convert';
import 'dart:typed_data';
import '../config/app_config.dart';
import 'api_client.dart';
import 'models.dart';

/// In-memory sandbox [ApiClient] used exclusively when `environment == 'demo'`.
///
/// Never performs network requests or persists credentials. Seeded with
/// realistic shifts for the current calendar month so every dashboard surface
/// looks alive out of the box.
class MockApiClient extends ApiClient {
  static const double _defaultMonthlyGoalHours = 80.0;
  static const String _demoUserId = 'demo-user';

  final DateTime Function() _now;
  final List<TrackingEvent> _events = [];
  int _eventSeq = 0;
  int _version = 1;

  bool _isClockedIn = false;
  String? _activeLocation;
  DateTime? _activeSince;
  DateTime? _targetClockOutUtc;
  Map<String, dynamic>? _latestReport;

  MockApiClient({DateTime Function()? clock})
      : _now = clock ?? DateTime.now,
        super(
          baseUrl: AppConfig.demoApiBaseUrl,
          token: AppConfig.demoToken,
        ) {
    reset();
  }

  /// Restores the sandbox to its initial seeded state.
  void reset() {
    _events.clear();
    _eventSeq = 0;
    _version = 1;
    _isClockedIn = false;
    _activeLocation = null;
    _activeSince = null;
    _targetClockOutUtc = null;
    _latestReport = null;

    _seedCurrentMonthShifts(_now().toUtc());
  }

  void _seedCurrentMonthShifts(DateTime nowUtc) {
    // 9 completed shifts totaling ~60.0h (mix of remote and in-office).
    const shiftSpecs = <({int startHour, int durationMinutes, String location})>[
      (startHour: 9, durationMinutes: 420, location: 'remote'), // 7h 0m
      (startHour: 8, durationMinutes: 450, location: 'in-office'), // 7h 30m
      (startHour: 9, durationMinutes: 390, location: 'remote'), // 6h 30m
      (startHour: 9, durationMinutes: 420, location: 'in-office'), // 7h 0m
      (startHour: 8, durationMinutes: 360, location: 'remote'), // 6h 0m
      (startHour: 9, durationMinutes: 420, location: 'remote'), // 7h 0m
      (startHour: 8, durationMinutes: 450, location: 'in-office'), // 7h 30m
      (startHour: 9, durationMinutes: 330, location: 'remote'), // 5h 30m
      (startHour: 9, durationMinutes: 360, location: 'remote'), // 6h 0m
    ];

    final monthStart = DateTime.utc(nowUtc.year, nowUtc.month, 1);
    final latestAllowedEnd = nowUtc.subtract(const Duration(minutes: 30));

    // Anchor shifts backwards across prior days in the current month.
    // On early days of the month, pack shifts within the available days so
    // every seeded shift stays inside the current month and strictly in the past.
    final availableDays = nowUtc.day - 1;
    final usedDays = <DateTime>[];

    if (availableDays >= shiftSpecs.length) {
      var cursor = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day - 1);
      while (usedDays.length < shiftSpecs.length && !cursor.isBefore(monthStart)) {
        if (cursor.weekday != DateTime.saturday &&
            cursor.weekday != DateTime.sunday) {
          usedDays.add(cursor);
        }
        cursor = cursor.subtract(const Duration(days: 1));
      }
      // Backfill weekend days if there weren't enough weekdays in the month yet.
      cursor = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day - 1);
      while (usedDays.length < shiftSpecs.length && !cursor.isBefore(monthStart)) {
        if (!usedDays.contains(cursor)) {
          usedDays.add(cursor);
        }
        cursor = cursor.subtract(const Duration(days: 1));
      }
      usedDays.sort();
    }

    if (usedDays.length == shiftSpecs.length) {
      for (var i = 0; i < shiftSpecs.length; i++) {
        final spec = shiftSpecs[i];
        final day = usedDays[i];
        final start = DateTime.utc(day.year, day.month, day.day, spec.startHour, 0);
        final end = start.add(Duration(minutes: spec.durationMinutes));
        _appendSeededShift(start, end, spec.location);
      }
      return;
    }

    // Fallback for very early in the month (days 1–9): place contiguous shifts
    // working backward from latestAllowedEnd.
    var endCursor = latestAllowedEnd;
    final pairs = <(DateTime, DateTime, String)>[];
    for (final spec in shiftSpecs.reversed) {
      final start = endCursor.subtract(Duration(minutes: spec.durationMinutes));
      pairs.add((start, endCursor, spec.location));
      endCursor = start.subtract(const Duration(hours: 2));
    }
    for (final (start, end, location) in pairs.reversed) {
      _appendSeededShift(start, end, location);
    }
  }

  void _appendSeededShift(DateTime startUtc, DateTime endUtc, String location) {
    final inId = _nextEventId();
    _events.add(TrackingEvent(
      id: inId,
      requestId: 'seed-$inId',
      userId: _demoUserId,
      deviceId: 'demo-device',
      eventType: 'clock_in',
      source: 'demo_seed',
      occurredAtUtc: startUtc,
      createdAtUtc: startUtc,
      location: location,
    ));

    final outId = _nextEventId();
    _events.add(TrackingEvent(
      id: outId,
      requestId: 'seed-$outId',
      userId: _demoUserId,
      deviceId: 'demo-device',
      eventType: 'clock_out',
      source: 'demo_seed',
      occurredAtUtc: endUtc,
      createdAtUtc: endUtc,
      location: location,
    ));
  }

  String _nextEventId() {
    _eventSeq += 1;
    return 'demo-evt-$_eventSeq';
  }

  @override
  Future<void> saveToken(String token) async {}

  @override
  Future<String?> getToken() async => AppConfig.demoToken;

  @override
  Future<void> saveBaseUrl(String url) async {}

  @override
  Future<String?> getStoredBaseUrl() async => AppConfig.demoApiBaseUrl;

  @override
  Future<WorkStatus> getStatus() async => _buildStatus();

  @override
  Future<WorkStatus> getLiveStatus() async => _buildStatus();

  @override
  Future<WorkStatus> clockIn({
    required String requestId,
    String source = 'flutter_app',
    int? offsetMinutes,
    String location = 'remote',
    int? targetMinutes,
  }) async {
    if (_isClockedIn) {
      throw const ApiException(
        code: 'ALREADY_CLOCKED_IN',
        message: 'Already clocked in.',
        statusCode: 409,
      );
    }

    final nowUtc = _now().toUtc();
    final occurredAt = truncateToMinute(
      offsetMinutes != null
          ? nowUtc.subtract(Duration(minutes: offsetMinutes))
          : nowUtc,
    );

    final id = _nextEventId();
    final normalizedLocation = location == 'in-office' ? 'in-office' : 'remote';
    _events.add(TrackingEvent(
      id: id,
      requestId: requestId,
      userId: _demoUserId,
      deviceId: 'demo-device',
      eventType: 'clock_in',
      source: source,
      occurredAtUtc: occurredAt,
      createdAtUtc: nowUtc,
      location: normalizedLocation,
    ));

    _isClockedIn = true;
    _activeLocation = normalizedLocation;
    _activeSince = occurredAt;
    _targetClockOutUtc = targetMinutes != null && targetMinutes > 0
        ? occurredAt.add(Duration(minutes: targetMinutes))
        : null;
    _version += 1;

    return _buildStatus(changed: true);
  }

  @override
  Future<WorkStatus> clockOut({
    required String requestId,
    String source = 'flutter_app',
    int? offsetMinutes,
  }) async {
    if (!_isClockedIn) {
      throw const ApiException(
        code: 'NOT_CLOCKED_IN',
        message: 'Not currently clocked in.',
        statusCode: 409,
      );
    }

    final nowUtc = _now().toUtc();
    var occurredAt = truncateToMinute(
      offsetMinutes != null
          ? nowUtc.subtract(Duration(minutes: offsetMinutes))
          : nowUtc,
    );
    if (_activeSince != null && occurredAt.isBefore(_activeSince!)) {
      occurredAt = _activeSince!;
    }

    final id = _nextEventId();
    _events.add(TrackingEvent(
      id: id,
      requestId: requestId,
      userId: _demoUserId,
      deviceId: 'demo-device',
      eventType: 'clock_out',
      source: source,
      occurredAtUtc: occurredAt,
      createdAtUtc: nowUtc,
      location: _activeLocation ?? 'remote',
    ));

    _isClockedIn = false;
    _activeLocation = null;
    _activeSince = null;
    _targetClockOutUtc = null;
    _version += 1;

    return _buildStatus(changed: true);
  }

  @override
  Future<WorkStatus> updateShiftTarget({
    int? deltaMinutes,
    int? targetMinutes,
    bool clearTarget = false,
  }) async {
    if (!_isClockedIn || _activeSince == null) {
      throw const ApiException(
        code: 'NOT_CLOCKED_IN',
        message: 'Cannot update shift target while clocked out.',
        statusCode: 409,
      );
    }

    if (clearTarget) {
      _targetClockOutUtc = null;
    } else if (deltaMinutes != null) {
      final base = _targetClockOutUtc ?? _activeSince!.add(const Duration(hours: 8));
      final updated = base.add(Duration(minutes: deltaMinutes));
      final minTarget = _activeSince!.add(const Duration(minutes: 15));
      _targetClockOutUtc = updated.isBefore(minTarget) ? minTarget : updated;
    } else if (targetMinutes != null) {
      if (targetMinutes <= 0) {
        _targetClockOutUtc = null;
      } else {
        _targetClockOutUtc = _activeSince!.add(Duration(minutes: targetMinutes));
      }
    } else {
      throw ArgumentError(
        'Provide deltaMinutes, targetMinutes, or clearTarget: true.',
      );
    }

    _version += 1;
    return _buildStatus(changed: true);
  }

  @override
  Future<UndoResult> undo({
    required String eventId,
    required String requestId,
  }) async {
    if (_events.isEmpty) {
      throw const ApiException(
        code: 'EVENT_NOT_FOUND',
        message: 'No event available to undo.',
        statusCode: 404,
      );
    }

    final latest = _events.last;
    if (latest.id != eventId) {
      throw const ApiException(
        code: 'UNDO_NOT_LATEST',
        message: 'Only the most recent event can be undone.',
        statusCode: 409,
      );
    }

    final summary = LatestEventSummary(
      id: latest.id,
      eventType: latest.eventType,
      occurredAtUtc: latest.occurredAtUtc,
      createdAtUtc: latest.createdAtUtc,
      location: latest.location,
    );
    if (!summary.isWithinGracePeriod(now: _now())) {
      throw const ApiException(
        code: 'UNDO_WINDOW_EXPIRED',
        message: 'The 5-minute undo grace period has expired.',
        statusCode: 409,
      );
    }

    _events.removeLast();
    _reconstructActiveState();
    _version += 1;

    return UndoResult(
      success: true,
      undoneEventId: eventId,
      status: _buildStatus(changed: true),
    );
  }

  void _reconstructActiveState() {
    if (_events.isEmpty) {
      _isClockedIn = false;
      _activeLocation = null;
      _activeSince = null;
      _targetClockOutUtc = null;
      return;
    }

    final last = _events.last;
    if (last.eventType == 'clock_in') {
      _isClockedIn = true;
      _activeLocation = last.location;
      _activeSince = last.occurredAtUtc;
    } else {
      _isClockedIn = false;
      _activeLocation = null;
      _activeSince = null;
      _targetClockOutUtc = null;
    }
  }

  @override
  Future<List<TrackingEvent>> getEvents({
    required DateTime from,
    required DateTime to,
  }) async {
    final fromUtc = from.toUtc();
    final toUtc = to.toUtc();
    return _events
        .where((e) =>
            !e.occurredAtUtc.isBefore(fromUtc) &&
            !e.occurredAtUtc.isAfter(toUtc))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> getContractProfile() async {
    return {
      'contractorName': 'Demo Contractor',
      'companyName': 'Sandbox Corp (Demo)',
      'contractNumber': 'DEMO-2026-01',
      'monthlyGoalHours': _defaultMonthlyGoalHours,
      'hourlyRate': 120,
      'currency': 'PLN',
      'isDemo': true,
    };
  }

  @override
  Future<Map<String, dynamic>?> getLatestReport() async => _latestReport;

  @override
  Future<({Uint8List bytes, String filename, double totalHours, int totalShifts})>
      generateReport({
    DateTime? startDate,
    DateTime? endDate,
    String format = 'xlsx',
    String preset = 'full',
    List<Map<String, dynamic>>? plannedShifts,
  }) async {
    final nowUtc = _now().toUtc();
    final rangeStart = (startDate ?? DateTime.utc(nowUtc.year, nowUtc.month, 1)).toUtc();
    final rangeEnd = (endDate != null
            ? DateTime.utc(endDate.year, endDate.month, endDate.day, 23, 59, 59)
            : nowUtc)
        .toUtc();

    final totals = _computeTotals(nowUtc, rangeStart, rangeEnd);
    final totalHours = (totals.rangeSeconds / 3600.0 * 100).round() / 100.0;
    final ext = format == 'docx' ? 'docx' : 'xlsx';
    final filename = 'demo-report-$preset.$ext';
    final payload = jsonEncode({
      'demo': true,
      'preset': preset,
      'format': ext,
      'startDate': rangeStart.toIso8601String(),
      'endDate': rangeEnd.toIso8601String(),
      'totalHours': totalHours,
      'totalShifts': totals.completedShifts,
      'note': 'Synthetic report generated locally in Demo / Sandbox mode.',
    });

    _latestReport = {
      'filename': filename,
      'generatedAt': nowUtc.toIso8601String(),
      'totalHours': totalHours,
      'totalShifts': totals.completedShifts,
      'format': ext,
      'preset': preset,
    };

    return (
      bytes: Uint8List.fromList(utf8.encode(payload)),
      filename: filename,
      totalHours: totalHours,
      totalShifts: totals.completedShifts,
    );
  }

  @override
  Future<Uint8List> downloadReport(String filename) async {
    return Uint8List.fromList(
      utf8.encode('Demo report placeholder for $filename\n'),
    );
  }

  WorkStatus _buildStatus({bool changed = false}) {
    final nowUtc = _now().toUtc();
    final todayStart = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day);
    final monthStart = DateTime.utc(nowUtc.year, nowUtc.month, 1);

    final todaySeconds = _computeTotals(nowUtc, todayStart, nowUtc).rangeSeconds;
    final monthSeconds = _computeTotals(nowUtc, monthStart, nowUtc).rangeSeconds;
    final monthProgress =
        (monthSeconds / (_defaultMonthlyGoalHours * 3600.0)).clamp(0.0, 1.0);

    int? elapsedSeconds;
    int? remainingTargetSeconds;
    double? targetProgress;
    String paceStatus;

    if (_isClockedIn && _activeSince != null) {
      final elapsed = nowUtc.difference(_activeSince!).inSeconds;
      elapsedSeconds = elapsed < 0 ? 0 : elapsed;

      if (_targetClockOutUtc != null) {
        final targetTotal =
            _targetClockOutUtc!.difference(_activeSince!).inSeconds;
        final remaining = _targetClockOutUtc!.difference(nowUtc).inSeconds;
        remainingTargetSeconds = remaining < 0 ? 0 : remaining;
        if (targetTotal > 0) {
          targetProgress = (elapsedSeconds / targetTotal).clamp(0.0, 1.0);
        }
        paceStatus = remaining <= 0 ? 'target_reached' : 'on_track';
      } else {
        paceStatus = 'on_track';
      }
    } else {
      final daysInMonth = DateTime.utc(nowUtc.year, nowUtc.month + 1, 0).day;
      final expectedRatio = nowUtc.day / daysInMonth;
      if (monthProgress >= expectedRatio + 0.05) {
        paceStatus = 'ahead';
      } else if (monthProgress + 0.1 < expectedRatio) {
        paceStatus = 'behind';
      } else {
        paceStatus = 'on_track';
      }
    }

    final latest = _events.isNotEmpty
        ? LatestEventSummary(
            id: _events.last.id,
            eventType: _events.last.eventType,
            occurredAtUtc: _events.last.occurredAtUtc,
            createdAtUtc: _events.last.createdAtUtc,
            location: _events.last.location,
          )
        : null;

    return WorkStatus(
      state: _isClockedIn ? WorkState.clockedIn : WorkState.clockedOut,
      changed: changed,
      activeLocation: _isClockedIn ? _activeLocation : null,
      activeSince: _isClockedIn ? _activeSince : null,
      targetClockOutUtc: _isClockedIn ? _targetClockOutUtc : null,
      serverTime: nowUtc,
      todaySeconds: todaySeconds,
      monthSeconds: monthSeconds,
      monthlyGoalHours: _defaultMonthlyGoalHours,
      targetProgress: targetProgress,
      monthProgress: monthProgress,
      paceStatus: paceStatus,
      version: _version,
      elapsedSeconds: elapsedSeconds,
      remainingTargetSeconds: remainingTargetSeconds,
      latestEvent: latest,
    );
  }

  ({int rangeSeconds, int completedShifts}) _computeTotals(
    DateTime nowUtc,
    DateTime fromUtc,
    DateTime toUtc,
  ) {
    var totalSeconds = 0;
    var completedShifts = 0;
    DateTime? openStart;

    for (final event in _events) {
      if (event.eventType == 'clock_in') {
        openStart = event.occurredAtUtc;
      } else if (event.eventType == 'clock_out' && openStart != null) {
        final overlap = _overlapSeconds(openStart, event.occurredAtUtc, fromUtc, toUtc);
        if (overlap > 0) {
          totalSeconds += overlap;
          completedShifts += 1;
        }
        openStart = null;
      }
    }

    if (openStart != null && _isClockedIn) {
      totalSeconds += _overlapSeconds(openStart, nowUtc, fromUtc, toUtc);
    }

    return (rangeSeconds: totalSeconds, completedShifts: completedShifts);
  }

  int _overlapSeconds(
    DateTime start,
    DateTime end,
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final s = start.isAfter(rangeStart) ? start : rangeStart;
    final e = end.isBefore(rangeEnd) ? end : rangeEnd;
    if (!e.isAfter(s)) return 0;
    return e.difference(s).inSeconds;
  }
}
