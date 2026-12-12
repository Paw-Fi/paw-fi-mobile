import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';

/// The outbox sends work in the order it was queued.
void main() {
  Future<void> queue(
    MonekoDatabase database,
    String id,
    DateTime createdAt,
  ) => database.enqueueMutation(
    clientMutationId: id,
    entityType: 'transaction',
    entityId: 'expense-$id',
    operation: 'update_transaction',
    payload: {
      'userId': 'owner',
      'expenseId': 'expense-$id',
      'updates': {'category': 'food'},
    },
    createdAt: createdAt,
  );

  test('two writes in one millisecond keep their queue order', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    // Written as text, the first instant has no microseconds and would sort
    // after the second.
    await queue(database, 'first', DateTime.utc(2026, 12, 12, 12, 0, 0, 5));
    await queue(
      database,
      'second',
      DateTime.utc(2026, 12, 12, 12, 0, 0, 5, 300),
    );

    expect(
      (await database.getOutboxMutations()).map((m) => m.clientMutationId),
      ['first', 'second'],
    );
    expect(
      (await database.getSchedulableOutboxMutations()).map(
        (m) => m.clientMutationId,
      ),
      ['first', 'second'],
    );
    expect(
      (await database.nextRetryableMutation(
        DateTime.utc(2027),
      ))?.clientMutationId,
      'first',
    );
  });

  test('an earlier instant still goes first', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await queue(database, 'later', DateTime.utc(2026, 12, 12, 12, 0, 1));
    await queue(database, 'earlier', DateTime.utc(2026, 12, 12, 12, 0, 0, 999));

    expect(
      (await database.getSchedulableOutboxMutations()).map(
        (m) => m.clientMutationId,
      ),
      ['earlier', 'later'],
    );
  });
}
