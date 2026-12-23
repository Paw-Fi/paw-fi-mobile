import 'dart:async';

import 'package:camera/camera.dart' show CameraPreview, XFile;
// Test the native boundary used internally by the camera package.
// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/ai_camera_capture_view.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('camera resume waits for release and survives a native error', (
    tester,
  ) async {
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

    await tester.pumpWidget(
      ProviderScope(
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
      ),
    );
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

  testWidgets(
    'camera keeps its preview and submits to the Space chosen before the shutter',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final original = CameraPlatform.instance;
      final platform = _CameraPlatform()..firstRelease.complete();
      CameraPlatform.instance = platform;
      addTearDown(() => CameraPlatform.instance = original);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final family = Household(
        id: 'family',
        name: 'Family Space with a deliberately long display name',
        ownerId: 'owner',
        currency: 'USD',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      AiCameraCaptureResult? result;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_SignedInAuth.new),
            sharedPreferencesProvider.overrideWithValue(prefs),
            userProfileProvider('owner').overrideWith((_) async => null),
            userHouseholdsProvider('owner').overrideWith(
              (ref) => UserHouseholdsNotifier(
                _HouseholdRepository(),
                'owner',
                ref,
                initialHouseholds: [family],
              ),
            ),
            householdScopeProvider.overrideWithValue(
              const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: {},
              ),
            ),
            walletsByHouseholdIdProvider(null).overrideWith((_) async => []),
            shortcutDestinationWalletsByHouseholdIdProvider(
              'family',
            ).overrideWith((_) async => []),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push(
                      MaterialPageRoute<AiCameraCaptureResult>(
                        builder: (_) => const AiCameraCaptureView(),
                      ),
                    );
                  },
                  child: const Text('Open camera'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open camera'));
      await tester.pumpAndSettle();
      final initialChip = find.text('Alex');
      final close = find.byIcon(Icons.close_rounded);
      expect(
        tester.getCenter(initialChip).dy,
        closeTo(tester.getCenter(close).dy, 1),
      );
      expect(
        tester.getCenter(initialChip).dx,
        lessThan(tester.getCenter(close).dx),
      );

      await tester.tap(initialChip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('${family.name} · Shared Space'));
      await tester.pumpAndSettle();
      expect(find.text(family.name), findsOneWidget);
      expect(find.byType(CameraPreview), findsOneWidget);
      expect(platform.created, 1);

      await tester.tap(find.byKey(const ValueKey('ai-camera-shutter')));
      await tester.pump();
      await tester.tap(find.text(family.name));
      await tester.pump();
      expect(find.text('Alex'), findsNothing);
      platform.picture.complete(XFile('/tmp/captured.jpg'));
      await tester.pumpAndSettle();
      expect(result?.imagePath, '/tmp/captured.jpg');
      expect(result?.target.householdId, 'family');
      expect(result?.target.isSpaceLocked, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}

class _GuestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: '', email: '');
}

class _SignedInAuth extends Auth {
  @override
  AppUser build() => const AppUser(
    uid: 'owner',
    email: 'alex@sample.test',
    displayName: 'Alex',
  );
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

class _CameraPlatform extends CameraPlatform {
  final picture = Completer<XFile>();

  @override
  Future<XFile> takePicture(int cameraId) => picture.future;

  final firstRelease = Completer<void>();
  final released = <int>[];
  int created = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(
      name: 'back',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
  ];

  @override
  Future<int> createCamera(
    CameraDescription description,
    ResolutionPreset? resolutionPreset, {
    bool enableAudio = false,
  }) async => ++created;

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(
        CameraInitializedEvent(
          cameraId,
          640,
          480,
          ExposureMode.auto,
          false,
          FocusMode.auto,
          false,
        ),
      );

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
