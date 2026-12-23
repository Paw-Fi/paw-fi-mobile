import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/data/financial_reset.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _user = 'user-a';
const _shared = 'space-shared';
const _private = 'space-private';

class _SupportPath extends PathProviderPlatform {
  _SupportPath(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

ExpenseEntry _entry(String id, String? space) => ExpenseEntry(
  id: id,
  userId: _user,
  householdId: space,
  amountCents: 1200,
  currency: 'EUR',
  date: DateTime(2026, 12, 20),
  createdAt: DateTime.utc(2026, 12, 20, 9),
  type: 'expense',
  category: 'groceries',
);

/// Work that was not sent yet, in Personal ([space] null) or in one Space.
Future<Set<String>> _queue(
  MonekoDatabase db,
  String name,
  String? space, {
  String? receipt,
}) async {
  final created = _entry('optimistic-$name', space);
  await db.writeOptimisticTransaction(
    entry: created,
    clientMutationId: '$name-create',
    operation: 'create',
    payload: {
      'clientMutationId': '$name-create',
      'transaction': created.toJson(),
      'functionName': 'save-expense',
      'requestBody': {
        'userId': _user,
        'amount': 12,
        if (space != null) 'householdId': space,
      },
      if (receipt != null) 'localReceiptImagePath': receipt,
    },
  );
  final edited = _entry('edited-$name', space);
  final deleted = _entry('deleted-$name', space);
  await db.upsertTransactions([edited, deleted]);
  await db.writeOptimisticTransactionUpdate(
    originalEntry: edited,
    updatedEntry: edited.copyWith(amountCents: 1500),
    clientMutationId: '$name-edit',
    payload: {
      'clientMutationId': '$name-edit',
      'userId': _user,
      'expenseId': edited.id,
      'updates': {'amount_cents': 1500},
    },
  );
  await db.writeOptimisticTransactionDelete(
    entries: [deleted],
    clientMutationId: '$name-delete',
    payload: {
      'clientMutationId': '$name-delete',
      'userId': _user,
      'expenseId': deleted.id,
    },
  );
  await db.enqueueMutation(
    clientMutationId: '$name-month',
    entityType: 'pockets_month',
    entityId: '$_user:${space ?? 'personal'}:EUR:2026-12',
    operation: 'save_pockets_month',
    payload: {'userId': _user, 'householdId': space, 'month': '2026-12-01'},
  );
  await db.enqueueMutation(
    clientMutationId: '$name-wallet',
    entityType: 'wallet',
    entityId: 'wallet-$name',
    operation: 'invoke_function',
    payload: {
      'userId': _user,
      'householdId': space,
      'functionName': 'update-wallet',
      'requestBody': {'accountId': 'wallet-$name', 'name': 'New name'},
    },
  );
  await db.enqueueAiInput(
    clientMutationId: '$name-input',
    entityId: '$name-input',
    payload: {'userId': _user, 'text': 'coffee 9', 'householdId': space},
  );
  return {
    for (final kind in ['create', 'edit', 'delete', 'month', 'wallet', 'input'])
      '$name-$kind',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('after a reset, unsent work in shared Spaces is kept and still sent; '
      'work in Personal and in the cleared Spaces is gone', () async {
    final support = await Directory.systemTemp.createTemp('moneko-reset');
    addTearDown(() => support.delete(recursive: true));
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SupportPath(support.path);
    addTearDown(() => PathProviderPlatform.instance = paths);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => db),
      ],
    );
    addTearDown(container.dispose);

    final receipts = Directory('${support.path}/queued_receipts');
    await receipts.create();
    File receipt(String name) =>
        File('${receipts.path}/$name.image')..writeAsStringSync(name);
    final sharedReceipt = receipt('shared');
    final personalReceipt = receipt('personal');

    // Work parked by a sign-out is judged like the rest.
    final kept = await _queue(db, 'parked', _shared);
    await _queue(db, 'parkedpersonal', null);
    await db.clearAllLocalData(parkPendingForUser: _user);
    db.activeTransactionOwner = _user;

    kept.addAll(
      await _queue(db, 'shared', _shared, receipt: sharedReceipt.path),
    );
    await _queue(db, 'personal', null, receipt: personalReceipt.path);
    await _queue(db, 'private', _private);
    // A Personal entry moved into the Space: the entry is gone.
    final moved = _entry('moved', null);
    await db.upsertTransactions([moved]);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: moved,
      updatedEntry: moved.copyWith(householdId: _shared),
      clientMutationId: 'moved-edit',
      payload: {
        'clientMutationId': 'moved-edit',
        'userId': _user,
        'expenseId': 'moved',
        'updates': {'household_id': _shared},
      },
    );
    // These name only what they change; the server knows where it is.
    await db.enqueueMutation(
      clientMutationId: 'confirm',
      entityType: 'recurring_occurrence',
      entityId: 'series',
      operation: 'invoke_function',
      payload: {
        'userId': _user,
        'functionName': 'confirm-recurring-occurrence',
        'requestBody': {'recurringId': 'series'},
      },
    );
    kept.add('confirm');
    await db.enqueueHouseholdSettlementMutation(
      userId: _user,
      householdId: _shared,
      memberUserId: 'user-b',
      mode: 'to_member',
      amountCents: 500,
      currency: 'EUR',
      note: null,
      expectedSnapshotToken: 'v1:${'a' * 64}',
      clientMutationId: 'settle',
    );
    kept.add('settle');

    final reset = FinancialReset(
      database: () async => db,
      rpc: (name, params) async => {
        'id': params['p_request_id'],
        'status': 'completed',
        'clearedSpaceIds': [_private],
      },
    );
    await reset.prepare(_user, () => true);
    final job = await reset.run(
      userId: _user,
      isCurrent: () => true,
      cleanup: (guard) async {
        // Stored with the job: a restart in between still knows it.
        final saved = await reset.saved(_user);
        expect(saved?.clearedSpaceIds, {_private});
        // A cleanup that is repeated keeps the same work.
        for (var attempt = 0; attempt < 2; attempt++) {
          await container
              .read(userFinancialCacheCleanupProvider)
              .clearForFinancialDataReset(
                userId: _user,
                clearedSpaceIds: saved!.clearedSpaceIds,
                guard: guard,
              );
          expect(await db.getOutboxMutations(), isEmpty);
        }
      },
    );
    expect(job?.status, ResetStatus.completed);

    final queued = await db.getOutboxMutations();
    expect(queued.map((row) => row.clientMutationId).toSet(), kept);
    // Entries that are not sent yet are shown again, and nothing Personal is.
    Future<Set<String>> shown(String? space) async => {
      for (final row in await db.getRecentTransactions(
        userId: _user,
        householdId: space,
      ))
        row.id,
    };
    expect(await shown(_shared), {
      'optimistic-parked',
      'edited-parked',
      'optimistic-shared',
      'edited-shared',
    });
    expect(await shown(null), isEmpty);
    expect(await shown(_private), isEmpty);
    expect(sharedReceipt.existsSync(), isTrue);
    expect(personalReceipt.existsSync(), isFalse);
  });

  test('a reset whose reply names no Spaces keeps all Space work', () async {
    final job = ResetJob.parse({
      'id': '682c7b39-c220-499a-a241-81398cc7df46',
      'status': 'completed',
    });
    expect(job.clearedSpaceIds, isEmpty);
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final kept = await _queue(db, 'space', _private);
    await _queue(db, 'personal', null);
    await db.clearAllLocalData(
      eraseParkedForUser: _user,
      clearedSpaceIds: job.clearedSpaceIds,
    );
    db.restorePendingTransactionsAfterLogin(_user);
    final queued = await db.getOutboxMutations();
    expect(queued.map((row) => row.clientMutationId).toSet(), kept);
  });
}
