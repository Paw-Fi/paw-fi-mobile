import 'dart:convert';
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

  test('after a reset, unsent work is judged by where it goes, not by the '
      'page it was made on', () async {
    final support = await Directory.systemTemp.createTemp('moneko-reset');
    addTearDown(() => support.delete(recursive: true));
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SupportPath(support.path);
    addTearDown(() => PathProviderPlatform.instance = paths);
    final photo = File('${support.path}/pending_ai_inputs/photo.image');
    await photo.create(recursive: true);
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    db.activeTransactionOwner = _user;

    final kept = <String>{};
    final cleared = <String>{};
    Future<void> create(
      ExpenseEntry entry, {
      String operation = 'create',
      Map<String, dynamic> extra = const {},
    }) => db.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: '${entry.id}-create',
      operation: operation,
      payload: {
        'clientMutationId': '${entry.id}-create',
        'userId': _user,
        'transaction': entry.toJson(),
        'functionName': 'save-expense',
        'requestBody': {
          'userId': _user,
          if (entry.householdId != null) 'householdId': entry.householdId,
        },
        ...extra,
      },
    );
    Future<ExpenseEntry> edit(
      ExpenseEntry entry,
      String name,
      Map<String, dynamic> updates, {
      String operation = 'update_transaction',
    }) async {
      final updated = updates.containsKey('household_id')
          ? _entry(entry.id, updates['household_id'] as String?)
          : entry.copyWith(amountCents: 1500);
      await db.writeOptimisticTransactionUpdate(
        originalEntry: entry,
        updatedEntry: updated,
        clientMutationId: '${entry.id}-$name',
        operation: operation,
        payload: {
          'clientMutationId': '${entry.id}-$name',
          'userId': _user,
          'expenseId': entry.id,
          'updates': updates,
        },
      );
      return updated;
    }

    for (final (from, to) in [(null, _shared), (_shared, null)]) {
      final goesToShared = to != null ? kept : cleared;
      final wasInShared = from != null ? kept : cleared;

      // Not on the server yet: saved, moved, then changed once more.
      final unsent = _entry('unsent-$from', from);
      await create(unsent, extra: {'localReceiptImagePath': photo.path});
      final moved = await edit(unsent, 'move', {'household_id': to});
      await edit(moved, 'edit', {'amount_cents': 1500});
      goesToShared.addAll([
        for (final change in ['create', 'move', 'edit']) '${unsent.id}-$change',
      ]);

      // On the server: its move was not sent, so it is still where it was.
      final stored = _entry('stored-$from', from);
      await db.upsertTransactions([stored]);
      final storedMoved = await edit(stored, 'move', {'household_id': to});
      final storedEdited = await edit(storedMoved, 'edit', {
        'amount_cents': 1500,
      });
      await db.writeOptimisticTransactionDelete(
        entries: [storedEdited],
        clientMutationId: '${stored.id}-delete',
        payload: {
          'clientMutationId': '${stored.id}-delete',
          'userId': _user,
          'expenseId': stored.id,
        },
      );
      await db.enqueueMutation(
        clientMutationId: '${stored.id}-pocket',
        entityType: 'pocket_assignment',
        entityId: stored.id,
        operation: 'invoke_function',
        payload: {
          'userId': _user,
          'householdId': to,
          'expenseId': stored.id,
          'functionName': 'assign-pocket',
        },
      );
      wasInShared.addAll([
        for (final change in ['move', 'edit', 'delete']) '${stored.id}-$change',
      ]);
      // Decided for the Space it moved to, and about an entry that is there.
      cleared.add('${stored.id}-pocket');

      // A series, unsent or on the server, moved and then paid.
      for (final isUnsent in [true, false]) {
        final series = _entry('series-$isUnsent-$from', from);
        isUnsent ? await create(series) : await db.upsertTransactions([series]);
        await edit(series, 'move', {
          'household_id': to,
        }, operation: 'update_recurring_expense');
        final payment = _entry('payment-${series.id}', to);
        await create(
          payment,
          operation: 'confirm_recurring_occurrence',
          extra: {
            'recurringId': series.id,
            'requestBody': {'userId': _user, 'recurringId': series.id},
          },
        );
        (isUnsent ? goesToShared : wasInShared).addAll([
          if (isUnsent) '${series.id}-create',
          '${series.id}-move',
          '${payment.id}-create',
        ]);
      }
    }

    // What was read from a photo says where it goes.
    String key(String? space) => jsonEncode([space, false, null, null]);
    Future<void> input(
      String name,
      String? page,
      List<String?>? destinations, {
      List<String?> completed = const [],
    }) => db.enqueueAiInput(
      clientMutationId: name,
      entityId: name,
      payload: {
        'userId': _user,
        'householdId': ?page,
        'target': {'householdId': page},
        if (destinations != null) ...{
          'readyResponse': {'items': <Object>[]},
          'destinationKeys': destinations.map(key).toList(),
          'completedDestinations': completed.map(key).toList(),
        },
      },
    );
    await input('unread-shared', _shared, null);
    await input('unread-personal', null, null);
    await input('mixed', null, [null, _shared]);
    await input('personal-only', _shared, [null]);
    await input('shared-saved', null, [null, _shared], completed: [_shared]);
    kept.addAll(['unread-shared', 'mixed']);
    cleared.addAll(['unread-personal', 'personal-only', 'shared-saved']);

    await db.enqueueMutation(
      clientMutationId: 'plan-delete',
      entityType: 'scenario_history',
      entityId: 'plan',
      operation: 'delete_scenario_history',
      payload: {'userId': _user, 'scenarioId': 'plan'},
    );
    kept.add('plan-delete');
    // Everyone else left the private Space; the debt this pays stays.
    await db.enqueueHouseholdSettlementMutation(
      userId: _user,
      householdId: _private,
      memberUserId: 'user-b',
      mode: 'to_member',
      amountCents: 500,
      currency: 'EUR',
      note: null,
      expectedSnapshotToken: 'v1:${'a' * 64}',
      clientMutationId: 'settle-former',
    );
    kept.add('settle-former');

    final queued = {
      for (final row in await db.getOutboxMutations()) row.clientMutationId,
    };
    expect(queued, {...kept, ...cleared});
    // Repeated: a cleanup that was interrupted runs again.
    for (var attempt = 0; attempt < 2; attempt++) {
      await db.eraseOwnedQueuedReceipts(_user, clearedSpaceIds: {_private});
      await db.clearAllLocalData(
        eraseParkedForUser: _user,
        clearedSpaceIds: {_private},
      );
    }
    db.restorePendingTransactionsAfterLogin(_user);
    final left = {
      for (final row in await db.getOutboxMutations())
        row.clientMutationId: jsonDecode(row.payloadJson) as Map,
    };
    expect(left.keys.toSet().difference(kept), isEmpty);
    expect(kept.difference(left.keys.toSet()), isEmpty);
    // The Personal part of the photo counts as done, so only the other one
    // is still saved.
    expect(left['mixed']!['completedDestinations'], [key(null)]);
    // The kept entry still has the photo it shares with a cleared one.
    expect(photo.existsSync(), isTrue);

    Future<Set<String>> shown(String? space) async => {
      for (final row in await db.getRecentTransactions(
        userId: _user,
        householdId: space,
      ))
        row.id,
    };
    expect(await shown(_shared), contains('unsent-null'));
    expect(await shown(null), isNot(contains('unsent-$_shared')));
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
