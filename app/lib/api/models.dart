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
