import 'dart:async';

import 'package:camera/camera.dart' show CameraPreview;
// Test the native boundary used internally by the camera package.
// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/ai_camera_capture_view.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('camera resume waits for release and survives a native error',
      (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final platform = _CameraPlatform();
    final original = CameraPlatform.instance;
    CameraPlatform.instance = platform;
    addTearDown(() => CameraPlatform.instance = original);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_GuestAuth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        walletsByHouseholdIdProvider(null).overrideWith((_) async => []),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AiCameraCaptureView(
          initialTarget: AiInputTarget(
            accountType: ActiveWalletType.personal,
            householdId: null,
            isPortfolio: false,
            accountId: null,
            accountCurrency: null,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(CameraPreview), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byType(CameraPreview), findsNothing);
    expect(platform.released, [1]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(platform.created, 1);

    platform.firstRelease.completeError(
      PlatformException(code: 'IllegalStateException'),
    );
    await tester.pumpAndSettle();
    expect(platform.created, 2);
    expect(find.byType(CameraPreview), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(platform.released, [1, 2]);
  });
}

class _GuestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: '', email: '');
}

class _CameraPlatform extends CameraPlatform {
  final firstRelease = Completer<void>();
  final released = <int>[];
  int created = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
        CameraDescription(
            name: 'back',
            lensDirection: CameraLensDirection.back,
            sensorOrientation: 90),
      ];

  @override
  Future<int> createCamera(
          CameraDescription description, ResolutionPreset? resolutionPreset,
          {bool enableAudio = false}) async =>
      ++created;

  @override
  Future<void> initializeCamera(int cameraId,
      {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(CameraInitializedEvent(
          cameraId, 640, 480, ExposureMode.auto, false, FocusMode.auto, false));

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) =>
      Stream.fromFuture(Completer<CameraErrorEvent>().future);

  @override
  Widget buildPreview(int cameraId) => const SizedBox.expand();

  @override
  Future<void> dispose(int cameraId) async {
    released.add(cameraId);
    if (cameraId == 1) await firstRelease.future;
  }
}
