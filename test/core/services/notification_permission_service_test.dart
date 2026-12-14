import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/services/notification_permission_service.dart';

class _Messaging extends Mock implements FirebaseMessaging {}

class _Settings extends Mock implements NotificationSettings {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Messaging messaging;
  late NotificationPermissionService service;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    messaging = _Messaging();
    service = NotificationPermissionService(messaging: messaging);
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final (authorization, expected) in [
    (AuthorizationStatus.authorized, PermissionStatus.granted),
    (AuthorizationStatus.provisional, PermissionStatus.provisional),
    (AuthorizationStatus.notDetermined, PermissionStatus.denied),
    (AuthorizationStatus.denied, PermissionStatus.permanentlyDenied),
  ]) {
    test(
      'iOS reads the real $authorization state without requesting',
      () async {
        final settings = _Settings();
        when(() => settings.authorizationStatus).thenReturn(authorization);
        when(
          () => messaging.getNotificationSettings(),
        ).thenAnswer((_) async => settings);
        expect(await service.status(), expected);
        verify(() => messaging.getNotificationSettings()).called(1);
        verifyNoMoreInteractions(messaging);
      },
    );
  }

  test('iOS requests only normal alerts, badges and sounds', () async {
    final settings = _Settings();
    when(
      () => settings.authorizationStatus,
    ).thenReturn(AuthorizationStatus.authorized);
    when(
      () => messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      ),
    ).thenAnswer((_) async => settings);
    expect(await service.request(), PermissionStatus.granted);
    verify(
      () => messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      ),
    ).called(1);
  });

  test(
    'an iOS read failure is not converted into a denial and can recover',
    () async {
      when(
        () => messaging.getNotificationSettings(),
      ).thenThrow(PlatformException(code: 'unavailable'));
      await expectLater(service.status(), throwsA(isA<PlatformException>()));
      final settings = _Settings();
      when(
        () => settings.authorizationStatus,
      ).thenReturn(AuthorizationStatus.authorized);
      when(
        () => messaging.getNotificationSettings(),
      ).thenAnswer((_) async => settings);
      expect(await service.status(), PermissionStatus.granted);
    },
  );

  test('Android preserves permission_handler status and requests', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'checkPermissionStatus') return 1;
      if (call.method == 'requestPermissions') return {17: 4};
      throw MissingPluginException();
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await service.status(), PermissionStatus.granted);
    expect(await service.request(), PermissionStatus.permanentlyDenied);
    expect(calls, ['checkPermissionStatus', 'requestPermissions']);
    verifyZeroInteractions(messaging);
  });
}
