import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

void main() {
  late MonekoDatabase database;

  setUp(() => database = MonekoDatabase.inMemory());
  tearDown(() => database.close());

  // Leaving a Space warns when this device still has unsent work for it.
  group('hasPendingMutationsForHousehold', () {
    test(
      'a queued Pockets save for the Space counts; other Spaces do not',
      () async {
        await database.enqueueMutation(
          clientMutationId: 'pockets:household:space-1:2026-12:EUR',
          entityType: 'pockets_month',
          entityId: 'budget-1',
          operation: 'save_pockets_month',
          payload: {'householdId': 'space-1', 'periodMonth': '2026-12'},
        );

        expect(
          await database.hasPendingMutationsForHousehold('space-1'),
          isTrue,
        );
        expect(
          await database.hasPendingMutationsForHousehold('space-2'),
          isFalse,
        );
      },
    );

    test('a queued transaction scoped only by its local row counts', () async {
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: 'local-1',
          userId: 'user-1',
          householdId: 'space-1',
          amountCents: 1200,
          currency: 'EUR',
          category: 'groceries',
          date: DateTime.utc(2026, 12, 20),
          createdAt: DateTime.utc(2026, 12, 20),
        ),
        clientMutationId: 'mobile:local-1',
        operation: 'create',
        payload: {'amount': 12},
      );

      expect(await database.hasPendingMutationsForHousehold('space-1'), isTrue);
    });

    test(
      'a failed mutation still counts; synced, cancelled and held do not',
      () async {
        const payload = {
          'body': {'household_id': 'space-1'},
        };
        for (final id in ['failed', 'synced', 'cancelled', 'review']) {
          await database.enqueueMutation(
            clientMutationId: id,
            entityType: 'recurring_occurrence',
            entityId: id,
            operation: 'update',
            payload: payload,
          );
        }
        await database.markMutationSynced('synced');
        await database.markMutationCancelled(
          clientMutationId: 'cancelled',
          error: 'refused',
        );
        expect(
          await database.markMutationNeedsReviewIfPayloadMatches(
            clientMutationId: 'review',
            expectedPayloadJson: jsonEncode(payload),
            error: 'held',
          ),
          isTrue,
        );
        await database.markMutationFailed(
          clientMutationId: 'failed',
          error: 'offline',
          retryAfter: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        );

        expect(
          await database.hasPendingMutationsForHousehold('space-1'),
          isTrue,
        );

        await database.markMutationCancelled(
          clientMutationId: 'failed',
          error: 'refused',
        );
        expect(
          await database.hasPendingMutationsForHousehold('space-1'),
          isFalse,
        );
      },
    );

    // Some queued changes name no Space (a Pocket assignment carries only
    // the expense, a wallet edit only the account). They may belong to the
    // Space, so they count rather than skip the warning.
    for (final (entityType, payload) in [
      ('pocket_assignment', {'userId': 'user-1', 'expenseId': 'expense-1'}),
      ('wallet', {'accountId': 'wallet-1'}),
    ]) {
      test('a queued $entityType that names no Space counts', () async {
        await database.enqueueMutation(
          clientMutationId: 'unknown-scope',
          entityType: entityType,
          entityId: 'entity-1',
          operation: 'update',
          payload: payload,
        );

        expect(
          await database.hasPendingMutationsForHousehold('space-1'),
          isTrue,
        );
      });
    }

    test('a Pockets month named only by its entity id counts', () async {
      await database.enqueueMutation(
        clientMutationId: 'pockets-month',
        entityType: 'pockets_month',
        entityId: 'household:space-1:2026-12:EUR',
        operation: 'save_pockets_month',
        payload: {'householdId': ''},
      );

      expect(await database.hasPendingMutationsForHousehold('space-1'), isTrue);
    });

    test('work naming only another Space does not count', () async {
      await database.enqueueMutation(
        clientMutationId: 'other-space',
        entityType: 'pockets_month',
        entityId: 'household:space-2:2026-12:EUR',
        operation: 'save_pockets_month',
        payload: {'householdId': 'space-2'},
      );

      expect(
        await database.hasPendingMutationsForHousehold('space-1'),
        isFalse,
      );
    });

    test('a blank Space id has nothing pending', () async {
      expect(await database.hasPendingMutationsForHousehold(' '), isFalse);
    });
  });
}
