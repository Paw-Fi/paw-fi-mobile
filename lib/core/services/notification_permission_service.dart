import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
export 'package:permission_handler/permission_handler.dart'
    show PermissionStatus, PermissionStatusGetters;

/// iOS uses the same asynchronous authorization API as push registration.
/// Keep Android's permission_handler behavior (including permanent denials).
class NotificationPermissionService {
  NotificationPermissionService({FirebaseMessaging? messaging})
    : _messaging = messaging;

  static final instance = NotificationPermissionService();
  final FirebaseMessaging? _messaging;

  FirebaseMessaging get _firebase => _messaging ?? FirebaseMessaging.instance;
  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<PermissionStatus> status() async => _isIOS
      ? _permissionStatus(await _firebase.getNotificationSettings())
      : Permission.notification.status;

  Future<PermissionStatus> request() async => _isIOS
      ? _permissionStatus(await requestMessagingPermission())
      : Permission.notification.request();

  Future<NotificationSettings> requestMessagingPermission() =>
      _firebase.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

  PermissionStatus _permissionStatus(NotificationSettings settings) =>
      switch (settings.authorizationStatus) {
        AuthorizationStatus.authorized => PermissionStatus.granted,
        AuthorizationStatus.provisional => PermissionStatus.provisional,
        AuthorizationStatus.notDetermined => PermissionStatus.denied,
        AuthorizationStatus.denied => PermissionStatus.permanentlyDenied,
      };
}
