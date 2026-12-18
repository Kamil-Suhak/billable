import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../api/models.dart';
import '../history/recent_shifts_sheet.dart';
import '../history/shifts_notifier.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_dialog.dart';
import '../settings/settings_notifier.dart';
import '../../services/platform/platform_services.dart';
import 'clock_notifier.dart';
import 'widgets/current_shift_timer_card.dart';
import 'widgets/cyber_orbit_badge.dart';
import 'widgets/clock_action_button.dart';
import 'widgets/shift_target_dialog.dart';
import '../history/recent_shifts_view.dart';
import 'widgets/current_tracker_card.dart';
import 'widgets/live_status_footer.dart';

class ClockScreen extends ConsumerStatefulWidget {
  final bool enableAnimations;

  const ClockScreen({
    super.key,
    this.enableAnimations = true,
  });

  @override
  ConsumerState<ClockScreen> createState() => _ClockScreenState();
}

class _ClockScreenState extends ConsumerState<ClockScreen>
    with WidgetsBindingObserver {
  Timer? _gracePeriodTicker;
  Timer? _liveSyncTimer;
  bool _isUpdatingTarget = false;
  bool _isRefreshingTargetReached = false;
  bool _isDesktopShiftsExpanded = false;
  String? _lastReminderSignature;
  String? _lastLiveUpdateSignature;
  Future<void> _reminderSyncQueue = Future<void>.value();

  Future<void> _enqueueReminderOp(Future<void> Function() op) {
    final next = _reminderSyncQueue.then((_) => op());
    _reminderSyncQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _configureLiveSyncTimer();
    _initLiveUpdates();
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
    }
  }

  void _handleLiveUpdateAction(String actionId) {
    if (!mounted) return;
    switch (actionId) {
      case liveUpdateActionAdd30m:
        unawaited(_applyTargetUpdate(deltaMinutes: 30));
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

  void _configureLiveSyncTimer() {
    _liveSyncTimer?.cancel();
    _liveSyncTimer = null;
    if (widget.enableAnimations) {
      _liveSyncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
        if (!mounted) return;
        unawaited(ref.read(currentStatusProvider.notifier).syncLiveStatus());
      });
    }
  }

  @override
  void didUpdateWidget(covariant ClockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enableAnimations != oldWidget.enableAnimations) {
      _configureLiveSyncTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gracePeriodTicker?.cancel();
    _liveSyncTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(currentStatusProvider.notifier).refreshStatus();
    }
  }

  void _syncGracePeriodTicker(WorkStatus? status) {
    final hasGraceEvent = status?.latestEvent?.isWithinGracePeriod() ?? false;
    if (hasGraceEvent) {
      if (_gracePeriodTicker == null || !_gracePeriodTicker!.isActive) {
        _gracePeriodTicker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          final stillWithin = ref.read(currentStatusProvider).value?.latestEvent?.isWithinGracePeriod() ?? false;
          setState(() {});
          if (!stillWithin) {
            _gracePeriodTicker?.cancel();
            _gracePeriodTicker = null;
          }
        });
      }
    } else {
      _gracePeriodTicker?.cancel();
      _gracePeriodTicker = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusAsync = ref.watch(currentStatusProvider);
    final isLoading = statusAsync.isLoading;
    final isStaging =
        ref.watch(settingsProvider).value?.environment == 'staging';
    _syncGracePeriodTicker(statusAsync.value);

    ref.listen<AsyncValue<WorkStatus>>(currentStatusProvider, (previous, next) {
      if (next.hasError && !next.isLoading) {
        final error = next.error;
        final message = (error is ApiException)
            ? '${error.message} (${error.code})'
            : error.toString();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else if (next.hasValue && !next.isLoading) {
        _syncReminderIfNeeded(next.value!);
        _syncLiveUpdateIfNeeded(next.value!);
      }
    });

    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final status = ref.read(currentStatusProvider).value;
      if (next.hasValue && status != null) {
        _syncReminderIfNeeded(status);
      }
    });

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.assessment_outlined),
          tooltip: 'Reports',
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ReportsScreen()),
            );
          },
        ),
        title: isStaging
            ? const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Billable',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'STAGING',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFBBF24),
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              )
            : const Text(
                'Billable',
                overflow: TextOverflow.ellipsis,
              ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Status',
            onPressed: isLoading
                ? null
                : () =>
                    ref.read(currentStatusProvider.notifier).refreshStatus(),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Server Settings',
            onPressed: () => SettingsDialog.show(context),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () =>
            ref.read(currentStatusProvider.notifier).refreshStatus(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isDesktop = constraints.maxWidth >= 900;
            final showContent = statusAsync.hasValue;

            if (isDesktop) {
              return showContent
                  ? _buildDesktopLayout(
                      context, statusAsync.value!, isLoading)
                  : statusAsync.when(
                      data: (status) => _buildDesktopLayout(
                          context, status, isLoading),
                      loading: () => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      error: (err, stack) =>
                          _buildErrorContent(context, err, isLoading),
                    );
            }

            return SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24.0, vertical: 32.0),
                  child: showContent
                      ? _buildStatusContent(
                          context, statusAsync.value!, isLoading)
                      : statusAsync.when(
                          data: (status) =>
                              _buildStatusContent(context, status, isLoading),
                          loading: () => const Center(
                            child: CircularProgressIndicator(),
                          ),
                          error: (err, stack) =>
                              _buildErrorContent(context, err, isLoading),
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDesktopLayout(
      BuildContext context, WorkStatus status, bool isLoading) {
    final shiftsAsync = ref.watch(shiftsProvider);
    final shiftCount = shiftsAsync.value?.length;
    const activeEmerald = Color(0xFF10B981);

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight:
                  (constraints.maxHeight - 64.0).clamp(0.0, double.infinity),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CurrentTrackerCard(
                      status: status,
                      isLoading: isLoading,
                      enableAnimations: widget.enableAnimations,
                      isAdjustingTarget: _isUpdatingTarget,
                      onAdjustTargetDelta: (delta) =>
                          _applyTargetUpdate(deltaMinutes: delta),
                      onOpenCustomTarget: () => _openCustomTargetDialog(status),
                      onTargetReached: _handleTargetReached,
                      onClockIn: _handleClockIn,
                      onClockOut: _handleClockOut,
                      onUndo: (event) =>
                          _showUndoConfirmationDialog(context, event),
                      onViewHistory: () => RecentShiftsSheet.show(context),
                    ),
                    const SizedBox(height: 24),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFF334155),
                          width: 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              key: const Key('desktop_recent_shifts_toggle'),
                              borderRadius: BorderRadius.vertical(
                                top: const Radius.circular(16),
                                bottom: _isDesktopShiftsExpanded
                                    ? Radius.zero
                                    : const Radius.circular(16),
                              ),
                              onTap: () => setState(() {
                                _isDesktopShiftsExpanded =
                                    !_isDesktopShiftsExpanded;
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 16,
                                ),
                                child: SizedBox(
                                  height: 24,
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.history,
                                        color: activeEmerald,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 12),
                                      const Text(
                                        'Recent Shifts',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFF8FAFC),
                                        ),
                                      ),
                                      if (shiftCount != null) ...[
                                        const SizedBox(width: 12),
                                        Text(
                                          '$shiftCount ${shiftCount == 1 ? 'shift' : 'shifts'}',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF94A3B8),
                                          ),
                                        ),
                                      ],
                                      const Spacer(),
                                      if (_isDesktopShiftsExpanded)
                                        IconButton(
                                          icon: const Icon(Icons.refresh, size: 20),
                                          tooltip: 'Refresh History',
                                          color: const Color(0xFF94A3B8),
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 32,
                                            minHeight: 24,
                                          ),
                                          onPressed: () => ref
                                              .read(shiftsProvider.notifier)
                                              .refresh(),
                                        ),
                                      Icon(
                                        _isDesktopShiftsExpanded
                                            ? Icons.keyboard_arrow_up
                                            : Icons.keyboard_arrow_down,
                                        color: const Color(0xFF94A3B8),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (_isDesktopShiftsExpanded) ...[
                            const Divider(color: Color(0xFF334155), height: 1),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 420),
                              child: const RecentShiftsView(
                                showHeader: false,
                                showDragHandle: false,
                                shrinkWrap: false,
                                padding: EdgeInsets.all(16),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusContent(
      BuildContext context, WorkStatus status, bool isLoading) {
    final isClockedIn = status.state == WorkState.clockedIn;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        // Status Badge with Animated Cyber Orbiting Beacon
        Center(
          child: CyberOrbitBadge(
            isClockedIn: isClockedIn,
            enableAnimation: widget.enableAnimations,
          ),
        ),
        const SizedBox(height: 24),

        // Central Current Shift Timer Card (Stationary Anchor)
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
          enablePeriodicTimer: widget.enableAnimations,
          isAdjustingTarget: _isUpdatingTarget,
          onAdjustTargetDelta: (delta) =>
              _applyTargetUpdate(deltaMinutes: delta),
          onOpenCustomTarget: () => _openCustomTargetDialog(status),
          onTargetReached: _handleTargetReached,
          onViewHistory: () => RecentShiftsSheet.show(context),
        ),
        const SizedBox(height: 32),

        // Action Buttons
        Row(
          children: [
            Expanded(
              child: ClockActionButton(
                isClockIn: true,
                isLoading: isLoading && !isClockedIn,
                isEnabled: !isLoading && !isClockedIn,
                padding: const EdgeInsets.symmetric(vertical: 16),
                onAction: _handleClockIn,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ClockActionButton(
                isClockIn: false,
                isLoading: isLoading && isClockedIn,
                isEnabled: !isLoading && isClockedIn,
                padding: const EdgeInsets.symmetric(vertical: 16),
                onAction: ({
                  int? offsetMinutes,
                  Duration? plannedDuration,
                  String location = 'remote',
                }) =>
                    _handleClockOut(offsetMinutes: offsetMinutes),
              ),
            ),
          ],
        ),

        // Undo recent event button (shown only within 5-min grace window)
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
              onPressed: isLoading
                  ? null
                  : () => _showUndoConfirmationDialog(
                        context,
                        status.latestEvent!,
                      ),
            ),
          ),
        ],

        const SizedBox(height: 24),

        // Live telemetry footer
        LiveStatusFooter(
          isClockedIn: isClockedIn,
          activeLocationLabel: status.activeLocationLabel,
          paceStatus: status.paceStatus,
          serverTime: status.serverTime,
          enableAnimation: widget.enableAnimations,
        ),
      ],
    ),
  ),
);
  }

  void _triggerHapticIfEnabled() {
    final haptics =
        ref.read(settingsProvider).value?.vibrationsEnabled ?? true;
    if (haptics) {
      ref.read(hapticServiceProvider).vibrate();
    }
  }

  Future<void> _handleClockIn({
    int? offsetMinutes,
    Duration? plannedDuration,
    String location = 'remote',
  }) async {
    _triggerHapticIfEnabled();
    await ref.read(currentStatusProvider.notifier).clockIn(
          offsetMinutes: offsetMinutes,
          location: location,
          targetMinutes: plannedDuration?.inMinutes,
        );
  }

  Future<void> _handleClockOut({int? offsetMinutes}) async {
    _triggerHapticIfEnabled();
    _lastReminderSignature = null;
    _lastLiveUpdateSignature = null;
    await _enqueueReminderOp(
      () async {
        final notifications = ref.read(notificationServiceProvider);
        await notifications.cancelShiftReminder();
        await notifications.cancelTargetNotification();
      },
    );
    await ref.read(currentStatusProvider.notifier).clockOut(
          offsetMinutes: offsetMinutes,
        );
    final statusAsync = ref.read(currentStatusProvider);
    if (!statusAsync.hasError) {
      unawaited(ref.read(liveUpdateServiceProvider).endActiveShift());
      ref.read(shiftsProvider.notifier).refresh();
    }
  }

  Future<void> _applyTargetUpdate({
    int? deltaMinutes,
    int? targetMinutes,
    bool clearTarget = false,
  }) async {
    if (!mounted || _isUpdatingTarget) return;
    _triggerHapticIfEnabled();
    setState(() => _isUpdatingTarget = true);
    try {
      await ref.read(currentStatusProvider.notifier).updateShiftTarget(
            deltaMinutes: deltaMinutes,
            targetMinutes: targetMinutes,
            clearTarget: clearTarget,
          );
    } catch (e) {
      if (e is ApiException &&
          (e.statusCode == 409 ||
              e.code == 'NOT_CLOCKED_IN' ||
              e.code == 'STATE_CONFLICT')) {
        unawaited(ref.read(currentStatusProvider.notifier).refreshStatus());
      }
      if (mounted) {
        final message = (e is ApiException)
            ? '${e.message} (${e.code})'
            : 'Failed to update target: $e';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdatingTarget = false);
      }
    }
  }

  Future<void> _openCustomTargetDialog(WorkStatus status) async {
    if (status.activeSince == null) return;
    final result = await ShiftTargetDialog.show(
      context,
      activeSince: status.activeSince!,
      currentTargetUtc: status.targetClockOutUtc,
    );
    if (result == null || !mounted) return;
    await _applyTargetUpdate(
      targetMinutes: result.targetMinutes,
      clearTarget: result.clearTarget,
    );
  }

  Future<void> _handleTargetReached() async {
    if (!mounted || _isRefreshingTargetReached) return;
    _isRefreshingTargetReached = true;
    try {
      await ref.read(currentStatusProvider.notifier).refreshStatus();
    } finally {
      _isRefreshingTargetReached = false;
    }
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

  Future<void> _showUndoConfirmationDialog(
    BuildContext context,
    LatestEventSummary event,
  ) async {
    final eventTypeLabel =
        event.eventType == 'clock_in' ? 'Clock In' : 'Clock Out';
    final timeStr =
        DateFormat('HH:mm').format(event.occurredAtUtc.toLocal());

    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF334155), width: 1.2),
        ),
        title: const Row(
          children: [
            Icon(Icons.undo, color: Color(0xFFFBBF24)),
            SizedBox(width: 8),
            Text('Revert Action'),
          ],
        ),
        content: Text(
          'Revert $eventTypeLabel recorded at $timeStr?',
          style: const TextStyle(color: Color(0xFFE2E8F0)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: Colors.black,
              textStyle: const TextStyle(fontWeight: FontWeight.w700),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm Undo'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      _triggerHapticIfEnabled();
      try {
        await ref.read(currentStatusProvider.notifier).undo(event.id);
        final statusAfterUndo = ref.read(currentStatusProvider);
        if (statusAfterUndo.hasError) {
          return;
        }
        _lastReminderSignature = null;
        if (statusAfterUndo.value != null) {
          _syncReminderIfNeeded(statusAfterUndo.value!);
        } else {
          await _enqueueReminderOp(
            () => ref.read(notificationServiceProvider).cancelShiftReminder(),
          );
        }
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Reverted $eventTypeLabel'),
              backgroundColor: const Color(0xFF0F766E),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Undo failed: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  Widget _buildErrorContent(
      BuildContext context, Object error, bool isLoading) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 64, color: Colors.amber),
            const SizedBox(height: 16),
            Text(
              'Connection or Server Error',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              error.toString(),
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: const Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: isLoading
                      ? null
                      : () =>
                          ref.read(currentStatusProvider.notifier).refreshStatus(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.black,
                    textStyle: const TextStyle(fontWeight: FontWeight.w700),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => SettingsDialog.show(context),
                  icon: const Icon(Icons.settings),
                  label: const Text('Configure Server'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF38BDF8),
                    side: const BorderSide(color: Color(0xFF38BDF8)),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
