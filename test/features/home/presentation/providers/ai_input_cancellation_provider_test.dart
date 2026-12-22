import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_cancellation_provider.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

/// Runs [onRead] once, right after the discard has read the pending inputs
/// and before it cancels one: another writer racing the discard.
class _RacingRepository extends AiInputCaptureRepository {
  _RacingRepository(super.database, {required super.directory});

  Future<void> Function(AiInputCapture capture)? onRead;

  @override
  Future<List<AiInputCapture>> pending(String userId) async {
    final list = await super.pending(userId);
    final race = onRead;
    if (race != null && list.isNotEmpty) {
      onRead = null;
      await race(list.single);
    }
    return list;
  }
}

/// Removing a waiting AI input must not fail because something else touched
/// it at the same moment, and nothing may start analysing it meanwhile.
void main() {
  late Directory root;
  late MonekoDatabase database;
  late _RacingRepository repository;
  late ProviderContainer container;
  late AiInputCapture capture;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('moneko-ai-discard-');
    database = MonekoDatabase.inMemory();
    repository = _RacingRepository(database, directory: () async => root);
    capture = await repository.capture(
      userId: 'owner',
      body: {'userId': 'owner', 'text': 'Taxi 120 kr'},
      target: {'accountType': 'personal'},
    );
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        aiInputCaptureRepositoryProvider.overrideWith(
          (ref) async => repository,
        ),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await database.close();
    root.deleteSync(recursive: true);
  });

  Future<void> discard() => container
      .read(aiInputCancellationProvider)
      .discardCapture(userId: 'owner', captureId: capture.id);

  test(
    'a discard that loses a write race reads again and still discards',
    () async {
      // A run that just finished records its retry time after the read.
      repository.onRead = (read) async {
        await repository.checkpoint(read, {
          'autoRetryAt': DateTime.utc(2026, 12, 22, 9, 30).toIso8601String(),
        });
      };
      await discard();
      expect(await repository.pending('owner'), isEmpty);
      expect(await database.getPendingAiInputs('owner'), isEmpty);
    },
  );

  test('an input being discarded cannot start analysing', () async {
    final controller = container.read(aiInputResumeControllerProvider);
    bool? started;
    repository.onRead = (_) async => started = controller.tryStart(capture.id);
    await discard();
    expect(started, isFalse);
    expect(await repository.pending('owner'), isEmpty);
    // Discarded for good: it never starts again either.
    expect(controller.tryStart(capture.id), isFalse);
  });

  test(
    'an input already being analysed is left alone, without an error',
    () async {
      final controller = container.read(aiInputResumeControllerProvider);
      expect(controller.tryStart(capture.id), isTrue);
      await discard();
      expect((await repository.pending('owner')).single.id, capture.id);
      controller.finish(capture.id);
    },
  );
}
