import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_scope_sync_service.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

const _user = 'user-1';
const _space = '0000aaaa-0000-4000-8000-000000000001';

String _id(int n) =>
    '${n.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-000000000000';

ExpenseEntry _entry(String id, {String? householdId, String userId = _user}) {
  return ExpenseEntry(
    id: id,
    userId: userId,
    householdId: householdId,
    date: DateTime(2026, 4, 1),
    amountCents: 1200,
    currency: 'EUR',
    createdAt: DateTime.utc(2026, 4, 1, 8),
    updatedAt: DateTime.utc(2026, 4, 1, 9),
  );
}

/// A server holding one list of transactions per Space.
class _Server {
  final Map<String?, Set<String>> transactions = {null: {}};
  final Map<String?, Set<String>> transfers = {};
  final Set<String> households = {};
  int manifestCalls = 0;
  int idCalls = 0;
  int fetchCalls = 0;
  int transferPulls = 0;
  Object? manifestError;

  Future<MobileSyncManifest> manifest(String userId) async {
    manifestCalls++;
    if (manifestError != null) throw manifestError!;
    Map<String?, LocalSyncScopeDigest> digests(
      Map<String?, Set<String>> all,
    ) => {
      for (final scope in all.entries)
        if (scope.value.isNotEmpty) scope.key: syncScopeDigestOf(scope.value),
    };
    return MobileSyncManifest(
      households: households,
      transactions: digests(transactions),
      transfers: digests(transfers),
    );
  }

  Future<MobileSyncScopeIdsPage> ids({
    required String userId,
    required String? householdId,
    required String? afterId,
    required int limit,
  }) async {
    idCalls++;
    final sorted = (transactions[householdId] ?? <String>{}).toList()..sort();
    final rest = sorted.where(
      (id) => afterId == null || id.compareTo(afterId) > 0,
    );
    return MobileSyncScopeIdsPage(
      ids: rest.take(limit).toList(),
      hasMore: rest.length > limit,
    );
  }

  Future<List<ExpenseEntry>> rows({
    required String userId,
    required List<String> ids,
  }) async {
    fetchCalls++;
    return [
      for (final scope in transactions.entries)
        for (final id in ids)
          if (scope.value.contains(id)) _entry(id, householdId: scope.key),
    ];
  }
}

void main() {
  late MonekoDatabase database;
  late _Server server;
  late MobileScopeSyncService service;
  late DateTime now;

  final personal = localScopeKey(userId: _user, householdId: null);
  final shared = localScopeKey(userId: _user, householdId: _space);

  setUp(() {
    database = MonekoDatabase.inMemory();
    server = _Server();
    now = DateTime.utc(2026, 12, 11, 10);
    service = MobileScopeSyncService(
      database: database,
      fetchManifest: server.manifest,
      fetchScopeIds: server.ids,
      fetchTransactions: server.rows,
      pullAllTransfers: ({required userId}) async {
        server.transferPulls++;
        return {for (final scope in server.transfers.values) ...scope};
      },
      now: () => now,
    );
  });

  tearDown(() => database.close());

  bool complete({String? householdId, bool transfers = false}) =>
      database.isSyncScopeComplete(
        userId: _user,
        householdId: householdId,
        includeTransfers: transfers,
      );

  test('a Space is not complete until it has been compared', () async {
    await database.upsertTransactions([_entry(_id(1))]);
    expect(complete(), isFalse);
    expect(service.isVerificationDue(_user), isTrue);
  });

  test('a matching copy is marked complete without any download', () async {
    server.transactions[null] = {_id(1), _id(2)};
    await database.upsertTransactions([_entry(_id(1)), _entry(_id(2))]);

    final result = await service.verify(userId: _user);

    expect(result.outcome, MobileScopeVerificationOutcome.complete);
    expect(complete(), isTrue);
    expect(complete(transfers: true), isTrue);
    expect(server.idCalls, 0);
    // One read of the newest rows, for fields that come from other records.
    expect(server.fetchCalls, 1);
    expect(service.isVerificationDue(_user), isFalse);
    now = now.add(const Duration(hours: 13));
    expect(service.isVerificationDue(_user), isTrue);
  });

  test(
    'a verified Space picks up fields that changed on other records',
    () async {
      server.transactions[null] = {_id(1)};
      await database.upsertTransactions([_entry(_id(1))]);
      service = MobileScopeSyncService(
        database: database,
        fetchManifest: server.manifest,
        fetchScopeIds: server.ids,
        // The same transaction, same version, now with a merchant logo.
        fetchTransactions: ({required userId, required ids}) async => [
          _entry(_id(1)).copyWith(
            merchantId: 'merchant-1',
            merchantLogoUrl: 'https://plaid-merchant-logos.plaid.com/a.png',
          ),
        ],
        now: () => now,
      );

      await service.verify(userId: _user);

      expect(
        (await database.getTransactionByIdOrClientRecordId(
          _id(1),
        ))?.merchantLogoUrl,
        'https://plaid-merchant-logos.plaid.com/a.png',
      );
      expect(complete(), isTrue);
    },
  );

  test('an empty account is complete', () async {
    final result = await service.verify(userId: _user);
    expect(result.outcome, MobileScopeVerificationOutcome.complete);
    expect(complete(), isTrue);
  });

  test('missing transactions are fetched before the mark is set', () async {
    server.transactions[null] = {_id(1), _id(2), _id(3)};
    await database.upsertTransactions([_entry(_id(1))]);

    final result = await service.verify(userId: _user);

    expect(result.fetchedTransactions, 2);
    expect(complete(), isTrue);
    expect(
      database.localSyncScopeRecordIds(
        scopeKey: personal,
        kind: LocalSyncScopeKind.transactions,
      ),
      {_id(1), _id(2), _id(3)},
    );
  });

  test('a row the server no longer lists is removed', () async {
    server.transactions[null] = {_id(1)};
    await database.upsertTransactions([_entry(_id(1)), _entry(_id(2))]);

    final result = await service.verify(userId: _user);

    expect(result.removedTransactions, 1);
    expect(complete(), isTrue);
    expect(await database.getTransactionByIdOrClientRecordId(_id(2)), isNull);
  });

  test('a row stored while the server list was being read is kept', () async {
    server.transactions[null] = {_id(1)};
    await database.upsertTransactions([_entry(_id(1)), _entry(_id(2))]);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    service = MobileScopeSyncService(
      database: database,
      fetchManifest: server.manifest,
      fetchScopeIds:
          ({
            required userId,
            required householdId,
            required afterId,
            required limit,
          }) async {
            // Another sync delivers a brand-new row mid-comparison.
            await Future<void>.delayed(const Duration(milliseconds: 5));
            await database.upsertTransactions([_entry(_id(3))]);
            return server.ids(
              userId: userId,
              householdId: householdId,
              afterId: afterId,
              limit: limit,
            );
          },
      fetchTransactions: server.rows,
      now: () => now,
    );

    await service.verify(userId: _user);

    expect(await database.getTransactionByIdOrClientRecordId(_id(2)), isNull);
    expect(
      await database.getTransactionByIdOrClientRecordId(_id(3)),
      isNotNull,
    );
    expect(complete(), isTrue);
  });

  test(
    'same count with different rows is not complete until repaired',
    () async {
      server.transactions[null] = {_id(1), _id(3)};
      await database.upsertTransactions([_entry(_id(1)), _entry(_id(2))]);

      await service.verify(userId: _user);

      expect(complete(), isTrue);
      expect(
        database.localSyncScopeRecordIds(
          scopeKey: personal,
          kind: LocalSyncScopeKind.transactions,
        ),
        {_id(1), _id(3)},
      );
    },
  );

  test('a large unexplained difference is kept and stays unverified', () async {
    server.transactions[null] = {_id(1)};
    await database.upsertTransactions([
      for (var n = 1; n <= 200; n++) _entry(_id(n)),
    ]);

    final result = await service.verify(userId: _user);

    expect(result.outcome, MobileScopeVerificationOutcome.incomplete);
    expect(complete(), isFalse);
    expect(
      database.localSyncScopeRecordIds(
        scopeKey: personal,
        kind: LocalSyncScopeKind.transactions,
      ),
      hasLength(200),
    );
    expect(service.isVerificationDue(_user), isFalse);
    now = now.add(const Duration(minutes: 31));
    expect(service.isVerificationDue(_user), isTrue);
  });

  test('a repair larger than one pass continues on the next sync', () async {
    server.transactions[null] = {for (var n = 1; n <= 1200; n++) _id(n)};
    service = MobileScopeSyncService(
      database: database,
      fetchManifest: server.manifest,
      fetchScopeIds: server.ids,
      fetchTransactions: server.rows,
      maxRepairBatches: 2,
      now: () => now,
    );

    final first = await service.verify(userId: _user);
    expect(first.outcome, MobileScopeVerificationOutcome.incomplete);
    expect(first.fetchedTransactions, 1000);
    expect(complete(), isFalse);
    expect(service.isVerificationDue(_user), isTrue);

    final second = await service.verify(userId: _user);
    expect(second.outcome, MobileScopeVerificationOutcome.complete);
    expect(complete(), isTrue);
  });

  test('a Shared Space is verified separately from Personal', () async {
    server.households.add(_space);
    server.transactions[_space] = {_id(10), _id(11)};
    await database.upsertTransactions([
      _entry(_id(10), householdId: _space, userId: 'other-member'),
    ]);

    await service.verify(userId: _user);

    expect(complete(), isTrue);
    expect(complete(householdId: _space), isTrue);
    expect(
      database.localSyncScopeRecordIds(
        scopeKey: shared,
        kind: LocalSyncScopeKind.transactions,
      ),
      {_id(10), _id(11)},
    );
  });

  test('rows of a Space the caller left are removed', () async {
    await database.upsertTransactions([
      for (var n = 1; n <= 60; n++)
        _entry(_id(n), householdId: _space, userId: 'other-member'),
    ]);
    database.markSyncScope(
      userId: _user,
      scopeKey: shared,
      kind: LocalSyncScopeKind.transactions,
      isComplete: true,
    );

    final result = await service.verify(userId: _user);

    expect(result.removedTransactions, 60);
    expect(complete(householdId: _space), isFalse);
    expect(
      database.localSyncScopeRecordIds(
        scopeKey: shared,
        kind: LocalSyncScopeKind.transactions,
      ),
      isEmpty,
    );
  });

  test(
    'a mark is withdrawn when a later comparison finds a difference',
    () async {
      server.transactions[null] = {_id(1)};
      await database.upsertTransactions([_entry(_id(1))]);
      await service.verify(userId: _user);
      expect(complete(), isTrue);

      server.transactions[null] = {for (var n = 1; n <= 2000; n++) _id(n)};
      service = MobileScopeSyncService(
        database: database,
        fetchManifest: server.manifest,
        fetchScopeIds: server.ids,
        fetchTransactions: server.rows,
        maxRepairBatches: 1,
        now: () => now,
      );
      await service.verify(userId: _user);
      expect(complete(), isFalse);
    },
  );

  test('nothing is compared while a local change awaits the server', () async {
    server.transactions[null] = {_id(1)};
    await database.upsertTransactions([_entry(_id(1)), _entry(_id(2))]);
    await database.writeOptimisticTransactionUpdate(
      originalEntry: _entry(_id(1)),
      updatedEntry: _entry(_id(1)).copyWith(amountCents: 9900),
      clientMutationId: 'mutation-1',
      payload: const {},
    );

    final result = await service.verify(userId: _user);

    expect(result.outcome, MobileScopeVerificationOutcome.pendingLocalWrites);
    expect(server.manifestCalls, 0);
    expect(complete(), isFalse);
    expect(
      await database.getTransactionByIdOrClientRecordId(_id(2)),
      isNotNull,
    );
  });

  test(
    'a backend without the comparison leaves every Space unverified',
    () async {
      server.manifestError = const PostgrestException(
        message: 'Could not find the function',
        code: 'PGRST202',
      );
      await database.upsertTransactions([_entry(_id(1))]);

      final result = await service.verify(userId: _user);

      expect(result.outcome, MobileScopeVerificationOutcome.unsupported);
      expect(complete(), isFalse);
      expect(service.isVerificationDue(_user), isFalse);
      await service.verify(userId: _user);
      expect(server.manifestCalls, 1);
    },
  );

  test('another failure is reported and changes nothing', () async {
    server.manifestError = StateError('offline');
    await database.upsertTransactions([_entry(_id(1))]);

    await expectLater(service.verify(userId: _user), throwsStateError);
    expect(complete(), isFalse);
    expect(
      await database.getTransactionByIdOrClientRecordId(_id(1)),
      isNotNull,
    );
  });

  test(
    'transfers are verified on their own and repaired by a full read',
    () async {
      server.transactions[null] = {_id(1)};
      server.transfers[null] = {_id(50)};
      await database.upsertTransactions([
        _entry(_id(1)),
        _entry('transfer:${_id(50)}:in'),
        _entry('transfer:${_id(50)}:out'),
        _entry('transfer:${_id(51)}:in'),
        _entry('transfer:${_id(51)}:out'),
      ]);

      await service.verify(userId: _user);

      expect(server.transferPulls, 1);
      expect(complete(), isTrue);
      expect(complete(transfers: true), isTrue);
      expect(
        database.localSyncScopeRecordIds(
          scopeKey: personal,
          kind: LocalSyncScopeKind.transfers,
        ),
        {_id(50)},
      );
    },
  );

  test('a transfer mismatch does not block wallet-free reads', () async {
    server.transactions[null] = {_id(1)};
    server.transfers[null] = {_id(50)};
    service = MobileScopeSyncService(
      database: database,
      fetchManifest: server.manifest,
      fetchScopeIds: server.ids,
      fetchTransactions: server.rows,
      now: () => now,
    );
    await database.upsertTransactions([_entry(_id(1))]);

    await service.verify(userId: _user);

    expect(complete(), isTrue);
    expect(complete(transfers: true), isFalse);
  });

  test(
    'marks belong to the signed-in user and are cleared with local data',
    () async {
      server.transactions[null] = {_id(1)};
      await database.upsertTransactions([_entry(_id(1))]);
      await service.verify(userId: _user);

      expect(
        database.isSyncScopeComplete(userId: 'someone-else', householdId: null),
        isFalse,
      );
      await database.clearAllLocalData();
      expect(complete(), isFalse);
    },
  );
}
