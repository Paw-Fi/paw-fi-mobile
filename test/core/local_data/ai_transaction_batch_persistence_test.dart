import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

ExpenseEntry _entry(String id, {String userId = 'user', int cents = 1000}) =>
    ExpenseEntry(
      id: id,
      userId: userId,
      date: DateTime(2026, 10, 3),
      createdAt: DateTime.utc(2026, 10, 3, 12),
      amountCents: cents,
      currency: 'EUR',
      category: 'food',
      rawText: '食事',
      type: 'expense',
    );

({
  ExpenseEntry entry,
  String clientMutationId,
  String operation,
  Map<String, dynamic> payload,
}) _mutation(ExpenseEntry entry) => (
      entry: entry,
      clientMutationId: 'mobile:${entry.id}',
      operation: 'create',
      payload: <String, dynamic>{
        'functionName': 'save-expense',
        'requestBody': {'amount': entry.amountCents / 100, 'currency': 'EUR'},
      },
    );

void main() {
  test('a failed second write restores rows, outbox, summary and revision',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final original = _entry('original', cents: 2500);
    await database.writeOptimisticTransactionBatch([_mutation(original)]);
    final revision = database.transactionRevision;
    var changes = 0;
    final subscription = database.transactionChanges.listen((_) => changes++);
    addTearDown(subscription.cancel);

    await expectLater(
      database.writeOptimisticTransactionBatch([
        _mutation(original.copyWith(amountCents: 5000)),
        _mutation(_entry('invalid', userId: '')),
      ]),
      throwsArgumentError,
    );
    await Future<void>.delayed(Duration.zero);

    final rows =
        await database.getRecentTransactions(userId: 'user', householdId: null);
    final outbox = await database.getOutboxMutations();
    final summary = await database.getMonthlySummary(
        scopeKey: localScopeKey(userId: 'user', householdId: null),
        month: DateTime(2026, 10),
        currency: 'EUR');
    expect(rows.single.id, 'original');
    expect(rows.single.amountCents, 2500);
    expect(outbox.single.clientMutationId, 'mobile:original');
    expect(outbox.single.payloadJson, contains('25.0'));
    expect(summary?.expenseCents, 2500);
    expect(database.transactionRevision, revision);
    expect(changes, 0);
  });

  test('a successful batch survives reopen and idempotent replay', () async {
    final directory = await Directory.systemTemp.createTemp('ai-batch-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/transactions.sqlite';
    var database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path));
    final mutations = [_mutation(_entry('one')), _mutation(_entry('two'))];
    var changes = 0;
    final subscription = database.transactionChanges.listen((_) => changes++);
    await database.writeOptimisticTransactionBatch(mutations);
    await Future<void>.delayed(Duration.zero);
    expect(changes, 1);
    expect(database.transactionRevision, 1);
    await subscription.cancel();
    await database.close();

    database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path));
    addTearDown(database.close);
    final rows =
        await database.getRecentTransactions(userId: 'user', householdId: null);
    expect(rows.map((row) => row.id).toSet(), {'one', 'two'});
    expect(rows.every((row) => row.clientMutationId == 'mobile:${row.id}'),
        isTrue);
    expect((await database.getOutboxMutations()).length, 2);
    await database.writeOptimisticTransactionBatch(mutations);
    expect((await database.getOutboxMutations()).length, 2);
    final summary = await database.getMonthlySummary(
        scopeKey: localScopeKey(userId: 'user', householdId: null),
        month: DateTime(2026, 10),
        currency: 'EUR');
    expect(summary?.expenseCents, 2000);
  });

  test('an empty batch does not emit a mutation revision', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.writeOptimisticTransactionBatch([]);
    expect(database.transactionRevision, 0);
    expect(await database.getOutboxMutations(), isEmpty);
  });

  test('a version 13 cache can commit a preserved ready AI capture', () async {
    final directory = await Directory.systemTemp.createTemp('ai-v13-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/transactions.sqlite';
    final handle = sqlite.sqlite3.open(path);
    final beforeUpgrade = MonekoDatabase.fromExistingDatabaseForTesting(handle);
    const readyResponse = {'success': true};
    const captureId = 'ai_input_schema_upgrade';
    const captureMutationId = 'mobile:$captureId';
    try {
      await beforeUpgrade.writeOptimisticTransactionBatch([
        _mutation(_entry('previous', cents: 2600)),
      ]);
      await beforeUpgrade.enqueueAiInput(
        clientMutationId: captureMutationId,
        entityId: captureId,
        payload: {
          'userId': 'user',
          'readyResponse': readyResponse,
          'destinationKeys': ['default'],
        },
      );
      // Re-create the on-disk layout shipped before category icon persistence.
      handle.execute(
          'ALTER TABLE local_transactions DROP COLUMN category_icon_key');
      handle.execute('PRAGMA user_version = 13');
    } finally {
      await beforeUpgrade.close();
    }

    final upgraded = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path));
    addTearDown(upgraded.close);
    final originalCapture = (await upgraded.getPendingAiInputs('user')).single;
    expect(originalCapture.clientMutationId, captureMutationId);

    Future<bool> commitReadyCapture() => upgraded.materializeAiInputDestination(
          clientMutationId: captureMutationId,
          userId: 'user',
          expectedReadyResponseJson: jsonEncode(readyResponse),
          destinationKey: 'default',
          mutations: [
            _mutation(_entry('new').copyWith(categoryIconKey: 'food'))
          ],
        );

    expect(await commitReadyCapture(), isTrue);
    expect(await commitReadyCapture(), isFalse);
    expect(await upgraded.getPendingAiInputs('user'), isEmpty);
    final rows =
        await upgraded.getRecentTransactions(userId: 'user', householdId: null);
    expect(rows.singleWhere((row) => row.id == 'previous').amountCents, 2600);
    expect(rows.singleWhere((row) => row.id == 'new').categoryIconKey, 'food');
    final outbox = await upgraded.getOutboxMutations();
    expect(
      outbox
          .where((mutation) => mutation.entityType == 'transaction')
          .map((mutation) => mutation.clientMutationId),
      unorderedEquals(['mobile:previous', 'mobile:new']),
    );
  });
}
