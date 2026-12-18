import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import 'live_update_models.dart';
import 'live_update_service_stub.dart'
    if (dart.library.io) 'live_update_service_android.dart';

abstract class LiveUpdateService {
  bool get isSupportedPlatform;

  Future<void> initialize({
    void Function(String actionId)? onForegroundAction,
    void Function(String route)? onTap,
  });

  Future<void> syncStatus(WorkStatus status);

  Future<void> endActiveShift();

  Future<LiveUpdatePromotionState> getPromotionState();

  Future<bool> isPromoted();

  Future<bool> openSettings();

  Future<bool> openFloatingCard({WorkStatus? status});

  void dispose();
}

class NoOpLiveUpdateService implements LiveUpdateService {
  const NoOpLiveUpdateService();

  @override
  bool get isSupportedPlatform => false;

  @override
  Future<void> initialize({
    void Function(String actionId)? onForegroundAction,
    void Function(String route)? onTap,
  }) async {}

  @override
  Future<void> syncStatus(WorkStatus status) async {}

  @override
  Future<void> endActiveShift() async {}

  @override
  Future<LiveUpdatePromotionState> getPromotionState() async =>
      const LiveUpdatePromotionState.unsupported();

  @override
  Future<bool> isPromoted() async => false;

  @override
  Future<bool> openSettings() async => false;

  @override
  Future<bool> openFloatingCard({WorkStatus? status}) async => false;

  @override
  void dispose() {}
}

/// Registers the background action handler for Android Live Update buttons.
/// No-op on Web and non-Android platforms.
Future<void> registerLiveUpdateBackgroundHandler() =>
    registerPlatformLiveUpdateBackgroundHandler();

final liveUpdateServiceProvider = Provider<LiveUpdateService>((ref) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    final service = createPlatformLiveUpdateService();
    ref.onDispose(service.dispose);
    return service;
  }
  return const NoOpLiveUpdateService();
});
