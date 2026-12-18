import 'live_update_service.dart';

LiveUpdateService createPlatformLiveUpdateService() =>
    const NoOpLiveUpdateService();

Future<void> registerPlatformLiveUpdateBackgroundHandler() async {}
