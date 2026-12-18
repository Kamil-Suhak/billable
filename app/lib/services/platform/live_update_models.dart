import 'package:intl/intl.dart';
import '../../api/models.dart';

const String billableShiftLiveUpdateKey = 'active_shift';
const String liveUpdateChannelId = 'billable_live_shift';
const String liveUpdateChannelName = 'Active Shift';

const String liveUpdateActionAdd30m = 'add_30m';
const String liveUpdateActionDetails = 'details';
const String liveUpdateActionClockOut = 'clock_out';
const String liveUpdateFloatingCardRoute = '/floating-card';

class LiveUpdatePromotionState {
  final bool isSupported;
  final bool canPostPromoted;
  final bool isPromoted;
  final bool hasActiveUpdate;

  const LiveUpdatePromotionState({
    required this.isSupported,
    required this.canPostPromoted,
    required this.isPromoted,
    required this.hasActiveUpdate,
  });

  const LiveUpdatePromotionState.unsupported()
      : isSupported = false,
        canPostPromoted = false,
        isPromoted = false,
        hasActiveUpdate = false;

  /// Effective promotion status shown in Settings:
  /// when a live update is active, uses the actual OS promotion decision
  /// (`LiveUpdate.isPromoted()`); otherwise falls back to the system permission
  /// (`LiveUpdates.canPostPromotedNotifications()`).
  bool get effectivePromoted =>
      hasActiveUpdate ? isPromoted : canPostPromoted;
}

class LiveShiftViewData {
  final String title;
  final String body;
  final String caption;
  final String modeLabel;
  final String endsLabel;
  final bool isCountdown;
  final bool isOvertime;
  final DateTime? countdownEnd;
  final DateTime stopwatchStart;
  final double? progress;

  const LiveShiftViewData({
    required this.title,
    required this.body,
    required this.caption,
    required this.modeLabel,
    required this.endsLabel,
    required this.isCountdown,
    required this.isOvertime,
    required this.countdownEnd,
    required this.stopwatchStart,
    required this.progress,
  });

  factory LiveShiftViewData.fromWorkStatus(
    WorkStatus status, {
    DateTime? now,
  }) {
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final modeLabel = status.activeLocationLabel ?? 'Remote';
    final activeSince = (status.activeSince ?? referenceNow).toUtc();
    final targetUtc = status.targetClockOutUtc?.toUtc();

    final hasTarget = targetUtc != null;
    final isCountdown = hasTarget && targetUtc.isAfter(referenceNow);
    final isOvertime = hasTarget && !targetUtc.isAfter(referenceNow);

    final endsLabel = hasTarget
        ? DateFormat('HH:mm').format(targetUtc.toLocal())
        : 'Open';

    double? progress;
    if (hasTarget) {
      if (status.targetProgress != null && status.targetProgress!.isFinite) {
        progress = status.targetProgress!.clamp(0.0, 1.0);
      } else {
        final totalMs = targetUtc.difference(activeSince).inMilliseconds;
        if (totalMs > 0) {
          final elapsedMs = referenceNow.difference(activeSince).inMilliseconds;
          progress = (elapsedMs / totalMs).clamp(0.0, 1.0);
        } else {
          progress = 1.0;
        }
      }
    }

    final title = isOvertime ? 'Target Reached' : 'Active Shift';
    final body = hasTarget
        ? (isOvertime
            ? 'Target $endsLabel reached · $modeLabel'
            : 'Ends $endsLabel · $modeLabel')
        : 'Open shift · $modeLabel';

    return LiveShiftViewData(
      title: title,
      body: body,
      caption: modeLabel,
      modeLabel: modeLabel,
      endsLabel: endsLabel,
      isCountdown: isCountdown,
      isOvertime: isOvertime,
      countdownEnd: isCountdown ? targetUtc.toLocal() : null,
      stopwatchStart: activeSince.toLocal(),
      progress: progress,
    );
  }
}

Map<String, dynamic> buildFloatingCardSnapshotArgs(WorkStatus? status) {
  if (status == null) return const <String, dynamic>{};
  final rawLocation = status.activeLocation ??
      (status.isClockedIn && status.latestEvent?.eventType == 'clock_in'
          ? status.latestEvent?.location
          : null);
  return <String, dynamic>{
    'isClockedIn': status.isClockedIn,
    if (status.activeSince != null)
      'activeSinceMs': status.activeSince!.toUtc().millisecondsSinceEpoch,
    if (status.targetClockOutUtc != null)
      'targetEndMs': status.targetClockOutUtc!.toUtc().millisecondsSinceEpoch,
    if (rawLocation != null && rawLocation.isNotEmpty) 'location': rawLocation,
    'todaySeconds': status.todaySeconds,
  };
}
