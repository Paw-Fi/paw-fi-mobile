import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

/// Queued edits carry the values they were made from, and a late edit shows
/// the newer server values instead of overwriting them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = <String, Map<String, dynamic>>{};
  final transfers = <String, Map<String, dynamic>>{};
  final bodies = <Map<String, dynamic>>[];

  http.Response json(http.Request request, Object body) => http.Response(
    jsonEncode(body),
    200,
    request: request,
    headers: {'content-type': 'application/json'},
  );

  // The server's rule, for one field: a baseline that no longer matches,
  // with a stored value other than the requested one, keeps the stored value.
  bool stale(
    Map<String, dynamic> stored,
    Map<String, dynamic>? baseline,
    String field,
    Object? requested,
  ) =>
      baseline != null &&
      baseline.containsKey(field) &&
      stored[field] != requested &&
      stored[field] != baseline[field];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        if (path.endsWith('/update-expense')) {
          final updates = Map<String, dynamic>.from(body['updates'] as Map);
          if (updates['category'] == 'invalid') {
            return http.Response(
              jsonEncode({
                'success': false,
                'code': 'VALIDATION_ERROR',
                'error': 'Invalid category',
              }),
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          final baseline = body['baseline'] as Map<String, dynamic>?;
          final row = server[body['expenseId']]!;
          final conflicts = [
            for (final entry in updates.entries)
              if (stale(row, baseline, entry.key, entry.value)) entry.key,
          ];
          for (final entry in updates.entries) {
            if (!conflicts.contains(entry.key)) row[entry.key] = entry.value;
          }
          // As clear_stale_merchant_identity does when the note changes.
          if (updates.containsKey('raw_text') &&
              !conflicts.contains('raw_text') &&
              !updates.containsKey('merchant_id')) {
            row['merchant_id'] = null;
          }
          return json(request, {
            'success': true,
            'data': row,
            if (conflicts.isNotEmpty) 'conflicts': conflicts,
          });
        }
        if (path.endsWith('/update-transactions-batch')) {
          final ids = List<String>.from(body['transactionIds'] as List);
          final updates = Map<String, dynamic>.from(body['updates'] as Map);
          final baselines = body['baselinesById'] as Map<String, dynamic>?;
          final conflictsById = <String, List<String>>{};
          for (final id in ids) {
            final row = server[id]!;
            final baseline = baselines?[id] as Map<String, dynamic>?;
            for (final entry in updates.entries) {
              if (stale(row, baseline, entry.key, entry.value)) {
                (conflictsById[id] ??= []).add(entry.key);
              } else {
                row[entry.key] = entry.value;
              }
            }
          }
          return json(request, {
            'success': true,
            'data': [for (final id in ids) server[id]!],
            if (conflictsById.isNotEmpty) 'conflictsById': conflictsById,
          });
        }
        if (path.endsWith('/update-wallet-transfer')) {
          // A transfer is one unit: a baseline that no longer matches keeps
          // the stored transfer.
          final stored = transfers[body['transferId']]!;
          final baseline = body['baseline'] as Map<String, dynamic>?;
          if (baseline != null &&
              stored['amount_cents'] != body['amountCents'] &&
              stored['amount_cents'] != baseline['amount_cents']) {
            return json(request, {
              'success': true,
              'applied': false,
              'data': stored,
              'conflicts': ['amount_cents'],
            });
          }
          stored['amount_cents'] = body['amountCents'];
          return json(request, {'success': true, 'data': stored});
        }
        return http.Response('{}', 404, request: request);
      }),
    );
  });

  late MonekoDatabase db;
  late SyncCoordinator coordinator;
  late ProviderContainer container;

  Future<void> start() async {
    server.clear();
    transfers.clear();
    bodies.clear();
    db = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final live = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    coordinator = SyncCoordinator(
      database: db,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelled: live.onMutationCancelled,
    );
  }

  Future<ExpenseEntry> confirmed(String id, {String? merchantId}) async {
    final entry = ExpenseEntry(
      id: id,
      userId: 'owner',
      amountCents: 14600,
      currency: 'INR',
      category: 'food',
      date: DateTime(2026, 11, 21),
      createdAt: DateTime.utc(2026, 11, 21, 8),
      type: 'expense',
      merchantId: merchantId,
    );
    server[id] = {...entry.toJson(), 'id': id, 'user_id': 'owner'};
    await db.upsertTransactions([entry]);
    return entry;
  }

  // By id: the recent-transactions feed leaves recurring series out.
  Future<ExpenseEntry> local(String id) async =>
      (await db.getTransactionByIdOrClientRecordId(id))!;

  Future<void> edit(String id, String key, String category) async {
    final current = await local(id);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: current,
      updatedEntry: current.copyWith(category: category),
      clientMutationId: key,
      payload: {
        'userId': 'owner',
        'expenseId': id,
        'updates': {'category': category},
      },
    );
  }

  Future<void> editFields(
    String id,
    String key,
    Map<String, dynamic> updates,
    ExpenseEntry Function(ExpenseEntry) apply,
  ) async {
    final current = await local(id);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: current,
      updatedEntry: apply(current),
      clientMutationId: key,
      payload: {'userId': 'owner', 'expenseId': id, 'updates': updates},
    );
  }

  Future<void> batch(List<String> ids, String key, String category) async {
    final originals = [for (final id in ids) await local(id)];
    await db.writeOptimisticTransactionBatchUpdate(
      originalEntries: originals,
      updatedEntries: [
        for (final entry in originals) entry.copyWith(category: category),
      ],
      clientMutationId: key,
      payload: {
        'userId': 'owner',
        'transactionIds': ids,
        'updates': {'category': category},
      },
    );
  }

  test('an edit of a synced row sends the values it was made from', () async {
    await start();
    await confirmed('t1');
    await edit('t1', 'm1', 'groceries');
    await coordinator.drainOutbox();

    expect(bodies.single['baseline'], {'category': 'food'});
    expect((await local('t1')).category, 'groceries');
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test(
    'an edit queued behind another sends the confirmed result of the first',
    () async {
      await start();
      await confirmed('t1');
      await edit('t1', 'm1', 'groceries');
      await edit('t1', 'm2', 'snacks');
      final queued = await db.getOutboxMutations();
      expect(
        (jsonDecode(queued.last.payloadJson) as Map)['baselineConfirmed'],
        isFalse,
        reason: 'made from a row that was not confirmed yet',
      );

      await coordinator.drainOutbox();

      expect(bodies.map((body) => body['baseline']), [
        {'category': 'food'},
        {'category': 'groceries'},
      ]);
      expect((await local('t1')).category, 'snacks');
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  test('a late edit keeps the newer server value and says so', () async {
    await start();
    await confirmed('t1');
    await edit('t1', 'm1', 'groceries');
    // Another device recategorized the transaction before this edit arrived.
    server['t1']!['category'] = 'transport';

    await coordinator.drainOutbox();

    final row = await local('t1');
    expect(row.category, 'transport');
    expect(
      (await db.getOutboxMutations()).map((mutation) => mutation.status),
      [localMutationStatusSynced],
      reason: 'settled, not retried',
    );
    final notice = container.read(appMutationErrorProvider)!;
    expect(notice.feature, transactionEditKeptNewerFeature);
    expect(notice.ownerId, 'owner');
  });

  test('a batch edit sends each row\'s values and shows kept rows', () async {
    await start();
    await confirmed('t1');
    await confirmed('t2');
    await batch(['t1', 't2'], 'b1', 'groceries');
    server['t2']!['category'] = 'transport';

    await coordinator.drainOutbox();

    expect(bodies.single['baselinesById'], {
      't1': {'category': 'food'},
      't2': {'category': 'food'},
    });
    expect((await local('t1')).category, 'groceries');
    expect((await local('t2')).category, 'transport');
    expect(
      container.read(appMutationErrorProvider)!.feature,
      transactionEditKeptNewerFeature,
    );
  });

  test('a late transfer edit keeps the newer transfer and says so', () async {
    await start();
    const transferId = '00000000-0000-4000-8000-000000000001';
    List<ExpenseEntry> legs(int amountCents) => [
      for (final direction in ['out', 'in'])
        ExpenseEntry.fromJson({
          'id': 'transfer:$transferId:$direction',
          'user_id': 'owner',
          'date': '2026-10-01',
          'amount_cents': amountCents,
          'currency': 'USD',
          'category': 'transfers',
          'account_id': direction == 'out' ? 'from' : 'to',
          'type': direction == 'out' ? 'expense' : 'income',
          'created_at': '2026-10-01T01:00:00Z',
          'analytics_class': 'transfer_$direction',
          'analytics_is_final': true,
          'analytics_spending_multiplier': 0,
          'analytics_counts_toward_income': false,
        }),
    ];
    await db.upsertTransactions(legs(1000));
    // Another device changed the amount after this device saw 10.00.
    transfers[transferId] = {
      'id': transferId,
      'from_account_id': 'from',
      'to_account_id': 'to',
      'amount_cents': 1500,
      'currency': 'USD',
      'date': '2026-10-01',
      'time': null,
      'note': null,
      'created_by_user_id': 'owner',
      'created_at': '2026-10-01T01:00:00Z',
    };
    await db.writeOptimisticWalletTransferUpdate(
      originalEntries: legs(1000),
      updatedEntries: legs(1200),
      clientMutationId: 'tr1',
      transferId: transferId,
      payload: {
        'functionName': 'update-wallet-transfer',
        'userId': 'owner',
        'requestBody': {
          'transferId': transferId,
          'fromAccountId': 'from',
          'toAccountId': 'to',
          'amountCents': 1200,
          'currency': 'USD',
          'date': '2026-10-01',
          'time': null,
          'baseline': {
            'from_account_id': 'from',
            'to_account_id': 'to',
            'amount_cents': 1000,
            'currency': 'USD',
            'date': '2026-10-01',
            'time': null,
            'note': null,
          },
        },
        'affectedWalletIds': ['from', 'to'],
      },
    );

    await coordinator.drainOutbox();

    expect(bodies.single['baseline'], isA<Map>());
    final out = await db.getTransactionByIdOrClientRecordId(
      'transfer:$transferId:out',
    );
    expect(out?.amountCents, 1500);
    expect(
      container.read(appMutationErrorProvider)?.feature,
      transactionEditKeptNewerFeature,
    );
  });

  test(
    'a second queued edit cannot undo what another device changed meanwhile',
    () async {
      await start();
      await confirmed('t1');
      // Offline: a category edit, then a note edit that, like the edit
      // sheet, also sends the category it shows.
      await edit('t1', 'm1', 'groceries');
      await editFields(
        't1',
        'm2',
        {'raw_text': 'note', 'category': 'groceries'},
        (row) => row.copyWith(rawText: 'note', category: 'groceries'),
      );
      // Another device recategorizes before this device reconnects.
      server['t1']!['category'] = 'transport';

      await coordinator.drainOutbox();

      // The second edit compares the category with what this device saw,
      // not with the value the first edit's reply kept.
      expect(bodies.last['baseline'], {'category': 'food', 'raw_text': null});
      final row = await local('t1');
      expect(row.category, 'transport');
      expect(row.rawText, 'note');
    },
  );

  test(
    'a recurring series edit, and the edit queued behind a rejected one, '
    'send no baseline',
    () async {
      await start();
      final series = ExpenseEntry(
        id: 's1',
        userId: 'owner',
        amountCents: 1500,
        currency: 'INR',
        category: 'food',
        date: DateTime(2026, 11, 21),
        createdAt: DateTime.utc(2026, 11, 21, 8),
        type: 'expense',
        isRecurring: true,
      );
      server['s1'] = {...series.toJson(), 'id': 's1', 'user_id': 'owner'};
      await db.upsertTransactions([series]);
      // The first edit is rejected by the server; the second was queued
      // behind it.
      await edit('s1', 'r1', 'invalid');
      await editFields(
        's1',
        'r2',
        {'raw_text': 'note'},
        (row) => row.copyWith(rawText: 'note'),
      );

      await coordinator.drainOutbox();

      final sent = [
        for (final body in bodies)
          if (body['expenseId'] == 's1') body,
      ];
      expect(sent, hasLength(2));
      // A series' local copy is not the server row; a rejected edit's
      // unconfirmed baseline is not passed on as confirmed.
      expect(sent.map((body) => body.containsKey('baseline')), [false, false]);
      expect((await local('s1')).rawText, 'note');
    },
  );

  test(
    'what the first edit changed as a side effect is not a conflict for the next',
    () async {
      await start();
      await confirmed('t1', merchantId: 'm-old');
      // A note edit (the server then clears the merchant identity), and a
      // merchant pick queued behind it.
      await editFields(
        't1',
        'n1',
        {'raw_text': 'note'},
        (row) => row.copyWith(rawText: 'note'),
      );
      await editFields(
        't1',
        'n2',
        {'merchant_id': 'm-new'},
        (row) => row.copyWith(merchantId: 'm-new'),
      );

      await coordinator.drainOutbox();

      expect(server['t1']!['merchant_id'], 'm-new');
      expect((await local('t1')).merchantId, 'm-new');
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  test(
    'an edit queued behind a batch that touched the row sends no baseline',
    () async {
      await start();
      await confirmed('t1');
      await edit('t1', 'e1', 'groceries');
      await batch(['t1'], 'b1', 'snacks');
      await editFields(
        't1',
        'e2',
        {'raw_text': 'note'},
        (row) => row.copyWith(rawText: 'note'),
      );

      await coordinator.drainOutbox();

      final second = bodies.lastWhere(
        (body) => (body['updates'] as Map?)?.containsKey('raw_text') == true,
      );
      expect(second.containsKey('baseline'), isFalse);
      expect((await local('t1')).rawText, 'note');
    },
  );

  test(
    'a change synced while the edit screen was open is not overwritten',
    () async {
      await start();
      final shown = await confirmed('t1');
      // Another device's date change arrives through sync while the screen
      // still shows the old row.
      server['t1']!['date'] = '2026-11-25';
      await db.upsertTransactions([shown.copyWith(date: DateTime(2026, 11, 25))]);
      final stored = await local('t1');
      // The screen re-sends the date it shows with the category the user
      // changed.
      await db.writeOptimisticTransactionUpdate(
        originalEntry: stored,
        updatedEntry: stored.copyWith(category: 'groceries'),
        displayedEntry: shown,
        clientMutationId: 's1',
        payload: {
          'userId': 'owner',
          'expenseId': 't1',
          'updates': {'category': 'groceries', 'date': '2026-11-21'},
        },
      );

      await coordinator.drainOutbox();

      expect(bodies.single['baseline'], {
        'category': 'food',
        'date': '2026-11-21',
        'created_at': '2026-11-21T08:00:00.000Z',
      });
      expect(server['t1']!['date'], '2026-11-25');
      expect(server['t1']!['category'], 'groceries');
    },
  );

  test(
    "the screen's preview of an edit confirmed meanwhile is no conflict",
    () async {
      await start();
      await confirmed('t1', merchantId: 'm-old');
      await editFields(
        't1',
        'p1',
        {'raw_text': 'note'},
        (row) => row.copyWith(rawText: 'note'),
      );
      // The edit screen opens on the preview of that pending edit...
      final shown = await local('t1');
      expect(shown.merchantId, 'm-old');
      // ...which is confirmed while it is open (the server cleared the
      // merchant identity as the note changed).
      await coordinator.drainOutbox();
      final stored = await local('t1');
      expect(stored.merchantId, isNull);

      await db.writeOptimisticTransactionUpdate(
        originalEntry: stored,
        updatedEntry: stored.copyWith(merchantId: 'm-new'),
        displayedEntry: shown,
        clientMutationId: 'p2',
        payload: {
          'userId': 'owner',
          'expenseId': 't1',
          'updates': {'merchant_id': 'm-new'},
        },
      );
      await coordinator.drainOutbox();

      expect(server['t1']!['merchant_id'], 'm-new');
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  group('transactionEditBaseline', () {
    final original = {
      'id': 't1',
      'category': 'food',
      'household_id': 'h1',
      'account_id': null,
      'created_at': '2026-11-21T16:00:00.000+08:00',
    };

    test('is sent only for a confirmed original', () {
      final updates = {'category': 'groceries'};
      expect(
        transactionEditBaseline({'originalEntry': original}, updates),
        isNull,
      );
      expect(
        transactionEditBaseline({
          'originalEntry': original,
          'baselineConfirmed': false,
        }, updates),
        isNull,
      );
      expect(
        transactionEditBaseline({
          'originalEntry': original,
          'baselineConfirmed': true,
        }, updates),
        {'category': 'food'},
      );
    });

    test('names columns, keeps nulls and sends instants with an offset', () {
      expect(
        transactionEditBaseline(
          {'originalEntry': original, 'baselineConfirmed': true},
          {
            'householdId': 'h2',
            'accountId': 'a1',
            'created_at': '2026-11-22T09:00:00Z',
            'payer_user_id': 'u2',
          },
        ),
        {
          'household_id': 'h1',
          'account_id': null,
          'created_at': '2026-11-21T08:00:00.000Z',
        },
      );
    });

    test('names the field that goes with an edited amount or date', () {
      const confirmedRow = {
        'id': 't1',
        'amount_cents': 1200,
        'currency': 'MYR',
        'date': '2026-11-21',
        'created_at': '2026-11-21T16:00:00.000+08:00',
      };
      final payload = {'originalEntry': confirmedRow, 'baselineConfirmed': true};
      expect(transactionEditBaseline(payload, {'amount_cents': 1500}), {
        'amount_cents': 1200,
        'currency': 'MYR',
      });
      expect(transactionEditBaseline(payload, {'date': '2026-11-22'}), {
        'date': '2026-11-21',
        'created_at': '2026-11-21T08:00:00.000Z',
      });
    });

    test('is null when the edit changes nothing the original describes', () {
      expect(
        transactionEditBaseline(
          {'originalEntry': original, 'baselineConfirmed': true},
          {'payer_user_id': 'u2'},
        ),
        isNull,
      );
    });
  });
}
