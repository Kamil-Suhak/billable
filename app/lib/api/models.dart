DateTime truncateToMinute(DateTime dt) {
  return dt.isUtc
      ? DateTime.utc(dt.year, dt.month, dt.day, dt.hour, dt.minute)
      : DateTime(dt.year, dt.month, dt.day, dt.hour, dt.minute);
}

enum WorkState {
  clockedIn,
  clockedOut;

  static WorkState fromString(String value) {
    switch (value) {
      case 'clocked_in':
        return WorkState.clockedIn;
      case 'clocked_out':
        return WorkState.clockedOut;
      default:
        throw FormatException('Unrecognized WorkState: "$value"');
    }
  }

  String toApiString() {
    return this == WorkState.clockedIn ? 'clocked_in' : 'clocked_out';
  }
}

class LatestEventSummary {
  final String id;
  final String eventType;
  final DateTime occurredAtUtc;
  final DateTime createdAtUtc;
  final String? location;

  const LatestEventSummary({
    required this.id,
    required this.eventType,
    required this.occurredAtUtc,
    DateTime? createdAtUtc,
    this.location,
  }) : createdAtUtc = createdAtUtc ?? occurredAtUtc;

  factory LatestEventSummary.fromJson(Map<String, dynamic> json) {
    final occurred = DateTime.parse(
      (json['occurredAtUtc'] ?? json['occurred_at_utc']) as String,
    );
    final createdStr = json['createdAtUtc'] ?? json['created_at_utc'];
    final created = createdStr != null
        ? DateTime.parse(createdStr as String)
        : occurred;
    return LatestEventSummary(
      id: json['id'] as String,
      eventType: (json['eventType'] ?? json['event_type']) as String,
      occurredAtUtc: occurred,
      createdAtUtc: created,
      location: json['location'] as String?,
    );
  }

  bool isWithinGracePeriod({DateTime? now, Duration grace = const Duration(minutes: 5)}) {
    final reference = (now ?? DateTime.now()).toUtc();
    final diff = reference.difference(createdAtUtc.toUtc());
    // Tolerate up to 2 minutes of forward clock skew between device and server NTP clocks
    return diff >= const Duration(minutes: -2) && diff <= grace;
  }
}

class WorkStatus {
  final WorkState state;
  final bool changed;
  final String? activeLocation;
  final DateTime? activeSince;
  final DateTime? targetClockOutUtc;
  final DateTime serverTime;
  final int todaySeconds;
  final int monthSeconds;
  final double monthlyGoalHours;
  final double? targetProgress;
  final double? monthProgress;
  final String? paceStatus;
  final int? version;
  final int? elapsedSeconds;
  final int? remainingTargetSeconds;
  final LatestEventSummary? latestEvent;

  const WorkStatus({
    required this.state,
    this.changed = false,
    this.activeLocation,
    this.activeSince,
    this.targetClockOutUtc,
    required this.serverTime,
    required this.todaySeconds,
    required this.monthSeconds,
    this.monthlyGoalHours = 80.0,
    this.targetProgress,
    this.monthProgress,
    this.paceStatus,
    this.version,
    this.elapsedSeconds,
    this.remainingTargetSeconds,
    this.latestEvent,
  });

  factory WorkStatus.fromJson(Map<String, dynamic> json) {
    final parsedGoal = (json['monthlyGoalHours'] as num?)?.toDouble();
    final monthlyGoalHours =
        (parsedGoal != null && parsedGoal > 0) ? parsedGoal : 80.0;
    return WorkStatus(
      state: WorkState.fromString(json['state'] as String),
      changed: json['changed'] as bool? ?? false,
      activeLocation: json['activeLocation'] as String?,
      activeSince: json['activeSince'] != null
          ? DateTime.parse(json['activeSince'] as String)
          : null,
      targetClockOutUtc: json['targetClockOutUtc'] != null
          ? DateTime.parse(json['targetClockOutUtc'] as String)
          : null,
      serverTime: DateTime.parse(json['serverTime'] as String),
      todaySeconds: (json['todaySeconds'] as num?)?.toInt() ?? 0,
      monthSeconds: (json['monthSeconds'] as num?)?.toInt() ?? 0,
      monthlyGoalHours: monthlyGoalHours,
      targetProgress: (json['targetProgress'] as num?)?.toDouble(),
      monthProgress: (json['monthProgress'] as num?)?.toDouble(),
      paceStatus: json['paceStatus'] as String?,
      version: (json['version'] as num?)?.toInt(),
      elapsedSeconds: (json['elapsedSeconds'] as num?)?.toInt(),
      remainingTargetSeconds:
          (json['remainingTargetSeconds'] as num?)?.toInt(),
      latestEvent: json['latestEvent'] != null
          ? LatestEventSummary.fromJson(
              json['latestEvent'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  bool get isClockedIn => state == WorkState.clockedIn;
  bool get isClockedOut => state == WorkState.clockedOut;

  double get effectiveMonthProgress {
    if (monthProgress != null) {
      return monthProgress!.clamp(0.0, 1.0);
    }
    if (monthlyGoalHours <= 0) return 0.0;
    return (monthSeconds / (monthlyGoalHours * 3600)).clamp(0.0, 1.0);
  }

  String? get activeLocationLabel {
    final loc = activeLocation ??
        (isClockedIn && latestEvent?.eventType == 'clock_in'
            ? latestEvent?.location
            : null);
    if (loc == 'in-office') return 'In-Office';
    if (loc == 'remote') return 'Remote';
    return null;
  }

  /// Target shift duration implied by [activeSince] and [targetClockOutUtc].
  Duration? get targetDuration {
    if (!isClockedIn || activeSince == null || targetClockOutUtc == null) {
      return null;
    }
    final diff = targetClockOutUtc!.difference(activeSince!);
    return diff.isNegative ? Duration.zero : diff;
  }
}

class TrackingEvent {
  final String id;
  final String requestId;
  final String userId;
  final String? deviceId;
  final String eventType;
  final String source;
  final DateTime occurredAtUtc;
  final DateTime createdAtUtc;
  final String? reason;
  final String location;

  const TrackingEvent({
    required this.id,
    required this.requestId,
    required this.userId,
    this.deviceId,
    required this.eventType,
    required this.source,
    required this.occurredAtUtc,
    required this.createdAtUtc,
    this.reason,
    this.location = 'remote',
  });

  factory TrackingEvent.fromJson(Map<String, dynamic> json) {
    return TrackingEvent(
      id: json['id'] as String,
      requestId: json['request_id'] as String,
      userId: json['user_id'] as String,
      deviceId: json['device_id'] as String?,
      eventType: json['event_type'] as String,
      source: json['source'] as String,
      occurredAtUtc: DateTime.parse(json['occurred_at_utc'] as String),
      createdAtUtc: DateTime.parse(json['created_at_utc'] as String),
      reason: json['reason'] as String?,
      location: (json['location'] as String?) ?? 'remote',
    );
  }
}

class ApiException implements Exception {
  final String code;
  final String message;
  final String? requestId;
  final int statusCode;

  const ApiException({
    required this.code,
    required this.message,
    this.requestId,
    required this.statusCode,
  });

  @override
  String toString() => 'ApiException($code, status: $statusCode): $message';
}

class UndoResult {
  final bool success;
  final String undoneEventId;
  final WorkStatus status;

  const UndoResult({
    required this.success,
    required this.undoneEventId,
    required this.status,
  });

  factory UndoResult.fromJson(Map<String, dynamic> json) {
    final statusMap = Map<String, dynamic>.from(json);
    if (json.containsKey('restoredState')) {
      statusMap['state'] = json['restoredState'];
    }
    return UndoResult(
      success: json['success'] as bool? ?? true,
      undoneEventId: json['undoneEventId'] as String? ?? '',
      status: WorkStatus.fromJson(statusMap),
    );
  }
}

enum ForecastStrategy {
  habit,
  frontload,
  compact;

  static ForecastStrategy fromString(String value) {
    switch (value) {
      case 'frontload':
        return ForecastStrategy.frontload;
      case 'compact':
        return ForecastStrategy.compact;
      default:
        return ForecastStrategy.habit;
    }
  }

  String toApiString() => name;
}

enum PlannerDayState {
  auto,
  pinned,
  excluded;

  static PlannerDayState fromString(String value) {
    switch (value) {
      case 'pinned':
        return PlannerDayState.pinned;
      case 'excluded':
        return PlannerDayState.excluded;
      default:
        return PlannerDayState.auto;
    }
  }

  String toApiString() => name;
}

class ContractRegime {
  final String id;
  final String effectiveFrom; // YYYY-MM-DD
  final double monthlyHours;
  final double hourlyRatePln;
  final double? grossAmountPln;
  final String? contractDate;
  final String? label;

  const ContractRegime({
    required this.id,
    required this.effectiveFrom,
    required this.monthlyHours,
    required this.hourlyRatePln,
    this.grossAmountPln,
    this.contractDate,
    this.label,
  });

  factory ContractRegime.fromJson(Map<String, dynamic> json) {
    return ContractRegime(
      id: (json['id'] as String?) ?? 'regime-default',
      effectiveFrom: (json['effectiveFrom'] as String?) ?? '2000-01-01',
      monthlyHours: (json['monthlyHours'] as num?)?.toDouble() ?? 80,
      hourlyRatePln: (json['hourlyRatePln'] as num?)?.toDouble() ?? 0,
      grossAmountPln: (json['grossAmountPln'] as num?)?.toDouble(),
      contractDate: json['contractDate'] as String?,
      label: json['label'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'effectiveFrom': effectiveFrom,
        'monthlyHours': monthlyHours,
        'hourlyRatePln': hourlyRatePln,
        if (grossAmountPln != null) 'grossAmountPln': grossAmountPln,
        if (contractDate != null) 'contractDate': contractDate,
        if (label != null) 'label': label,
      };
}

class ContractAssetMeta {
  final bool exists;
  final int? sizeBytes;
  final DateTime? uploadedAtUtc;

  const ContractAssetMeta({
    required this.exists,
    this.sizeBytes,
    this.uploadedAtUtc,
  });

  factory ContractAssetMeta.fromJson(Map<String, dynamic> json) {
    final uploadedRaw = json['uploadedAtUtc'] as String?;
    return ContractAssetMeta(
      exists: json['exists'] as bool? ?? false,
      sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
      uploadedAtUtc: uploadedRaw != null ? DateTime.tryParse(uploadedRaw) : null,
    );
  }
}

class ContractAssetsInfo {
  final ContractAssetMeta signature;
  final ContractAssetMeta template;

  const ContractAssetsInfo({
    required this.signature,
    required this.template,
  });

  factory ContractAssetsInfo.fromJson(Map<String, dynamic> json) {
    return ContractAssetsInfo(
      signature: json['signature'] is Map<String, dynamic>
          ? ContractAssetMeta.fromJson(json['signature'] as Map<String, dynamic>)
          : const ContractAssetMeta(exists: false),
      template: json['template'] is Map<String, dynamic>
          ? ContractAssetMeta.fromJson(json['template'] as Map<String, dynamic>)
          : const ContractAssetMeta(exists: false),
    );
  }
}

class ContractProfile {
  final String contractorName;
  final String contractDate;
  final double hourlyRatePln;
  final double monthlyHours;
  final double? grossAmountPln;
  final String? issuePlace;
  final List<ContractRegime> regimes;
  final ContractAssetsInfo? assets;

  const ContractProfile({
    required this.contractorName,
    required this.contractDate,
    required this.hourlyRatePln,
    required this.monthlyHours,
    this.grossAmountPln,
    this.issuePlace,
    this.regimes = const [],
    this.assets,
  });

  factory ContractProfile.fromJson(Map<String, dynamic> json) {
    final rawRegimes = json['regimes'] as List<dynamic>?;
    return ContractProfile(
      contractorName: (json['contractorName'] as String?) ?? '',
      contractDate: (json['contractDate'] as String?) ?? '',
      hourlyRatePln: (json['hourlyRatePln'] as num?)?.toDouble() ?? 0,
      monthlyHours: (json['monthlyHours'] as num?)?.toDouble() ??
          (json['monthlyGoalHours'] as num?)?.toDouble() ??
          80,
      grossAmountPln: (json['grossAmountPln'] as num?)?.toDouble(),
      issuePlace: json['issuePlace'] as String?,
      regimes: rawRegimes != null
          ? rawRegimes
              .whereType<Map<String, dynamic>>()
              .map(ContractRegime.fromJson)
              .toList()
          : const [],
      assets: json['assets'] is Map<String, dynamic>
          ? ContractAssetsInfo.fromJson(json['assets'] as Map<String, dynamic>)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'contractorName': contractorName,
        'contractDate': contractDate,
        'hourlyRatePln': hourlyRatePln,
        'monthlyHours': monthlyHours,
        if (grossAmountPln != null) 'grossAmountPln': grossAmountPln,
        if (issuePlace != null) 'issuePlace': issuePlace,
        if (regimes.isNotEmpty)
          'regimes': regimes.map((r) => r.toJson()).toList(),
      };
}

class ForecastSummary {
  final int goalMinutes;
  final int recordedMinutes;
  final int activeShiftProjectedMinutes;
  final int plannedMinutes;
  final int totalMinutes;
  final int recordedUniqueDays;
  final int plannedNewDays;
  final int maxZalacznikDays;
  final bool isFeasible;
  final String? infeasibleReason;
  final String? parityAdjustedDate;
  final double goalHitProbability;
  final String? projectedFinishDate;
  final double unconstrainedP50Hours;

  const ForecastSummary({
    required this.goalMinutes,
    required this.recordedMinutes,
    required this.activeShiftProjectedMinutes,
    required this.plannedMinutes,
    required this.totalMinutes,
    required this.recordedUniqueDays,
    required this.plannedNewDays,
    this.maxZalacznikDays = 23,
    required this.isFeasible,
    this.infeasibleReason,
    this.parityAdjustedDate,
    required this.goalHitProbability,
    this.projectedFinishDate,
    this.unconstrainedP50Hours = 0,
  });

  factory ForecastSummary.fromJson(Map<String, dynamic> json) {
    return ForecastSummary(
      goalMinutes: (json['goalMinutes'] as num?)?.toInt() ?? 0,
      recordedMinutes: (json['recordedMinutes'] as num?)?.toInt() ?? 0,
      activeShiftProjectedMinutes:
          (json['activeShiftProjectedMinutes'] as num?)?.toInt() ?? 0,
      plannedMinutes: (json['plannedMinutes'] as num?)?.toInt() ?? 0,
      totalMinutes: (json['totalMinutes'] as num?)?.toInt() ?? 0,
      recordedUniqueDays: (json['recordedUniqueDays'] as num?)?.toInt() ?? 0,
      plannedNewDays: (json['plannedNewDays'] as num?)?.toInt() ?? 0,
      maxZalacznikDays: (json['maxZalacznikDays'] as num?)?.toInt() ?? 23,
      isFeasible: json['isFeasible'] as bool? ?? true,
      infeasibleReason: json['infeasibleReason'] as String?,
      parityAdjustedDate: json['parityAdjustedDate'] as String?,
      goalHitProbability: (json['goalHitProbability'] as num?)?.toDouble() ?? 0,
      projectedFinishDate: json['projectedFinishDate'] as String?,
      unconstrainedP50Hours:
          (json['unconstrainedP50Hours'] as num?)?.toDouble() ?? 0,
    );
  }
}

class ForecastTodayContext {
  final String date;
  final bool hasCompletedShift;
  final bool hasActiveShift;
  final String plannerStartsFrom;

  const ForecastTodayContext({
    required this.date,
    required this.hasCompletedShift,
    required this.hasActiveShift,
    required this.plannerStartsFrom,
  });

  factory ForecastTodayContext.fromJson(Map<String, dynamic> json) {
    return ForecastTodayContext(
      date: (json['date'] as String?) ?? '',
      hasCompletedShift: json['hasCompletedShift'] as bool? ?? false,
      hasActiveShift: json['hasActiveShift'] as bool? ?? false,
      plannerStartsFrom: (json['plannerStartsFrom'] as String?) ?? '',
    );
  }
}

class ForecastDay {
  final String date;
  final int weekday;
  final PlannerDayState state;
  final int minutes;
  final String suggestedLocation;
  final double locationConfidence;
  final double usualHours;
  final bool isHoliday;
  final String? holidayName;

  const ForecastDay({
    required this.date,
    required this.weekday,
    required this.state,
    required this.minutes,
    required this.suggestedLocation,
    required this.locationConfidence,
    required this.usualHours,
    required this.isHoliday,
    this.holidayName,
  });

  factory ForecastDay.fromJson(Map<String, dynamic> json) {
    return ForecastDay(
      date: json['date'] as String,
      weekday: (json['weekday'] as num?)?.toInt() ?? 0,
      state: PlannerDayState.fromString((json['state'] as String?) ?? 'auto'),
      minutes: (json['minutes'] as num?)?.toInt() ?? 0,
      suggestedLocation: (json['suggestedLocation'] as String?) ?? 'remote',
      locationConfidence: (json['locationConfidence'] as num?)?.toDouble() ?? 0,
      usualHours: (json['usualHours'] as num?)?.toDouble() ?? 0,
      isHoliday: json['isHoliday'] as bool? ?? false,
      holidayName: json['holidayName'] as String?,
    );
  }
}

class HabitProfileEntry {
  final int weekday;
  final double workProb;
  final double usualHours;
  final double flexStd;
  final double officeProb;

  const HabitProfileEntry({
    required this.weekday,
    required this.workProb,
    required this.usualHours,
    required this.flexStd,
    required this.officeProb,
  });

  factory HabitProfileEntry.fromJson(Map<String, dynamic> json) {
    return HabitProfileEntry(
      weekday: (json['weekday'] as num?)?.toInt() ?? 0,
      workProb: (json['workProb'] as num?)?.toDouble() ?? 0,
      usualHours: (json['usualHours'] as num?)?.toDouble() ?? 0,
      flexStd: (json['flexStd'] as num?)?.toDouble() ?? 0.6,
      officeProb: (json['officeProb'] as num?)?.toDouble() ?? 0,
    );
  }
}

class ForecastResponse {
  final String month;
  final ContractRegime regime;
  final ForecastSummary summary;
  final ForecastTodayContext todayContext;
  final List<ForecastDay> days;
  final List<HabitProfileEntry> habitProfile;

  const ForecastResponse({
    required this.month,
    required this.regime,
    required this.summary,
    required this.todayContext,
    required this.days,
    required this.habitProfile,
  });

  factory ForecastResponse.fromJson(Map<String, dynamic> json) {
    final daysRaw = json['days'] as List<dynamic>? ?? const [];
    final habitsRaw = json['habitProfile'] as List<dynamic>? ?? const [];
    return ForecastResponse(
      month: json['month'] as String,
      regime: ContractRegime.fromJson(
        (json['regime'] as Map<String, dynamic>?) ?? const {},
      ),
      summary: ForecastSummary.fromJson(
        (json['summary'] as Map<String, dynamic>?) ?? const {},
      ),
      todayContext: ForecastTodayContext.fromJson(
        (json['todayContext'] as Map<String, dynamic>?) ?? const {},
      ),
      days: daysRaw
          .whereType<Map<String, dynamic>>()
          .map(ForecastDay.fromJson)
          .toList(),
      habitProfile: habitsRaw
          .whereType<Map<String, dynamic>>()
          .map(HabitProfileEntry.fromJson)
          .toList(),
    );
  }

  /// Returns active non-excluded shifts ready for POST /api/v1/reports/generate.
  List<Map<String, dynamic>> toPlannedShiftPayload() => days
      .where((d) => d.state != PlannerDayState.excluded && d.minutes > 0)
      .map((d) => {'date': d.date, 'durationMinutes': d.minutes})
      .toList();
}

class SavedMonthlyPlan {
  final String month;
  final ForecastStrategy strategy;
  final int roundingMinutes;
  final List<String> excludedDates;
  final Map<String, int> pinnedShifts;
  final List<Map<String, dynamic>> baselinePlan;
  final DateTime? updatedAtUtc;

  const SavedMonthlyPlan({
    required this.month,
    required this.strategy,
    required this.roundingMinutes,
    required this.excludedDates,
    required this.pinnedShifts,
    required this.baselinePlan,
    this.updatedAtUtc,
  });

  factory SavedMonthlyPlan.fromJson(Map<String, dynamic> json) {
    final rawExcl = json['excludedDates'] as List<dynamic>? ?? const [];
    final rawPin = json['pinnedShifts'] as Map<String, dynamic>? ?? const {};
    final rawBase = json['baselinePlan'] as List<dynamic>? ?? const [];
    return SavedMonthlyPlan(
      month: json['month'] as String,
      strategy:
          ForecastStrategy.fromString((json['strategy'] as String?) ?? 'habit'),
      roundingMinutes: (json['roundingMinutes'] as num?)?.toInt() ?? 60,
      excludedDates: rawExcl.whereType<String>().toList(),
      pinnedShifts: rawPin.map((k, v) => MapEntry(k, (v as num).toInt())),
      baselinePlan: rawBase
          .whereType<Map<String, dynamic>>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      updatedAtUtc: json['updatedAtUtc'] != null
          ? DateTime.tryParse(json['updatedAtUtc'] as String)
          : null,
    );
  }
}

class WidgetUpcomingDay {
  final String date;
  final String dow;
  final int minutes;
  final String? location;
  final String status; // completed | active | planned | off | holiday

  const WidgetUpcomingDay({
    required this.date,
    required this.dow,
    required this.minutes,
    this.location,
    required this.status,
  });

  factory WidgetUpcomingDay.fromJson(Map<String, dynamic> json) {
    return WidgetUpcomingDay(
      date: json['date'] as String,
      dow: (json['dow'] as String?) ?? '',
      minutes: (json['minutes'] as num?)?.toInt() ?? 0,
      location: json['location'] as String?,
      status: (json['status'] as String?) ?? 'off',
    );
  }
}

class ForecastWidgetSnapshot {
  final String month;
  final WorkState state;
  final int recordedMinutes;
  final int goalMinutes;
  final int recordedUniqueDays;
  final int maxZalacznikDays;
  final double goalHitProbability;
  final String? projectedFinishDate;
  final int planDriftMinutes;
  final Map<String, dynamic>? nextShift;
  final List<WidgetUpcomingDay> upcomingWeek;
  final DateTime generatedAtUtc;

  const ForecastWidgetSnapshot({
    required this.month,
    required this.state,
    required this.recordedMinutes,
    required this.goalMinutes,
    required this.recordedUniqueDays,
    this.maxZalacznikDays = 23,
    required this.goalHitProbability,
    this.projectedFinishDate,
    this.planDriftMinutes = 0,
    this.nextShift,
    required this.upcomingWeek,
    required this.generatedAtUtc,
  });

  factory ForecastWidgetSnapshot.fromJson(Map<String, dynamic> json) {
    final weekRaw = json['upcomingWeek'] as List<dynamic>? ?? const [];
    return ForecastWidgetSnapshot(
      month: json['month'] as String,
      state: WorkState.fromString((json['state'] as String?) ?? 'clocked_out'),
      recordedMinutes: (json['recordedMinutes'] as num?)?.toInt() ?? 0,
      goalMinutes: (json['goalMinutes'] as num?)?.toInt() ?? 4800,
      recordedUniqueDays: (json['recordedUniqueDays'] as num?)?.toInt() ?? 0,
      maxZalacznikDays: (json['maxZalacznikDays'] as num?)?.toInt() ?? 23,
      goalHitProbability: (json['goalHitProbability'] as num?)?.toDouble() ?? 0,
      projectedFinishDate: json['projectedFinishDate'] as String?,
      planDriftMinutes: (json['planDriftMinutes'] as num?)?.toInt() ?? 0,
      nextShift: json['nextShift'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['nextShift'] as Map<String, dynamic>)
          : null,
      upcomingWeek: weekRaw
          .whereType<Map<String, dynamic>>()
          .map(WidgetUpcomingDay.fromJson)
          .toList(),
      generatedAtUtc: json['generatedAtUtc'] != null
          ? DateTime.parse(json['generatedAtUtc'] as String)
          : DateTime.now().toUtc(),
    );
  }
}

class SwitchLocationResult {
  final String previousLocation;
  final String newLocation;
  final int commuteMinutes;
  final DateTime clockOutAtUtc;
  final DateTime newClockInAtUtc;
  final WorkStatus status;

  const SwitchLocationResult({
    required this.previousLocation,
    required this.newLocation,
    required this.commuteMinutes,
    required this.clockOutAtUtc,
    required this.newClockInAtUtc,
    required this.status,
  });

  factory SwitchLocationResult.fromJson(Map<String, dynamic> json) {
    return SwitchLocationResult(
      previousLocation: json['previousLocation'] as String,
      newLocation: json['newLocation'] as String,
      commuteMinutes: (json['commuteMinutes'] as num?)?.toInt() ?? 0,
      clockOutAtUtc: DateTime.parse(json['clockOutAtUtc'] as String),
      newClockInAtUtc: DateTime.parse(json['newClockInAtUtc'] as String),
      status: WorkStatus.fromJson(json),
    );
  }
}

