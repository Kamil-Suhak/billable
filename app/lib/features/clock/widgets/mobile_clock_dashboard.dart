import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../api/models.dart';
import '../../history/shift_model.dart';
import '../clock_notifier.dart';
import 'clock_action_button.dart';
import 'live_status_footer.dart';

/// Full-viewport single-page dashboard layout for mobile viewports (< 900px).
///
/// Replaces the centered legacy card with a balanced vertical hierarchy:
/// hero shift timer, dedicated target control module, 2-column monthly metric
/// grid, compact navigation rows (Recent Shifts & Reports), and a thumb-zone
/// action dock anchored at the bottom.
class MobileClockDashboard extends StatefulWidget {
  final WorkStatus status;
  final bool isLoading;
  final bool enableAnimations;
  final bool isAdjustingTarget;
  final List<ShiftRecord>? recentShifts;
  final VoidCallback onOpenReports;
  final VoidCallback onViewHistory;
  final ValueChanged<int> onAdjustTargetDelta;
  final VoidCallback onOpenCustomTarget;
  final VoidCallback onTargetReached;
  final void Function({
    int? offsetMinutes,
    Duration? plannedDuration,
    String location,
  }) onClockIn;
  final void Function({int? offsetMinutes}) onClockOut;
  final ValueChanged<LatestEventSummary> onUndo;

  const MobileClockDashboard({
    super.key,
    required this.status,
    required this.isLoading,
    required this.enableAnimations,
    required this.isAdjustingTarget,
    this.recentShifts,
    required this.onOpenReports,
    required this.onViewHistory,
    required this.onAdjustTargetDelta,
    required this.onOpenCustomTarget,
    required this.onTargetReached,
    required this.onClockIn,
    required this.onClockOut,
    required this.onUndo,
  });

  @override
  State<MobileClockDashboard> createState() => _MobileClockDashboardState();
}

class _MobileClockDashboardState extends State<MobileClockDashboard> {
  static const _surface = Color(0xFF1E293B);
  static const _surfaceDeep = Color(0xFF0F172A);
  static const _border = Color(0xFF334155);
  static const _emerald = Color(0xFF10B981);
  static const _emeraldLight = Color(0xFF34D399);
  static const _amber = Color(0xFFF59E0B);
  static const _amberLight = Color(0xFFFBBF24);
  static const _textPrimary = Color(0xFFF8FAFC);
  static const _textSecondary = Color(0xFFCBD5E1);
  static const _textMuted = Color(0xFF94A3B8);
  static const _textDim = Color(0xFF64748B);

  Timer? _timer;
  Duration _elapsed = Duration.zero;
  String? _notifiedTargetKey;
  DateTime? _lastTargetNotifyAttempt;

  @override
  void initState() {
    super.initState();
    _updateElapsed();
    if (widget.status.isClockedIn && widget.enableAnimations) {
      _startTimer();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(_updateElapsed);
      _checkTargetReached();
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _updateElapsed() {
    final status = widget.status;
    if (status.isClockedIn && status.activeSince != null) {
      final diff = DateTime.now().difference(status.activeSince!.toLocal());
      _elapsed = diff.isNegative ? Duration.zero : diff;
    } else {
      _elapsed = Duration.zero;
    }
  }

  void _checkTargetReached() {
    final status = widget.status;
    if (!status.isClockedIn || status.targetClockOutUtc == null) return;
    final now = DateTime.now();
    final targetLocal = status.targetClockOutUtc!.toLocal();
    if (now.isAfter(targetLocal.add(const Duration(seconds: 2)))) {
      final key =
          '${status.activeSince?.toIso8601String()}|${status.targetClockOutUtc?.toIso8601String()}';
      final canRetry = _notifiedTargetKey != key ||
          _lastTargetNotifyAttempt == null ||
          now.difference(_lastTargetNotifyAttempt!) >=
              const Duration(seconds: 5);
      if (canRetry) {
        _notifiedTargetKey = key;
        _lastTargetNotifyAttempt = now;
        widget.onTargetReached();
      }
    }
  }

  @override
  void didUpdateWidget(covariant MobileClockDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.status.isClockedIn || widget.status.targetClockOutUtc == null) {
      _notifiedTargetKey = null;
      _lastTargetNotifyAttempt = null;
    }
    if (widget.status.isClockedIn != oldWidget.status.isClockedIn ||
        widget.status.activeSince != oldWidget.status.activeSince ||
        widget.status.targetClockOutUtc !=
            oldWidget.status.targetClockOutUtc ||
        widget.enableAnimations != oldWidget.enableAnimations) {
      _updateElapsed();
      if (widget.status.isClockedIn && widget.enableAnimations) {
        _startTimer();
      } else {
        _stopTimer();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatTimer(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  String _formatHoursMinutes(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes % 60;
    if (hours > 0 && minutes > 0) return '${hours}h ${minutes}m';
    if (hours > 0) return '${hours}h';
    return '${minutes}m';
  }

  int _liveAdditionalSeconds() {
    final status = widget.status;
    if (!status.isClockedIn || status.activeSince == null) return 0;
    final startMinute = truncateToMinute(status.activeSince!.toUtc());
    final fetchMinute = truncateToMinute(status.serverTime.toUtc());
    final nowMinute = truncateToMinute(DateTime.now().toUtc());
    final fetchElapsed =
        fetchMinute.difference(startMinute).inMinutes.clamp(0, 1 << 30);
    final currentElapsed =
        nowMinute.difference(startMinute).inMinutes.clamp(0, 1 << 30);
    final delta = currentElapsed - fetchElapsed;
    return delta > 0 ? delta * 60 : 0;
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final isClockedIn = status.isClockedIn;
    final activeLocal = status.activeSince?.toLocal();
    final nowLocal = DateTime.now();
    final startedToday = activeLocal != null &&
        activeLocal.year == nowLocal.year &&
        activeLocal.month == nowLocal.month &&
        activeLocal.day == nowLocal.day;
    final startedThisMonth = activeLocal != null &&
        activeLocal.year == nowLocal.year &&
        activeLocal.month == nowLocal.month;

    final liveDelta = _liveAdditionalSeconds();
    final liveTodaySeconds =
        status.todaySeconds + (startedToday ? liveDelta : 0);
    final liveMonthSeconds =
        status.monthSeconds + (startedThisMonth ? liveDelta : 0);
    final timeFormat = DateFormat('HH:mm');

    return SafeArea(
      top: false,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeroSection(
                    isClockedIn: isClockedIn,
                    activeLocal: activeLocal,
                    todayFormatted: formatSeconds(liveTodaySeconds),
                    timeFormat: timeFormat,
                  ),
                  const SizedBox(height: 24),
                  if (isClockedIn && status.activeSince != null) ...[
                    _buildTargetModule(status, timeFormat),
                    const SizedBox(height: 16),
                  ],
                  _buildMonthlySummaryCard(
                    monthSeconds: liveMonthSeconds,
                    status: status,
                  ),
                  const SizedBox(height: 16),
                  _buildNavigationCard(),
                  const Spacer(),
                  const SizedBox(height: 24),
                  _buildActionDock(status, isClockedIn),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSection({
    required bool isClockedIn,
    required DateTime? activeLocal,
    required String todayFormatted,
    required DateFormat timeFormat,
  }) {
    final timerDisplay = isClockedIn ? _formatTimer(_elapsed) : '--:--:--';
    final subtitle = isClockedIn && activeLocal != null
        ? 'Started at ${timeFormat.format(activeLocal)}  ·  Today $todayFormatted'
        : 'Today $todayFormatted';

    return Padding(
      padding: EdgeInsets.symmetric(vertical: isClockedIn ? 12 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isClockedIn ? _emerald : _textDim,
                  boxShadow: isClockedIn
                      ? [
                          BoxShadow(
                            color: _emerald.withValues(alpha: 0.65),
                            blurRadius: 8,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                isClockedIn ? 'CLOCKED IN' : 'CLOCKED OUT',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: isClockedIn ? _emeraldLight : _textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              timerDisplay,
              style: TextStyle(
                fontSize: 56,
                height: 1.05,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: isClockedIn ? _textPrimary : _textDim,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              fontFeatures: [FontFeature.tabularFigures()],
              color: _textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTargetModule(WorkStatus status, DateFormat timeFormat) {
    final targetUtc = status.targetClockOutUtc;
    if (targetUtc == null) {
      return Semantics(
        button: true,
        label: 'Set auto-stop target',
        child: OutlinedButton.icon(
          key: const Key('set_target_button'),
          onPressed: widget.isAdjustingTarget
              ? null
              : widget.onOpenCustomTarget,
          icon: widget.isAdjustingTarget
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _textMuted,
                  ),
                )
              : const Icon(Icons.timer_outlined, size: 18),
          label: const Text(
            'Set shift target',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: _textSecondary,
            backgroundColor: _surface,
            side: const BorderSide(color: _border),
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      );
    }

    final targetDiff = targetUtc.toUtc().difference(status.activeSince!.toUtc());
    final target = targetDiff.isNegative ? Duration.zero : targetDiff;
    final elapsedMinutes = Duration(minutes: _elapsed.inMinutes);
    final isOvertime = _elapsed >= target;
    final computedFraction = isOvertime || target.inMilliseconds <= 0
        ? 1.0
        : (_elapsed.inMilliseconds / target.inMilliseconds).clamp(0.0, 1.0);
    final fraction = (_elapsed == Duration.zero && status.targetProgress != null)
        ? status.targetProgress!.clamp(0.0, 1.0)
        : computedFraction;
    final remaining = isOvertime ? Duration.zero : target - elapsedMinutes;
    final fillColor = isOvertime ? _amber : _emerald;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            key: const Key('shift_progress_bar'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isOvertime ? 'OVERTIME' : 'SHIFT TARGET',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: isOvertime ? _amberLight : _textMuted,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      isOvertime
                          ? '+${_formatHoursMinutes(elapsedMinutes - target)} over ${_formatHoursMinutes(target)}'
                          : '${_formatHoursMinutes(remaining)} left · ${_formatHoursMinutes(target)}',
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: isOvertime ? _amberLight : _textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  height: 6,
                  color: _surfaceDeep,
                  child: LayoutBuilder(
                    builder: (_, constraints) {
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          width: constraints.maxWidth * fraction,
                          height: 6,
                          decoration: BoxDecoration(
                            color: fillColor,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildTargetStepper(targetUtc.toLocal(), timeFormat),
        ],
      ),
    );
  }

  Widget _buildTargetStepper(DateTime targetLocal, DateFormat timeFormat) {
    final disabled = widget.isAdjustingTarget;
    final endLabel = 'Ends ${timeFormat.format(targetLocal)}';

    return Container(
      key: const Key('shift_target_controls'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _surfaceDeep,
        borderRadius: BorderRadius.circular(12),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: _buildStepperButton(
                key: const Key('target_minus_10_button'),
                semanticsLabel: 'Subtract 10 minutes from auto-stop target',
                label: '-10m',
                onTap: disabled ? null : () => widget.onAdjustTargetDelta(-10),
              ),
            ),
            const VerticalDivider(width: 1, thickness: 1, color: _border),
            Expanded(
              flex: 3,
              child: _buildStepperButton(
                key: const Key('target_custom_button'),
                semanticsLabel: 'Edit shift auto-stop target',
                icon: Icons.tune_rounded,
                label: endLabel,
                isHighlighted: true,
                showSpinner: disabled,
                onTap: disabled ? null : widget.onOpenCustomTarget,
              ),
            ),
            const VerticalDivider(width: 1, thickness: 1, color: _border),
            Expanded(
              flex: 2,
              child: _buildStepperButton(
                key: const Key('target_plus_10_button'),
                semanticsLabel: 'Add 10 minutes to auto-stop target',
                label: '+10m',
                onTap: disabled ? null : () => widget.onAdjustTargetDelta(10),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepperButton({
    required Key key,
    required String semanticsLabel,
    required String label,
    IconData? icon,
    bool isHighlighted = false,
    bool showSpinner = false,
    VoidCallback? onTap,
  }) {
    final fgColor = onTap == null
        ? _textDim
        : (isHighlighted ? _emeraldLight : _textSecondary);

    return Semantics(
      button: true,
      label: semanticsLabel,
      child: Material(
        color: isHighlighted
            ? _emerald.withValues(alpha: 0.12)
            : Colors.transparent,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showSpinner) ...[
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _emeraldLight,
                    ),
                  ),
                  const SizedBox(width: 6),
                ] else if (icon != null) ...[
                  Icon(icon, size: 15, color: fgColor),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: fgColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMonthlySummaryCard({
    required int monthSeconds,
    required WorkStatus status,
  }) {
    final goalHours = status.monthlyGoalHours > 0 ? status.monthlyGoalHours : 80.0;
    final workedHours = monthSeconds / 3600.0;
    final liveRatio = goalHours > 0 ? (workedHours / goalHours) : 0.0;
    final clampedFraction =
        (monthSeconds == status.monthSeconds && status.monthProgress != null)
            ? status.monthProgress!.clamp(0.0, 1.0)
            : liveRatio.clamp(0.0, 1.0);
    final pct = (liveRatio * 100).round();
    final isOverGoal = liveRatio > 1.0 || status.paceStatus == 'overtime';
    final goalStr = goalHours == goalHours.roundToDouble()
        ? '${goalHours.round()}h'
        : '${goalHours.toStringAsFixed(1)}h';
    final workedStr = workedHours.toStringAsFixed(1);
    final fillColor = isOverGoal ? _amber : _emerald;

    return Container(
      key: const Key('monthly_pace_bar'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'MONTH TO DATE',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: _textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formatSeconds(monthSeconds),
                        style: const TextStyle(
                          fontSize: 28,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: _textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'MONTHLY PACE',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: _textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        '$workedStr / $goalStr · $pct%',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: isOverGoal ? _amberLight : _textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Container(
              height: 6,
              color: _surfaceDeep,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: clampedFraction,
                  child: Container(
                    decoration: BoxDecoration(
                      color: fillColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String? _recentShiftsTrailing() {
    final shifts = widget.recentShifts;
    if (shifts == null || shifts.isEmpty) return null;
    final latest = shifts.first;
    final dateStr = DateFormat('d MMM').format(latest.startTime);
    return '$dateStr · ${latest.durationFormatted}';
  }

  Widget _buildNavigationCard() {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: Column(
        children: [
          _buildNavRow(
            key: const Key('timer_card_history_button'),
            icon: Icons.history_rounded,
            iconColor: _emeraldLight,
            title: 'Recent Shifts',
            trailing: _recentShiftsTrailing(),
            onTap: widget.onViewHistory,
          ),
          const Divider(height: 1, thickness: 1, color: _border, indent: 52),
          _buildNavRow(
            key: const Key('mobile_reports_button'),
            icon: Icons.assessment_outlined,
            iconColor: _textSecondary,
            title: 'Reports',
            onTap: widget.onOpenReports,
          ),
        ],
      ),
    );
  }

  Widget _buildNavRow({
    required Key key,
    required IconData icon,
    required Color iconColor,
    required String title,
    String? trailing,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _textPrimary,
                  ),
                ),
              ),
              if (trailing != null) ...[
                Text(
                  trailing,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: _textMuted,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              const Icon(Icons.chevron_right_rounded, size: 20, color: _textDim),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionDock(WorkStatus status, bool isClockedIn) {
    final showUndo = status.latestEvent != null &&
        status.latestEvent!.isWithinGracePeriod(now: DateTime.now());

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showUndo) ...[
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
                foregroundColor: _amberLight,
                side: BorderSide(color: _amber.withValues(alpha: 0.45)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: widget.isLoading
                  ? null
                  : () => widget.onUndo(status.latestEvent!),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: ClockActionButton(
                isClockIn: true,
                isLoading: widget.isLoading && !isClockedIn,
                isEnabled: !widget.isLoading && !isClockedIn,
                padding: const EdgeInsets.symmetric(vertical: 16),
                onAction: widget.onClockIn,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ClockActionButton(
                isClockIn: false,
                isLoading: widget.isLoading && isClockedIn,
                isEnabled: !widget.isLoading && isClockedIn,
                padding: const EdgeInsets.symmetric(vertical: 16),
                onAction: ({
                  int? offsetMinutes,
                  Duration? plannedDuration,
                  String location = 'remote',
                }) =>
                    widget.onClockOut(offsetMinutes: offsetMinutes),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LiveStatusFooter(
          isClockedIn: isClockedIn,
          activeLocationLabel: status.activeLocationLabel,
          paceStatus: status.paceStatus,
          serverTime: status.serverTime,
          enableAnimation: widget.enableAnimations,
        ),
      ],
    );
  }
}
