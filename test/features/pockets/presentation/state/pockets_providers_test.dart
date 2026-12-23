import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/utils/pocket_budget_amount_steps.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/utils/currency.dart';

void main() {
  group('complete local Pocket refresh', () {
    final month = DateTime(2026, 10, 17);
    final pocket = PocketEnvelope(
      id: 'food',
      name: 'Food',
      budgetAmountCents: 1500000,
      spent: 6623.25,
      currency: 'TRY',
      lastUpdated: month,
    );
    PocketsState cached() => PocketsState.initial().copyWith(
          isLoading: false,
          periodMonth: month,
          financialMonthStartDay: 17,
          currency: 'TRY',
          totalBudget: 15000,
          savedTotalBudget: 15000,
          saved: [pocket],
          editing: [pocket.copyWith()],
          envelopeCategories: const {
            'food': ['groceries']
          },
          aggregateTotalSpent: 6623.25,
          localOverlayExpenseIds: const {'old-server'},
        );
    ExpenseEntry expense(int cents) => ExpenseEntry(
          id: 'actual',
          date: DateTime(2026, 10, 20),
          createdAt: month,
          amountCents: cents,
          currency: 'TRY',
          category: 'groceries',
        );
    test('recomputes stale imported spend before a backend response', () {
      final updated = rebuildPocketSpendingFromLocalFeed(
        state: cached(),
        expenses: [expense(640205)],
        isComplete: true,
      );
      expect(updated.totalSpent, closeTo(6402.05, .000001));
      expect(updated.saved.single.spent, closeTo(6402.05, .000001));
      expect(updated.saved.single.remainingCents, 859795);
      expect(updated.hasChanges, isFalse);
    });
    test(
        'edits and terminal rollback recompute instead of adding a second effect',
        () {
      final edited = rebuildPocketSpendingFromLocalFeed(
        state: cached(),
        expenses: [expense(650205)],
        isComplete: true,
      );
      final rolledBack = rebuildPocketSpendingFromLocalFeed(
        state: edited,
        expenses: [expense(640205)],
        isComplete: true,
      );
      expect(edited.totalSpent, closeTo(6502.05, .000001));
      expect(rolledBack.totalSpent, closeTo(6402.05, .000001));
    });
    test('deleting the last known transaction clears its effect', () {
      final updated = rebuildPocketSpendingFromLocalFeed(
        state: cached(),
        expenses: const [],
        isComplete: true,
      );
      expect(updated.totalSpent, 0);
      expect(updated.saved.single.remainingCents, 1500000);
    });
    test('enabled recurring projections survive local edits and deletion', () {
      final projection =
          expense(25000).copyWith(id: 'recurring_projection_bill');
      final updated = rebuildPocketSpendingFromLocalFeed(
        state: cached(),
        expenses: [expense(640205)],
        projectedExpenses: [projection],
        isComplete: true,
      );
      expect(updated.totalSpent, closeTo(6652.05, .000001));
      expect(updated.saved.single.spent, closeTo(6652.05, .000001));
      final deleted = rebuildPocketSpendingFromLocalFeed(
        state: updated,
        expenses: const [],
        projectedExpenses: [projection],
        isComplete: true,
      );
      expect(deleted.totalSpent, 250);
      expect(deleted.saved.single.remainingCents, 1475000);
    });
    test('projection-only cache preserves the RPC spending fallback', () {
      final rpc = cached().copyWith(localOverlayExpenseIds: const {});
      final updated = rebuildPocketSpendingFromLocalFeed(
        state: rpc,
        expenses: const [],
        projectedExpenses: [
          expense(25000).copyWith(id: 'recurring_projection_bill')
        ],
        isComplete: true,
      );
      expect(updated, same(rpc));
    });
    test('empty or partial feeds preserve a valid RPC-only value', () {
      final rpc = cached().copyWith(localOverlayExpenseIds: const {});
      expect(
          rebuildPocketSpendingFromLocalFeed(
            state: rpc,
            expenses: const [],
            isComplete: true,
          ),
          same(rpc));
      expect(
          rebuildPocketSpendingFromLocalFeed(
            state: rpc,
            expenses: [expense(100)],
            isComplete: false,
          ),
          same(rpc));
    });
    test('native rows retain their currency while aggregate FX rounds each row',
        () {
      final native = pocket.copyWith(currency: 'USD', spent: 0);
      final state = cached().copyWith(
          currency: 'EUR',
          saved: [native],
          editing: [native.copyWith()],
          aggregateTotalSpent: 0);
      final updated = rebuildPocketSpendingFromLocalFeed(
        state: state,
        expenses: [
          expense(10000).copyWith(id: 'purchase', currency: 'USD'),
          expense(2000).copyWith(
              id: 'refund', currency: 'USD', analyticsSpendingMultiplier: -1)
        ],
        isComplete: true,
        selectedCurrencies: const ['EUR', 'USD'],
        rates: const CurrencyRateTable(
            baseCurrency: 'USD', rates: {'USD': 1, 'EUR': .85435}),
      );
      expect(updated.totalSpent, closeTo(68.35, .000001));
      expect(updated.saved.single.currency, 'USD');
      expect(updated.saved.single.spent, 80);
    });
  });
  test('refresh cannot add the reported saved import through its old aliases',
      () {
    final month = DateTime(2026, 10);
    final base = PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: month,
      currency: 'TRY',
      totalBudget: 15000,
      savedTotalBudget: 15000,
      aggregateTotalSpent: 4546.15,
    );
    final cents = [
      13000,
      2600,
      11350,
      6990,
      32000,
      14800,
      1900,
      17300,
      2900,
      5100,
      22000,
      35000,
      1300,
      19350
    ];
    final saved = [
      for (var i = 0; i < cents.length; i++)
        ExpenseEntry(
          id: 'server-$i',
          userId: 'user-1',
          date: month,
          createdAt: month,
          amountCents: cents[i],
          currency: 'TRY',
          category: 'groceries',
          rawText: '食料品',
          clientRecordId: 'optimistic_import_$i',
          idempotencyKey: 'mobile:optimistic_import_$i',
        ),
    ];
    final settled =
        applyLocalPocketExpenseOverlay(state: base, expenses: saved);
    expect(settled.totalSpent, closeTo(6402.05, .000001));
    final refreshed = applyLocalPocketExpenseOverlay(
      state: settled,
      expenses: [
        for (var i = 0; i < saved.length; i++)
          saved[i].copyWith(id: 'optimistic_import_$i')
      ],
    );
    expect(refreshed.totalSpent, closeTo(6402.05, .000001));
  });

  test('Pocket overlays reconcile exact identity in every script', () {
    final month = DateTime(2026, 10);
    final base = PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: month,
      currency: 'TRY',
      aggregateTotalSpent: 0,
    );
    for (final text in ['食料品', 'بقالة', 'alışveriş']) {
      final saved = ExpenseEntry(
        id: 'server-$text',
        date: month,
        createdAt: month,
        amountCents: 1000,
        currency: 'TRY',
        rawText: text,
        idempotencyKey: 'mobile:optimistic_$text',
      );
      final settled =
          applyLocalPocketExpenseOverlay(state: base, expenses: [saved]);
      final refreshed = applyLocalPocketExpenseOverlay(
        state: settled,
        expenses: [saved.copyWith(id: 'optimistic_$text')],
      );
      expect(refreshed.totalSpent, 10);
    }
  });

  test('cached pocket state preserves the server revision', () {
    final state = PocketsState.initial().copyWith(serverRevision: 7);

    final restored = PocketsState.fromCacheJson(state.toCacheJson());

    expect(restored.serverRevision, 7);
  });

  test('distinct canonical payments survive shared batch mutation metadata',
      () {
    final month = DateTime(2026, 10);
    final base = PocketsState.initial().copyWith(
      periodMonth: month,
      currency: 'TRY',
      aggregateTotalSpent: 0,
    );
    final first = ExpenseEntry(
      id: 'canonical-1',
      date: month,
      createdAt: month,
      amountCents: 1000,
      currency: 'TRY',
      rawText: 'بقالة',
      clientMutationId: 'merchant-batch',
      idempotencyKey: 'merchant-batch',
    );
    final applied =
        applyLocalPocketExpenseOverlay(state: base, expenses: [first]);
    final updated = applyLocalPocketExpenseOverlay(
      state: applied,
      expenses: [first.copyWith(id: 'canonical-2')],
    );
    expect(updated.totalSpent, 20);
  });

  group('authoritative pocket scope identity', () {
    test('keeps the requested currency when RPC returns a stale currency', () {
      expect(
        resolvePocketResponseCurrency(
          requestedCurrency: 'EUR',
          responseCurrency: 'JPY',
          allowCurrencyFallback: false,
        ),
        'EUR',
      );
    });

    test('accepts the RPC currency only for an explicit bootstrap fallback',
        () {
      expect(
        resolvePocketResponseCurrency(
          requestedCurrency: 'EUR',
          responseCurrency: 'JPY',
          allowCurrencyFallback: true,
        ),
        'JPY',
      );
    });

    test('previous scope uses the prior custom financial cycle', () {
      final current = PocketsScopeParams(
        scope: PocketsScopeType.household,
        householdId: 'house-1',
        periodMonth: DateTime(2026, 9, 15),
        currency: 'EUR',
        selectedCurrencies: const ['EUR'],
        financialMonthStartDay: 15,
        includeUpcomingRecurring: true,
      );

      final previous = previousPocketsScopeParams(current);

      expect(previous.periodMonth, DateTime(2026, 8, 15));
      expect(previous.householdId, 'house-1');
      expect(previous.currency, 'EUR');
      expect(previous.normalizedSelectedCurrencies, isNull);
      expect(previous.normalizedFinancialMonthStartDay, 15);
      expect(previous.includeUpcomingRecurring, isTrue);
    });

    test('scope equality isolates currency, household, cycle, and recurrence',
        () {
      final base = PocketsScopeParams(
        scope: PocketsScopeType.household,
        householdId: 'house-1',
        periodMonth: DateTime(2026, 9, 15),
        currency: 'EUR',
        selectedCurrencies: const ['EUR', 'USD'],
        financialMonthStartDay: 15,
        includeUpcomingRecurring: true,
      );

      expect(base, isNot(base.copyWith(currency: 'JPY')));
      expect(base, isNot(base.copyWith(householdId: 'house-2')));
      expect(base, isNot(base.copyWith(periodMonth: DateTime(2026, 8, 15))));
      expect(base, isNot(base.copyWith(financialMonthStartDay: 1)));
      expect(base, isNot(base.copyWith(includeUpcomingRecurring: false)));
    });

    test('dates inside one custom financial cycle share a provider key', () {
      final cycleStart = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 9, 15),
        currency: 'EUR',
        financialMonthStartDay: 15,
      );
      final dateInsideCycle = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 9, 28, 18, 30),
        currency: 'EUR',
        financialMonthStartDay: 15,
      );

      expect(dateInsideCycle, cycleStart);
      expect(dateInsideCycle.hashCode, cycleStart.hashCode);
    });
  });

  test('replacement pocket mutation preserves the earliest rollback state', () {
    final authoritative = PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: DateTime(2026, 9, 1),
      currency: 'EUR',
      totalBudget: 100,
      savedTotalBudget: 100,
    );
    final alreadyOptimistic = authoritative.copyWith(
      totalBudget: 120,
      savedTotalBudget: 120,
    );
    final now = DateTime(2026, 9, 22);
    final existing = LocalMutationOutboxData(
      id: 1,
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payloadJson: jsonEncode({
        'rollbackState': authoritative.toCacheJson(),
      }),
      createdAt: now,
      updatedAt: now,
      attemptCount: 1,
      status: localMutationStatusFailed,
      lastError: 'offline',
      retryAfter: now,
    );

    final rollback = resolvePocketsRollbackStateForReplacement(
      existingMutations: [existing],
      clientMutationId: 'pockets-month',
      currentRollbackState: alreadyOptimistic,
    );

    expect(rollback.totalBudget, 100);
  });

  test('replacement pocket mutation preserves unresolved deletion tombstones',
      () {
    final now = DateTime(2026, 9, 22);
    final existing = LocalMutationOutboxData(
      id: 1,
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payloadJson: jsonEncode({
        'deletedPocketIds': ['deleted-pocket', ' optimistic-pocket '],
      }),
      createdAt: now,
      updatedAt: now,
      attemptCount: 1,
      status: localMutationStatusFailed,
      lastError: 'offline',
      retryAfter: now,
    );

    final deletedPocketIds = resolvePocketsDeletedPocketIdsForReplacement(
      existingMutations: [existing],
      clientMutationId: 'pockets-month',
      currentDeletedPocketIds: const ['second-pocket', 'deleted-pocket'],
    );

    expect(deletedPocketIds,
        ['deleted-pocket', 'optimistic-pocket', 'second-pocket']);
  });

  group('in-flight Pocket creation reconciliation', () {
    late MonekoDatabase database;
    late PocketsState baseline;
    late PocketEnvelope created;
    late Map<String, dynamic> firstPayload;
    late LocalMutationOutboxData completed;
    const result = PocketMonthWriteResult(
      budgetId: 'canonical-budget',
      revision: 1,
      canonicalPocketIds: {'optimistic-new': 'canonical-pocket'},
    );

    setUp(() async {
      database = MonekoDatabase.inMemory();
      baseline = PocketsState.initial().copyWith(
        isLoading: false,
        currency: 'EUR',
        serverRevision: 0,
        periodMonth: DateTime(2026, 10, 1),
        totalBudget: 100,
        savedTotalBudget: 100,
      );
      created = PocketEnvelope(
        id: 'optimistic-new',
        name: 'First name',
        budgetAmountCents: 2000,
        spent: 0,
        currency: 'EUR',
        lastUpdated: DateTime(2026, 10, 4),
      );
      firstPayload = buildPocketsMonthMutationPayload(
        userId: 'actor',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-10-01',
        currency: 'EUR',
        budgetId: null,
        totalBudgetCents: 10000,
        pockets: [created],
        envelopeCategories: const {
          'optimistic-new': ['groceries']
        },
        mutationRevision: 'first',
        expectedServerRevision: 0,
        rollbackState: baseline,
      );
      await database.enqueueMutation(
        clientMutationId: 'month',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: firstPayload,
      );
      completed = (await database.getOutboxMutations()).single;
    });
    tearDown(() async => database.close());

    Future<void> replace(Map<String, dynamic> payload) =>
        database.enqueueMutation(
          clientMutationId: 'month',
          entityType: 'pockets_month',
          entityId: 'month',
          operation: 'save_pockets_month',
          payload: payload,
        );

    test('keeps the newer edit and rolls back only to the confirmed creation',
        () async {
      final newer = buildPocketsMonthMutationPayload(
        userId: 'actor',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-10-01',
        currency: 'EUR',
        budgetId: null,
        totalBudgetCents: 12000,
        pockets: [
          PocketEnvelope.fromJson({
            ...created.toJson(),
            'name': 'Latest name',
            'budget_amount_cents': 3000
          })
        ],
        envelopeCategories: const {
          'optimistic-new': ['transport']
        },
        mutationRevision: 'second',
        expectedServerRevision: 0,
        rollbackState: baseline,
      );
      await replace(newer);
      expect(
          await reconcilePocketsMonthWriteResult(
              database: database, completed: completed, result: result),
          isTrue);
      final latest = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(latest.payloadJson) as Map;
      final pocket = (payload['pockets'] as List).single as Map;
      expect(latest.status, localMutationStatusQueued);
      expect(payload['mutationRevision'], 'second');
      expect(payload['expectedServerRevision'], 1);
      expect(payload['budgetId'], 'canonical-budget');
      expect(pocket['id'], 'canonical-pocket');
      expect(pocket['name'], 'Latest name');
      expect(pocket['budgetAmountCents'], 3000);
      expect(pocket['categories'], ['transport']);
      final rollback = PocketsState.fromCacheJson(
          Map<String, dynamic>.from(payload['rollbackState'] as Map));
      expect(rollback.saved.single.id, 'canonical-pocket');
      expect(rollback.saved.single.name, 'First name');
      expect(rollback.saved.single.budgetAmountCents, 2000);
      expect(
          rollback.savedEnvelopeCategories['canonical-pocket'], ['groceries']);
      expect(rollback.totalBudget, 100);
      expect(rollback.serverRevision, 1);
    });

    test('retargets a later deletion without resurrecting the created Pocket',
        () async {
      await replace({
        ...firstPayload,
        'mutationRevision': 'second',
        'pockets': [],
        'deletedPocketIds': ['optimistic-new']
      });
      expect(
          await reconcilePocketsMonthWriteResult(
              database: database, completed: completed, result: result),
          isTrue);
      final latest = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(latest.payloadJson) as Map;
      expect(payload['pockets'], isEmpty);
      expect(payload['deletedPocketIds'], ['canonical-pocket']);
      expect(payload['expectedServerRevision'], 1);
      expect(
          await database.markMutationNeedsReviewIfPayloadMatches(
              clientMutationId: 'month',
              expectedPayloadJson: completed.payloadJson,
              error: 'old conflict'),
          isFalse);
    });

    test('does not rebase a held conflict or a newer server baseline',
        () async {
      await replace({...firstPayload, 'mutationRevision': 'second'});
      final held = (await database.getOutboxMutations()).single;
      await database.markMutationNeedsReviewIfPayloadMatches(
          clientMutationId: 'month',
          expectedPayloadJson: held.payloadJson,
          error: 'other device');
      expect(
          await reconcilePocketsMonthWriteResult(
              database: database, completed: completed, result: result),
          isFalse);
      expect((await database.getOutboxMutations()).single.payloadJson,
          held.payloadJson);
      await replace({
        ...firstPayload,
        'mutationRevision': 'third',
        'expectedServerRevision': 2
      });
      expect(
          await reconcilePocketsMonthWriteResult(
              database: database, completed: completed, result: result),
          isFalse);
    });

    test('does not let an old actor acknowledgement advance another actor',
        () async {
      await replace({
        ...firstPayload,
        'mutationRevision': 'second',
        'userId': 'other-actor'
      });
      expect(
          await reconcilePocketsMonthWriteResult(
              database: database, completed: completed, result: result),
          isFalse);
    });
  });

  test('restores only the latest unpersisted or cancelled pocket mutation', () {
    const mutation = PocketsMutationHandle(
      clientMutationId: 'pockets-month',
      revision: 'revision-1',
    );
    final now = DateTime(2026, 9, 22);
    LocalMutationOutboxData mutationRow(String status) =>
        LocalMutationOutboxData(
          id: 1,
          clientMutationId: mutation.clientMutationId,
          entityType: 'pockets_month',
          entityId: 'personal:2026-09-01:EUR',
          operation: 'save_pockets_month',
          payloadJson: jsonEncode({
            'mutationRevision': mutation.revision,
          }),
          createdAt: now,
          updatedAt: now,
          attemptCount: 0,
          status: status,
          lastError: status == localMutationStatusCancelled ? 'rejected' : null,
          retryAfter: null,
        );

    expect(
      shouldRestoreOptimisticPockets(
        latestMutationRevision: mutation.revision,
        mutation: mutation,
        currentMutation: null,
      ),
      isTrue,
    );
    expect(
      shouldRestoreOptimisticPockets(
        latestMutationRevision: mutation.revision,
        mutation: mutation,
        currentMutation: mutationRow(localMutationStatusCancelled),
      ),
      isTrue,
    );
    expect(
      shouldRestoreOptimisticPockets(
        latestMutationRevision: 'revision-2',
        mutation: mutation,
        currentMutation: null,
      ),
      isFalse,
    );
    expect(
      shouldRestoreOptimisticPockets(
        latestMutationRevision: mutation.revision,
        mutation: mutation,
        currentMutation: mutationRow(localMutationStatusSynced),
      ),
      isFalse,
    );
  });

  test('pocket refresh signal invalidates every mounted period revision', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(pocketsRefreshSignalProvider), 0);

    container.read(pocketsRefreshSignalProvider.notifier).state++;

    expect(container.read(pocketsRefreshSignalProvider), 1);
  });

  test('pockets refresh query targets the active household month', () {
    final query = buildPocketsTransactionsRefreshQuery(
      userId: 'viewer-1',
      params: PocketsScopeParams(
        scope: PocketsScopeType.household,
        householdId: 'house-1',
        periodMonth: DateTime(2026, 4, 1),
        currency: 'USD',
        selectedCurrencies: const ['USD'],
      ),
      state: PocketsState.initial().copyWith(
        periodMonth: DateTime(2026, 4, 1),
        financialMonthStartDay: 1,
        currency: 'USD',
      ),
    );

    expect(query.householdId, 'house-1');
    expect(query.selectedType, 'expense');
    expect(query.startDate, DateTime(2026, 4, 1));
    expect(query.endDate, DateTime(2026, 4, 30));
    expect(query.pageSize, 500);
  });

  test('rebinds a created pocket ID before a later save uses it', () {
    final optimisticPocket = PocketEnvelope(
      id: 'optimistic-pocket-1',
      name: 'Coffee',
      budgetAmountCents: 20000,
      spent: 0,
      currency: 'IDR',
      lastUpdated: DateTime(2026, 8, 15),
    );
    final state = PocketsState.initial().copyWith(
      saved: [optimisticPocket],
      editing: [optimisticPocket],
      aggregateSpentByEnvelopeId: const {'optimistic-pocket-1': 0},
      envelopeCategories: const {
        'optimistic-pocket-1': ['food'],
      },
      savedEnvelopeCategories: const {
        'optimistic-pocket-1': ['food'],
      },
    );

    final rebound = rebindOptimisticPocketIdInState(
      state,
      optimisticId: 'optimistic-pocket-1',
      canonicalId: 'pocket-1',
    );

    expect(rebound.saved.single.id, 'pocket-1');
    expect(rebound.editing.single.id, 'pocket-1');
    expect(rebound.aggregateSpentByEnvelopeId, const {'pocket-1': 0});
    expect(rebound.envelopeCategories, const {
      'pocket-1': ['food']
    });
    expect(rebound.savedEnvelopeCategories, const {
      'pocket-1': ['food']
    });
  });

  test('pocket projection suppresses a legacy confirmed occurrence', () async {
    final scheduledDate = DateTime(2026, 8, 12);
    final recurring = RecurringTransaction(
      id: 'recurring-1',
      userId: 'user-1',
      date: scheduledDate,
      category: 'housing',
      description: 'Rent',
      source: null,
      amount: 500,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      householdId: null,
      payerUserId: null,
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: scheduledDate,
      ),
      type: 'expense',
      attachments: const [],
      createdAt: scheduledDate,
      updatedAt: null,
    );

    final projected = await loadProjectedPocketMonthExpenses(
      userId: 'user-1',
      scope: PocketsScopeType.personal,
      householdId: null,
      monthStart: DateTime(2026, 8, 1),
      selectedCurrency: 'USD',
      includeUpcomingRecurring: true,
      actualExpenses: [
        ExpenseEntry(
          id: 'legacy-actual',
          userId: 'user-1',
          date: scheduledDate,
          amountCents: 50000,
          currency: 'USD',
          createdAt: scheduledDate,
          type: 'expense',
        ),
      ],
      scopedRecurringTransactions: [recurring],
      confirmedOccurrenceSuppressionEntries:
          buildConfirmedOccurrenceSuppressionEntries(
        recurringId: recurring.id,
        confirmedScheduledDates: [scheduledDate],
      ),
    );

    expect(projected, isEmpty);
  });

  test('the app adds no forecast rows for an unconfirmed occurrence', () async {
    // Pocket month and detail reads use clientProjectedPocketMonthExpenses
    // instead of fetching recurring series. If this projection ever returns
    // rows, those reads must load the series again.
    final scheduledDate = DateTime(2026, 8, 12);
    final projected = await loadProjectedPocketMonthExpenses(
      userId: 'user-1',
      scope: PocketsScopeType.personal,
      householdId: null,
      monthStart: DateTime(2026, 8, 1),
      selectedCurrency: 'USD',
      includeUpcomingRecurring: true,
      actualExpenses: const [],
      scopedRecurringTransactions: [
        RecurringTransaction(
          id: 'recurring-1',
          userId: 'user-1',
          date: scheduledDate,
          category: 'housing',
          description: 'Rent',
          source: null,
          amount: 500,
          currency: 'USD',
          ownerType: 'me',
          privacyScope: 'full',
          householdId: null,
          payerUserId: null,
          recurrenceRule: RecurrenceRule(
            frequency: 'monthly',
            anchorDate: scheduledDate,
          ),
          type: 'expense',
          attachments: const [],
          createdAt: scheduledDate,
          updatedAt: null,
        ),
      ],
    );

    expect(projected, isEmpty);
    expect(clientProjectedPocketMonthExpenses, isEmpty);
  });

  group('pocket rollover math', () {
    test('keeps disabled rollover identical to base budget', () {
      final breakdown = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: 12500,
        openingRolloverCents: 0,
        spentCents: 12000,
        rolloverEnabled: false,
        rolloverNegative: false,
        rolloverCapCents: null,
      );

      expect(breakdown.availableBudgetCents, 40000);
      expect(breakdown.rolloverFromPreviousCents, 0);
      expect(breakdown.remainingCents, 28000);
      expect(breakdown.carryToNextPeriodCents, 0);
    });

    test('allows disabled rollover remaining to go negative without carrying',
        () {
      final breakdown = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: 12500,
        openingRolloverCents: 0,
        spentCents: 45000,
        rolloverEnabled: false,
        rolloverNegative: false,
        rolloverCapCents: null,
      );

      expect(breakdown.availableBudgetCents, 40000);
      expect(breakdown.remainingCents, -5000);
      expect(breakdown.carryToNextPeriodCents, 0);
    });

    test('chains positive rollover across multiple months', () {
      final january = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: 0,
        openingRolloverCents: 0,
        spentCents: 35000,
        rolloverEnabled: true,
        rolloverNegative: false,
        rolloverCapCents: null,
      );
      final february = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: january.carryToNextPeriodCents,
        openingRolloverCents: 0,
        spentCents: 30000,
        rolloverEnabled: true,
        rolloverNegative: false,
        rolloverCapCents: null,
      );
      final march = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: february.carryToNextPeriodCents,
        openingRolloverCents: 0,
        spentCents: 0,
        rolloverEnabled: true,
        rolloverNegative: false,
        rolloverCapCents: null,
      );

      expect(january.availableBudgetCents, 40000);
      expect(january.carryToNextPeriodCents, 5000);
      expect(february.availableBudgetCents, 45000);
      expect(february.carryToNextPeriodCents, 15000);
      expect(march.availableBudgetCents, 55000);
    });

    test('ignores overspending unless negative rollover is enabled', () {
      final ignored = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: 0,
        openingRolloverCents: 0,
        spentCents: 45000,
        rolloverEnabled: true,
        rolloverNegative: false,
        rolloverCapCents: null,
      );
      final carried = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: 0,
        openingRolloverCents: 0,
        spentCents: 45000,
        rolloverEnabled: true,
        rolloverNegative: true,
        rolloverCapCents: null,
      );

      expect(ignored.carryToNextPeriodCents, 0);
      expect(carried.carryToNextPeriodCents, -5000);
    });

    test('applies cap only to outgoing carry, not current availability', () {
      final breakdown = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 40000,
        incomingRolloverCents: 70000,
        openingRolloverCents: 25000,
        spentCents: 10000,
        rolloverEnabled: true,
        rolloverNegative: false,
        rolloverCapCents: 50000,
      );

      expect(breakdown.rolloverFromPreviousCents, 70000);
      expect(breakdown.availableBudgetCents, 135000);
      expect(breakdown.carryToNextPeriodCents, 50000);
    });
  });

  group('applySplitPayerToRecurringRows', () {
    test('injects payer_user_id from split group mapping when missing', () {
      final rows = [
        {
          'id': 'exp-1',
          'split_group_id': 'sg-1',
          'user_id': 'creator-1',
        }
      ];

      final result = applySplitPayerToRecurringRows(
        rows: rows,
        splitPayerByGroupId: const {'sg-1': 'payer-1'},
      );

      expect(result.single['payer_user_id'], 'payer-1');
      expect(result.single['user_id'], 'creator-1');
    });

    test('does not overwrite existing payer_user_id', () {
      final rows = [
        {
          'id': 'exp-1',
          'split_group_id': 'sg-1',
          'payer_user_id': 'existing-payer',
        }
      ];

      final result = applySplitPayerToRecurringRows(
        rows: rows,
        splitPayerByGroupId: const {'sg-1': 'mapped-payer'},
      );

      expect(result.single['payer_user_id'], 'existing-payer');
    });

    test('keeps row unchanged when no split group mapping exists', () {
      final rows = [
        {
          'id': 'exp-1',
          'split_group_id': 'sg-unknown',
          'user_id': 'creator-1',
        }
      ];

      final result = applySplitPayerToRecurringRows(
        rows: rows,
        splitPayerByGroupId: const {'sg-1': 'payer-1'},
      );

      expect(result.single.containsKey('payer_user_id'), isFalse);
    });
  });

  group('rebalancePocketBudgetAmounts', () {
    test('pocket card spend stays in each pocket native currency', () {
      final spentByPocket = calculatePocketNativeSpentByEnvelopeId(
        pockets: [
          PocketEnvelope(
            id: 'food-eur',
            name: 'Food EUR',
            budgetAmountCents: 20000,
            spent: 0,
            currency: 'EUR',
            lastUpdated: DateTime(2026),
          ),
          PocketEnvelope(
            id: 'food-usd',
            name: 'Food USD',
            budgetAmountCents: 50000,
            spent: 0,
            currency: 'USD',
            lastUpdated: DateTime(2026),
          ),
        ],
        categoriesByEnvelopeId: const {
          'food-eur': ['groceries'],
          'food-usd': ['groceries'],
        },
        expenses: [
          ExpenseEntry(
            id: 'eur-expense',
            amountCents: 12000,
            currency: 'EUR',
            category: 'groceries',
            date: DateTime(2026, 1, 5),
            createdAt: DateTime(2026, 1, 5),
          ),
          ExpenseEntry(
            id: 'usd-expense',
            amountCents: 10000,
            currency: 'USD',
            category: 'groceries',
            date: DateTime(2026, 1, 6),
            createdAt: DateTime(2026, 1, 6),
          ),
        ],
      );

      expect(spentByPocket['food-eur'], 120);
      expect(spentByPocket['food-usd'], 100);
    });

    test('aggregate total spent can differ from native card spend sum', () {
      final now = DateTime(2026, 1, 1);
      final state = PocketsState(
        isLoading: false,
        saved: const [],
        editing: [
          PocketEnvelope(
            id: 'food-eur',
            name: 'Food EUR',
            budgetAmountCents: 20000,
            spent: 120,
            currency: 'EUR',
            lastUpdated: now,
          ),
          PocketEnvelope(
            id: 'food-usd',
            name: 'Food USD',
            budgetAmountCents: 50000,
            spent: 100,
            currency: 'USD',
            lastUpdated: now,
          ),
        ],
        budgetId: 'budget-eur',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 1000,
        savedTotalBudget: 1000,
        aggregateTotalSpent: 205.43,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      expect(state.totalSpent, 205.43);
    });

    test('uses RPC month spend when the transaction feed is empty', () {
      final totalSpent = resolvePocketMonthTotalSpend(
        hasTransactionData: false,
        transactionExpenses: const [],
        rpcTotalSpend: 2651,
      );

      expect(totalSpent, 2651);
      expect((totalSpent / 11000 * 100).round(), 24);
    });

    test('keeps RPC month spend when only recurring projections are local', () {
      final totalSpent = resolvePocketMonthTotalSpend(
        hasTransactionData: false,
        transactionExpenses: [
          ExpenseEntry(
            id: 'projected-recurring',
            date: DateTime(2026, 7, 20),
            amountCents: 10000,
            createdAt: DateTime(2026, 7, 1),
          ),
        ],
        rpcTotalSpend: 2651,
      );

      expect(totalSpent, 2651);
    });

    test('preserves pocket shares when total budget increases', () {
      final result = rebalancePocketBudgetAmounts(
        currentAmountsCents: const [60000, 40000],
        newTotalBudgetCents: 200000,
      );

      expect(result, const [120000, 80000]);
      expect(result.fold<int>(0, (sum, amount) => sum + amount), 200000);
    });

    test('keeps total exact after rounding', () {
      final result = rebalancePocketBudgetAmounts(
        currentAmountsCents: const [3333, 3333, 3334],
        newTotalBudgetCents: 10001,
      );

      expect(result.fold<int>(0, (sum, amount) => sum + amount), 10001);
      expect(result, const [3333, 3333, 3335]);
    });

    test('splits evenly when all pockets start at zero', () {
      final result = rebalancePocketBudgetAmounts(
        currentAmountsCents: const [0, 0],
        newTotalBudgetCents: 100000,
      );

      expect(result, const [50000, 50000]);
      expect(result.fold<int>(0, (sum, amount) => sum + amount), 100000);
    });

    test('redistributes a deleted pocket amount across remaining pockets', () {
      final result = rebalancePocketBudgetAmounts(
        currentAmountsCents: const [50000, 30000],
        newTotalBudgetCents: 100000,
      );

      expect(result, const [62500, 37500]);
      expect(result.fold<int>(0, (sum, amount) => sum + amount), 100000);
    });

    test('rounds allocations to currency step without exceeding total', () {
      final result = rebalancePocketBudgetAmounts(
        currentAmountsCents: const [33300, 33300, 33400],
        newTotalBudgetCents: 99500,
        allocationStepCents: pocketBudgetAdjustmentStepCents('EUR'),
      );

      expect(result, const [33140, 33130, 33230]);
      expect(result.every((amount) => amount % 10 == 0), isTrue);
      expect(result.fold<int>(0, (sum, amount) => sum + amount), 99500);
      expect(
          result.fold<int>(0, (sum, amount) => sum + amount) <= 99500, isTrue);
    });

    test('normalizes currency codes when deriving adjustment steps', () {
      expect(
        pocketBudgetAdjustmentStepCents(' vnd '),
        pocketBudgetAdjustmentStepCents('VND'),
      );
      expect(
        pocketBudgetAdjustmentStepCents(' eur '),
        pocketBudgetAdjustmentStepCents('EUR'),
      );
    });

    test('defines a pockets budget baseline for every supported currency', () {
      final supportedCurrencies = getAvailableCurrencyOptions().keys.toSet();
      final pocketBaselineCurrencies =
          pocketCurrencyBudgetBaselines.keys.toSet();

      expect(
        pocketBaselineCurrencies.difference(supportedCurrencies),
        isEmpty,
        reason:
            'Pocket budget baselines should only contain currencies from currency.dart.',
      );
      expect(
        supportedCurrencies.difference(pocketBaselineCurrencies),
        isEmpty,
        reason:
            'When adding a currency to currency.dart, add its pocket baseline to pocket_budget_amount_steps.dart.',
      );
    });

    test('normalizes restored amounts to the currency adjustment step', () {
      expect(normalizePocketBudgetAmountCentsForCurrency(1234, 'EUR'), 1230);

      final vndStep = pocketBudgetAdjustmentStepCents('VND');
      final normalizedVnd =
          normalizePocketBudgetAmountCentsForCurrency(123456789, 'VND');
      expect(normalizedVnd % vndStep, 0);
      expect(normalizedVnd <= 123456789, isTrue);
    });

    test('normalizes cached pocket amounts when restoring state', () {
      final now = DateTime(2026, 1, 1);
      final rawPocket = PocketEnvelope(
        id: 'eur-food',
        name: 'Food',
        budgetAmountCents: 1234,
        spent: 0,
        currency: 'EUR',
        lastUpdated: now,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [rawPocket],
        editing: [rawPocket.copyWith()],
        budgetId: 'budget-eur',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 1000,
        savedTotalBudget: 1000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final restored = PocketsState.fromCacheJson(state.toCacheJson());

      expect(restored.saved.single.budgetAmountCents, 1234);
      expect(restored.editing.single.budgetAmountCents, 1234);
    });

    test('restores native currency budget totals from cache', () {
      final state = PocketsState(
        isLoading: false,
        saved: const [],
        editing: const [],
        periodMonth: DateTime(2026, 7, 1),
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 1170,
        savedTotalBudget: 1170,
        nativeBudgetByCurrency: const {
          'EUR': 1000,
          'USD': 200,
        },
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final restored = PocketsState.fromCacheJson(state.toCacheJson());

      expect(restored.nativeBudgetByCurrency, const {
        'EUR': 1000,
        'USD': 200,
      });
    });

    test('updates aggregate projection from one native currency budget', () {
      final state = PocketsState(
        isLoading: false,
        saved: const [],
        editing: const [],
        periodMonth: DateTime(2026, 7, 1),
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 1100,
        savedTotalBudget: 1100,
        nativeBudgetByCurrency: const {
          'EUR': 1000,
          'USD': 200,
        },
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final updated = applyNativeBudgetProjectionToState(
        state: state,
        currency: 'USD',
        nativeAmount: 300,
        rates: const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 0.5},
        ),
      );

      expect(updated.totalBudget, 1150);
      expect(updated.savedTotalBudget, 1150);
      expect(updated.nativeBudgetByCurrency, const {
        'EUR': 1000,
        'USD': 300,
      });
      expect(state.nativeBudgetByCurrency['USD'], 200);
    });

    test('never reuses a different-currency budget row for native edits', () {
      expect(
        canReusePocketBudgetRowForCurrency(
          {'id': 'eur-budget', 'currency': 'EUR'},
          'USD',
        ),
        isFalse,
      );
      expect(
        canReusePocketBudgetRowForCurrency(
          {'id': 'usd-budget', 'currency': 'usd'},
          'USD',
        ),
        isTrue,
      );
      expect(
        canReusePocketBudgetRowForCurrency(
          {'id': 'legacy-budget', 'currency': null},
          'USD',
        ),
        isTrue,
      );
    });

    test('refuses mixed-currency envelopes in a native budget save', () {
      final now = DateTime(2026, 7, 1);
      final usdPocket = PocketEnvelope(
        id: 'usd-pocket',
        name: 'USD pocket',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'USD',
        lastUpdated: now,
      );
      final eurPocket = PocketEnvelope(
        id: 'eur-pocket',
        name: 'EUR pocket',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'EUR',
        lastUpdated: now,
      );

      expect(
        pocketCurrenciesMatchWriteCurrency([usdPocket], 'USD'),
        isTrue,
      );
      expect(
        pocketCurrenciesMatchWriteCurrency([usdPocket, eurPocket], 'USD'),
        isFalse,
      );
    });

    test('restores cached envelope category links for pocket details', () {
      final now = DateTime(2026, 1, 1);
      final state = PocketsState(
        isLoading: false,
        saved: const [],
        editing: const [],
        budgetId: 'budget',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 0,
        savedTotalBudget: 0,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
        envelopeCategories: const {
          'pocket-food': ['Groceries', ' dining '],
        },
      );

      final restored = PocketsState.fromCacheJson(state.toCacheJson());

      expect(
        restored.envelopeCategories['pocket-food'],
        ['groceries', 'dining'],
      );
    });

    test('restores cached rollover fields for pockets', () {
      final now = DateTime(2026, 6, 1);
      final pocket = PocketEnvelope(
        id: 'food',
        name: 'Food',
        budgetAmountCents: 40000,
        spent: 120,
        currency: 'EUR',
        rolloverGroupId: 'rollover-food',
        rolloverEnabled: true,
        rolloverNegative: true,
        rolloverCapCents: 50000,
        openingRolloverCents: 12500,
        rolloverFromPreviousCents: 5000,
        availableBudgetCents: 57500,
        remainingCents: 45500,
        lastUpdated: now,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 400,
        savedTotalBudget: 400,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final restored = PocketsState.fromCacheJson(state.toCacheJson());
      final restoredPocket = restored.saved.single;

      expect(restoredPocket.rolloverGroupId, 'rollover-food');
      expect(restoredPocket.rolloverEnabled, isTrue);
      expect(restoredPocket.rolloverNegative, isTrue);
      expect(restoredPocket.rolloverCapCents, 50000);
      expect(restoredPocket.openingRolloverCents, 12500);
      expect(restoredPocket.rolloverFromPreviousCents, 5000);
      expect(restoredPocket.availableBudgetCents, 57500);
      expect(restoredPocket.remainingCents, 45500);
    });
  });

  group('rebalanceSiblingPocketBudgetAmounts', () {
    test(
        'reduces sibling pockets proportionally when a new pocket exceeds budget',
        () {
      final result = rebalanceSiblingPocketBudgetAmounts(
        siblingAmountsCents: const [50000, 30000, 20000],
        targetPocketAmountCents: 50000,
        totalBudgetCents: 100000,
      );

      expect(result, const [25000, 15000, 10000]);
      expect(result.fold<int>(0, (sum, amount) => sum + amount), 50000);
    });

    test('rebalances sibling pockets to fill the remaining budget exactly', () {
      final result = rebalanceSiblingPocketBudgetAmounts(
        siblingAmountsCents: const [30000, 20000],
        targetPocketAmountCents: 10000,
        totalBudgetCents: 100000,
      );

      expect(result, const [54000, 36000]);
      expect(result.fold<int>(0, (sum, amount) => sum + amount), 90000);
    });

    test('never exceeds the total when the edited amount has odd cents', () {
      final result = rebalanceSiblingPocketBudgetAmounts(
        siblingAmountsCents: const [30000, 20000],
        targetPocketAmountCents: 10009,
        totalBudgetCents: 100000,
        allocationStepCents: pocketBudgetAdjustmentStepCents('EUR'),
      );

      expect(result, const [53990, 36000]);
    });

    test('rounds sibling pockets to currency step under remaining budget', () {
      final result = rebalanceSiblingPocketBudgetAmounts(
        siblingAmountsCents: const [33300, 33300, 33400],
        targetPocketAmountCents: 25500,
        totalBudgetCents: 100000,
        allocationStepCents: pocketBudgetAdjustmentStepCents('EUR'),
      );

      expect(result, const [24810, 24810, 24880]);
      expect(result.every((amount) => amount % 10 == 0), isTrue);
      expect(
          result.fold<int>(0, (sum, amount) => sum + amount) <= 75000, isTrue);
    });
  });

  group('buildPocketsMonthMutationPayload', () {
    test('restores a reviewed draft without losing native spend or old links',
        () {
      final currentPocket = PocketEnvelope(
        id: 'pocket-food',
        name: 'Food',
        budgetAmountCents: 10000,
        spent: 12.34,
        currency: 'EUR',
        icon: 'food',
        budgetId: 'budget-1',
        lastUpdated: DateTime(2026, 5, 1),
      );
      final removedPocket = PocketEnvelope(
        id: 'pocket-rent',
        name: 'Rent',
        budgetAmountCents: 50000,
        spent: 0,
        currency: 'EUR',
        budgetId: 'budget-1',
        lastUpdated: DateTime(2026, 5, 1),
      );
      final current = PocketsState(
        isLoading: false,
        saved: [currentPocket, removedPocket],
        editing: [currentPocket, removedPocket],
        budgetId: 'budget-1',
        serverRevision: 8,
        periodMonth: DateTime(2026, 5),
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 60000,
        savedTotalBudget: 60000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
        envelopeCategories: const {
          'pocket-food': ['groceries'],
          'pocket-rent': ['rent'],
        },
        savedEnvelopeCategories: const {
          'pocket-food': ['groceries'],
          'pocket-rent': ['rent'],
        },
      );

      final reviewDraft = buildPocketReviewDraft(
        current: current,
        rawPockets: const [
          {
            'id': 'pocket-food',
            'name': 'Food',
            'budgetAmountCents': 20000,
            'currency': 'EUR',
            'categories': ['Dining'],
          },
        ],
        deletedPocketIds: const ['pocket-rent'],
        replaceCategories: false,
        replaceMissingPockets: false,
        householdId: null,
      );

      expect(reviewDraft.pockets, hasLength(1));
      expect(reviewDraft.pockets.single.id, 'pocket-food');
      expect(reviewDraft.pockets.single.budgetAmountCents, 20000);
      expect(reviewDraft.pockets.single.spent, 12.34);
      expect(reviewDraft.categories['pocket-food'], ['groceries', 'dining']);
      expect(reviewDraft.categories.containsKey('pocket-rent'), isFalse);
    });

    test('does not delete server pockets missing from a stale local snapshot',
        () {
      final payload = buildPocketsMonthMutationPayload(
        userId: 'user-1',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-05-01',
        currency: 'USD',
        budgetId: 'budget-1',
        totalBudgetCents: 100000,
        pockets: [
          PocketEnvelope(
            id: 'pocket-food',
            name: 'Food',
            budgetAmountCents: 60000,
            spent: 0,
            currency: 'USD',
            icon: 'food',
            color: '#111111',
            budgetId: 'budget-1',
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        envelopeCategories: const {
          'pocket-food': ['Groceries', ' dining '],
        },
      );

      expect(payload['replaceMissingPockets'], isFalse);
      expect(payload['deletedPocketIds'], isEmpty);
      expect(payload['replaceCategories'], isTrue);
      expect(payload['pockets'], hasLength(1));
      expect(
        (payload['pockets'] as List).single,
        containsPair('categories', ['groceries', 'dining']),
      );
    });

    test(
        'can add categories without deleting links omitted from a partial read',
        () {
      final payload = buildPocketsMonthMutationPayload(
        userId: 'user-1',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-05-01',
        currency: 'USD',
        budgetId: 'budget-1',
        totalBudgetCents: 100000,
        pockets: [
          PocketEnvelope(
            id: 'pocket-food',
            name: 'Food',
            budgetAmountCents: 60000,
            spent: 0,
            currency: 'USD',
            icon: 'food',
            color: '#111111',
            budgetId: 'budget-1',
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        envelopeCategories: const {
          'pocket-food': ['Dining'],
        },
        replaceCategories: false,
      );

      expect(payload['replaceCategories'], isFalse);
      expect(
        (payload['pockets'] as List).single,
        containsPair('categories', ['dining']),
      );
    });

    test('serializes only explicit deleted pocket ids for delete replays', () {
      final payload = buildPocketsMonthMutationPayload(
        userId: 'user-1',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-05-01',
        currency: 'USD',
        budgetId: 'budget-1',
        totalBudgetCents: 100000,
        pockets: const [],
        envelopeCategories: const {},
        deletedPocketIds: const [
          ' pocket-food ',
          'optimistic-temp',
          '',
          'pocket-food',
        ],
      );

      expect(payload['replaceMissingPockets'], isFalse);
      expect(payload['deletedPocketIds'], ['pocket-food', 'optimistic-temp']);
    });

    test('preserves rollover settings in authoritative snapshots', () {
      final payload = buildPocketsMonthMutationPayload(
        userId: 'user-1',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-05-01',
        currency: 'EUR',
        budgetId: 'budget-1',
        totalBudgetCents: 100000,
        pockets: [
          PocketEnvelope(
            id: 'pocket-food',
            name: 'Food',
            budgetAmountCents: 40000,
            spent: 120,
            currency: 'EUR',
            budgetId: 'budget-1',
            rolloverGroupId: 'rollover-food',
            rolloverEnabled: true,
            rolloverNegative: true,
            rolloverCapCents: 50000,
            openingRolloverCents: 12500,
            rolloverFromPreviousCents: 5000,
            availableBudgetCents: 57500,
            remainingCents: 45500,
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        envelopeCategories: const {},
      );

      final pocket = (payload['pockets'] as List).single as Map;
      expect(pocket['rolloverGroupId'], 'rollover-food');
      expect(pocket['rolloverEnabled'], isTrue);
      expect(pocket['rolloverNegative'], isTrue);
      expect(pocket['rolloverCapCents'], 50000);
      expect(pocket['openingRolloverCents'], 12500);
    });

    test('omits rollover fields when restored cache did not include them', () {
      final legacyPocket = PocketEnvelope.fromJson({
        'id': 'pocket-food',
        'name': 'Food',
        'budget_amount_cents': 40000,
        'spent_cents': 12000,
        'currency': 'EUR',
        'budget_id': 'budget-1',
        'last_updated': DateTime(2026, 5, 1).toIso8601String(),
      });

      final payload = buildPocketsMonthMutationPayload(
        userId: 'user-1',
        scopeType: PocketsScopeType.personal,
        householdId: null,
        periodMonth: '2026-05-01',
        currency: 'EUR',
        budgetId: 'budget-1',
        totalBudgetCents: 100000,
        pockets: [legacyPocket],
        envelopeCategories: const {},
      );

      final pocket = (payload['pockets'] as List).single as Map;
      expect(legacyPocket.hasRolloverFields, isFalse);
      expect(pocket.containsKey('rolloverGroupId'), isFalse);
      expect(pocket.containsKey('rolloverEnabled'), isFalse);
      expect(pocket.containsKey('rolloverNegative'), isFalse);
      expect(pocket.containsKey('rolloverCapCents'), isFalse);
      expect(pocket.containsKey('openingRolloverCents'), isFalse);
    });
  });

  group('PocketsState.hasChanges', () {
    test('detects user-editable pocket metadata and rollover changes', () {
      final now = DateTime(2026, 5, 1);
      final savedPocket = PocketEnvelope(
        id: 'env-food',
        name: 'Food',
        budgetAmountCents: 40000,
        spent: 120,
        currency: 'USD',
        icon: 'restaurant',
        color: '#111111',
        budgetId: 'budget-1',
        rolloverGroupId: 'rollover-food',
        rolloverEnabled: false,
        rolloverNegative: false,
        rolloverCapCents: null,
        openingRolloverCents: 0,
        lastUpdated: now,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [savedPocket],
        editing: [
          savedPocket.copyWith(
            rolloverEnabled: true,
            rolloverNegative: true,
            rolloverCapCents: 50000,
            openingRolloverCents: 12500,
          ),
        ],
        budgetId: 'budget-1',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 400,
        savedTotalBudget: 400,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
        envelopeCategories: const {
          'env-food': ['dining', 'groceries'],
        },
      );

      expect(state.hasChanges, isTrue);
    });

    test('detects category changes independent of ordering and case', () {
      final now = DateTime(2026, 5, 1);
      final pocket = PocketEnvelope(
        id: 'env-food',
        name: 'Food',
        budgetAmountCents: 40000,
        spent: 0,
        currency: 'USD',
        budgetId: 'budget-1',
        lastUpdated: now,
      );
      final unchanged = PocketsState(
        isLoading: false,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget-1',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 400,
        savedTotalBudget: 400,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
        envelopeCategories: const {
          'env-food': ['Groceries', ' dining '],
        },
      );
      final changed = unchanged.copyWith(
        envelopeCategories: const {
          'env-food': ['groceries', 'utilities'],
        },
      );

      expect(unchanged.hasChanges, isFalse);
      expect(changed.hasChanges, isTrue);
    });
  });

  group('applyRebalancedBudgetToPocketsState', () {
    test('updates editing pockets proportionally and preserves saved pockets',
        () {
      final now = DateTime(2026, 1, 1);
      final saved = [
        PocketEnvelope(
          id: 'a',
          name: 'Pocket A',
          budgetAmountCents: 60000,
          spent: 0,
          currency: 'USD',
          lastUpdated: now,
        ),
        PocketEnvelope(
          id: 'b',
          name: 'Pocket B',
          budgetAmountCents: 40000,
          spent: 0,
          currency: 'USD',
          lastUpdated: now,
        ),
      ];
      final editing = [
        saved[0].copyWith(),
        saved[1].copyWith(),
      ];
      final state = PocketsState(
        isLoading: false,
        saved: saved,
        editing: editing,
        budgetId: 'budget-1',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 1000,
        savedTotalBudget: 1000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final updated = applyRebalancedBudgetToPocketsState(
        state: state,
        newTotalBudget: 2000,
      );

      expect(updated.totalBudget, 2000);
      expect(
        updated.editing.map((pocket) => pocket.budgetAmountCents).toList(),
        const [120000, 80000],
      );
      expect(
        updated.saved.map((pocket) => pocket.budgetAmountCents).toList(),
        const [60000, 40000],
      );
      expect(updated.hasChanges, isTrue);
    });

    test('preserves unallocated budget share when total budget changes', () {
      final now = DateTime(2026, 1, 1);
      final pocket = PocketEnvelope(
        id: 'a',
        name: 'Pocket A',
        budgetAmountCents: 20000,
        spent: 0,
        currency: 'USD',
        lastUpdated: now,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget-1',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 1000,
        savedTotalBudget: 1000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final updated = applyRebalancedBudgetToPocketsState(
        state: state,
        newTotalBudget: 2000,
      );

      expect(updated.totalBudget, 2000);
      expect(
        updated.editing.map((pocket) => pocket.budgetAmountCents).toList(),
        const [40000],
      );
    });

    test('keeps saved ratios as the baseline across sequential slider updates',
        () {
      final now = DateTime(2026, 1, 1);
      final pocket = PocketEnvelope(
        id: 'a',
        name: 'Pocket A',
        budgetAmountCents: 20000,
        spent: 0,
        currency: 'USD',
        lastUpdated: now,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget-1',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 1000,
        savedTotalBudget: 1000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final firstTick = applyRebalancedBudgetToPocketsState(
        state: state,
        newTotalBudget: 1010,
      );
      final laterTick = applyRebalancedBudgetToPocketsState(
        state: firstTick,
        newTotalBudget: 2000,
      );

      expect(
        laterTick.editing.map((pocket) => pocket.budgetAmountCents).toList(),
        const [40000],
      );
    });

    test('preserves overallocated budget share when total budget changes', () {
      final now = DateTime(2026, 1, 1);
      final saved = [
        PocketEnvelope(
          id: 'a',
          name: 'Pocket A',
          budgetAmountCents: 80000,
          spent: 0,
          currency: 'USD',
          lastUpdated: now,
        ),
        PocketEnvelope(
          id: 'b',
          name: 'Pocket B',
          budgetAmountCents: 40000,
          spent: 0,
          currency: 'USD',
          lastUpdated: now,
        ),
      ];
      final state = PocketsState(
        isLoading: false,
        saved: saved,
        editing: saved.map((pocket) => pocket.copyWith()).toList(),
        budgetId: 'budget-1',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 1000,
        savedTotalBudget: 1000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final updated = applyRebalancedBudgetToPocketsState(
        state: state,
        newTotalBudget: 500,
      );

      expect(updated.totalBudget, 500);
      final amounts =
          updated.editing.map((pocket) => pocket.budgetAmountCents).toList();
      expect(amounts, const [33330, 16670]);
      expect(amounts.every((amount) => amount % 10 == 0), isTrue);
      expect(amounts.fold<int>(0, (sum, amount) => sum + amount), 50000);
    });

    test('preserves allocation shares for every supported currency', () {
      final now = DateTime(2026, 1, 1);

      for (final currency in getAvailableCurrencyOptions().keys) {
        final stepCents = pocketBudgetAdjustmentStepCents(currency);
        final previousTotalBudgetCents = stepCents * 100;
        final newTotalBudgetCents = stepCents * 200;
        final saved = [
          PocketEnvelope(
            id: '$currency-a',
            name: 'Pocket A',
            budgetAmountCents: stepCents * 25,
            spent: 0,
            currency: currency,
            lastUpdated: now,
          ),
          PocketEnvelope(
            id: '$currency-b',
            name: 'Pocket B',
            budgetAmountCents: stepCents * 15,
            spent: 0,
            currency: currency,
            lastUpdated: now,
          ),
        ];
        final state = PocketsState(
          isLoading: false,
          saved: saved,
          editing: saved.map((pocket) => pocket.copyWith()).toList(),
          budgetId: 'budget-$currency',
          periodMonth: now,
          previousBudget: 0,
          hasPreviousMonthPockets: false,
          currency: currency,
          totalBudget: previousTotalBudgetCents / 100,
          savedTotalBudget: previousTotalBudgetCents / 100,
          unallocatedSpend: 0,
          uncategorized: const [],
          uncategorizedExpenses: const {},
        );

        final updated = applyRebalancedBudgetToPocketsState(
          state: state,
          newTotalBudget: newTotalBudgetCents / 100,
        );
        final amounts =
            updated.editing.map((pocket) => pocket.budgetAmountCents).toList();

        expect(updated.currency, currency);
        expect(
          amounts,
          [stepCents * 50, stepCents * 30],
          reason: 'Currency $currency should preserve allocation ratio',
        );
        expect(
          amounts.every((amount) => amount % stepCents == 0),
          isTrue,
          reason: 'Currency $currency should use its adjustment step',
        );
        expect(
          amounts.fold<int>(0, (sum, amount) => sum + amount) <=
              newTotalBudgetCents,
          isTrue,
          reason: 'Currency $currency should not exceed budget',
        );
      }
    });

    test('preserves VND jar ratios with Vietnam-scale whole-number budgets',
        () {
      final now = DateTime(2026, 1, 1);
      final saved = [
        PocketEnvelope(
          id: 'vnd-food',
          name: 'Food',
          budgetAmountCents: 500000000,
          spent: 0,
          currency: 'VND',
          lastUpdated: now,
        ),
        PocketEnvelope(
          id: 'vnd-rent',
          name: 'Rent',
          budgetAmountCents: 1000000000,
          spent: 0,
          currency: 'VND',
          lastUpdated: now,
        ),
      ];
      final state = PocketsState(
        isLoading: false,
        saved: saved,
        editing: saved.map((pocket) => pocket.copyWith()).toList(),
        budgetId: 'budget-vnd',
        periodMonth: now,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'VND',
        totalBudget: 25000000,
        savedTotalBudget: 25000000,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
      );

      final updated = applyRebalancedBudgetToPocketsState(
        state: state,
        newTotalBudget: 30000000,
      );

      expect(updated.totalBudget, 30000000);
      expect(updated.currency, 'VND');
      expect(
        updated.editing.map((pocket) => pocket.budgetAmountCents).toList(),
        const [600000000, 1200000000],
      );
      expect(
        updated.editing.every(
          (pocket) =>
              pocket.budgetAmountCents %
                  pocketBudgetAdjustmentStepCents('VND') ==
              0,
        ),
        isTrue,
      );
    });
  });

  group('buildUniqueEnvelopeCategoryLinks', () {
    test('normalizes template pocket names before persistence', () {
      expect(normalizePocketTemplateName('  Groceries  '), 'Groceries');
    });

    test('normalizes and deduplicates category links', () {
      final result = buildUniqueEnvelopeCategoryLinks(
        envelopeId: 'env-1',
        categories: const ['Food', ' food ', 'Bills', '', 'BILLS'],
      );

      expect(result, const [
        {'envelope_id': 'env-1', 'category': 'food'},
        {'envelope_id': 'env-1', 'category': 'bills'},
      ]);
    });
  });

  group('filterPocketActualExpenses', () {
    test('keeps only finalized transactions with a spending effect', () {
      final now = DateTime(2026, 4, 3);
      final recurringExpense = ExpenseEntry(
        id: 'rec-exp-1',
        date: now,
        amountCents: 40000,
        category: 'rent',
        createdAt: now,
        type: 'expense',
        isRecurring: true,
      );
      final oneOffExpense = ExpenseEntry(
        id: 'exp-1',
        date: now,
        amountCents: 1200,
        category: 'coffee & tea',
        createdAt: now,
        type: 'expense',
        isRecurring: false,
      );
      final income = ExpenseEntry(
        id: 'inc-1',
        date: now,
        amountCents: 500000,
        category: 'salary',
        createdAt: now,
        type: 'income',
        isRecurring: false,
      );
      final refund = ExpenseEntry(
        id: 'refund-1',
        date: now,
        amountCents: 500,
        category: 'coffee & tea',
        createdAt: now,
        analyticsClass: 'refund_or_reversal',
        analyticsSpendingMultiplier: -1,
      );
      final pending = ExpenseEntry(
        id: 'pending-1',
        date: now,
        amountCents: 700,
        category: 'coffee & tea',
        createdAt: now,
        bankAccountId: 'bank-1',
        analyticsClass: 'consumer_spend',
        analyticsIsFinal: false,
        analyticsSpendingMultiplier: 0,
      );
      final transfer = ExpenseEntry(
        id: 'transfer-1',
        date: now,
        amountCents: 10000,
        category: 'transfer',
        createdAt: now,
        analyticsClass: 'transfer_out',
        analyticsSpendingMultiplier: 0,
      );

      final filtered = filterPocketActualExpenses([
        recurringExpense,
        oneOffExpense,
        income,
        refund,
        pending,
        transfer,
      ]);

      expect(
        filtered.map((e) => e.id).toList(),
        const ['rec-exp-1', 'exp-1', 'refund-1'],
      );
      expect(
        calculatePocketCategorySpendingTotals(filtered),
        const <String, double>{
          'rent': 400,
          'coffee & tea': 7,
        },
      );
    });

    test('overlays local and synced cached rows but not failed rows', () {
      expect(
        shouldLoadLocalPocketExpenseOverlaySyncStatus(localSyncStatusLocal),
        isTrue,
      );
      expect(
        shouldLoadLocalPocketExpenseOverlaySyncStatus(localSyncStatusSynced),
        isTrue,
      );
      expect(
        shouldLoadLocalPocketExpenseOverlaySyncStatus(localSyncStatusFailed),
        isFalse,
      );
    });

    test('resolves personal in-memory optimistic expenses before SQLite writes',
        () {
      final month = DateTime(2026, 5, 1);

      final resolved = resolveInMemoryPocketOverlayExpenses(
        scopeType: PocketsScopeType.personal,
        householdId: null,
        monthStart: month,
        selectedCurrency: 'USD',
        personalExpenses: [
          ExpenseEntry(
            id: 'optimistic_food_1',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1500,
            currency: 'USD',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
          ExpenseEntry(
            id: 'income-ignored',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 50000,
            currency: 'USD',
            category: 'salary',
            createdAt: DateTime(2026, 5, 13),
            type: 'income',
          ),
        ],
        householdExpensesByHouseholdId: const {},
      );

      expect(resolved.map((expense) => expense.id), ['optimistic_food_1']);
    });

    test('resolves household in-memory optimistic expenses by active household',
        () {
      final month = DateTime(2026, 5, 1);

      final resolved = resolveInMemoryPocketOverlayExpenses(
        scopeType: PocketsScopeType.household,
        householdId: 'house-1',
        monthStart: month,
        selectedCurrency: 'USD',
        personalExpenses: const [],
        householdExpensesByHouseholdId: {
          'house-1': [
            ExpenseEntry(
              id: 'optimistic_house_1',
              userId: 'user-1',
              householdId: 'house-1',
              date: DateTime(2026, 5, 13),
              amountCents: 1500,
              currency: 'USD',
              category: 'food',
              createdAt: DateTime(2026, 5, 13),
              type: 'expense',
            ),
          ],
          'house-2': [
            ExpenseEntry(
              id: 'wrong-house',
              userId: 'user-1',
              householdId: 'house-2',
              date: DateTime(2026, 5, 13),
              amountCents: 1500,
              currency: 'USD',
              category: 'food',
              createdAt: DateTime(2026, 5, 13),
              type: 'expense',
            ),
          ],
        },
      );

      expect(resolved.map((expense) => expense.id), ['optimistic_house_1']);
    });

    test('filters in-memory optimistic expenses by viewed month and currency',
        () {
      final month = DateTime(2026, 5, 1);

      final resolved = resolveInMemoryPocketOverlayExpenses(
        scopeType: PocketsScopeType.personal,
        householdId: null,
        monthStart: month,
        selectedCurrency: 'USD',
        personalExpenses: [
          ExpenseEntry(
            id: 'wrong-month',
            userId: 'user-1',
            date: DateTime(2026, 4, 30),
            amountCents: 1500,
            currency: 'USD',
            category: 'food',
            createdAt: DateTime(2026, 4, 30),
            type: 'expense',
          ),
          ExpenseEntry(
            id: 'wrong-currency',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1500,
            currency: 'EUR',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
        ],
        householdExpensesByHouseholdId: const {},
      );

      expect(resolved, isEmpty);
    });

    test('allows in-memory optimistic expenses from selected currency set', () {
      final month = DateTime(2026, 5, 1);

      final resolved = resolveInMemoryPocketOverlayExpenses(
        scopeType: PocketsScopeType.personal,
        householdId: null,
        monthStart: month,
        selectedCurrency: 'USD',
        selectedCurrencies: const ['USD', 'EUR'],
        personalExpenses: [
          ExpenseEntry(
            id: 'optimistic_usd',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1000,
            currency: 'USD',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
          ExpenseEntry(
            id: 'optimistic_eur',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1000,
            currency: 'EUR',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
          ExpenseEntry(
            id: 'optimistic_gbp',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1000,
            currency: 'GBP',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
        ],
        householdExpensesByHouseholdId: const {},
      );

      expect(resolved.map((expense) => expense.id), [
        'optimistic_usd',
        'optimistic_eur',
      ]);
    });

    test(
        'ignores non-optimistic in-memory rows to avoid double counting saved rows',
        () {
      final month = DateTime(2026, 5, 1);

      final resolved = resolveInMemoryPocketOverlayExpenses(
        scopeType: PocketsScopeType.personal,
        householdId: null,
        monthStart: month,
        selectedCurrency: 'USD',
        personalExpenses: [
          ExpenseEntry(
            id: 'server-expense-1',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1500,
            currency: 'USD',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
        ],
        householdExpensesByHouseholdId: const {},
      );

      expect(resolved, isEmpty);
    });

    test('applies local expense overlay to matching pocket immediately', () {
      final month = DateTime(2026, 5, 1);
      final state = PocketsState(
        isLoading: false,
        error: null,
        saved: [
          PocketEnvelope(
            id: 'env-bills',
            name: 'Bills',
            budgetAmountCents: 10000,
            spent: 0,
            currency: 'USD',
            icon: null,
            color: null,
            budgetId: 'budget-1',
            householdId: null,
            lastUpdated: month,
          ),
        ],
        editing: [
          PocketEnvelope(
            id: 'env-bills',
            name: 'Bills',
            budgetAmountCents: 10000,
            spent: 0,
            currency: 'USD',
            icon: null,
            color: null,
            budgetId: 'budget-1',
            householdId: null,
            lastUpdated: month,
          ),
        ],
        budgetId: 'budget-1',
        periodMonth: month,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 100,
        savedTotalBudget: 100,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
        envelopeCategories: const {
          'env-bills': ['bills'],
        },
      );

      final updated = applyLocalPocketExpenseOverlay(
        state: state,
        expenses: [
          ExpenseEntry(
            id: 'optimistic-bills-1',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 2000,
            currency: 'USD',
            category: 'bills',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
        ],
      );

      expect(updated.saved.single.spent, 20);
      expect(updated.editing.single.spent, 20);
      expect(updated.localOverlayExpenseIds, {'optimistic-bills-1'});
      expect(updated.hasChanges, isFalse);
    });

    test('keeps selected-currency-set local overlay in pocket native currency',
        () {
      final month = DateTime(2026, 5, 1);
      final pocket = PocketEnvelope(
        id: 'env-food',
        name: 'Food',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'USD',
        budgetId: 'budget-1',
        lastUpdated: month,
      );
      final state = PocketsState(
        isLoading: false,
        error: null,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget-1',
        periodMonth: month,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 100,
        savedTotalBudget: 100,
        unallocatedSpend: 0,
        uncategorized: const [],
        uncategorizedExpenses: const {},
        envelopeCategories: const {
          'env-food': ['food'],
        },
      );

      final updated = applyLocalPocketExpenseOverlay(
        state: state,
        selectedCurrencies: const ['USD', 'EUR'],
        rates: const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 0.5},
        ),
        expenses: [
          ExpenseEntry(
            id: 'local-usd',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1000,
            currency: 'USD',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
          ExpenseEntry(
            id: 'local-eur',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1000,
            currency: 'EUR',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
          ExpenseEntry(
            id: 'local-gbp',
            userId: 'user-1',
            date: DateTime(2026, 5, 13),
            amountCents: 1000,
            currency: 'GBP',
            category: 'food',
            createdAt: DateTime(2026, 5, 13),
            type: 'expense',
          ),
        ],
      );

      expect(updated.saved.single.spent, 10);
      expect(updated.editing.single.spent, 10);
      expect(updated.localOverlayExpenseIds, {'local-usd', 'local-eur'});
    });
  });

  group('applyPocketCategoryAssignmentProjection', () {
    test('moves unallocated spend into the selected pocket immediately', () {
      final month = DateTime(2026, 5, 1);
      final pocket = PocketEnvelope(
        id: 'env-food',
        name: 'Food',
        budgetAmountCents: 10000,
        spent: 15,
        currency: 'USD',
        budgetId: 'budget-1',
        lastUpdated: month,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget-1',
        periodMonth: month,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'USD',
        totalBudget: 100,
        savedTotalBudget: 100,
        aggregateTotalSpent: 40,
        aggregateSpentByEnvelopeId: const {'env-food': 15},
        unallocatedSpend: 25,
        uncategorized: const [
          UncategorizedCategory(category: 'groceries', amount: 25),
        ],
        uncategorizedExpenses: const {
          'groceries': [
            {
              'id': 'expense-1',
              'date': '2026-05-10',
              'created_at': '2026-05-10T12:00:00Z',
              'amount_cents': 2500,
              'currency': 'USD',
              'category': 'groceries',
              'type': 'expense',
            },
          ],
        },
      );

      final updated = applyPocketCategoryAssignmentProjection(
        state: state,
        pocketId: 'env-food',
        category: 'groceries',
      );

      expect(updated.editing.single.spent, 40);
      expect(updated.saved.single.spent, 40);
      expect(updated.aggregateSpentByEnvelopeId['env-food'], 40);
      expect(updated.unallocatedSpend, 0);
      expect(updated.uncategorized, isEmpty);
      expect(updated.uncategorizedExpenses, isEmpty);
      expect(updated.envelopeCategories['env-food'], ['groceries']);
      expect(updated.savedEnvelopeCategories['env-food'], ['groceries']);
      expect(updated.hasChanges, isFalse);

      final projectedAgain = applyPocketCategoryAssignmentProjection(
        state: updated,
        pocketId: 'env-food',
        category: 'groceries',
      );
      expect(projectedAgain.editing.single.spent, 40);
      expect(projectedAgain.aggregateSpentByEnvelopeId['env-food'], 40);

      final invalidProjection = applyPocketCategoryAssignmentProjection(
        state: state,
        pocketId: 'missing-pocket',
        category: 'groceries',
      );
      expect(identical(invalidProjection, state), isTrue);

      final stateWithOtherUnsavedCategory = state.copyWith(
        envelopeCategories: const {
          'env-food': ['dining'],
        },
        savedEnvelopeCategories: const {
          'env-food': ['bills'],
        },
      );
      final projectedWithOtherUnsavedCategory =
          applyPocketCategoryAssignmentProjection(
        state: stateWithOtherUnsavedCategory,
        pocketId: 'env-food',
        category: 'groceries',
      );
      expect(
        projectedWithOtherUnsavedCategory.envelopeCategories['env-food'],
        ['dining', 'groceries'],
      );
      expect(
        projectedWithOtherUnsavedCategory.savedEnvelopeCategories['env-food'],
        ['bills', 'groceries'],
      );
      expect(projectedWithOtherUnsavedCategory.hasChanges, isTrue);

      final currentWithLaterBudgetEdit =
          projectedWithOtherUnsavedCategory.copyWith(
        editing: [
          projectedWithOtherUnsavedCategory.editing.single.copyWith(
            budgetAmountCents: 12000,
          ),
        ],
      );
      final rolledBack = rollbackPocketCategoryAssignmentProjection(
        current: currentWithLaterBudgetEdit,
        previous: stateWithOtherUnsavedCategory,
        pocketId: 'env-food',
        category: 'groceries',
      );
      expect(rolledBack.editing.single.budgetAmountCents, 12000);
      expect(rolledBack.editing.single.spent, 15);
      expect(rolledBack.unallocatedSpend, 25);
      expect(rolledBack.uncategorized.single.category, 'groceries');
      expect(rolledBack.envelopeCategories['env-food'], ['dining']);
      expect(rolledBack.savedEnvelopeCategories['env-food'], ['bills']);
      expect(rolledBack.hasChanges, isTrue);
    });

    test('keeps pocket card spend in its native currency', () {
      final month = DateTime(2026, 5, 1);
      final pocket = PocketEnvelope(
        id: 'env-food-usd',
        name: 'Food',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'USD',
        budgetId: 'budget-1',
        lastUpdated: month,
      );
      final state = PocketsState(
        isLoading: false,
        saved: [pocket],
        editing: [pocket.copyWith()],
        budgetId: 'budget-1',
        periodMonth: month,
        previousBudget: 0,
        hasPreviousMonthPockets: false,
        currency: 'EUR',
        totalBudget: 100,
        savedTotalBudget: 100,
        aggregateTotalSpent: 30,
        aggregateSpentByEnvelopeId: const {},
        unallocatedSpend: 30,
        uncategorized: const [
          UncategorizedCategory(category: 'groceries', amount: 30),
        ],
        uncategorizedExpenses: const {
          'groceries': [
            {
              'id': 'expense-usd',
              'date': '2026-05-10',
              'created_at': '2026-05-10T12:00:00Z',
              'amount_cents': 1000,
              'currency': 'USD',
              'category': 'groceries',
              'type': 'expense',
            },
            {
              'id': 'expense-eur',
              'date': '2026-05-11',
              'created_at': '2026-05-11T12:00:00Z',
              'amount_cents': 2000,
              'currency': 'EUR',
              'category': 'groceries',
              'type': 'expense',
            },
          ],
        },
      );

      final updated = applyPocketCategoryAssignmentProjection(
        state: state,
        pocketId: 'env-food-usd',
        category: 'groceries',
        selectedCurrencies: const ['USD', 'EUR'],
      );

      expect(updated.editing.single.spent, 10);
      expect(updated.saved.single.spent, 10);
      expect(updated.aggregateSpentByEnvelopeId['env-food-usd'], 30);
      expect(updated.aggregateTotalSpent, 30);
      expect(updated.unallocatedSpend, 0);
    });
  });

  group('resolveEnvelopeRowsForViewedMonth', () {
    test('returns empty when the viewed month has no budget row', () {
      final resolved = resolveEnvelopeRowsForViewedMonth(
        budgetId: null,
        budgetBoundEnvelopeRows: const [
          {'id': 'march-living-costs', 'name': 'Living Costs'},
          {'id': 'march-health', 'name': 'Health'},
        ],
        legacyBudgetlessEnvelopeRows: const [
          {'id': 'legacy-pocket', 'name': 'Legacy Pocket'},
        ],
      );

      expect(resolved, isEmpty);
    });

    test('prefers budget-bound rows over legacy budgetless rows', () {
      final resolved = resolveEnvelopeRowsForViewedMonth(
        budgetId: 'budget-april',
        budgetBoundEnvelopeRows: const [
          {'id': 'april-living-costs', 'name': 'Living Costs'},
        ],
        legacyBudgetlessEnvelopeRows: const [
          {'id': 'legacy-pocket', 'name': 'Legacy Pocket'},
        ],
      );

      expect(resolved, const [
        {'id': 'april-living-costs', 'name': 'Living Costs'},
      ]);
    });

    test('falls back to legacy budgetless rows only for an existing budget',
        () {
      final resolved = resolveEnvelopeRowsForViewedMonth(
        budgetId: 'budget-april',
        budgetBoundEnvelopeRows: const [],
        legacyBudgetlessEnvelopeRows: const [
          {'id': 'legacy-pocket', 'name': 'Legacy Pocket'},
        ],
      );

      expect(resolved, const [
        {'id': 'legacy-pocket', 'name': 'Legacy Pocket'},
      ]);
    });
  });

  group('PocketsScopeParams', () {
    test('toggle participates in equality so providers refresh on change', () {
      final baseParams = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 3, 1),
        currency: 'GBP',
        includeUpcomingRecurring: false,
      );
      final forecastParams = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 3, 1),
        currency: 'GBP',
        includeUpcomingRecurring: true,
      );

      expect(baseParams, isNot(forecastParams));
      expect(baseParams.hashCode, isNot(forecastParams.hashCode));
    });

    test('selected currency set participates in normalized equality', () {
      final usdOnly = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 3, 1),
        currency: 'USD',
        selectedCurrencies: const ['USD'],
      );
      final multiCurrency = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 3, 1),
        currency: 'USD',
        selectedCurrencies: const [' eur ', 'USD', 'EUR'],
      );
      final sameMultiCurrency = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 3, 1),
        currency: 'USD',
        selectedCurrencies: const ['USD', 'EUR'],
      );

      expect(usdOnly, isNot(multiCurrency));
      expect(multiCurrency, sameMultiCurrency);
      expect(multiCurrency.hashCode, sameMultiCurrency.hashCode);
    });

    test('financial month start day participates in equality', () {
      final calendar = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 7, 25),
        currency: 'USD',
      );
      final financial = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 7, 25),
        currency: 'USD',
        financialMonthStartDay: 25,
      );
      final sameFinancial = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 7, 25),
        currency: 'USD',
        financialMonthStartDay: 25,
      );

      expect(calendar, isNot(financial));
      expect(financial, sameFinancial);
      expect(financial.hashCode, sameFinancial.hashCode);
    });
  });

  group('includeUpcomingRecurringInPocketsProvider', () {
    // Owner rule (2026-12-17): only confirmed occurrences are spending.
    test('never counts unconfirmed recurring payments as spent', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(includeUpcomingRecurringInPocketsProvider),
        isFalse,
      );
      expect(
        const PocketsScopeParams(scope: PocketsScopeType.personal)
            .includeUpcomingRecurring,
        isFalse,
      );
    });
  });

  group('normalizePocketTemplateName', () {
    test('returns empty string for whitespace-only names', () {
      expect(normalizePocketTemplateName('   '), '');
    });
  });
}
