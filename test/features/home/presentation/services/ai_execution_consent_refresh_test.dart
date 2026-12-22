import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _AppLockRepository extends Mock implements AppLockRepository {}

class _AppLockHasher extends Mock implements AppLockPasscodeHasher {}

class _AppLockBiometrics extends Mock implements AppLockBiometricService {}

class _DisabledAppLock extends AppLockController {
  _DisabledAppLock()
    : super(
        userId: 'owner',
        repository: _AppLockRepository(),
        hasher: _AppLockHasher(),
        biometricService: _AppLockBiometrics(),
        isEnabledFlagSet: false,
        setEnabledFlag: (_) async {},
      );
}

class _Bridge extends AiExecutionBridge {
  final _expired = StreamController<String>.broadcast(sync: true);
  @override
  Stream<String> get expired => _expired.stream;
  @override
  Future<bool> start(Map<String, dynamic> payload) async => true;
  @override
  Future<void> update(Map<String, dynamic> payload) async {}
  @override
  Future<void> finish(Map<String, dynamic> payload) async {}
  @override
  Future<void> dispose() => _expired.close();
}

class _ConsentRepository implements AiProcessingConsentRepository {
  bool granted = true;
  Completer<void>? readGate;

  Map<String, Object?> get _row => {
    'user_id': 'owner',
    'granted': granted,
    'disclosure_version': aiProcessingDisclosureVersion,
    'granted_at': '2026-10-10T12:00:00Z',
    'revoked_at': granted ? null : '2026-10-10T13:00:00Z',
  };

  @override
  Future<Object?> getConsent(String userId) async {
    await readGate?.future;
    return _row;
  }

  @override
  Future<Object?> setConsent(String userId, bool granted) async {
    this.granted = granted;
    return _row;
  }
}

const _messages = {
  'title': 'Moneko',
  'analyzing': 'Analyzing',
  'saving': 'Preparing transactions',
  'needsInput': 'Open Moneko to answer',
  'queued': 'Analysis complete; queued to sync',
  'paused': 'Open Moneko to continue',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ConsentRepository consent;
  late ProviderContainer container;

  setUp(() async {
    consent = _ConsentRepository();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        appLockControllerProvider.overrideWith((ref) => _DisabledAppLock()),
        aiExecutionBridgeProvider.overrideWithValue(_Bridge()),
        aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
        aiConsentSavingDelayProvider.overrideWithValue(() async {}),
      ],
    );
    container.listen(aiProcessingConsentProvider, (_, __) {});
    expect(
      await container.read(aiProcessingConsentProvider.notifier).refresh(),
      isTrue,
    );
  });
  tearDown(() => container.dispose());

  // Support ticket (6.0.1): every AI entry point re-checks consent; opening a
  // second entry while the first capture was still running interrupted the
  // first one ("AI capture owner is no longer active").
  test(
    're-checking a granted consent keeps a running capture active',
    () async {
      final owner = container.read(aiBackgroundExecutionProvider);
      final lease = await owner.start(
        'capture-a',
        userId: 'owner',
        messages: _messages,
      );
      expect(lease.canRunInBackground, isTrue);

      consent.readGate = Completer<void>();
      final recheck = container
          .read(aiProcessingConsentProvider.notifier)
          .refresh();
      // While the stored grant is re-read, new work waits (privacy rule) but
      // the capture already running continues.
      final during = container.read(aiProcessingConsentProvider);
      expect(during.mayProcess, isFalse);
      expect(during.mayContinue, isTrue);
      expect(lease.isInterrupted, isFalse);

      consent.readGate!.complete();
      expect(await recheck, isTrue);
      expect(container.read(aiProcessingConsentProvider).mayProcess, isTrue);
      expect(lease.isInterrupted, isFalse);
      expect(lease.canRunInBackground, isTrue);
    },
  );

  test('withdrawing consent still stops a running capture', () async {
    final owner = container.read(aiBackgroundExecutionProvider);
    final lease = await owner.start(
      'capture-a',
      userId: 'owner',
      messages: _messages,
    );

    expect(
      await container
          .read(aiProcessingConsentProvider.notifier)
          .setGranted(false),
      isTrue,
    );
    expect(container.read(aiProcessingConsentProvider).mayProcess, isFalse);
    expect(lease.isInterrupted, isTrue);
  });

  test(
    'a stored withdrawal found by a re-check stops a running capture',
    () async {
      final owner = container.read(aiBackgroundExecutionProvider);
      final lease = await owner.start(
        'capture-a',
        userId: 'owner',
        messages: _messages,
      );

      consent.granted = false;
      expect(
        await container.read(aiProcessingConsentProvider.notifier).refresh(),
        isFalse,
      );
      expect(lease.isInterrupted, isTrue);
    },
  );

  test('a consent re-read that fails stops a running capture', () async {
    final owner = container.read(aiBackgroundExecutionProvider);
    final lease = await owner.start(
      'capture-a',
      userId: 'owner',
      messages: _messages,
    );

    consent.readGate = Completer<void>()
      ..completeError(StateError('storage unavailable'));
    expect(
      await container.read(aiProcessingConsentProvider.notifier).refresh(),
      isFalse,
    );
    expect(container.read(aiProcessingConsentProvider).mayContinue, isFalse);
    expect(lease.isInterrupted, isTrue);
  });
}
