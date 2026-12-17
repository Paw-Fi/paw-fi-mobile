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

const _rowId = '00000000-0000-4000-8000-0000000000a1';

/// A queued edit the server refuses restores the row it was made from. While
/// it was pending, the delta skipped that row, so the restored copy is checked
/// against the server: a row deleted elsewhere is not brought back, and a row
/// changed elsewhere shows the newer values.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The server's rows, by id; a missing id was deleted.
  final server = <String, Map<String, dynamic>>{};
  var editStatus = 404;
  var rowsAvailable = true;
  final rowReads = <List<Object?>>[];
  var deleteCalls = 0;
  var editCalls = 0;
  var deleteAnswersBatchRefusal = false;

  http.Response reply(http.Request request, int status, Object body) =>
      http.Response(
        jsonEncode(body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );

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
        if (path.endsWith('/functions/v1/update-expense')) {
          editCalls += 1;
          return reply(request, editStatus, {
            'success': false,
            'code': editStatus == 404 ? 'NOT_FOUND' : 'VALIDATION_ERROR',
            'error': 'refused',
          });
        }
        if (path.endsWith('/functions/v1/delete-expense')) {
          deleteCalls += 1;
          if (deleteAnswersBatchRefusal) {
            return reply(request, 200, {
              'success': false,
              'deletedCount': 0,
              'failedCount': 1,
              'failedIds': [_rowId],
            });
          }
          return reply(request, 403, {
            'success': false,
            'code': 'UNAUTHORIZED',
            'error': 'You do not have permission to delete this expense',
          });
        }
        if (path.endsWith('/rest/v1/rpc/mobile_sync_rows_v1')) {
          final ids = List<Object?>.from(body['p_ids'] as List);
          rowReads.add(ids);
          if (!rowsAvailable) return reply(request, 503, {'message': 'down'});
          return reply(request, 200, {
            'rows': [
              for (final id in ids)
                if (server[id] != null) server[id],
            ],
          });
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
    rowReads.clear();
    deleteCalls = 0;
    editCalls = 0;
    deleteAnswersBatchRefusal = false;
    editStatus = 404;
    rowsAvailable = true;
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

  Map<String, dynamic> serverRow({required int amountCents, int revision = 1}) {
    return {
      ...ExpenseEntry(
        id: _rowId,
        userId: 'owner',
        amountCents: amountCents,
        currency: 'EUR',
        category: 'groceries',
        date: DateTime(2026, 10, 12),
        createdAt: DateTime.utc(2026, 10, 12, 8),
        type: 'expense',
      ).toJson(),
      'id': _rowId,
      'user_id': 'owner',
      'sync_revision': revision,
    };
  }

  /// The row as the device confirmed it, then a queued edit of its amount.
  Future<void> editConfirmedRow() async {
    final confirmed = ExpenseEntry.fromJson(serverRow(amountCents: 3300));
    await db.upsertTransactions([confirmed]);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: confirmed,
      updatedEntry: confirmed.copyWith(amountCents: 3500),
      clientMutationId: 'edit-1',
      payload: {
        'userId': 'owner',
        'expenseId': _rowId,
        'updates': {'amount_cents': 3500},
      },
    );
  }

  Future<ExpenseEntry?> local() =>
      db.getTransactionByIdOrClientRecordId(_rowId);

  test(
    'a refused edit of a row deleted elsewhere does not restore it',
    () async {
      await start();
      await editConfirmedRow();
      // Deleted on another device: the server no longer lists the row.

      await coordinator.drainOutbox();

      expect(rowReads, [
        [_rowId],
      ]);
      expect(await local(), isNull);
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(
        container.read(appMutationErrorProvider)?.feature,
        transactionEditErrorFeature,
        reason: 'the refused edit is still reported',
      );
    },
  );

  test('a refused edit restores the newer row another device saved', () async {
    await start();
    editStatus = 400;
    server[_rowId] = serverRow(amountCents: 3700, revision: 2);
    await editConfirmedRow();

    await coordinator.drainOutbox();

    final row = (await local())!;
    expect(row.amountCents, 3700);
    expect(row.syncRevision, 2);
  });

  test('a refused edit of an unchanged row restores the original', () async {
    await start();
    editStatus = 400;
    server[_rowId] = serverRow(amountCents: 3300);
    await editConfirmedRow();

    await coordinator.drainOutbox();

    expect((await local())!.amountCents, 3300);
  });

  test('when the server cannot be asked, the original is restored and the '
      'next sync compares its Space', () async {
    await start();
    rowsAvailable = false;
    final scopeKey = localScopeKey(userId: 'owner', householdId: null);
    db.markSyncScope(
      userId: 'owner',
      scopeKey: scopeKey,
      kind: LocalSyncScopeKind.transactions,
      isComplete: true,
    );
    expect(db.completeSyncScopeKeys('owner'), isNotEmpty);
    await editConfirmedRow();

    await coordinator.drainOutbox();

    expect((await local())!.amountCents, 3300);
    expect(db.completeSyncScopeKeys('owner'), isEmpty);
  });

  Future<void> deleteConfirmedRow() async {
    final confirmed = ExpenseEntry.fromJson(serverRow(amountCents: 3300));
    await db.upsertTransactions([confirmed]);
    await db.writeOptimisticTransactionDelete(
      entries: [confirmed],
      clientMutationId: 'delete-1',
      payload: {
        'userId': 'owner',
        'expenseIds': [_rowId],
      },
    );
    expect(await local(), isNull);
  }

  test('a queued delete the server refuses is cancelled and the row restored '
      'on the first attempt', () async {
    await start();
    // Still on the server (for example, the user lost the right to delete it).
    server[_rowId] = serverRow(amountCents: 3300);
    await deleteConfirmedRow();

    await coordinator.drainOutbox();

    expect(deleteCalls, 1);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
      reason: 'final at once, not after the retry budget',
    );
    expect((await local())?.amountCents, 3300);
    expect(container.read(appMutationErrorProvider), isNotNull);
  });

  test(
    'a refused delete of a row deleted elsewhere does not restore it',
    () async {
      await start();
      await deleteConfirmedRow();
      // Gone from the server: nothing to bring back.

      await coordinator.drainOutbox();

      expect(rowReads, [
        [_rowId],
      ]);
      expect(await local(), isNull);
    },
  );

  test(
    'a delete answered "every row refused" (200, failedIds) is final',
    () async {
      await start();
      deleteAnswersBatchRefusal = true;
      server[_rowId] = serverRow(amountCents: 3300);
      await deleteConfirmedRow();

      await coordinator.drainOutbox();

      expect(deleteCalls, 1);
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect((await local())?.amountCents, 3300);
    },
  );

  test('an empty Portfolio edit queued by 6.0.0 completes without a request '
      'or an error', () async {
    // Ticket 2026-12-17: update-expense refused `updates: {}` (400 "updates
    // object is required...") and the app showed it as an error.
    await start();
    editStatus = 400;
    final confirmed = ExpenseEntry.fromJson(serverRow(amountCents: 3300));
    await db.upsertTransactions([confirmed]);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: confirmed,
      updatedEntry: confirmed,
      clientMutationId: 'edit-empty',
      payload: {
        'userId': 'owner',
        'expenseId': _rowId,
        'updates': <String, dynamic>{},
        'extraBody': {'isPortfolio': true},
      },
    );

    await coordinator.drainOutbox();

    expect(editCalls, 0);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
    expect(container.read(appMutationErrorProvider), isNull);
    final row = (await local())!;
    expect(row.amountCents, 3300);
    expect(await db.getActiveManualTransactionMutations('owner'), isEmpty);
  });
}
