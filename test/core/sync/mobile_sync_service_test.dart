import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:sqlite3/sqlite3.dart';

const _alice = '00000000-0000-4000-8000-00000000000a';
const _bob = '00000000-0000-4000-8000-00000000000b';
const _space = '00000000-0000-4000-8000-0000000000f1';

String _id(int n) =>
    '${n.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-000000000000';

/// The server side of the sync contract: every write takes the next revision,
/// a pull returns what changed at or after the cursor, and the digest, index
/// and row reads describe the same rows.
class _Server {
  int clock = 100;
  int epoch = 1;
  String access = 'access-1';
  Set<String> households = {_space};

  /// Lowest revision still being written, when a write is in flight.
  int? inFlight;

  /// Highest revision of a removal note that was pruned, if any.
  int? prunedThrough;
  bool failIndex = false;
  final rows = <String, Map<String, dynamic>>{};
  final transfers = <String, Map<String, dynamic>>{};
  final removals = <({int revision, String id, bool transfer})>[];
  final pulls = <({int cursor, bool verify})>[];
  final rowRequests = <List<String>>[];
  int indexRequests = 0;
  void Function()? beforeReply;

  void put(
    int n, {
    String owner = _alice,
    String? household,
    int amount = 100,
    int? revision,
  }) {
    rows[_id(n)] = {
      'id': _id(n),
      'user_id': owner.isEmpty ? null : owner,
      'household_id': household,
      'date': '2026-11-0${n % 9 + 1}',
      'amount_cents': amount,
      'currency': 'EUR',
      'category': 'food',
      'type': 'expense',
      'raw_text': 'row $n',
      'created_at': '2026-11-01T00:00:00Z',
      'updated_at': '2026-11-01T00:00:00Z',
      'sync_revision': revision ?? clock++,
    };
  }

  void remove(int n) {
    rows.remove(_id(n));
    removals.add((revision: clock++, id: _id(n), transfer: false));
  }

  /// Drops every removal note, as the retention job does after 90 days.
  void pruneRemovals() {
    for (final removal in removals) {
      if (prunedThrough == null || removal.revision > prunedThrough!) {
        prunedThrough = removal.revision;
      }
    }
    removals.clear();
  }

  void putTransfer(int n, {String? household, int amount = 500}) {
    transfers[_id(n)] = {
      'household_id': household,
      'amount_cents': amount,
      'sync_revision': clock++,
    };
  }

  void removeTransfer(int n) {
    transfers.remove(_id(n));
    removals.add((revision: clock++, id: _id(n), transfer: true));
  }

  List<ExpenseEntry> _transferEntries(String id) => [
    for (final direction in const ['in', 'out'])
      ExpenseEntry.fromJson({
        'id': 'transfer:$id:$direction',
        'user_id': _alice,
        'household_id': transfers[id]!['household_id'],
        'date': '2026-11-01',
        'amount_cents': transfers[id]!['amount_cents'],
        'currency': 'EUR',
        'category': 'transfers',
        'type': direction == 'in' ? 'income' : 'expense',
        'account_id': direction == 'in' ? 'to' : 'from',
        'created_at': '2026-11-01T00:00:00Z',
        'updated_at': '2026-11-01T00:00:00Z',
        'analytics_class': 'transfer_$direction',
        'analytics_spending_multiplier': 0,
        'analytics_counts_toward_income': false,
        'sync_revision': transfers[id]!['sync_revision'],
      }),
  ];

  LocalSyncScopeDigest _digest(Iterable<Map<String, dynamic>> items) {
    var count = 0, idSum = 0, revisionSum = 0;
    for (final item in items) {
      count++;
      idSum += int.parse((item['id'] as String).substring(0, 8), radix: 16);
      revisionSum += item['sync_revision'] as int;
    }
    return LocalSyncScopeDigest(
      count: count,
      idChecksum: idSum,
      revisionChecksum: revisionSum,
    );
  }

  MobileSyncManifest manifest() {
    Map<String?, LocalSyncScopeDigest> scopes(
      Iterable<Map<String, dynamic>> items,
    ) => {
      for (final scope in {for (final item in items) item['household_id']})
        scope as String?: _digest(
          items.where((item) => item['household_id'] == scope),
        ),
    };
    return MobileSyncManifest(
      transactions: scopes(rows.values),
      transfers: scopes([
        for (final entry in transfers.entries)
          {...entry.value, 'id': entry.key},
      ]),
    );
  }

  Future<MobileSyncPage> pull({
    required String userId,
    required int cursor,
    required int? afterRevision,
    required String? afterId,
    required int limit,
    required bool verify,
  }) async {
    pulls.add((cursor: cursor, verify: verify));
    final pruned = prunedThrough;
    if (pruned != null &&
        (cursor > 0 || afterRevision != null) &&
        cursor <= pruned) {
      return MobileSyncPage(horizon: inFlight ?? clock, resync: true);
    }
    final fromRevision = afterRevision ?? cursor;
    bool after(int revision, String id) =>
        revision > fromRevision ||
        (revision == fromRevision &&
            (afterRevision == null || id.compareTo(afterId ?? '') > 0));
    final changes =
        <({int revision, String id, String kind})>[
          for (final row in rows.values)
            if (after(row['sync_revision'] as int, row['id'] as String))
              (
                revision: row['sync_revision'] as int,
                id: row['id'] as String,
                kind: 'row',
              ),
          for (final entry in transfers.entries)
            if (after(entry.value['sync_revision'] as int, entry.key))
              (
                revision: entry.value['sync_revision'] as int,
                id: entry.key,
                kind: 'transfer',
              ),
          for (final removal in removals)
            if (after(removal.revision, removal.id))
              (
                revision: removal.revision,
                id: removal.id,
                kind: removal.transfer ? 'transferGone' : 'gone',
              ),
        ]..sort((a, b) {
          final order = a.revision.compareTo(b.revision);
          return order != 0 ? order : a.id.compareTo(b.id);
        });
    final page = changes.take(limit).toList();
    final hasMore = changes.length > limit;
    final reply = MobileSyncPage(
      horizon: inFlight ?? clock,
      epoch: epoch,
      access: access,
      households: households,
      transactions: [
        for (final change in page)
          if (change.kind == 'row') ExpenseEntry.fromJson(rows[change.id]!),
      ],
      removedTransactionIds: [
        for (final change in page)
          if (change.kind == 'gone') change.id,
      ],
      transfers: [
        for (final change in page)
          if (change.kind == 'transfer') ..._transferEntries(change.id),
      ],
      removedTransferIds: [
        for (final change in page)
          if (change.kind == 'transferGone') change.id,
      ],
      hasMore: hasMore,
      nextRevision: hasMore ? page.last.revision : null,
      nextId: hasMore ? page.last.id : null,
      manifest: verify && !hasMore ? manifest() : null,
    );
    beforeReply?.call();
    return reply;
  }

  Future<MobileSyncIndexPage> index({
    required String userId,
    required LocalSyncScopeKind kind,
    required String? householdId,
    required String? afterId,
    required int limit,
  }) async {
    indexRequests++;
    if (failIndex) throw const SocketException('offline');
    final source = kind == LocalSyncScopeKind.transfers
        ? {for (final entry in transfers.entries) entry.key: entry.value}
        : rows;
    final ids = [
      for (final entry in source.entries)
        if (entry.value['household_id'] == householdId &&
            (afterId == null || entry.key.compareTo(afterId) > 0))
          entry.key,
    ]..sort();
    return MobileSyncIndexPage(
      revisions: {
        for (final id in ids.take(limit))
          id: source[id]!['sync_revision'] as int,
      },
      hasMore: ids.length > limit,
    );
  }

  Future<List<ExpenseEntry>> fetchRows({
    required String userId,
    required LocalSyncScopeKind kind,
    required List<String> ids,
  }) async {
    rowRequests.add(ids);
    return kind == LocalSyncScopeKind.transfers
        ? [
            for (final id in ids)
              if (transfers.containsKey(id)) ..._transferEntries(id),
          ]
        : [
            for (final id in ids)
              if (rows.containsKey(id)) ExpenseEntry.fromJson(rows[id]!),
          ];
  }
}

void main() {
  late MonekoDatabase database;
  late _Server server;
  late DateTime now;

  /// The Spaces whose views were dropped outside the database, null for all.
  late List<String?> dropped;
  Future<void> dropStoredViews(String? householdId) async =>
      dropped.add(householdId);

  MobileSyncService service({int pageSize = 500, int maxPages = 400}) =>
      MobileSyncService(
        database: database,
        fetchPage: server.pull,
        fetchIndex: server.index,
        fetchRows: server.fetchRows,
        dropStoredViews: dropStoredViews,
        pageSize: pageSize,
        maxPagesPerPass: maxPages,
        recentRefreshCount: 0,
        now: () => now,
      );

  Future<Set<String>> held() async => {
    for (final row in await database.getTransactionsFeedItems(
      const LocalTransactionsFeedQuery(
        userId: _alice,
        householdId: null,
        pageSize: 1000,
      ),
    ))
      row.id,
    for (final row in await database.getTransactionsFeedItems(
      const LocalTransactionsFeedQuery(
        userId: _alice,
        householdId: _space,
        pageSize: 1000,
      ),
    ))
      row.id,
  };

  bool complete(String? householdId) => database.isSyncScopeComplete(
    userId: _alice,
    householdId: householdId,
    includeTransfers: true,
  );

  setUp(() {
    database = MonekoDatabase.inMemory();
    database.bindTransactionSession(_alice);
    server = _Server();
    now = DateTime.utc(2026, 12, 1, 12);
    dropped = [];
  });

  tearDown(() => database.close());

  test(
    'a first sync stores every row, verifies every Space and keeps its place',
    () async {
      server
        ..put(1)
        ..put(2)
        ..put(3, owner: _bob, household: _space)
        ..putTransfer(9);
      final result = await service().sync(userId: _alice);

      expect(result.finished, isTrue);
      expect(result.changedLocally, isTrue);
      expect(result.verified, isTrue);
      expect(await held(), {
        _id(1),
        _id(2),
        _id(3),
        'transfer:${_id(9)}:in',
        'transfer:${_id(9)}:out',
      });
      expect(complete(null), isTrue);
      expect(complete(_space), isTrue);
      expect(database.mobileSyncState(_alice).cursor, server.clock);

      // Nothing changed: the next pull starts at the cursor, moves nothing and
      // does not ask for another comparison.
      final again = await service().sync(userId: _alice);
      expect(server.pulls.last, (cursor: server.clock, verify: false));
      expect(again.changedLocally, isFalse);
      expect(server.indexRequests, 0);
    },
  );

  test(
    'a long pull is paged, survives an interruption and ends on its first horizon',
    () async {
      for (var n = 1; n <= 7; n++) {
        server.put(n);
      }
      final firstHorizon = server.clock;
      final interrupted = await service(
        pageSize: 2,
        maxPages: 2,
      ).sync(userId: _alice);
      expect(interrupted.finished, isFalse);
      expect((await held()).length, 4);
      expect(database.mobileSyncState(_alice).cursor, 0);
      expect(database.mobileSyncState(_alice).resume?.horizon, firstHorizon);

      // A row the pull already passed changes before the pull resumes.
      server.put(1, amount: 999);
      final resumed = await service(pageSize: 2).sync(userId: _alice);
      expect(resumed.finished, isTrue);
      expect((await held()).length, 7);
      // The cursor is the horizon of the first page, so the change that landed
      // meanwhile is still ahead of it.
      expect(database.mobileSyncState(_alice).cursor, firstHorizon);
      expect(database.mobileSyncState(_alice).resume, isNull);
      await service().sync(userId: _alice);
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          _id(1),
        ))?.amountCents,
        999,
      );
    },
  );

  test('the next page is asked for while the last one is stored', () async {
    for (var n = 1; n <= 6; n++) {
      server.put(n);
    }
    final heldWhenAsked = <int>[];
    server.beforeReply = () => heldWhenAsked.add(
      database
          .localSyncScopeRecords(
            scopeKey: localScopeKey(userId: _alice, householdId: null),
            kind: LocalSyncScopeKind.transactions,
          )
          .length,
    );
    final sync = service(pageSize: 2);
    expect((await sync.sync(userId: _alice)).verified, isTrue);
    expect(heldWhenAsked, [0, 0, 2]);
    expect(await held(), {for (var n = 1; n <= 6; n++) _id(n)});
  });

  test('the newest entries are read again with a later comparison, not right '
      'after they arrived', () async {
    server
      ..put(1)
      ..put(2);
    final sync = MobileSyncService(
      database: database,
      dropStoredViews: dropStoredViews,
      fetchPage: server.pull,
      fetchIndex: server.index,
      fetchRows: server.fetchRows,
      now: () => now,
    );
    expect((await sync.sync(userId: _alice)).verified, isTrue);
    expect(server.rowRequests, isEmpty);

    // A merchant's picture changes without a change of the entry.
    now = now.add(const Duration(hours: 13));
    server
      ..put(3)
      ..rows[_id(1)]!['merchant_logo_url'] = 'https://example.test/logo.png';
    final later = await sync.sync(userId: _alice);
    expect(later.verified, isTrue);
    expect(server.rowRequests.single, unorderedEquals([_id(1), _id(2)]));
    final entry = await database.getTransactionByIdOrClientRecordId(_id(1));
    expect(entry?.merchantLogoUrl, 'https://example.test/logo.png');
  });

  group('readers', () {
    late int woken;

    setUp(() {
      woken = 0;
      final changes = database.transactionChanges.listen((_) => woken++);
      addTearDown(changes.cancel);
      for (var n = 1; n <= 7; n++) {
        server.put(n);
      }
    });

    test('look again once after a pull of several pages', () async {
      final revision = database.transactionRevision;
      server.beforeReply = () => expect(woken, 0);
      await service(pageSize: 2).sync(userId: _alice);
      await pumpEventQueue();

      expect(server.pulls, hasLength(4));
      expect(woken, 1);
      // What compares revisions still sees every page as a change.
      expect(database.transactionRevision, revision + 4);

      // A pull without news wakes nobody.
      server.beforeReply = null;
      await service(pageSize: 2).sync(userId: _alice);
      await pumpEventQueue();
      expect(woken, 1);
    });

    test("see the user's own edit at once, also during a pull", () async {
      final wokenBefore = <int>[];
      server.beforeReply = () {
        wokenBefore.add(woken);
        if (wokenBefore.length != 2) return;
        // Made elsewhere in the app, not by the sync.
        Zone.root.run(() {
          unawaited(
            database.upsertTransactions([
              ExpenseEntry.fromJson({...server.rows[_id(1)]!, 'id': _id(50)}),
            ], syncStatus: localSyncStatusLocal),
          );
        });
      };
      await service(pageSize: 2).sync(userId: _alice);
      await pumpEventQueue();
      expect(wokenBefore, [0, 0, 1, 1]);
      expect(woken, 2);
    });

    test('hear what was stored when a later page fails', () async {
      server.beforeReply = () {
        if (server.pulls.length == 3) throw const SocketException('offline');
      };
      await expectLater(
        service(pageSize: 2).sync(userId: _alice),
        throwsA(isA<SocketException>()),
      );
      await pumpEventQueue();
      expect((await held()).length, 4);
      expect(woken, 1);

      server.beforeReply = null;
      await service(pageSize: 2).sync(userId: _alice);
      await pumpEventQueue();
      expect((await held()).length, 7);
      expect(woken, 2);
    });
  });

  test(
    'a write still in flight during a pull is delivered by the next one',
    () async {
      server.put(1);
      // A transaction that started at revision 101 has not committed yet.
      server.inFlight = 101;
      server.clock = 105;
      await service().sync(userId: _alice);
      expect(database.mobileSyncState(_alice).cursor, 101);

      server
        ..put(2, revision: 101)
        ..inFlight = null;
      await service().sync(userId: _alice);
      expect(await held(), {_id(1), _id(2)});
    },
  );

  test(
    'removals reach the device; pending local work is never overwritten',
    () async {
      server
        ..put(1)
        ..put(2)
        ..putTransfer(9);
      await service().sync(userId: _alice);

      final pending = ExpenseEntry.fromJson({
        ...server.rows[_id(2)]!,
        'amount_cents': 4242,
      });
      await database.writeOptimisticTransaction(
        entry: pending,
        clientMutationId: 'edit-2',
        operation: 'update',
        payload: {'functionName': 'update-expense', 'userId': _alice},
      );
      server
        ..remove(1)
        ..removeTransfer(9)
        ..put(2, amount: 1);
      final result = await service().sync(userId: _alice);

      expect(result.changedLocally, isTrue);
      expect(await held(), {_id(2)});
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          _id(2),
        ))?.amountCents,
        4242,
      );
    },
  );

  test('nothing is compared while a local change awaits the server', () async {
    server.put(1);
    await database.writeOptimisticTransaction(
      entry: ExpenseEntry.fromJson({
        ...server.rows[_id(1)]!,
        'id': 'optimistic_1',
        'sync_revision': null,
      }),
      clientMutationId: 'create-1',
      operation: 'create',
      payload: {'functionName': 'save-expense', 'userId': _alice},
    );
    final result = await service().sync(userId: _alice);
    expect(result.finished, isTrue);
    expect(result.verified, isFalse);
    expect(complete(null), isFalse);
    expect(server.indexRequests, 0);
  });

  test(
    'a copy with the right ids but old content is found and repaired',
    () async {
      server
        ..put(1)
        ..put(2);
      await service().sync(userId: _alice);
      expect(complete(null), isTrue);

      // The row changes on the server and the change never reaches the device:
      // the device's cursor is already past it.
      server.clock = 300;
      await service().sync(userId: _alice);
      server.rows[_id(1)]!
        ..['amount_cents'] = 777
        ..['sync_revision'] = 250;
      now = now.add(const Duration(hours: 13));
      final result = await service().sync(userId: _alice);

      expect(server.rowRequests, [
        [_id(1)],
      ]);
      expect(result.verified, isTrue);
      expect(complete(null), isTrue);
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          _id(1),
        ))?.amountCents,
        777,
      );
    },
  );

  test(
    'repair removes rows the server no longer lists and reads missing ones',
    () async {
      server
        ..put(1)
        ..put(2)
        ..put(3, owner: _bob, household: _space);
      await service().sync(userId: _alice);

      // Row 2 disappears, row 4 appears and row 3 changes without any of it
      // being announced: the device's cursor is already past all three.
      server.clock = 300;
      await service().sync(userId: _alice);
      server.rows.remove(_id(2));
      server.put(4, revision: 260);
      server.rows[_id(3)]!['sync_revision'] = 261;
      now = now.add(const Duration(hours: 13));
      final result = await service().sync(userId: _alice);

      expect(result.verified, isTrue);
      expect(await held(), {_id(1), _id(3), _id(4)});
      expect(complete(null), isTrue);
      expect(complete(_space), isTrue);
    },
  );

  test(
    'a Space that still differs after repair is not marked complete',
    () async {
      server.put(1);
      await service().sync(userId: _alice);
      // The server's digest disagrees with its own index.
      final digest = server.manifest;
      now = now.add(const Duration(hours: 13));
      final broken = MobileSyncService(
        database: database,
        dropStoredViews: dropStoredViews,
        fetchPage:
            ({
              required userId,
              required cursor,
              required afterRevision,
              required afterId,
              required limit,
              required verify,
            }) async {
              final page = await server.pull(
                userId: userId,
                cursor: cursor,
                afterRevision: afterRevision,
                afterId: afterId,
                limit: limit,
                verify: verify,
              );
              return MobileSyncPage(
                horizon: page.horizon,
                epoch: page.epoch,
                access: page.access,
                households: page.households,
                manifest: verify
                    ? MobileSyncManifest(
                        transactions: {
                          null: LocalSyncScopeDigest(
                            count: 2,
                            idChecksum: digest().transactions[null]!.idChecksum,
                            revisionChecksum: 1,
                          ),
                        },
                      )
                    : null,
              );
            },
        fetchIndex: server.index,
        fetchRows: server.fetchRows,
        recentRefreshCount: 0,
        now: () => now,
      );
      final result = await broken.sync(userId: _alice);
      expect(result.verified, isFalse);
      expect(complete(null), isFalse);
      // The next pass waits before asking again.
      expect(broken.isVerificationDue(_alice), isFalse);
      now = now.add(const Duration(minutes: 11));
      expect(broken.isVerificationDue(_alice), isTrue);
    },
  );

  test(
    'leaving a Space removes its rows at once and forces a comparison',
    () async {
      server
        ..put(1)
        ..put(3, owner: _bob, household: _space);
      await service().sync(userId: _alice);
      expect(complete(_space), isTrue);

      server
        ..households = {}
        ..access = 'access-2'
        ..rows.remove(_id(3));
      final result = await service().sync(userId: _alice);

      expect(await held(), {_id(1)});
      expect(result.changedLocally, isTrue);
      expect(result.verified, isTrue);
      expect(server.pulls.last.verify, isTrue);
      expect(complete(_space), isFalse);
      expect(complete(null), isTrue);
    },
  );

  test("a left Space takes the caller's own rows along, keeps a save held for "
      'review, and comes back complete after joining again', () async {
    server
      ..put(1)
      ..put(2, household: _space)
      ..put(3, owner: _bob, household: _space);
    await service().sync(userId: _alice);
    final held = ExpenseEntry(
      id: 'optimistic-held',
      userId: _alice,
      householdId: _space,
      amountCents: 900,
      currency: 'EUR',
      date: DateTime(2026, 12),
      createdAt: DateTime.utc(2026, 12),
      type: 'expense',
    );
    await database.writeOptimisticTransaction(
      entry: held,
      clientMutationId: 'held',
      operation: 'create',
      payload: {'transaction': held.toJson()},
    );
    final payload = (await database.getOutboxMutations()).single.payloadJson;
    await database.markMutationNeedsReviewIfPayloadMatches(
      clientMutationId: 'held',
      expectedPayloadJson: payload,
      error: 'SPACE_ACCESS_REVOKED',
    );
    Future<Set<String>> inSpace() async => {
      for (final row in await database.getTransactionsFeedItems(
        const LocalTransactionsFeedQuery(
          userId: _alice,
          householdId: _space,
          pageSize: 1000,
        ),
      ))
        row.id,
    };

    // The server lists a Space's rows to its members only, also the caller's.
    final spaceRows = {
      for (final id in [_id(2), _id(3)]) id: server.rows.remove(id)!,
    };
    server
      ..households = {}
      ..access = 'access-2';
    await service().sync(userId: _alice);
    expect(await inSpace(), isEmpty);
    // Still offered as Save to Personal or Discard.
    expect(
      (await database.getReviewedTransactionCreates(
        _alice,
      )).map((row) => row.clientMutationId),
      ['held'],
    );

    // Discarded; then the caller joins the Space again.
    await database.rollbackOptimisticTransaction(
      optimisticId: held.id,
      clientMutationId: 'held',
      error: 'discarded',
    );
    server
      ..rows.addAll(spaceRows)
      ..households = {_space}
      ..access = 'access-3';
    final result = await service().sync(userId: _alice);
    expect(result.verified, isTrue);
    expect(await inSpace(), {_id(2), _id(3)});
  });

  test('a device that holds own rows of a Space left long ago drops them once '
      'the server notes their removal', () async {
    server
      ..households = {}
      ..put(1)
      ..put(2, household: _space);
    await service().sync(userId: _alice);
    expect(await held(), {_id(1), _id(2)});

    server.remove(2);
    final result = await service().sync(userId: _alice);
    expect(result.changedLocally, isTrue);
    expect(await held(), {_id(1)});
  });

  test('gaining access reads rows that never changed', () async {
    server.put(1);
    await service().sync(userId: _alice);
    // A contact is linked: an old row becomes the caller's without changing.
    server
      ..put(2, revision: 10)
      ..access = 'access-2';
    final result = await service().sync(userId: _alice);
    expect(await held(), {_id(1), _id(2)});
    expect(result.verified, isTrue);
  });

  test(
    'a new server epoch drops copies held for other people and reads again',
    () async {
      server
        ..put(1)
        ..put(2, household: _space)
        ..put(3, owner: _bob, household: _space)
        ..put(4, owner: _bob, household: _space);
      await service().sync(userId: _alice);

      // Bob restricts row 4; the server raises the epoch instead of relying on
      // every device having seen that change.
      server
        ..rows.remove(_id(4))
        ..epoch = 2;
      final result = await service().sync(userId: _alice);

      expect(result.purged, isTrue);
      expect(result.verified, isTrue);
      expect(await held(), {_id(1), _id(2), _id(3)});
      expect(database.mobileSyncState(_alice).epoch, 2);
      expect(dropped, [null]);
    },
  );

  test(
    'a device older than the kept removal notes recovers without losing work',
    () async {
      server
        ..put(1)
        ..put(2)
        ..put(3, owner: _bob, household: _space)
        ..putTransfer(9);
      await service().sync(userId: _alice);
      expect(complete(null), isTrue);

      // Alice saves a row offline; it waits in the outbox.
      final pending = ExpenseEntry.fromJson({
        ...server.rows[_id(1)]!,
        'id': 'optimistic_7',
        'sync_revision': null,
      });
      await database.writeOptimisticTransaction(
        entry: pending,
        clientMutationId: 'create-7',
        operation: 'create',
        payload: {'functionName': 'save-expense', 'userId': _alice},
      );

      // Meanwhile rows are deleted and moved away, and the notes are pruned.
      server
        ..remove(2)
        ..removeTransfer(9)
        ..put(4)
        ..pruneRemovals();
      server.rows.remove(_id(3));
      final result = await service().sync(userId: _alice);

      expect(server.pulls.any((pull) => pull.cursor == 0), isTrue);
      expect(await held(), {_id(1), _id(4), 'optimistic_7'});
      expect(database.mobileSyncState(_alice).recovering, isFalse);
      expect(result.changedLocally, isTrue);
      // Nothing is marked while the save waits.
      expect(complete(null), isFalse);
      expect(
        (await database.getOutboxMutations()).single.clientMutationId,
        'create-7',
      );
    },
  );

  // The server keeps removal notes for 90 days. From the first one it dropped
  // on, no new phone with more than one page of entries got past the first.
  group('once the oldest removal notes are gone, a first sync', () {
    setUp(() {
      for (final n in [1, 2, 3, 8]) {
        server.put(n);
      }
      server
        ..remove(8)
        ..put(4)
        ..put(5)
        ..pruneRemovals();
    });

    test('of several pages brings everything, each page once', () async {
      final result = await service(pageSize: 2).sync(userId: _alice);

      expect(result.finished, isTrue);
      expect(await held(), {for (var n = 1; n < 6; n++) _id(n)});
      expect(complete(null), isTrue);
      expect(server.pulls, hasLength(3));
    });

    test('that was cut off goes on where it stopped', () async {
      await service(pageSize: 2, maxPages: 1).sync(userId: _alice);
      expect(await held(), {_id(1), _id(2)});
      server
        ..remove(1)
        ..put(6);

      final result = await service(pageSize: 2).sync(userId: _alice);

      expect(result.finished, isTrue);
      expect(await held(), {for (var n = 2; n < 7; n++) _id(n)});
      expect(complete(null), isTrue);
      expect(server.pulls, hasLength(4));
    });

    test('that was cut off for longer than notes are kept starts over and '
        'keeps nothing that was deleted meanwhile', () async {
      await service(pageSize: 2, maxPages: 1).sync(userId: _alice);
      server
        ..remove(1)
        ..pruneRemovals();

      final result = await service(pageSize: 2).sync(userId: _alice);

      expect(result.finished, isTrue);
      expect(await held(), {for (var n = 2; n < 6; n++) _id(n)});
      expect(complete(null), isTrue);
      expect(database.mobileSyncState(_alice).recovering, isFalse);
    });

    test('of a phone that was away for longer ends as well', () async {
      await service().sync(userId: _alice);
      server
        ..remove(2)
        ..put(6)
        ..pruneRemovals();

      final result = await service(pageSize: 2).sync(userId: _alice);

      expect(result.finished, isTrue);
      expect(await held(), {
        for (final n in [1, 3, 4, 5, 6]) _id(n),
      });
      expect(complete(null), isTrue);
    });
  });

  test('an interrupted recovery resumes on the next pass', () async {
    server
      ..put(1)
      ..put(2);
    await service().sync(userId: _alice);
    server
      ..remove(2)
      ..pruneRemovals()
      ..failIndex = true;
    await expectLater(
      service().sync(userId: _alice),
      throwsA(isA<SocketException>()),
    );
    expect(database.mobileSyncState(_alice).recovering, isTrue);
    expect(complete(null), isFalse);

    server.failIndex = false;
    await service().sync(userId: _alice);
    expect(database.mobileSyncState(_alice).recovering, isFalse);
    expect(await held(), {_id(1)});
    expect(complete(null), isTrue);
  });

  test(
    "views derived from another member's removed row, or a left Space, go",
    () async {
      server
        ..put(1)
        ..put(3, owner: _bob, household: _space)
        ..put(5, household: _space);
      await service().sync(userId: _alice);
      Future<void> cache(String key) => database.upsertJsonCache(
        namespace: 'home_dashboard_snapshot',
        cacheKey: key,
        payload: const {'rows': []},
      );
      await cache('household:$_space:recent');
      await cache('personal:$_alice:recent');

      // Alice's own shared row: nothing derived from others is affected.
      server.remove(5);
      await service().sync(userId: _alice);
      expect(dropped, isEmpty);
      // Bob restricts or deletes his row.
      server.remove(3);
      await service().sync(userId: _alice);
      expect(dropped, [_space]);
      dropped.clear();

      // Leaving the Space removes its rows and its stored views.
      server
        ..put(6, owner: _bob, household: _space)
        ..households = {}
        ..access = 'access-2';
      final left = await service().sync(userId: _alice);
      expect(left.changedLocally, isTrue);
      expect(dropped, [_space]);
      expect(
        await database.getJsonCache(
          namespace: 'home_dashboard_snapshot',
          cacheKey: 'household:$_space:recent',
        ),
        isNull,
      );
      expect(
        await database.getJsonCache(
          namespace: 'home_dashboard_snapshot',
          cacheKey: 'personal:$_alice:recent',
        ),
        isNotNull,
      );
    },
  );

  group('stored views do not outlive the rows they show', () {
    Future<bool> isStored() async =>
        await database.getJsonCache(
          namespace: 'home_dashboard_snapshot',
          cacheKey: 'household:$_space:recent',
        ) !=
        null;

    setUp(() async {
      server
        ..put(1)
        ..put(3, owner: _bob, household: _space);
      await service().sync(userId: _alice);
      await database.upsertJsonCache(
        namespace: 'home_dashboard_snapshot',
        cacheKey: 'household:$_space:recent',
        payload: const {'rows': []},
      );
    });

    // The next pass goes on behind the page that removed Bob's row.
    test('when a later page of the same pass fails', () async {
      server
        ..remove(3)
        ..put(4);
      var pages = 0;
      server.beforeReply = () {
        if (++pages == 2) throw const SocketException('offline');
      };
      await expectLater(
        service(pageSize: 1).sync(userId: _alice),
        throwsA(isA<SocketException>()),
      );
      expect(await held(), {_id(1)});
      expect(dropped, [_space]);
      expect(await isStored(), isFalse);
    });

    test('when the pull after a new epoch fails', () async {
      server.epoch = 2;
      var pages = 0;
      server.beforeReply = () {
        if (++pages == 2) throw const SocketException('offline');
      };
      await expectLater(
        service().sync(userId: _alice),
        throwsA(isA<SocketException>()),
      );
      expect(await held(), {_id(1)});
      expect(dropped, [null]);
      expect(await isStored(), isFalse);
    });

    test('when only a comparison finds that a row is gone', () async {
      server.rows.remove(_id(3));
      now = now.add(const Duration(days: 1));
      await service().sync(userId: _alice);
      expect(await held(), {_id(1)});
      expect(dropped, [_space]);
      expect(await isStored(), isFalse);
    });

    test('when a phone that was away for long recovers', () async {
      server
        ..remove(3)
        ..put(4)
        ..pruneRemovals();
      await service().sync(userId: _alice);
      expect(await held(), {_id(1), _id(4)});
      expect(dropped, [_space]);
      expect(await isStored(), isFalse);
    });
  });

  test(
    'a reply that arrives after the account changed is not stored',
    () async {
      server.put(1);
      server.beforeReply = () => database.bindTransactionSession(_bob);
      final result = await service().sync(userId: _alice);
      expect(result.finished, isFalse);
      expect(await held(), isEmpty);
      expect(database.mobileSyncState(_alice).cursor, 0);
    },
  );

  test('a failed pull leaves the stored position where it was', () async {
    server.put(1);
    await service().sync(userId: _alice);
    final cursor = database.mobileSyncState(_alice).cursor;
    server.put(2);
    final failing = MobileSyncService(
      database: database,
      dropStoredViews: dropStoredViews,
      fetchPage:
          ({
            required userId,
            required cursor,
            required afterRevision,
            required afterId,
            required limit,
            required verify,
          }) async => throw const SocketException('offline'),
      fetchIndex: server.index,
      fetchRows: server.fetchRows,
    );
    await expectLater(
      failing.sync(userId: _alice),
      throwsA(isA<SocketException>()),
    );
    expect(database.mobileSyncState(_alice).cursor, cursor);
    await service().sync(userId: _alice);
    expect(await held(), {_id(1), _id(2)});
  });

  test('a Shared Space row without an owner is stored and counted', () async {
    server
      ..put(1)
      ..put(5, owner: '', household: _space);
    final result = await service().sync(userId: _alice);
    expect(result.verified, isTrue);
    expect(await held(), {_id(1), _id(5)});
    expect(
      (await database.getTransactionByIdOrClientRecordId(_id(5)))?.userId,
      isNull,
    );
  });

  group('stored rows', () {
    ExpenseEntry row(int revision, {int amount = 100, String? updatedAt}) =>
        ExpenseEntry.fromJson({
          'id': _id(1),
          'user_id': _alice,
          'date': '2026-11-01',
          'amount_cents': amount,
          'currency': 'EUR',
          'created_at': '2026-11-01T00:00:00Z',
          'updated_at': updatedAt ?? '2026-11-01T00:00:00Z',
          if (revision >= 0) 'sync_revision': revision,
        });

    Future<ExpenseEntry?> stored() =>
        database.getTransactionByIdOrClientRecordId(_id(1));

    test('an older revision never replaces a newer one', () async {
      await database.upsertTransactions([row(20, amount: 200)]);
      await database.upsertTransactions([
        row(10, amount: 100, updatedAt: '2026-11-02T00:00:00Z'),
      ]);
      expect((await stored())?.amountCents, 200);
      expect((await stored())?.syncRevision, 20);
    });

    test(
      'the same content at a new revision records the revision silently',
      () async {
        await database.upsertTransactions([row(10)]);
        final revision = database.transactionRevision;
        await database.upsertTransactions([row(11)]);
        expect((await stored())?.syncRevision, 11);
        expect(database.transactionRevision, revision);
      },
    );

    test(
      'a copy without a revision never replaces what the sync delivered',
      () async {
        await database.upsertTransactions([row(10)]);
        final revision = database.transactionRevision;
        // A lookup by id or a list read: other shape, no revision.
        await database.upsertTransactions([
          row(-1, amount: 300, updatedAt: '2026-11-02T00:00:00Z'),
        ]);
        expect((await stored())?.amountCents, 100);
        expect((await stored())?.syncRevision, 10);
        expect(database.transactionRevision, revision);

        // A save reply takes the local write path and applies. The stored
        // revision is now behind the server's, so the next comparison reads
        // the row again.
        await database.upsertTransactions([
          row(-1, amount: 300, updatedAt: '2026-11-02T00:00:00Z'),
        ], preserveLocalPending: false);
        expect((await stored())?.amountCents, 300);
        expect((await stored())?.syncRevision, 10);

        // A row the sync has not delivered yet is still refreshed by reads.
        await database.upsertTransactions([
          ExpenseEntry.fromJson({
            ...row(-1).toJson(),
            'id': _id(2),
            'amount_cents': 5,
          }),
        ]);
        await database.upsertTransactions([
          ExpenseEntry.fromJson({
            ...row(-1, updatedAt: '2026-11-03T00:00:00Z').toJson(),
            'id': _id(2),
            'amount_cents': 6,
          }),
        ]);
        expect(
          (await database.getTransactionByIdOrClientRecordId(
            _id(2),
          ))?.amountCents,
          6,
        );
      },
    );

    test(
      'a recurring list neither deletes nor rewrites series the sync owns',
      () async {
        ExpenseEntry series(String id, int amount, {int? revision}) =>
            ExpenseEntry.fromJson({
              'id': id,
              'user_id': _alice,
              'date': '2026-11-01',
              'amount_cents': amount,
              'currency': 'EUR',
              'is_recurring': true,
              'created_at': '2026-11-01T00:00:00Z',
              'updated_at': '2026-11-01T00:00:00Z',
              if (revision != null) 'sync_revision': revision,
            });
        await database.upsertTransactions([
          series(_id(1), 100, revision: 20),
          series(_id(2), 200, revision: 21),
        ]);
        // An older, revisionless series the list delivered earlier.
        await database.replaceRecurringTransactionsForScope(
          userId: _alice,
          householdId: null,
          entries: [
            series(_id(1), 100, revision: 20),
            series(_id(2), 200, revision: 21),
            series(_id(3), 300),
          ],
        );
        final revision = database.transactionRevision;

        // A filtered list: series 2 left out, series 1 in another shape.
        await database.replaceRecurringTransactionsForScope(
          userId: _alice,
          householdId: null,
          entries: [series(_id(1), 999)],
        );
        final rows = await database.getRecurringTransactions(
          userId: _alice,
          householdId: null,
          limit: 10,
        );
        expect(
          {for (final row in rows) row.id: row.amountCents},
          {_id(1): 100, _id(2): 200},
        );
        // Only the list's own series 3 went, which is a change.
        expect(database.transactionRevision, isNot(revision));
        expect(
          database
              .localSyncScopeDigest(
                scopeKey: localScopeKey(userId: _alice, householdId: null),
                kind: LocalSyncScopeKind.transactions,
              )
              .revisionChecksum,
          41,
        );
      },
    );

    test('removing ids the device never held notifies nobody', () async {
      final revision = database.transactionRevision;
      await database.deleteTransactionsByIds([_id(7), _id(8)]);
      expect(database.transactionRevision, revision);
    });
  });

  test(
    'upgrading the local store drops copies held for other people',
    () async {
      final directory = await Directory.systemTemp.createTemp('sync-upgrade-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/local.sqlite';
      var local = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open(path),
      );
      local.bindTransactionSession(_alice);
      server
        ..put(1)
        ..put(2, household: _space)
        ..put(3, owner: _bob, household: _space)
        ..put(4, owner: _bob, household: _space);
      await local.upsertTransactions([
        for (final json in server.rows.values) ExpenseEntry.fromJson(json),
      ]);
      // Alice has an edit of Bob's row 4 waiting in the outbox.
      await local.writeOptimisticTransaction(
        entry: ExpenseEntry.fromJson({
          ...server.rows[_id(4)]!,
          'amount_cents': 5,
        }),
        clientMutationId: 'edit-4',
        operation: 'update',
        payload: {'functionName': 'update-expense', 'userId': _alice},
      );
      local.markSyncScope(
        userId: _alice,
        scopeKey: 'household:$_space',
        kind: LocalSyncScopeKind.transactions,
        isComplete: true,
      );
      await local.setSyncCursorValue(
        entityName: 'mobile_delta_v5',
        scopeKey: '$_alice:all',
        cursor: '{"changedAt":"2026-11-01T00:00:00Z"}',
      );
      await local.upsertJsonCache(
        namespace: 'home_dashboard_snapshot',
        cacheKey: 'k',
        payload: const {'rows': []},
      );
      await local.upsertJsonCache(
        namespace: 'currency_rates',
        cacheKey: 'k',
        payload: const {'rates': {}},
      );
      await local.upsertJsonCache(
        namespace: localHouseholdSettlementAcknowledgementNamespace,
        cacheKey: 'k',
        payload: const {'acknowledged': true},
      );
      await local.close();
      sqlite3.open(path)
        ..execute('PRAGMA user_version = 15')
        ..dispose();

      local = MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path));
      addTearDown(local.close);
      local.bindTransactionSession(_alice);
      final ids = {
        for (final scope in [null, _space])
          for (final row in await local.getTransactionsFeedItems(
            LocalTransactionsFeedQuery(
              userId: _alice,
              householdId: scope,
              pageSize: 100,
            ),
          ))
            row.id,
      };
      // Her own rows stay, Bob's confirmed row is gone, and the row with her
      // queued edit is kept with its outbox entry.
      expect(ids, {_id(1), _id(2), _id(4)});
      expect(
        (await local.getOutboxMutations()).single.clientMutationId,
        'edit-4',
      );
      expect(
        local.isSyncScopeComplete(userId: _alice, householdId: _space),
        isFalse,
      );
      expect(
        await local.getSyncCursorValue(
          entityName: 'mobile_delta_v5',
          scopeKey: '$_alice:all',
        ),
        isNull,
      );
      expect(
        await local.getJsonCache(
          namespace: 'home_dashboard_snapshot',
          cacheKey: 'k',
        ),
        isNull,
      );
      expect(
        await local.getJsonCache(namespace: 'currency_rates', cacheKey: 'k'),
        isNotNull,
      );
      expect(
        await local.getJsonCache(
          namespace: localHouseholdSettlementAcknowledgementNamespace,
          cacheKey: 'k',
        ),
        isNotNull,
      );
    },
  );

  test('the update to schema 18 reads the payments of banks once more, and '
      'shows everything until then', () async {
    final directory = await Directory.systemTemp.createTemp('schema-18-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/moneko.db';
    await database.close();
    database = MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path))
      ..bindTransactionSession(_alice);
    server
      ..put(1)
      ..put(2)
      ..put(3, household: _space)
      ..put(4)
      ..putTransfer(9);
    server.rows[_id(2)]!['bank_account_id'] = 'bank-1';
    // Its bank is gone, but what it was found to be is not.
    server.rows[_id(3)]!['analytics_class'] = 'transfer_out';
    server.rows[_id(4)]!['bank_account_id'] = 'bank-1';
    await service().sync(userId: _alice);
    // An edit of a payment waits to be sent.
    await database.writeOptimisticTransaction(
      entry: ExpenseEntry.fromJson({
        ...server.rows[_id(4)]!,
        'amount_cents': 4242,
      }),
      clientMutationId: 'edit-4',
      operation: 'update',
      payload: {'functionName': 'update-expense', 'userId': _alice},
    );
    final before = await held();
    await database.close();

    sqlite3.open(path)
      ..execute('ALTER TABLE local_transactions DROP COLUMN provider_pending')
      ..execute(
        'ALTER TABLE local_transactions DROP COLUMN classification_source',
      )
      ..execute('ALTER TABLE local_transactions DROP COLUMN has_bank_match')
      ..execute('PRAGMA user_version = 17')
      ..dispose();
    database = MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path))
      ..bindTransactionSession(_alice);
    Future<ExpenseEntry> stored(int n) async =>
        (await database.getTransactionByIdOrClientRecordId(_id(n)))!;

    // Offline, nothing is missing and nothing is taken for incomplete.
    expect(await held(), before);
    expect(complete(null), isTrue);
    expect(complete(_space), isTrue);
    expect((await stored(2)).classificationSource, isNull);
    expect((await stored(4)).amountCents, 4242);
    expect(await database.getOutboxMutations(), hasLength(1));

    // The server says the new fields without a new revision of any row.
    for (final n in [2, 3, 4]) {
      server.rows[_id(n)]!.addAll({
        'provider_pending': n == 2,
        'classification_source': 'plaid_pfc_v2',
        'has_bank_match': n == 3,
      });
    }
    server.rows[_id(4)]!['amount_cents'] = 4242;
    await database.markOptimisticTransactionUpdateSynced(
      clientMutationId: 'edit-4',
      entry: ExpenseEntry.fromJson(server.rows[_id(4)]!),
    );
    server.rowRequests.clear();
    final result = await service().sync(userId: _alice);
    expect(result.verified, isTrue);
    // Only those of a bank, and no transfer between wallets.
    expect(server.rowRequests.expand((ids) => ids).toSet(), {_id(2), _id(3)});
    expect((await stored(2)).providerPending, isTrue);
    expect((await stored(2)).classificationSource, 'plaid_pfc_v2');
    expect((await stored(3)).hasBankMatch, isTrue);

    server.rowRequests.clear();
    now = now.add(const Duration(hours: 13));
    await service().sync(userId: _alice);
    expect(server.rowRequests, isEmpty);
  });
}
