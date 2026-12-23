import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

void main() {
  late Directory directory;
  late MonekoDatabase database;
  late ProviderContainer container;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('expense-activity-');
    database = MonekoDatabase.fromExistingDatabaseForTesting(
      sqlite3.openInMemory(),
    );
    final repository = AiInputCaptureRepository(
      database,
      directory: () async => directory,
    );
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        aiInputCaptureRepositoryProvider.overrideWith(
          (ref) async => repository,
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await database.close();
    await directory.delete(recursive: true);
  });

  Future<Map<String, ExpenseActivity>> activity() async {
    final subscription = container.listen(
      expenseActivityProvider('owner'),
      (_, __) {},
    );
    addTearDown(subscription.close);
    return container.read(expenseActivityProvider('owner').future);
  }

  /// Hands a capture off at [at]; its save is confirmed now unless
  /// [confirmedAt] records an earlier confirmation, or still queued when
  /// [confirm] is false.
  Future<void> handOff(
    String captureId, {
    DateTime? at,
    DateTime? confirmedAt,
    bool confirm = true,
  }) async {
    await database.enqueueAiInput(
      clientMutationId: 'mobile:$captureId',
      entityId: captureId,
      payload: {
        'captureVersion': 1,
        'userId': 'owner',
        'body': {'userId': 'owner', 'text': 'Café 3,20 €'},
      },
    );
    final entry = ExpenseEntry(
      id: 'optimistic_${captureId}_0',
      userId: 'owner',
      date: DateTime.utc(2026, 12, 15),
      amountCents: 320,
      currency: 'EUR',
      category: 'food',
      createdAt: DateTime.utc(2026, 12, 15, 8),
      merchant: 'Café',
    );
    await database.upsertTransactions([entry]);
    await database.enqueueMutation(
      clientMutationId: 'child-$captureId',
      entityType: 'transaction',
      entityId: entry.id,
      operation: 'create',
      payload: {
        'aiCaptureId': captureId,
        'requestBody': {'userId': 'owner'},
        'transaction': entry.toJson(),
        'syncedAt': ?confirmedAt?.toUtc().toIso8601String(),
      },
      createdAt: at,
    );
    if (confirm) await database.markMutationSynced('child-$captureId');
    await database.markMutationSynced('mobile:$captureId');
  }

  test(
    'an old settled capture touched by outbox bookkeeping is not shown as added',
    () async {
      final threeDaysAgo = DateTime.now().toUtc().subtract(
        const Duration(days: 3),
      );
      await handOff(
        'ai_input_old',
        at: threeDaysAgo,
        confirmedAt: threeDaysAgo,
      );
      // Replays and startup reconciliation rewrite statuses.
      await database.markMutationSynced('child-ai_input_old');

      expect(await activity(), isEmpty);
    },
  );

  test('a capture handed off just now is shown as one added', () async {
    await handOff('ai_input_now');

    final rows = await activity();
    expect(rows.keys, ['ai_input_now']);
    expect(rows['ai_input_now']?.status, ExpenseActivityStatus.added);
    expect(rows['ai_input_now']?.saved, 1);
    expect(rows['ai_input_now']?.transactionId, 'optimistic_ai_input_now_0');
  });

  test(
    'a capture saved offline shows as added when it syncs minutes later, and '
    'does not expire while still pending',
    () async {
      await handOff(
        'ai_input_offline',
        at: DateTime.now().toUtc().subtract(const Duration(minutes: 10)),
        confirm: false,
      );

      // Online and still syncing, ten minutes after hand-off: kept.
      var rows = await activity();
      expect(rows['ai_input_offline']?.status, ExpenseActivityStatus.added);
      expect(rows['ai_input_offline']?.saved, 1);

      await database.markMutationSynced('child-ai_input_offline');
      container.invalidate(expenseActivityProvider('owner'));
      rows = await activity();
      expect(rows['ai_input_offline']?.status, ExpenseActivityStatus.added);
      expect(rows['ai_input_offline']?.showConfirmation, isTrue);
    },
  );

  test('a held save of a capture is listed once, under its capture', () async {
    await handOff('ai_input_held', confirm: false);
    final child = (await database.getOutboxMutations()).singleWhere(
      (mutation) => mutation.clientMutationId == 'child-ai_input_held',
    );
    await database.markMutationNeedsReviewIfPayloadMatches(
      clientMutationId: child.clientMutationId,
      expectedPayloadJson: child.payloadJson,
      error: 'SPACE_ACCESS_REVOKED',
    );

    final rows = await activity();
    expect(rows.keys, ['ai_input_held']);
    expect(rows['ai_input_held']?.status, ExpenseActivityStatus.review);
  });
}
