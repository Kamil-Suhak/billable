import 'package:flutter/material.dart';
import '../../../api/models.dart';
import 'clock_action_button.dart';
import 'current_shift_timer_card.dart';
import 'cyber_orbit_badge.dart';
import 'live_status_footer.dart';

class CurrentTrackerCard extends StatelessWidget {
  final WorkStatus status;
  final bool isLoading;
  final bool enableAnimations;
  final void Function({
    int? offsetMinutes,
    Duration? plannedDuration,
    String location,
  }) onClockIn;
  final void Function({int? offsetMinutes}) onClockOut;
  final ValueChanged<LatestEventSummary> onUndo;
  final VoidCallback? onViewHistory;
  final bool isAdjustingTarget;
  final ValueChanged<int>? onAdjustTargetDelta;
  final VoidCallback? onOpenCustomTarget;
  final VoidCallback? onTargetReached;

  const CurrentTrackerCard({
    super.key,
    required this.status,
    required this.isLoading,
    this.enableAnimations = true,
    required this.onClockIn,
    required this.onClockOut,
    required this.onUndo,
    this.onViewHistory,
    this.isAdjustingTarget = false,
    this.onAdjustTargetDelta,
    this.onOpenCustomTarget,
    this.onTargetReached,
  });

  @override
  Widget build(BuildContext context) {
    final isClockedIn = status.state == WorkState.clockedIn;
    const slateDark = Color(0xFF1E293B);

    return CyberOrbitBorder(
      isActive: isClockedIn,
      enableAnimation: enableAnimations,
      borderRadius: 16,
      fillColor: slateDark,
      borderColor: isClockedIn
          ? const Color(0xFF10B981).withValues(alpha: 0.35)
          : const Color(0xFF334155),
      borderWidth: 1.0,
      duration: const Duration(milliseconds: 5600),
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Status Badge (orbit ring lives on the desktop container border)
            Center(
              child: CyberOrbitBadge(
                isClockedIn: isClockedIn,
                enableAnimation: enableAnimations,
                showOrbitRing: false,
              ),
            ),
            const SizedBox(height: 24),

          // Central Current Shift Timer Card (embedded cleanly)
          CurrentShiftTimerCard(
            isClockedIn: isClockedIn,
            activeSince: status.activeSince,
            targetClockOutUtc: status.targetClockOutUtc,
            serverTime: status.serverTime,
            todaySeconds: status.todaySeconds,
            monthSeconds: status.monthSeconds,
            monthlyGoalHours: status.monthlyGoalHours,
            targetProgress: status.targetProgress,
            monthProgress: status.monthProgress,
            paceStatus: status.paceStatus,
            enablePeriodicTimer: enableAnimations,
            onViewHistory: onViewHistory,
            showHistoryButton: false,
            embedded: true,
            isAdjustingTarget: isAdjustingTarget,
            onAdjustTargetDelta: onAdjustTargetDelta,
            onOpenCustomTarget: onOpenCustomTarget,
            onTargetReached: onTargetReached,
          ),
          const SizedBox(height: 24),

          // Action Buttons (aligned cleanly within centered hero width)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Row(
                children: [
                  Expanded(
                    child: ClockActionButton(
                      isClockIn: true,
                      isLoading: isLoading && !isClockedIn,
                      isEnabled: !isLoading && !isClockedIn,
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      onAction: onClockIn,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ClockActionButton(
                      isClockIn: false,
                      isLoading: isLoading && isClockedIn,
                      isEnabled: !isLoading && isClockedIn,
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      onAction: ({
                        int? offsetMinutes,
                        Duration? plannedDuration,
                        String location = 'remote',
                      }) =>
                          onClockOut(offsetMinutes: offsetMinutes),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Undo Action Button if within grace period
          if (status.latestEvent != null &&
              status.latestEvent!.isWithinGracePeriod(now: DateTime.now())) ...[
            const SizedBox(height: 16),
            Center(
              child: OutlinedButton.icon(
                key: const Key('undo_button'),
                icon: const Icon(Icons.undo, size: 16),
                label: Text(
                  'Undo ${status.latestEvent!.eventType == 'clock_in' ? 'Clock In' : 'Clock Out'}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFBBF24),
                  side: BorderSide(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed:
                    isLoading ? null : () => onUndo(status.latestEvent!),
              ),
            ),
          ],

          const SizedBox(height: 16),
          LiveStatusFooter(
            isClockedIn: isClockedIn,
            activeLocationLabel: status.activeLocationLabel,
            paceStatus: status.paceStatus,
            serverTime: status.serverTime,
            enableAnimation: enableAnimations,
          ),
        ],
      ),
      ),
    );
  }
}
