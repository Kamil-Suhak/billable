import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:live_updates/live_updates.dart';
import 'package:uuid/uuid.dart';
import '../../api/api_client.dart';
import '../../config/app_config.dart';
import 'live_update_models.dart';

const Duration _backgroundApiTimeout = Duration(seconds: 7);

Future<({String baseUrl, String token})?> _loadActiveCredentials(
  FlutterSecureStorage storage,
) async {
  final env = (await storage.read(key: AppConfig.environmentKey))?.trim();
  if (env == 'demo') return null;

  final storedUrl =
      (await storage.read(key: AppConfig.prodApiBaseUrlKey))?.trim() ?? '';
  final baseUrl = storedUrl.isNotEmpty ? storedUrl : AppConfig.defaultApiBaseUrl;

  final token =
      (await storage.read(key: AppConfig.prodDeviceTokenKey))?.trim() ?? '';
  if (token.isEmpty) return null;
  return (baseUrl: baseUrl, token: token);
}

Future<void> _syncWidgetStatus({required bool isClockedIn}) async {
  try {
    await const MethodChannel(AppConfig.widgetSyncChannel).invokeMethod<bool>(
      'syncWidgetStatus',
      {'isClockedIn': isClockedIn},
    );
  } catch (e) {
    debugPrint('billable live_updates bg widget sync error: $e');
  }
}

/// Top-level background action handler invoked by `live_updates` in a headless
/// Flutter engine when the user taps `Clock out` while the app is closed or backgrounded.
@pragma('vm:entry-point')
Future<void> billableLiveUpdateBackgroundHandler(
  LiveUpdateActionEvent event,
) async {
  try {
    const storage = FlutterSecureStorage();
    final creds = await _loadActiveCredentials(storage);
    if (creds == null) {
      debugPrint('billable live_updates bg: missing credentials');
      return;
    }

    final apiClient = ApiClient(
      baseUrl: creds.baseUrl,
      token: creds.token,
      requestTimeout: _backgroundApiTimeout,
    );

    switch (event.actionId) {
      case liveUpdateActionClockOut:
        await apiClient.clockOut(
          requestId: const Uuid().v4(),
          source: 'android_widget',
        );
        await LiveUpdates.endAll();
        await _syncWidgetStatus(isClockedIn: false);
        return;

      default:
        debugPrint(
          'billable live_updates bg: unhandled action ${event.actionId}',
        );
    }
  } catch (e) {
    debugPrint('billable live_updates bg error (${event.actionId}): $e');
  }
}
