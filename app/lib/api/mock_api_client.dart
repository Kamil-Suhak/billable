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
  final Map<String, SavedMonthlyPlan> _savedPlans = {};
  ContractProfile? _contractProfile;
  Uint8List? _signatureBytes;
  Uint8List? _templateBytes;

  // Minimal valid 1x1 transparent PNG bytes for Demo asset preview.
  static final Uint8List _demoPngBytes = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
  ]);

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
    _savedPlans.clear();
    _signatureBytes = Uint8List.fromList(_demoPngBytes);
    _templateBytes = Uint8List.fromList(utf8.encode('Demo .docx template'));

    final nowUtc = _now().toUtc();
    final nextMonthDate = DateTime.utc(nowUtc.year, nowUtc.month + 1, 1);
    final currMonthStart =
        '${nowUtc.year.toString().padLeft(4, '0')}-${nowUtc.month.toString().padLeft(2, '0')}-01';
    final nextMonthStart =
        '${nextMonthDate.year.toString().padLeft(4, '0')}-${nextMonthDate.month.toString().padLeft(2, '0')}-01';
    _contractProfile = ContractProfile(
      contractorName: 'Demo Contractor',
      contractDate: '01.10.2026',
      hourlyRatePln: 50,
      monthlyHours: _defaultMonthlyGoalHours,
      grossAmountPln: _defaultMonthlyGoalHours * 50,
      issuePlace: 'Wrocław',
      regimes: [
        ContractRegime(
          id: 'demo-regime-current',
          effectiveFrom: currMonthStart,
          monthlyHours: _defaultMonthlyGoalHours,
          hourlyRatePln: 50,
          grossAmountPln: _defaultMonthlyGoalHours * 50,
          label: 'Demo 80h',
        ),
        ContractRegime(
          id: 'demo-regime-next',
          effectiveFrom: nextMonthStart,
          monthlyHours: 120,
          hourlyRatePln: 50,
          grossAmountPln: 6000,
          label: 'Upcoming 120h',
        ),
      ],
    );

    _seedCurrentMonthShifts(nowUtc);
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
    final profile = _contractProfile!;
    return {
      'contractorName': profile.contractorName,
      'companyName': 'Sandbox Corp (Demo)',
      'contractNumber': 'DEMO-2026-01',
      'contractDate': profile.contractDate,
      'issuePlace': profile.issuePlace,
      'monthlyHours': profile.monthlyHours,
      'monthlyGoalHours': profile.monthlyHours,
      'hourlyRatePln': profile.hourlyRatePln,
      'hourlyRate': profile.hourlyRatePln,
      'grossAmountPln': profile.grossAmountPln,
      'currency': 'PLN',
      'isDemo': true,
      'regimes': profile.regimes.map((r) => r.toJson()).toList(),
      'assets': {
        'signature': {
          'exists': _signatureBytes != null,
          if (_signatureBytes != null) 'sizeBytes': _signatureBytes!.length,
          'uploadedAtUtc': _now().toUtc().toIso8601String(),
        },
        'template': {
          'exists': _templateBytes != null,
          if (_templateBytes != null) 'sizeBytes': _templateBytes!.length,
          'uploadedAtUtc': _now().toUtc().toIso8601String(),
        },
      },
    };
  }

  @override
  Future<ContractProfile> updateContractProfile(ContractProfile profile) async {
    _contractProfile = profile;
    _version += 1;
    return ContractProfile.fromJson(await getContractProfile());
  }

  @override
  Future<Uint8List?> getSignatureAsset() async =>
      _signatureBytes != null ? Uint8List.fromList(_signatureBytes!) : null;

  @override
  Future<ContractAssetMeta> uploadSignatureAsset(Uint8List pngBytes) async {
    _signatureBytes = Uint8List.fromList(pngBytes);
    _version += 1;
    return ContractAssetMeta(
      exists: true,
      sizeBytes: _signatureBytes!.length,
      uploadedAtUtc: _now().toUtc(),
    );
  }

  @override
  Future<Uint8List?> getTemplateAsset() async =>
      _templateBytes != null ? Uint8List.fromList(_templateBytes!) : null;

  @override
  Future<ContractAssetMeta> uploadTemplateAsset(Uint8List docxBytes) async {
    _templateBytes = Uint8List.fromList(docxBytes);
    _version += 1;
    return ContractAssetMeta(
      exists: true,
      sizeBytes: _templateBytes!.length,
      uploadedAtUtc: _now().toUtc(),
    );
  }

  @override
  Future<SwitchLocationResult> switchLocation({
    required String requestId,
    required String newLocation,
    int commuteMinutes = 0,
    String source = 'flutter_app',
  }) async {
    if (!_isClockedIn || _activeSince == null) {
      throw const ApiException(
        code: 'NOT_CLOCKED_IN',
        message: 'Cannot switch location while clocked out.',
        statusCode: 409,
      );
    }
    final normalizedNew = newLocation == 'in-office' ? 'in-office' : 'remote';
    final previousLocation = _activeLocation ?? 'remote';
    if (previousLocation == normalizedNew) {
      throw ApiException(
        code: 'LOCATION_UNCHANGED',
        message: 'Already clocked in as $normalizedNew.',
        statusCode: 409,
      );
    }

    final nowUtc = truncateToMinute(_now().toUtc());
    final clockOutAtUtc = nowUtc.isBefore(_activeSince!) ? _activeSince! : nowUtc;
    final newClockInAtUtc = clockOutAtUtc.add(Duration(minutes: commuteMinutes));

    DateTime? nextTarget;
    if (_targetClockOutUtc != null) {
      final remMs = _targetClockOutUtc!.difference(clockOutAtUtc).inMilliseconds;
      nextTarget = newClockInAtUtc.add(Duration(milliseconds: remMs < 60000 ? 60000 : remMs));
    }

    _events.add(TrackingEvent(
      id: _nextEventId(),
      requestId: '$requestId:out',
      userId: _demoUserId,
      deviceId: 'demo-device',
      eventType: 'clock_out',
      source: source,
      occurredAtUtc: clockOutAtUtc,
      createdAtUtc: nowUtc,
      reason: 'Location switch',
      location: previousLocation,
    ));
    _events.add(TrackingEvent(
      id: _nextEventId(),
      requestId: '$requestId:in',
      userId: _demoUserId,
      deviceId: 'demo-device',
      eventType: 'clock_in',
      source: source,
      occurredAtUtc: newClockInAtUtc,
      createdAtUtc: nowUtc.add(const Duration(milliseconds: 1)),
      reason: 'Location switch',
      location: normalizedNew,
    ));

    _activeLocation = normalizedNew;
    _activeSince = newClockInAtUtc;
    _targetClockOutUtc = nextTarget;
    _version += 1;

    return SwitchLocationResult(
      previousLocation: previousLocation,
      newLocation: normalizedNew,
      commuteMinutes: commuteMinutes,
      clockOutAtUtc: clockOutAtUtc,
      newClockInAtUtc: newClockInAtUtc,
      status: _buildStatus(changed: true),
    );
  }

  ContractRegime _resolveDemoRegime(String monthKey) {
    final profile = _contractProfile!;
    final dateKey = '$monthKey-01';
    final sorted = List<ContractRegime>.from(profile.regimes)
      ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    ContractRegime? match;
    for (final r in sorted) {
      if (r.effectiveFrom.compareTo(dateKey) <= 0) {
        match = r;
      } else {
        break;
      }
    }
    return match ??
        ContractRegime(
          id: 'demo-default',
          effectiveFrom: '2026-01-01',
          monthlyHours: _defaultMonthlyGoalHours,
          hourlyRatePln: 50,
          grossAmountPln: _defaultMonthlyGoalHours * 50,
        );
  }

  static String _fmtYmd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Future<ForecastResponse> forecastMonth({
    required String month,
    ForecastStrategy strategy = ForecastStrategy.habit,
    int roundingMinutes = 60,
    List<String> excludedDates = const [],
    Map<String, int> pinnedShifts = const {},
  }) async {
    final nowUtc = _now().toUtc();
    final todayStr = _fmtYmd(nowUtc);
    final currentMonth = todayStr.substring(0, 7);
    final regime = _resolveDemoRegime(month);
    final goalMinutes = (regime.monthlyHours * 60).round();

    final parts = month.split('-');
    final year = int.parse(parts[0]);
    final monthNum = int.parse(parts[1]);
    final daysInMonth = DateTime.utc(year, monthNum + 1, 0).day;

    // Recorded completed shifts inside target month
    var recordedMinutes = 0;
    final recordedDates = <String>{};
    DateTime? pendingIn;
    for (final e in _events) {
      if (e.eventType == 'clock_in') {
        pendingIn = e.occurredAtUtc;
      } else if (e.eventType == 'clock_out' && pendingIn != null) {
        final dStr = _fmtYmd(pendingIn);
        final mins = e.occurredAtUtc.difference(pendingIn).inMinutes;
        if (dStr.startsWith(month) && mins >= 5) {
          recordedMinutes += mins;
          recordedDates.add(dStr);
        }
        pendingIn = null;
      }
    }

    final hasCompletedToday = month == currentMonth && recordedDates.contains(todayStr);
    final hasActiveShift = _isClockedIn && _activeSince != null && _fmtYmd(_activeSince!) == todayStr;
    var activeProjected = 0;
    if (_isClockedIn && _activeSince != null && _fmtYmd(_activeSince!).startsWith(month)) {
      recordedDates.add(_fmtYmd(_activeSince!));
      final elapsed = nowUtc.difference(_activeSince!).inMinutes;
      final targetDur = _targetClockOutUtc?.difference(_activeSince!).inMinutes ?? 0;
      activeProjected = (targetDur > elapsed ? targetDur : elapsed).clamp(0, 1440);
    }

    final startDay = month.compareTo(currentMonth) > 0
        ? DateTime.utc(year, monthNum, 1)
        : (month.compareTo(currentMonth) < 0
            ? DateTime.utc(year, monthNum + 1, 1)
            : (hasCompletedToday || hasActiveShift
                ? DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day + 1)
                : DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day)));

    final excludedSet = excludedDates.toSet();
    final remainingDates = <DateTime>[];
    for (var d = startDay; d.month == monthNum && d.year == year; d = d.add(const Duration(days: 1))) {
      remainingDates.add(d);
    }

    final effectivePinned = <String, int>{};
    for (final entry in pinnedShifts.entries) {
      if (entry.key.startsWith(month) &&
          entry.value > 0 &&
          entry.key.compareTo(_fmtYmd(startDay)) >= 0) {
        effectivePinned[entry.key] = entry.value;
      }
    }

    final pinnedMinutes = effectivePinned.values.fold<int>(0, (a, b) => a + b);
    final rem = (goalMinutes - recordedMinutes - activeProjected - pinnedMinutes).clamp(0, 100000);
    final maxNewDays = (23 - recordedDates.length - effectivePinned.length).clamp(0, 23);

    final eligible = remainingDates.where((d) {
      final k = _fmtYmd(d);
      return !excludedSet.contains(k) && !effectivePinned.containsKey(k);
    }).toList();

    final ranked = List<DateTime>.from(eligible);
    if (strategy == ForecastStrategy.habit) {
      ranked.sort((a, b) {
        int score(DateTime dt) => switch (dt.weekday) {
              DateTime.wednesday => 95,
              DateTime.monday => 85,
              DateTime.thursday => 78,
              DateTime.friday => 62,
              DateTime.sunday => 55,
              DateTime.tuesday => 45,
              _ => 30,
            };
        final cmp = score(b).compareTo(score(a));
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    } else if (strategy == ForecastStrategy.compact) {
      // Compact keeps chronological weekdays first
      ranked.sort((a, b) => a.compareTo(b));
    }

    final step = roundingMinutes == 30 ? 30 : 60;
    final maxShift = strategy == ForecastStrategy.compact ? 540 : 480;
    final targetDays = rem == 0
        ? 0
        : (rem / maxShift).ceil().clamp(1, ranked.length < maxNewDays ? ranked.length : maxNewDays);
    final assigned = <String, int>{};
    var pool = rem;
    for (var i = 0; i < targetDays && pool > 0; i++) {
      final key = _fmtYmd(ranked[i]);
      final daysLeft = targetDays - i;
      var alloc = ((pool / daysLeft) / step).round() * step;
      if (daysLeft == 1) alloc = pool;
      alloc = alloc.clamp(60, maxShift);
      if (alloc > pool) alloc = pool;
      assigned[key] = alloc;
      pool -= alloc;
    }

    final days = remainingDates.map((d) {
      final key = _fmtYmd(d);
      final wd0 = (d.weekday + 6) % 7;
      final isOffice = d.weekday == DateTime.wednesday || d.weekday == DateTime.thursday;
      if (effectivePinned.containsKey(key)) {
        return ForecastDay(
          date: key,
          weekday: wd0,
          state: PlannerDayState.pinned,
          minutes: effectivePinned[key]!,
          suggestedLocation: isOffice ? 'in-office' : 'remote',
          locationConfidence: isOffice ? 0.85 : 0.8,
          usualHours: 6.0,
          isHoliday: false,
        );
      }
      if (excludedSet.contains(key)) {
        return ForecastDay(
          date: key,
          weekday: wd0,
          state: PlannerDayState.excluded,
          minutes: 0,
          suggestedLocation: isOffice ? 'in-office' : 'remote',
          locationConfidence: isOffice ? 0.85 : 0.8,
          usualHours: 6.0,
          isHoliday: false,
        );
      }
      return ForecastDay(
        date: key,
        weekday: wd0,
        state: PlannerDayState.auto,
        minutes: assigned[key] ?? 0,
        suggestedLocation: isOffice ? 'in-office' : 'remote',
        locationConfidence: isOffice ? 0.85 : 0.8,
        usualHours: 6.0,
        isHoliday: false,
      );
    }).toList();

    final plannedMinutes = days.fold<int>(
      0,
      (sum, d) => sum + (d.state == PlannerDayState.excluded ? 0 : d.minutes),
    );
    final plannedNewDays = days
        .where((d) => d.state != PlannerDayState.excluded && d.minutes > 0)
        .length;
    final lastPlanned = days
        .where((d) => d.state != PlannerDayState.excluded && d.minutes > 0)
        .map((d) => d.date)
        .fold<String?>(null, (prev, curr) => curr);

    return ForecastResponse(
      month: month,
      regime: regime,
      summary: ForecastSummary(
        goalMinutes: goalMinutes,
        recordedMinutes: recordedMinutes,
        activeShiftProjectedMinutes: activeProjected,
        plannedMinutes: plannedMinutes,
        totalMinutes: recordedMinutes + activeProjected + plannedMinutes,
        recordedUniqueDays: recordedDates.length,
        plannedNewDays: plannedNewDays,
        maxZalacznikDays: 23,
        isFeasible: pool == 0 && recordedMinutes + activeProjected + plannedMinutes == goalMinutes,
        goalHitProbability: pool == 0 ? 0.86 : 0.42,
        projectedFinishDate: lastPlanned ?? _fmtYmd(DateTime.utc(year, monthNum, daysInMonth)),
        unconstrainedP50Hours: (recordedMinutes + plannedMinutes) / 60.0,
      ),
      todayContext: ForecastTodayContext(
        date: todayStr,
        hasCompletedShift: hasCompletedToday,
        hasActiveShift: hasActiveShift,
        plannerStartsFrom: _fmtYmd(startDay),
      ),
      days: days,
      habitProfile: List.generate(
        7,
        (wd) => HabitProfileEntry(
          weekday: wd,
          workProb: wd == 2 ? 0.92 : (wd == 0 ? 0.85 : 0.55),
          usualHours: wd == 2 ? 7.5 : 6.0,
          flexStd: 1.8,
          officeProb: wd == 2 ? 0.88 : (wd == 3 ? 0.52 : 0.10),
        ),
      ),
    );
  }

  @override
  Future<SavedMonthlyPlan?> getMonthlyPlan(String month) async =>
      _savedPlans[month];

  @override
  Future<ForecastResponse> saveMonthlyPlan({
    required String month,
    required ForecastStrategy strategy,
    required int roundingMinutes,
    required List<String> excludedDates,
    required Map<String, int> pinnedShifts,
    List<Map<String, dynamic>> baselinePlan = const [],
    String? submittedAtUtc,
  }) async {
    final forecast = await forecastMonth(
      month: month,
      strategy: strategy,
      roundingMinutes: roundingMinutes,
      excludedDates: excludedDates,
      pinnedShifts: pinnedShifts,
    );
    _savedPlans[month] = SavedMonthlyPlan(
      month: month,
      strategy: strategy,
      roundingMinutes: roundingMinutes,
      excludedDates: List<String>.from(excludedDates),
      pinnedShifts: Map<String, int>.from(pinnedShifts),
      baselinePlan: baselinePlan.isNotEmpty
          ? baselinePlan
          : forecast.toPlannedShiftPayload(),
      updatedAtUtc: _now().toUtc(),
    );
    _version += 1;
    return forecast;
  }

  @override
  Future<({ForecastWidgetSnapshot? snapshot, String? etag, bool notModified})>
      getWidgetForecast({String? ifNoneMatch}) async {
    final nowUtc = _now().toUtc();
    final todayStr = _fmtYmd(nowUtc);
    final month = todayStr.substring(0, 7);
    final saved = _savedPlans[month];
    final etag = 'W/"demo-widget-$_version-${saved?.updatedAtUtc?.toIso8601String() ?? 'none'}-$todayStr"';
    if (ifNoneMatch != null && ifNoneMatch == etag) {
      return (snapshot: null, etag: etag, notModified: true);
    }
    final forecast = await forecastMonth(
      month: month,
      strategy: saved?.strategy ?? ForecastStrategy.habit,
      roundingMinutes: saved?.roundingMinutes ?? 60,
      excludedDates: saved?.excludedDates ?? const [],
      pinnedShifts: saved?.pinnedShifts ?? const {},
    );
    final nextDay = forecast.days
        .where((d) => d.state != PlannerDayState.excluded && d.minutes > 0)
        .firstOrNull;
    const dows = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final upcoming = List.generate(6, (i) {
      final dt = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day + i);
      final k = _fmtYmd(dt);
      final planDay = forecast.days.where((d) => d.date == k).firstOrNull;
      return WidgetUpcomingDay(
        date: k,
        dow: dows[dt.weekday - 1],
        minutes: planDay?.minutes ?? 0,
        location: (planDay != null && planDay.minutes > 0)
            ? planDay.suggestedLocation
            : null,
        status: (planDay != null && planDay.minutes > 0) ? 'planned' : 'off',
      );
    });
    return (
      snapshot: ForecastWidgetSnapshot(
        month: month,
        state: _isClockedIn ? WorkState.clockedIn : WorkState.clockedOut,
        recordedMinutes: forecast.summary.recordedMinutes,
        goalMinutes: forecast.summary.goalMinutes,
        recordedUniqueDays: forecast.summary.recordedUniqueDays,
        maxZalacznikDays: 23,
        goalHitProbability: forecast.summary.goalHitProbability,
        projectedFinishDate: forecast.summary.projectedFinishDate,
        planDriftMinutes: 0,
        nextShift: nextDay != null
            ? {
                'date': nextDay.date,
                'label': nextDay.date,
                'minutes': nextDay.minutes,
                'location': nextDay.suggestedLocation,
                'state': nextDay.state.toApiString(),
              }
            : null,
        upcomingWeek: upcoming,
        generatedAtUtc: nowUtc,
      ),
      etag: etag,
      notModified: false,
    );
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
