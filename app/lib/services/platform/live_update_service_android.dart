import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:live_updates/live_updates.dart';
import '../../api/models.dart';
import '../../config/app_config.dart';
import 'live_update_background.dart';
import 'live_update_models.dart';
import 'live_update_service.dart';

/// Builds the real `live_updates` 0.7.6 [LiveUpdateContent] payload for an
/// active Billable shift:
/// - Android 17 (API 37+): promoted `MetricStyle` card with `Left`/`Elapsed`,
///   `Ends`, and `Mode` columns, auto-ticking status bar chip (`shortCriticalText`
///   left null so the OS chronometer/TimeDifference ticks with zero polling),
///   and 3 actions (`+30m`, `Details`, `Clock out`).
/// - Android 16 (API 36) and older: ongoing notification with `ProgressStyle` /
///   progress bar, auto-ticking chronometer, and same quick actions.
/// - Sets `maxDuration: null` and `removeAtCountdownEnd: false` so 8h+ extended
///   shifts are never prematurely dismissed by the 8-hour default timeout.
LiveUpdateContent buildBillableLiveUpdateContent(
  WorkStatus status, {
  DateTime? now,
}) {
  final view = LiveShiftViewData.fromWorkStatus(status, now: now);

  final primaryMetric = view.isCountdown
      ? LiveUpdateMetric.timer(
          'Left',
          view.countdownEnd!,
          semanticStyle: LiveUpdateSemanticStyle.safe,
        )
      : LiveUpdateMetric.stopwatch(
          'Elapsed',
          view.stopwatchStart,
          semanticStyle: view.isOvertime
              ? LiveUpdateSemanticStyle.caution
              : LiveUpdateSemanticStyle.info,
        );

  final timer = view.isCountdown
      ? LiveUpdateTimer.countdown(view.countdownEnd!)
      : LiveUpdateTimer.stopwatch(view.stopwatchStart);

  return LiveUpdateContent(
    title: view.title,
    body: view.body,
    caption: view.caption,
    progress: view.progress,
    route: liveUpdateFloatingCardRoute,
    timer: timer,
    metrics: [
      primaryMetric,
      LiveUpdateMetric.text('Ends', view.endsLabel),
      LiveUpdateMetric.text('Mode', view.modeLabel),
    ],
    criticalMetric: 0,
    actions: const [
      LiveUpdateAction(
        id: liveUpdateActionAdd30m,
        title: '+30m',
        opensApp: false,
      ),
      LiveUpdateAction(
        id: liveUpdateActionDetails,
        title: 'Details',
        opensApp: true,
      ),
      LiveUpdateAction(
        id: liveUpdateActionClockOut,
        title: 'Clock out',
        opensApp: false,
        requiresUnlock: true,
      ),
    ],
    publicContent: const LiveUpdatePublicContent(
      title: 'Billable',
      body: 'Active shift',
      keepProgress: true,
      keepTimer: true,
    ),
    android: const AndroidLiveUpdateOptions(
      channelId: liveUpdateChannelId,
      channelName: liveUpdateChannelName,
      smallIcon: LiveUpdateIcon.native('ic_stat_billable'),
      shortCriticalText: null,
      color: Color(0xFF10B981),
      mode: AndroidLiveUpdateMode.liveUpdate,
      maxDuration: null,
      removeAtCountdownEnd: false,
      lockScreenVisibility: AndroidLockScreenVisibility.private,
    ),
  );
}

class AndroidLiveUpdateService implements LiveUpdateService {
  static const MethodChannel _widgetChannel =
      MethodChannel(AppConfig.widgetSyncChannel);

  StreamSubscription<LiveUpdateActionEvent>? _actionSub;
  StreamSubscription<String>? _tapSub;

  @override
  bool get isSupportedPlatform => !kIsWeb && Platform.isAndroid;

  @override
  Future<void> initialize({
    void Function(String actionId)? onForegroundAction,
    void Function(String route)? onTap,
  }) async {
    if (!isSupportedPlatform) return;

    await _actionSub?.cancel();
    await _tapSub?.cancel();

    if (onForegroundAction != null) {
      _actionSub = LiveUpdates.onAction.listen((event) {
        onForegroundAction(event.actionId);
      });
    }
    if (onTap != null) {
      _tapSub = LiveUpdates.onTap.listen((route) {
        onTap(route);
      });
    }
  }

  @override
  Future<void> syncStatus(WorkStatus status) async {
    if (!isSupportedPlatform) return;
    try {
      if (status.isClockedIn) {
        final supported = await LiveUpdates.isSupported();
        if (!supported) return;
        final content = buildBillableLiveUpdateContent(status);
        await LiveUpdates.startOrUpdate(billableShiftLiveUpdateKey, content);
      } else {
        await endActiveShift();
      }
    } on LiveUpdateException catch (e) {
      debugPrint('LiveUpdate sync skipped (${e.reason.name}): ${e.message}');
    } catch (e) {
      debugPrint('LiveUpdate sync error: $e');
    }
  }

  @override
  Future<void> endActiveShift() async {
    if (!isSupportedPlatform) return;
    try {
      await LiveUpdates.endAll();
    } catch (e) {
      debugPrint('LiveUpdate end error: $e');
    }
  }

  @override
  Future<LiveUpdatePromotionState> getPromotionState() async {
    if (!isSupportedPlatform) {
      return const LiveUpdatePromotionState.unsupported();
    }
    try {
      final supported = await LiveUpdates.isSupported();
      final canPromote = await LiveUpdates.canPostPromotedNotifications();
      final active = await LiveUpdates.find(billableShiftLiveUpdateKey);
      final promoted = active != null ? await active.isPromoted() : false;
      return LiveUpdatePromotionState(
        isSupported: supported,
        canPostPromoted: canPromote,
        isPromoted: promoted,
        hasActiveUpdate: active != null,
      );
    } catch (e) {
      debugPrint('LiveUpdate promotion check error: $e');
      return const LiveUpdatePromotionState.unsupported();
    }
  }

  @override
  Future<bool> isPromoted() async {
    final state = await getPromotionState();
    return state.effectivePromoted;
  }

  @override
  Future<bool> openSettings() async {
    if (!isSupportedPlatform) return false;
    try {
      return await LiveUpdates.openSettings();
    } catch (e) {
      debugPrint('LiveUpdate openSettings error: $e');
      return false;
    }
  }

  @override
  Future<bool> openFloatingCard({WorkStatus? status}) async {
    if (!isSupportedPlatform) return false;
    try {
      final result = await _widgetChannel.invokeMethod<bool>(
        'openFloatingCard',
        buildFloatingCardSnapshotArgs(status),
      );
      return result ?? false;
    } catch (e) {
      debugPrint('openFloatingCard error: $e');
      return false;
    }
  }

  @override
  void dispose() {
    unawaited(_actionSub?.cancel());
    unawaited(_tapSub?.cancel());
    _actionSub = null;
    _tapSub = null;
  }
}

LiveUpdateService createPlatformLiveUpdateService() =>
    AndroidLiveUpdateService();

Future<void> registerPlatformLiveUpdateBackgroundHandler() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await LiveUpdates.setBackgroundActionHandler(
      billableLiveUpdateBackgroundHandler,
    );
  } catch (e) {
    debugPrint('Failed to register live_updates background handler: $e');
  }
}
