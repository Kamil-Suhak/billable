import 'package:billable/services/platform/platform_services.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.billable.app/widget_sync');
  final List<MethodCall> log = [];

  setUp(() {
    log.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
      log.add(methodCall);
      switch (methodCall.method) {
        case 'syncWidgetStatus':
          return true;
        case 'syncWidgetCredentials':
          return true;
        case 'getWidgetCredentials':
          return {
            'baseUrl': 'https://example.com',
            'deviceToken': 'test-token',
            'vibrationsEnabled': 'true',
          };
        case 'vibrate':
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('AndroidWidgetSyncService & Haptics Tests', () {
    test('syncWidgetStatus invokes native channel with status payload', () async {
      const service = AndroidWidgetSyncService();
      final success = await service.syncWidgetStatus(
        isClockedIn: true,
        syncTime: '12:30',
      );

      expect(success, isTrue);
      expect(log, hasLength(1));
      expect(log.first.method, equals('syncWidgetStatus'));
      expect(log.first.arguments, equals({
        'isClockedIn': true,
        'syncTime': '12:30',
      }));
    });

    test('syncWidgetStatus returns false if method call throws', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
        throw PlatformException(code: 'ERROR', message: 'Failed');
      });

      const service = AndroidWidgetSyncService();
      final success = await service.syncWidgetStatus(isClockedIn: false);
      expect(success, isFalse);
    });

    test('syncCredentials invokes native channel with credentials', () async {
      const service = AndroidWidgetSyncService();
      final success = await service.syncCredentials(
        baseUrl: 'https://example.com',
        deviceToken: 'tok-123',
        vibrationsEnabled: false,
      );

      expect(success, isTrue);
      expect(log, hasLength(1));
      expect(log.first.method, equals('syncWidgetCredentials'));
      expect(log.first.arguments, equals({
        'baseUrl': 'https://example.com',
        'deviceToken': 'tok-123',
        'vibrationsEnabled': false,
      }));
    });

    test('getWidgetCredentials returns map from native channel', () async {
      const service = AndroidWidgetSyncService();
      final creds = await service.getWidgetCredentials();

      expect(creds, isNotNull);
      expect(creds!['baseUrl'], 'https://example.com');
      expect(creds['deviceToken'], 'test-token');
      expect(creds['vibrationsEnabled'], 'true');
    });

    test('vibrate invokes native vibration channel without error', () async {
      const service = AndroidWidgetSyncService();
      await service.vibrate();

      expect(log, hasLength(1));
      expect(log.first.method, equals('vibrate'));
    });
  });
}
