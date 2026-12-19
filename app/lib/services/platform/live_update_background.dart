import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:live_updates/live_updates.dart';
import 'package:uuid/uuid.dart';
import '../../api/api_client.dart';
import '../../config/app_config.dart';
import 'live_update_models.dart';
import 'live_update_service_android.dart';

const Duration _backgroundApiTimeout = Duration(seconds: 7);

Future<({String baseUrl, String token})?> _loadActiveCredentials(
  FlutterSecureStorage storage,
) async {
  final env = (await storage.read(key: AppConfig.environmentKey))?.trim();
  if (env == 'demo') return null;
  final isStaging = env == 'staging';

  if (isStaging) {
    final stagingToken =
        (await storage.read(key: AppConfig.stagingTokenKey))?.trim() ?? '';
    final fallbackToken =
        (await storage.read(key: AppConfig.deviceTokenKey))?.trim() ?? '';
    final token = stagingToken.isNotEmpty ? stagingToken : fallbackToken;
    if (token.isEmpty) return null;
    return (baseUrl: AppConfig.stagingApiBaseUrl, token: token);
  }

  final prodUrl =
      (await storage.read(key: AppConfig.prodApiBaseUrlKey))?.trim() ?? '';
  final legacyUrl =
      (await storage.read(key: AppConfig.apiBaseUrlKey))?.trim() ?? '';
  final baseUrl = prodUrl.isNotEmpty
      ? prodUrl
      : (legacyUrl.isNotEmpty ? legacyUrl : AppConfig.defaultApiBaseUrl);

  final prodToken =
      (await storage.read(key: AppConfig.prodDeviceTokenKey))?.trim() ?? '';
  final legacyToken =
      (await storage.read(key: AppConfig.deviceTokenKey))?.trim() ?? '';
  final token = prodToken.isNotEmpty ? prodToken : legacyToken;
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
/// Flutter engine when the user taps a non-`opensApp` Live Update button
/// (`+30m` or `Clock out`) while the app is closed or backgrounded.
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
      case liveUpdateActionAdd30m:
        final updated = await apiClient.updateShiftTarget(deltaMinutes: 30);
        if (updated.isClockedIn) {
          await LiveUpdates.startOrUpdate(
            billableShiftLiveUpdateKey,
            buildBillableLiveUpdateContent(updated),
          );
        } else {
          await LiveUpdates.endAll();
          await _syncWidgetStatus(isClockedIn: false);
        }
        return;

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
