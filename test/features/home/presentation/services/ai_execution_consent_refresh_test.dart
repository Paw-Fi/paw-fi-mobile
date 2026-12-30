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

import '../../../../helpers/fake_ai_consent.dart';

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
  late FakeAiConsent consent;
  late ProviderContainer container;

  setUp(() async {
    consent = FakeAiConsent(true);
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        appLockControllerProvider.overrideWith((ref) => _DisabledAppLock()),
        aiExecutionBridgeProvider.overrideWithValue(_Bridge()),
        aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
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

      final answer = Completer<AiProcessingConsent?>();
      consent.onRead = () => answer.future;
      expect(
        await container.read(aiProcessingConsentProvider.notifier).refresh(),
        isTrue,
      );
      expect(lease.isInterrupted, isFalse);

      answer.complete(const AiProcessingConsent(isAllowed: true));
      await Future<void>.delayed(Duration.zero);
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
          .setAllowed(false),
      isTrue,
    );
    expect(container.read(aiProcessingConsentProvider).mayProcess, isFalse);
    expect(lease.isInterrupted, isTrue);
  });

  test('a withdrawal on another device found by a re-check stops a running '
      'capture', () async {
    final owner = container.read(aiBackgroundExecutionProvider);
    final lease = await owner.start(
      'capture-a',
      userId: 'owner',
      messages: _messages,
    );

    consent.decide(false);
    await container.read(aiProcessingConsentProvider.notifier).refresh();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(aiProcessingConsentProvider).mayProcess, isFalse);
    expect(lease.isInterrupted, isTrue);
  });

  // With AI off, what AI has read before is still saved.
  test(
    'an account that repeats its no does not stop what runs without AI',
    () async {
      consent.decide(false);
      final notifier = container.read(aiProcessingConsentProvider.notifier);
      await notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(aiProcessingConsentProvider).mayProcess, isFalse);
      final lease = await container
          .read(aiBackgroundExecutionProvider)
          .start('capture-read-before', userId: 'owner', messages: _messages);

      final reads = consent.reads;
      await notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(consent.reads, reads + 1);
      expect(lease.isInterrupted, isFalse);
    },
  );

  // The account is read over the network, and a capture waits offline until it
  // can be sent. The server refuses it when AI was turned off meanwhile.
  test('a re-check without a connection keeps a running capture', () async {
    final owner = container.read(aiBackgroundExecutionProvider);
    final lease = await owner.start(
      'capture-a',
      userId: 'owner',
      messages: _messages,
    );

    consent.onRead = () async => throw StateError('offline');
    expect(
      await container.read(aiProcessingConsentProvider.notifier).refresh(),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);
    expect(lease.isInterrupted, isFalse);
  });
}
