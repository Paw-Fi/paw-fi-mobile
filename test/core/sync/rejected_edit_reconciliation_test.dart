import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

const _rowId = '00000000-0000-4000-8000-0000000000a1';
const _seriesId = '00000000-0000-4000-8000-0000000000b1';

/// A queued edit the server refuses restores the row it was made from. While
/// it was pending, the delta skipped that row, so the restored copy is checked
/// against the server: a row deleted elsewhere is not brought back, and a row
/// changed elsewhere shows the newer values.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The server's rows, by id; a missing id was deleted.
  final server = <String, Map<String, dynamic>>{};
  var editStatus = 404;
  String? editReason;
  var rowsAvailable = true;
  final rowReads = <List<Object?>>[];
  var deleteCalls = 0;
  var editCalls = 0;
  var deleteAnswersBatchRefusal = false;
  var deleteStatus = 403;
  var deleteCode = 'UNAUTHORIZED';
  var seriesDeleteStatus = 403;
  String? seriesDeleteCode;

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
        if (path.endsWith('/functions/v1/update-expense') ||
            path.endsWith('/functions/v1/update-transactions-batch')) {
          editCalls += 1;
          return reply(request, editStatus, {
            'success': false,
            'code': editStatus == 404 ? 'NOT_FOUND' : 'VALIDATION_ERROR',
            'error': 'refused',
            if (editReason != null) 'reason': editReason,
          });
        }
        if (path.endsWith('/functions/v1/delete-recurring-template')) {
          return reply(request, seriesDeleteStatus, {
            'success': false,
            if (seriesDeleteCode != null) 'code': seriesDeleteCode,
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
          if (deleteStatus == 404) {
            return reply(request, 404, {'error': 'Expense not found'});
          }
          return reply(request, deleteStatus, {
            'success': false,
            'code': deleteCode,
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
    deleteStatus = 403;
    deleteCode = 'UNAUTHORIZED';
    editStatus = 404;
    editReason = null;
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

  for (final isBatch in [false, true]) {
    test('an edit that picked an archived wallet is final and says so '
        '(batch: $isBatch)', () async {
      await start();
      editStatus = 400;
      editReason = 'WALLET_UNAVAILABLE';
      server[_rowId] = serverRow(amountCents: 3300);
      final confirmed = ExpenseEntry.fromJson(serverRow(amountCents: 3300));
      final moved = confirmed.copyWith(accountId: 'archived');
      await db.upsertTransactions([confirmed]);
      if (isBatch) {
        await db.writeOptimisticTransactionBatchUpdate(
          originalEntries: [confirmed],
          updatedEntries: [moved],
          clientMutationId: 'edit-1',
          payload: {
            'userId': 'owner',
            'transactionIds': [_rowId],
            'updates': {'account_id': 'archived'},
          },
        );
      } else {
        await db.writeOptimisticTransactionUpdate(
          originalEntry: confirmed,
          updatedEntry: moved,
          clientMutationId: 'edit-1',
          payload: {
            'userId': 'owner',
            'expenseId': _rowId,
            'updates': {'account_id': 'archived'},
          },
        );
      }

      await coordinator.drainOutbox();

      expect(editCalls, 1);
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect((await local())!.walletId, isNull);
      expect(
        container.read(appMutationErrorProvider)?.code,
        walletUnavailableCode,
      );
    });
  }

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

  /// A series and its stored payment, deleted together on this device.
  Future<void> deleteSeries() async {
    final payment = {
      ...serverRow(amountCents: 3000),
      'parent_recurring_id': _seriesId,
      'scheduled_occurrence_date': '2026-10-12',
    };
    final series = {
      ...serverRow(amountCents: 3000),
      'id': _seriesId,
      'is_recurring': true,
      'recurrence_rule': {'frequency': 'monthly', 'anchor_date': '2026-10-12'},
    };
    server[_rowId] = payment;
    server[_seriesId] = series;
    final entries = [
      ExpenseEntry.fromJson(series),
      ExpenseEntry.fromJson(payment),
    ];
    await db.upsertTransactions(entries);
    await db.writeOptimisticTransactionDelete(
      entries: entries,
      clientMutationId: 'delete-series',
      operation: 'delete_recurring_template',
      payload: {'userId': 'owner', 'recurringId': _seriesId},
    );
    expect(await local(), isNull);
  }

  test('a refused series delete puts back the series and its payments', () async {
    await start();
    seriesDeleteStatus = 403;
    seriesDeleteCode = spaceRoleRequiredCode;
    await deleteSeries();

    await coordinator.drainOutbox();

    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
    expect((await local())!.parentRecurringId, _seriesId);
    final series = await db.getTransactionByIdOrClientRecordId(_seriesId);
    expect(series!.isRecurring, isTrue);
    expect(
      container.read(appMutationErrorProvider)?.code,
      recurringSpaceRoleRequiredCode,
    );
  });

  test('a series that is already deleted completes the queued delete', () async {
    await start();
    seriesDeleteStatus = 404;
    seriesDeleteCode = 'NOT_FOUND';
    await deleteSeries();

    await coordinator.drainOutbox();

    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
    expect(await local(), isNull);
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test('a 404 without the code does not complete a series delete', () async {
    await start();
    seriesDeleteStatus = 404;
    seriesDeleteCode = null;
    await deleteSeries();

    await coordinator.drainOutbox();

    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusFailed,
    );
  });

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

  test('a queued delete of a series with history is final and says why, '
      'not that permission is missing', () async {
    await start();
    deleteCode = recurringHasHistoryCode;
    server[_rowId] = serverRow(amountCents: 3300);
    const scope = RecurringReadScope(
      userId: 'owner',
      householdId: null,
      currencies: ['EUR'],
    );
    // The recurring list as last read, before the series had history.
    await db.upsertJsonCache(
      namespace: 'recurring_series_page_v1',
      cacheKey: 'owner|personal|EUR|first|50',
      payload: {
        'items': [
          {
            ...RecurringTransaction.fromJson({
              ...serverRow(amountCents: 3300),
              'recurrence_rule': {
                'frequency': 'monthly',
                'anchor_date': '2026-10-12',
              },
            }).toJson(),
            'has_history': false,
          },
        ],
        'has_more': false,
      },
    );
    await deleteConfirmedRow();

    await coordinator.drainOutbox();

    expect(deleteCalls, 1);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
    expect((await local())?.amountCents, 3300);
    expect(
      container.read(appMutationErrorProvider)?.code,
      recurringHasHistoryCode,
    );
    // The list now offers Stop instead of Delete, before any new read.
    final cached = await (await container.read(
      recurringReadRepositoryProvider.future,
    )).readCachedSeriesPage(scope: scope);
    expect(cached!.items.single.transaction.hasHistory, isTrue);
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

  // Support tickets (several users, up to 6.0.1): deleting a row from a list or
  // its detail showed "not found" and the row stayed until the app restarted.
  // The direct delete restored its copy without asking the server.
  group('a delete sent directly that the server refuses', () {
    Future<ExpenseEntry> confirmedRow() async {
      final confirmed = ExpenseEntry.fromJson(serverRow(amountCents: 3300));
      await db.upsertTransactions([confirmed]);
      return confirmed;
    }

    test('does not bring back a row the server no longer has', () async {
      await start();
      deleteStatus = 404;
      final row = await confirmedRow();

      final deleted = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([row]);

      expect(deleted, isFalse);
      expect(deleteCalls, 1);
      expect(rowReads, [
        [_rowId],
      ]);
      expect(await local(), isNull);
      expect(await db.hasPendingTransactionUpdatesOrDeletes(), isFalse);
    });

    test('does not bring back a Space row the server no longer has', () async {
      await start();
      deleteStatus = 404;
      final row = (await confirmedRow()).copyWith(householdId: 'space-1');
      await db.upsertTransactions([row]);

      final deleted = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([row]);

      expect(deleted, isFalse);
      expect(await local(), isNull);
      final overlay =
          container.read(householdOptimisticExpensesProvider)['space-1'] ??
              const <ExpenseEntry>[];
      expect(overlay.where((entry) => entry.id == _rowId), isEmpty);
    });

    test('restores a row the server still has, with its current values',
        () async {
      await start();
      server[_rowId] = serverRow(amountCents: 3700, revision: 2);
      final row = await confirmedRow();

      final deleted = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([row]);

      expect(deleted, isFalse);
      expect(container.read(transactionEditProvider).error, isNotNull);
      final restored = (await local())!;
      expect(restored.amountCents, 3700);
      expect(restored.syncRevision, 2);
    });
  });
}
