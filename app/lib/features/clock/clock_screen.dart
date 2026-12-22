import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import '../../core/formatters.dart';
import '../../services/platform/platform_services.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import '../../widgets/cobalt_progress_bar.dart';
import '../../widgets/cobalt_segmented.dart';
import '../../widgets/cobalt_toast.dart';
import '../reports/forecast_provider.dart';
import '../settings/settings_notifier.dart';
import 'clock_notifier.dart';
import 'sheets/switch_location_sheet.dart';
import 'sheets/target_picker_sheet.dart';
import 'target_snap.dart';

/// Primary Clock tab mirroring the Cobalt mockup 1:1.
class ClockScreen extends ConsumerStatefulWidget {
  const ClockScreen({super.key});

  @override
  ConsumerState<ClockScreen> createState() => _ClockScreenState();
}

class _ClockScreenState extends ConsumerState<ClockScreen> {
  Timer? _ticker;
  String _selectedLoc = 'remote';
  int _selectedTargetMins = 450;
  String? _lastLiveUpdateSignature;
  String? _lastReminderSignature;
  Future<void> _reminderSyncQueue = Future<void>.value();

  Future<void> _enqueueReminderOp(Future<void> Function() op) {
    final next = _reminderSyncQueue.then((_) => op());
    _reminderSyncQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _initLiveUpdates();
    Future.microtask(() {
      if (!mounted) return;
      final planner = ref.read(forecastPlannerProvider);
      if (planner.forecast == null && !planner.isLoading) {
        ref
            .read(forecastPlannerProvider.notifier)
            .loadMonth(CobaltFormat.monthKey(DateTime.now()));
      }
    });
  }

  void _initLiveUpdates() {
    final liveUpdates = ref.read(liveUpdateServiceProvider);
    unawaited(
      liveUpdates.initialize(
        onForegroundAction: _handleLiveUpdateAction,
        onTap: _handleLiveUpdateTap,
      ),
    );
    final initialStatus = ref.read(currentStatusProvider).value;
    if (initialStatus != null) {
      _syncLiveUpdateIfNeeded(initialStatus);
      _syncReminderIfNeeded(initialStatus);
    }
  }

  void _handleLiveUpdateAction(String actionId) {
    if (!mounted) return;
    switch (actionId) {
      case liveUpdateActionAdd30m:
        final currentStatus = ref.read(currentStatusProvider).value;
        if (currentStatus != null) {
          unawaited(_adjustTarget(currentStatus, 30));
        }
        break;
      case liveUpdateActionDetails:
        final currentStatus = ref.read(currentStatusProvider).value;
        unawaited(
          ref
              .read(liveUpdateServiceProvider)
              .openFloatingCard(status: currentStatus),
        );
        break;
      case liveUpdateActionClockOut:
        unawaited(_handleClockOut());
        break;
    }
  }

  void _handleLiveUpdateTap(String route) {
    if (!mounted) return;
    if (route == liveUpdateFloatingCardRoute) {
      final currentStatus = ref.read(currentStatusProvider).value;
      unawaited(
        ref
            .read(liveUpdateServiceProvider)
            .openFloatingCard(status: currentStatus),
      );
    }
  }

  void _syncLiveUpdateIfNeeded(WorkStatus status) {
    final quantizedProgress =
        status.targetProgress != null && status.targetProgress!.isFinite
            ? (status.targetProgress!.clamp(0.0, 1.0) * 20).round()
            : -1;
    final sig =
        '${status.isClockedIn}|${status.activeSince?.toUtc().toIso8601String()}|${status.targetClockOutUtc?.toUtc().toIso8601String()}|${status.activeLocationLabel}|$quantizedProgress|${status.paceStatus}';
    if (_lastLiveUpdateSignature == sig) return;
    _lastLiveUpdateSignature = sig;
    unawaited(ref.read(liveUpdateServiceProvider).syncStatus(status));
  }

  void _syncReminderIfNeeded(WorkStatus status) {
    final reminderMinutes =
        ref.read(settingsProvider).value?.shiftReminderMinutes ?? 0;
    final sig =
        '${status.isClockedIn}|${status.targetClockOutUtc?.toUtc().toIso8601String()}|$reminderMinutes';
    if (_lastReminderSignature == sig) return;
    _lastReminderSignature = sig;
    unawaited(
      _enqueueReminderOp(
        () => _applyShiftReminderSync(status, reminderMinutes, sig),
      ),
    );
  }

  Future<void> _applyShiftReminderSync(
    WorkStatus status,
    int reminderMinutes,
    String expectedSig,
  ) async {
    if (_lastReminderSignature != expectedSig) return;
    final notificationService = ref.read(notificationServiceProvider);
    await notificationService.cancelShiftReminder();
    await notificationService.cancelTargetNotification();
    if (_lastReminderSignature != expectedSig) return;

    final targetUtc = status.targetClockOutUtc;
    if (status.isClockedIn &&
        targetUtc != null &&
        targetUtc.toLocal().isAfter(DateTime.now())) {
      final targetLocal = targetUtc.toLocal();
      await notificationService.scheduleTargetNotification(
        targetEndTime: targetLocal,
        checkStatus: () => ref.read(apiClientProvider).getStatus(),
      );
      if (reminderMinutes > 0) {
        await notificationService.scheduleShiftReminder(
          targetEndTime: targetLocal,
          minutesBefore: reminderMinutes,
        );
      }
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _vibrate() async {
    try {
      await ref.read(hapticServiceProvider).vibrate();
    } catch (_) {}
  }

  Future<void> _adjustTarget(WorkStatus status, int delta) async {
    await _vibrate();
    final currentMins = status.targetDuration?.inMinutes ?? 450;
    final nextMins = (currentMins + delta).clamp(30, 720);
    try {
      await ref
          .read(currentStatusProvider.notifier)
          .updateShiftTarget(targetMinutes: nextMins);
      if (mounted) {
        showCobaltToast(
          context,
          'Target updated: ${CobaltFormat.formatHoursMinutes(nextMins)}',
        );
      }
    } catch (e) {
      if (mounted) {
        showCobaltToast(
          context,
          'Failed to update target',
          dotColor: CobaltColors.danger,
        );
      }
    }
  }

  Future<void> _openTargetPicker(WorkStatus status) async {
    final startLocal = status.activeSince?.toLocal() ?? DateTime.now();
    final initialMins = status.targetDuration?.inMinutes ?? 450;
    await TargetPickerSheet.show(
      context,
      shiftStartLocal: startLocal,
      initialTargetMinutes: initialMins,
      onApplyTarget: (targetMinutes) async {
        await _vibrate();
        await ref
            .read(currentStatusProvider.notifier)
            .updateShiftTarget(targetMinutes: targetMinutes);
        if (mounted) {
          showCobaltToast(
            context,
            'Target set to ${CobaltFormat.formatHoursMinutes(targetMinutes)}',
            dotColor: CobaltColors.planned,
          );
        }
      },
    );
  }

  Future<void> _openSwitchSheet(WorkStatus status) async {
    final currentLoc = status.activeLocation ?? 'remote';
    final startLocal = status.activeSince?.toLocal() ?? DateTime.now();
    final targetMins = status.targetDuration?.inMinutes ?? 450;

    await SwitchLocationSheet.show(
      context,
      currentLocation: currentLoc,
      shiftStartLocal: startLocal,
      targetMinutes: targetMins,
      onConfirm: (newLoc, commuteMins) async {
        await _vibrate();
        await ref.read(currentStatusProvider.notifier).switchLocation(
              newLocation: newLoc,
              commuteMinutes: commuteMins,
            );
        if (mounted) {
          final label = CobaltFormat.locationLabel(newLoc);
          final breakTxt = commuteMins > 0 ? ' (${commuteMins}m break)' : '';
          showCobaltToast(
            context,
            'Switched to $label$breakTxt',
            dotColor:
                newLoc == 'in-office' ? CobaltColors.office : CobaltColors.remote,
          );
        }
      },
    );
  }

  Future<void> _handleClockIn() async {
    await _vibrate();
    await ref.read(currentStatusProvider.notifier).clockIn(
          location: _selectedLoc,
          targetMinutes: _selectedTargetMins,
        );
    if (mounted) {
      showCobaltToast(
        context,
        'Clocked in (${CobaltFormat.locationLabel(_selectedLoc)})',
        dotColor: _selectedLoc == 'in-office'
            ? CobaltColors.office
            : CobaltColors.remote,
      );
    }
  }

  Future<void> _handleClockOut() async {
    await _vibrate();
    await ref.read(currentStatusProvider.notifier).clockOut();
    if (mounted) {
      showCobaltToast(
        context,
        'Shift recorded & synced',
        dotColor: CobaltColors.danger,
      );
    }
  }

  Future<void> _handleUndo(LatestEventSummary latest) async {
    await _vibrate();
    await ref.read(currentStatusProvider.notifier).undo(latest.id);
    if (mounted) {
      showCobaltToast(
        context,
        'Clock-in undone',
        dotColor: CobaltColors.office,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<WorkStatus>>(currentStatusProvider, (_, next) {
      if (next.hasValue && !next.isLoading) {
        final s = next.value!;
        _syncLiveUpdateIfNeeded(s);
        _syncReminderIfNeeded(s);
      }
    });
    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (prev, next) {
      final prevMins = prev?.value?.shiftReminderMinutes;
      final nextMins = next.value?.shiftReminderMinutes;
      if (prevMins != nextMins) {
        final s = ref.read(currentStatusProvider).value;
        if (s != null) _syncReminderIfNeeded(s);
      }
    });

    final statusAsync = ref.watch(currentStatusProvider);
    final planner = ref.watch(forecastPlannerProvider);

    return statusAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: CobaltColors.planned),
      ),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: CobaltCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  color: CobaltColors.dangerSoft,
                  size: 28,
                ),
                const SizedBox(height: 10),
                const Text(
                  'Unable to reach server',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: CobaltColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '$err',
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: CobaltColors.textMuted,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () =>
                      ref.read(currentStatusProvider.notifier).refreshStatus(),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (status) {
        final now = DateTime.now();
        final isIn = status.isClockedIn;
        final isOffice = status.activeLocation == 'in-office';

        final elapsedSeconds = isIn
            ? (status.activeSince != null
                ? now
                    .difference(status.activeSince!.toLocal())
                    .inSeconds
                    .clamp(0, 86400 * 2)
                : (status.elapsedSeconds ?? 0))
            : 0;

        final targetMins = status.targetDuration?.inMinutes ?? 450;
        final elapsedMins = elapsedSeconds ~/ 60;
        final startLocal = status.activeSince?.toLocal() ?? now;
        final endLocal = status.targetClockOutUtc?.toLocal() ??
            startLocal.add(Duration(minutes: targetMins));
        final shiftPct =
            targetMins > 0 ? (elapsedMins / targetMins).clamp(0.0, 1.0) : 0.0;
        final isOvertime = isIn && elapsedMins > targetMins;

        final latest = status.latestEvent;
        final canUndo = isIn &&
            latest != null &&
            latest.eventType == 'clock_in' &&
            latest.isWithinGracePeriod(now: now);
        final undoSecsLeft = canUndo
            ? (300 - now.toUtc().difference(latest.createdAtUtc.toUtc()).inSeconds)
                .clamp(0, 300)
            : 0;

        return RefreshIndicator(
          color: CobaltColors.planned,
          backgroundColor: CobaltColors.surface,
          onRefresh: () async {
            await ref.read(currentStatusProvider.notifier).refreshStatus();
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            children: [
              _HeroClockCard(
                status: status,
                isIn: isIn,
                isOffice: isOffice,
                isOvertime: isOvertime,
                elapsedSeconds: elapsedSeconds,
                targetMinutes: targetMins,
                elapsedMinutes: elapsedMins,
                shiftProgress: shiftPct,
                startLocal: startLocal,
                endLocal: endLocal,
                selectedLoc: _selectedLoc,
                selectedTargetMins: _selectedTargetMins,
                onSelectLoc: (loc) => setState(() => _selectedLoc = loc),
                onSelectTarget: (mins) =>
                    setState(() => _selectedTargetMins = mins),
                onSwitchTap: () => _openSwitchSheet(status),
                onAdjustTarget: (delta) => _adjustTarget(status, delta),
                onOpenTargetPicker: () => _openTargetPicker(status),
                onSnapStandby: () {
                  final opts = computeClockSnapOptions(
                    shiftStartLocal: now,
                    nowLocal: now,
                  );
                  if (opts.isNotEmpty) {
                    setState(() => _selectedTargetMins = opts.first.targetMinutes);
                    showCobaltToast(
                      context,
                      'Snapped to ${CobaltFormat.formatHoursMinutes(opts.first.targetMinutes)}',
                      dotColor: CobaltColors.planned,
                    );
                  }
                },
              ),
              const SizedBox(height: 14),
              _MonthlyProgressCard(
                status: status,
                forecast: planner.forecast,
              ),
              const SizedBox(height: 18),
              if (isIn) ...[
                _PrimaryClockButton(
                  label: 'Clock Out',
                  backgroundColor: CobaltColors.danger,
                  foregroundColor: Colors.white,
                  isStop: true,
                  onPressed: _handleClockOut,
                ),
                if (canUndo && undoSecsLeft > 0) ...[
                  const SizedBox(height: 12),
                  Center(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(CobaltRadii.pill),
                      onTap: () => _handleUndo(latest),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: CobaltColors.office.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(CobaltRadii.pill),
                          border: Border.all(
                            color: CobaltColors.office.withValues(alpha: 0.30),
                          ),
                        ),
                        child: Text(
                          '↺ Undo Clock In · ${CobaltFormat.formatCountdown(undoSecsLeft)}',
                          style: CobaltText.mono(
                            size: 11,
                            weight: FontWeight.w500,
                            color: CobaltColors.officeSoft,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ] else
                _PrimaryClockButton(
                  label:
                      'Clock In · ${CobaltFormat.locationLabel(_selectedLoc)}',
                  backgroundColor: _selectedLoc == 'in-office'
                      ? CobaltColors.office
                      : CobaltColors.remote,
                  foregroundColor: CobaltColors.canvas,
                  isStop: false,
                  onPressed: _handleClockIn,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _HeroClockCard extends StatelessWidget {
  final WorkStatus status;
  final bool isIn;
  final bool isOffice;
  final bool isOvertime;
  final int elapsedSeconds;
  final int targetMinutes;
  final int elapsedMinutes;
  final double shiftProgress;
  final DateTime startLocal;
  final DateTime endLocal;
  final String selectedLoc;
  final int selectedTargetMins;
  final ValueChanged<String> onSelectLoc;
  final ValueChanged<int> onSelectTarget;
  final VoidCallback onSwitchTap;
  final ValueChanged<int> onAdjustTarget;
  final VoidCallback onOpenTargetPicker;
  final VoidCallback onSnapStandby;

  const _HeroClockCard({
    required this.status,
    required this.isIn,
    required this.isOffice,
    required this.isOvertime,
    required this.elapsedSeconds,
    required this.targetMinutes,
    required this.elapsedMinutes,
    required this.shiftProgress,
    required this.startLocal,
    required this.endLocal,
    required this.selectedLoc,
    required this.selectedTargetMins,
    required this.onSelectLoc,
    required this.onSelectTarget,
    required this.onSwitchTap,
    required this.onAdjustTarget,
    required this.onOpenTargetPicker,
    required this.onSnapStandby,
  });

  @override
  Widget build(BuildContext context) {
    final accent = isOffice ? CobaltColors.office : CobaltColors.remote;
    final hms = CobaltFormat.splitHMS(elapsedSeconds);
    final remainingText = isOvertime
        ? 'Overtime +${CobaltFormat.formatHoursMinutes(elapsedMinutes - targetMinutes)}'
        : '${CobaltFormat.formatHoursMinutes(targetMinutes - elapsedMinutes)} left';

    return CobaltCard(
      padding: const EdgeInsets.all(CobaltSpacing.hero),
      radius: CobaltRadii.hero,
      color: CobaltColors.surface.withValues(alpha: 0.54),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isIn
                        ? accent.withValues(alpha: 0.12)
                        : CobaltColors.elevated.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(CobaltRadii.pill),
                    border: Border.all(
                      color: isIn
                          ? accent.withValues(alpha: 0.30)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    isIn
                        ? 'ACTIVE · ${isOffice ? 'OFFICE' : 'REMOTE'}'
                        : 'STANDBY',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CobaltText.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      letterSpacing: 0.6,
                      color: isIn ? accent : CobaltColors.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (isIn)
                Flexible(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(CobaltRadii.sm),
                    onTap: onSwitchTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: CobaltColors.elevated.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(CobaltRadii.sm),
                        border: Border.all(color: CobaltColors.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.swap_horiz_rounded,
                            size: 14,
                            color: CobaltColors.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Switch → ${isOffice ? 'Remote' : 'Office'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: CobaltColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Text(
                  CobaltFormat.formatShortDayDate(DateTime.now()),
                  style: CobaltText.mono(
                    size: 11,
                    color: CobaltColors.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 22),

          // Live chronometer
          Text.rich(
            TextSpan(
              text: isIn ? '${hms.h}:${hms.m}' : '00:00',
              style: CobaltText.mono(
                size: 46,
                weight: FontWeight.w700,
                height: 1.0,
                letterSpacing: -1.5,
                color: isIn
                    ? CobaltColors.textPrimary
                    : const Color(0xFF52525B),
              ),
              children: [
                TextSpan(
                  text: isIn ? ':${hms.s}' : ':00',
                  style: CobaltText.mono(
                    size: 46,
                    weight: FontWeight.w500,
                    height: 1.0,
                    letterSpacing: -1.5,
                    color: isIn
                        ? CobaltColors.textDim
                        : const Color(0xFF3F3F46),
                  ),
                ),
              ],
            ),
          ),
          // Show start/target metadata only while clocked in (no "Ready to log" on Standby)
          if (isIn) ...[
            const SizedBox(height: 10),
            Text(
              'Started ${CobaltFormat.formatTime(startLocal)} · Target ${CobaltFormat.formatHoursMinutes(targetMinutes)}',
              style: CobaltText.mono(
                size: 11,
                color: CobaltColors.textSecondary.withValues(alpha: 0.8),
              ),
            ),
          ],
          const SizedBox(height: 20),

          if (isIn) ...[
            _ShiftProgressBar(
              progress: shiftProgress,
              fillColor: accent,
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  CobaltFormat.formatTime(startLocal),
                  style: CobaltText.mono(
                    size: 11,
                    color: CobaltColors.textMuted,
                  ),
                ),
                Text(
                  remainingText,
                  style: CobaltText.mono(
                    size: 11,
                    color: isOvertime
                        ? CobaltColors.officeSoft
                        : CobaltColors.textPrimary,
                  ),
                ),
                Text(
                  CobaltFormat.formatTime(endLocal),
                  style: CobaltText.mono(
                    size: 11,
                    color: CobaltColors.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _MiniActionButton(
                    label: '-15m',
                    onTap: () => onAdjustTarget(-15),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 2,
                  child: _MiniActionButton(
                    label: 'Ends ${CobaltFormat.formatTime(endLocal)}',
                    emphasis: true,
                    onTap: onOpenTargetPicker,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _MiniActionButton(
                    label: '+15m',
                    onTap: () => onAdjustTarget(15),
                  ),
                ),
              ],
            ),
          ] else ...[
            CobaltSegmented<String>(
              selected: selectedLoc,
              onChanged: onSelectLoc,
              backgroundColor: CobaltColors.elevated.withValues(alpha: 0.8),
              options: const [
                CobaltSegmentOption(
                  value: 'remote',
                  label: 'Remote',
                  activeColor: CobaltColors.remote,
                  activeTextColor: CobaltColors.remoteSoft,
                ),
                CobaltSegmentOption(
                  value: 'in-office',
                  label: 'Office',
                  activeColor: CobaltColors.office,
                  activeTextColor: CobaltColors.officeSoft,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final mins in [240, 360, 450, 480]) ...[
                  if (mins != 240) const SizedBox(width: 6),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(CobaltRadii.sm),
                      onTap: () => onSelectTarget(mins),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selectedTargetMins == mins
                              ? CobaltColors.textPrimary
                              : CobaltColors.elevated.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(CobaltRadii.sm),
                          border: Border.all(
                            color: selectedTargetMins == mins
                                ? Colors.transparent
                                : CobaltColors.hairline,
                          ),
                        ),
                        child: Text(
                          CobaltFormat.formatCompactHours(mins),
                          style: CobaltText.mono(
                            size: 11,
                            weight: FontWeight.w600,
                            color: selectedTargetMins == mins
                                ? CobaltColors.canvas
                                : CobaltColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: InkWell(
                borderRadius: BorderRadius.circular(CobaltRadii.sm),
                onTap: onSnapStandby,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: CobaltColors.planned.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(CobaltRadii.sm),
                    border: Border.all(
                      color: CobaltColors.planned.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Text(
                    '⚡ Nearest :00 / :30 (${CobaltFormat.formatHoursMinutes(selectedTargetMins)})',
                    style: CobaltText.mono(
                      size: 11,
                      weight: FontWeight.w500,
                      color: CobaltColors.plannedSoft,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ShiftProgressBar extends StatelessWidget {
  final double progress;
  final Color fillColor;

  const _ShiftProgressBar({
    required this.progress,
    required this.fillColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 8,
      decoration: BoxDecoration(
        color: CobaltColors.inset,
        borderRadius: BorderRadius.circular(CobaltRadii.pill),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CobaltRadii.pill),
        child: Stack(
          fit: StackFit.expand,
          children: [
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: progress.clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: BorderRadius.circular(CobaltRadii.pill),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: List.generate(
                7,
                (_) => Container(
                  width: 1,
                  color: Colors.black.withValues(alpha: 0.38),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniActionButton extends StatelessWidget {
  final String label;
  final bool emphasis;
  final VoidCallback onTap;

  const _MiniActionButton({
    required this.label,
    required this.onTap,
    this.emphasis = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(CobaltRadii.md),
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: CobaltColors.elevated.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(CobaltRadii.md),
          border: Border.all(
            color: emphasis
                ? CobaltColors.hairlineStrong
                : CobaltColors.hairline,
          ),
        ),
        child: Text(
          label,
          style: CobaltText.mono(
            size: 12,
            weight: emphasis ? FontWeight.w600 : FontWeight.w500,
            color: emphasis
                ? CobaltColors.textPrimary
                : CobaltColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _MonthlyProgressCard extends StatelessWidget {
  final WorkStatus status;
  final ForecastResponse? forecast;

  const _MonthlyProgressCard({
    required this.status,
    required this.forecast,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final monthTitle = CobaltFormat.formatShortMonthYear(now);
    final goalMins = forecast?.summary.goalMinutes ??
        (status.monthlyGoalHours * 60).round();
    final recordedMins = forecast?.summary.recordedMinutes ??
        (status.monthSeconds ~/ 60);
    final plannedMins = forecast?.summary.plannedMinutes ?? 0;

    final recPct =
        goalMins > 0 ? (recordedMins / goalMins).clamp(0.0, 1.0) : 0.0;
    final planPct =
        goalMins > 0 ? (plannedMins / goalMins).clamp(0.0, 1.0 - recPct) : 0.0;
    final monthElapsed = CobaltFormat.monthElapsedFraction(now);
    final monthElapsedPct = (monthElapsed * 100).round();

    String paceLabel = 'Behind Pace';
    Color paceColor = CobaltColors.officeSoft;
    if (recordedMins >= goalMins && goalMins > 0) {
      paceLabel = 'Goal Met';
      paceColor = CobaltColors.remoteSoft;
    } else if (recPct >= monthElapsed - 0.03) {
      paceLabel = 'On Track';
      paceColor = CobaltColors.remoteSoft;
    } else if (recordedMins + plannedMins >= goalMins && goalMins > 0) {
      paceLabel = 'Covered by Plan';
      paceColor = CobaltColors.planned;
    }

    final nextDay = forecast?.days.where((d) => d.minutes > 0).firstOrNull;
    final nextLabel = nextDay != null
        ? (() {
            final dt = CobaltFormat.parseDateKey(nextDay.date);
            final dayText =
                dt != null ? CobaltFormat.formatShortDayDate(dt) : nextDay.date;
            return '$dayText · ${CobaltFormat.formatHoursMinutes(nextDay.minutes)}';
          })()
        : (recordedMins >= goalMins ? 'Goal Met' : 'Not scheduled');

    return CobaltCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MONTHLY PROGRESS · ${monthTitle.toUpperCase()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CobaltText.eyebrow(),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          CobaltFormat.formatHoursMinutes(recordedMins),
                          style: CobaltText.mono(
                            size: 20,
                            weight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '/ ${CobaltFormat.formatCompactHours(goalMins)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.mono(
                              size: 12,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: Text(
                  paceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CobaltText.mono(
                    size: 11,
                    weight: FontWeight.w600,
                    color: paceColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CobaltProgressBar(
            completedFraction: recPct,
            plannedFraction: planPct,
            height: 12,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: CobaltColors.completedEnd,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '${CobaltFormat.formatCompactHours(recordedMins)} done',
                      style: CobaltText.mono(
                        size: 11,
                        color: CobaltColors.textSecondary,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        '·',
                        style: TextStyle(color: CobaltColors.textDim),
                      ),
                    ),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: CobaltColors.planned.withValues(alpha: 0.75),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${CobaltFormat.formatCompactHours(plannedMins)} planned',
                        overflow: TextOverflow.ellipsis,
                        style: CobaltText.mono(
                          size: 11,
                          color: CobaltColors.plannedSoft,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$monthElapsedPct% of month',
                style: CobaltText.mono(
                  size: 11,
                  color: CobaltColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.only(top: 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: CobaltColors.hairlineSubtle)),
            ),
            child: Text.rich(
              TextSpan(
                text: 'Next: ',
                style: const TextStyle(
                  fontSize: 11,
                  color: CobaltColors.textMuted,
                ),
                children: [
                  TextSpan(
                    text: nextLabel,
                    style: const TextStyle(
                      color: CobaltColors.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryClockButton extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final bool isStop;
  final VoidCallback onPressed;

  const _PrimaryClockButton({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.isStop,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: foregroundColor,
          elevation: 6,
          shadowColor: backgroundColor.withValues(alpha: 0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CobaltRadii.lg),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isStop)
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: foregroundColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              )
            else
              Icon(Icons.play_arrow_rounded, size: 20, color: foregroundColor),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: foregroundColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
