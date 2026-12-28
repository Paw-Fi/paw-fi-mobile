import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'actor', email: 'actor@example.com');
}

/// The production notifier without its month read; decisions run the real
/// outbox, optimistic and dispatch paths.
class _DecisionPockets extends PocketsNotifier {
  _DecisionPockets(super.ref, super.params);

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  void seed({
    String targetMode = 'v2',
    PocketEnvelope? categoryPocket,
    List<PocketAssignment> assignments = const [],
    double totalSpent = 50,
  }) {
    final pockets = [
      if (categoryPocket != null) categoryPocket,
      PocketEnvelope(
        id: 'envelope-g',
        name: 'Groceries',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'EUR',
        rolloverGroupId: 'lineage-g',
        lastUpdated: DateTime(2026, 12),
        calculationMode: targetMode,
        serverSpentCents: 0,
      ),
    ];
    state = state.copyWith(
      periodMonth: DateTime(2026, 12),
      currency: 'EUR',
      isLoading: false,
      aggregateTotalSpent: totalSpent,
      features: const PocketFeatures(
        transactionAssignments: true,
        membersCapable: true,
      ),
      saved: pockets,
      editing: pockets,
      assignments: assignments,
      envelopeCategories: {
        if (categoryPocket != null) categoryPocket.id: ['travel'],
      },
    );
  }

  void openBudgetDraftWithUnassigned(ExpenseEntry expense) {
    state = state.copyWith(
      editing: state.saved,
      savedTotalBudget: 100,
      totalBudget: 125,
      unallocatedSpend: 25,
      uncategorized: const [
        UncategorizedCategory(category: 'travel', amount: 25),
      ],
      uncategorizedExpenses: {
        'travel': [expense.toJson()],
      },
    );
  }
}

void main() {
  const seriesId = '3f1a7c52-9d4e-4b8a-a1c2-6e0f9b8d7c11';
  const storedId = '8b2d4f60-7a1c-4e3b-9f5d-2c1e0a9b8d33';
  final rpcCalls = <Map<String, dynamic>>[];
  var retryableFailure = false;
  var terminalRefusal = false;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith(
          'set_pocket_transaction_assignments_v1',
        )) {
          rpcCalls.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (retryableFailure)
            return http.Response('{}', 503, request: request);
          if (terminalRefusal) {
            return http.Response(
              '{"success": false, "code": "INELIGIBLE"}',
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '{"success": true}',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 500, request: request);
      }),
    );
  });

  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: DateTime(2026, 12),
    currency: 'EUR',
  );
  late MonekoDatabase database;
  late ProviderContainer container;

  setUp(() {
    rpcCalls.clear();
    retryableFailure = false;
    terminalRefusal = false;
    database = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        pocketsProvider(
          scope,
        ).overrideWith((ref) => _DecisionPockets(ref, scope)..seed()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  ExpenseEntry expense(
    String id, {
    String? idempotencyKey,
    String? parentRecurringId,
  }) => ExpenseEntry(
    id: id,
    userId: 'actor',
    date: DateTime(2026, 12, 17),
    createdAt: DateTime(2026, 12, 17),
    amountCents: 2500,
    currency: 'EUR',
    category: 'travel',
    type: 'expense',
    idempotencyKey: idempotencyKey,
    parentRecurringId: parentRecurringId,
    clientRecordId: idempotencyKey == null ? null : id,
  );

  Future<bool> include(ExpenseEntry row) => container
      .read(pocketsProvider(scope).notifier)
      .setTransactionPocketMembership(
        expense: row,
        statesByPocketId: const {'lineage-g': PocketAssignmentState.include},
      );

  _DecisionPockets notifier() =>
      container.read(pocketsProvider(scope).notifier) as _DecisionPockets;

  PocketEnvelope categoryPocket({required String mode}) => PocketEnvelope(
    id: 'envelope-travel',
    name: 'Travel',
    budgetAmountCents: 10000,
    spent: 25,
    currency: 'EUR',
    rolloverGroupId: 'lineage-travel',
    lastUpdated: DateTime(2026, 12),
    calculationMode: mode,
    serverSpentCents: 2500,
  );

  Future<void> cacheMonth(List<ExpenseEntry> rows) async {
    await database.upsertTransactions(rows);
    await database.markTransactionsFeedCacheComplete(
      LocalTransactionsFeedQuery(
        userId: 'actor',
        householdId: null,
        currency: 'EUR',
        type: 'expense',
        startDate: DateTime(2026, 12),
        endDate: DateTime(2026, 12, 31),
        pageSize: 500,
      ),
      isComplete: true,
    );
    await container.read(networkReachabilityProvider.future);
  }

  Future<List<Map<String, dynamic>>> queuedDecisions() async => [
    for (final mutation in await database.getOutboxMutations())
      if (mutation.operation == pocketAssignmentOperation)
        jsonDecode(mutation.payloadJson) as Map<String, dynamic>,
  ];

  Future<void> expectRefusedWithoutSideEffects(ExpenseEntry row) async {
    final before = container.read(pocketsProvider(scope));

    expect(await include(row), isFalse);
    await pumpEventQueue();

    expect(await queuedDecisions(), isEmpty);
    expect(rpcCalls, isEmpty);
    expect(container.read(appMutationErrorProvider), isNull);
    final after = container.read(pocketsProvider(scope));
    expect(after.assignments, before.assignments);
    expect(after.membershipPolicies, before.membershipPolicies);
  }

  test('an unsynced recurring occurrence is not sent to the server', () async {
    // Confirmed occurrences write no save receipt, so their local id and
    // key cannot be resolved (22023 "Missing transaction reference").
    await expectRefusedWithoutSideEffects(
      expense(
        'optimistic-recurring-occurrence-$seriesId-2026-12-17',
        parentRecurringId: seriesId,
        idempotencyKey: 'recurring-occurrence:actor:$seriesId:2026-12-17',
      ),
    );
  });

  test('a projected recurring row is not sent to the server', () async {
    await expectRefusedWithoutSideEffects(
      expense(
        buildProjectedRecurringExpenseId(seriesId, DateTime(2026, 12, 17)),
      ),
    );
  });

  test(
    'a pending keyed save-expense create is referenced by its save key',
    () async {
      const localId = 'optimistic_1';
      await database.enqueueMutation(
        clientMutationId: 'mobile:$localId',
        entityType: 'transaction',
        entityId: localId,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': 'actor',
            'clientRecordId': localId,
            'idempotencyKey': 'mobile:$localId',
          },
        },
      );

      expect(
        await include(expense(localId, idempotencyKey: 'mobile:$localId')),
        isTrue,
      );
      await pumpEventQueue();

      final payload = (await queuedDecisions()).single;
      expect(payload['clientSaveKey'], 'mobile:$localId');
      expect(payload['expenseId'], localId);
      final change = (rpcCalls.single['p_changes'] as List).single as Map;
      expect(change['clientSaveKey'], 'mobile:$localId');
      expect(change.containsKey('expenseId'), isFalse);
      expect(
        container
            .read(pocketsProvider(scope))
            .assignmentIndex
            .stateFor(localId, 'lineage-g'),
        PocketAssignmentState.include,
      );
    },
  );

  test('a cancelled create is not referenced', () async {
    const localId = 'optimistic_2';
    final row = expense(localId, idempotencyKey: 'mobile:$localId');
    await database.writeOptimisticTransaction(
      entry: row,
      clientMutationId: 'mobile:$localId',
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'requestBody': {'userId': 'actor', 'idempotencyKey': 'mobile:$localId'},
      },
    );
    expect(
      await database.cancelQueuedOptimisticTransactions(
        transactionIds: const [localId],
        error: 'rejected',
      ),
      isTrue,
    );

    await expectRefusedWithoutSideEffects(row);
  });

  test('a stored transaction is referenced by its id', () async {
    expect(await include(expense(storedId)), isTrue);
    await pumpEventQueue();

    final payload = (await queuedDecisions()).single;
    expect(payload['expenseId'], storedId);
    expect(payload.containsKey('clientSaveKey'), isFalse);
    final change = (rpcCalls.single['p_changes'] as List).single as Map;
    expect(change['expenseId'], storedId);
    expect(change.containsKey('clientSaveKey'), isFalse);
  });

  test(
    'two server-only rows update the Pocket total as each is queued',
    () async {
      const secondId = 'c0c811da-2fe2-4ee2-b934-dd58337edd3f';
      expect(
        await database.getTransactionByIdOrClientRecordId(storedId),
        isNull,
      );
      expect(
        await database.getTransactionByIdOrClientRecordId(secondId),
        isNull,
      );
      expect(await include(expense(storedId)), isTrue);
      expect(container.read(pocketsProvider(scope)).saved.single.spent, 25);
      // The first decision may sync between two additions, while the month
      // snapshot still contains the original server balance.
      await pumpEventQueue();
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(await include(expense(secondId)), isTrue);
      final projected = container.read(pocketsProvider(scope));
      expect(projected.saved.single.spent, 50);
      expect(projected.saved.single.remainingCents, 5000);
      expect(projected.aggregateTotalSpent, 50);
      await pumpEventQueue();
      expect(rpcCalls, hasLength(2));
      for (final call in rpcCalls) {
        final change = (call['p_changes'] as List).single as Map;
        expect(change.containsKey('spendSnapshot'), isFalse);
      }
    },
  );

  test(
    'a retryable failure leaves the row queued and counted in its Pocket',
    () async {
      retryableFailure = true;
      expect(await include(expense(storedId)), isTrue);
      await pumpEventQueue();

      final mutation = (await database.getOutboxMutations()).single;
      expect(mutation.status, localMutationStatusFailed);
      expect(container.read(pocketsProvider(scope)).saved.single.spent, 25);
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  test(
    'offline reload keeps a moved expense in its destination legacy Pocket',
    () async {
      final row = expense(storedId);
      await cacheMonth([row]);
      notifier().seed(
        targetMode: 'legacy',
        categoryPocket: categoryPocket(mode: 'legacy'),
        totalSpent: 25,
      );
      retryableFailure = true;

      expect(await include(row), isTrue);
      final immediate = container.read(pocketsProvider(scope));
      expect(immediate.saved.map((pocket) => pocket.spent), [0, 25]);
      expect(immediate.totalSpent, 25);
      await Future<void>.delayed(pocketsSilentReloadDebounce * 3);

      final reloaded = container.read(pocketsProvider(scope));
      expect(reloaded.saved.map((pocket) => pocket.spent), [0, 25]);
      expect(reloaded.totalSpent, 25);
    },
  );

  test(
    'offline reload counts confirmed and newly created assigned expenses once',
    () async {
      const localId = 'optimistic_new_expense';
      final existing = expense(storedId);
      await cacheMonth([existing]);
      notifier().seed(
        targetMode: 'legacy',
        categoryPocket: categoryPocket(mode: 'v2'),
        totalSpent: 25,
        assignments: [
          PocketAssignment(
            expenseId: existing.id,
            pocketId: 'lineage-travel',
            state: PocketAssignmentState.include,
          ),
        ],
      );
      await database.writeOptimisticTransaction(
        entry: expense(localId, idempotencyKey: 'mobile:$localId'),
        clientMutationId: 'mobile:$localId',
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': 'actor',
            'pocketId': 'lineage-g',
            'date': existing.date.toIso8601String(),
          },
        },
      );
      container.read(pocketsRefreshSignalProvider.notifier).state++;
      await Future<void>.delayed(pocketsSilentReloadDebounce * 3);

      final reloaded = container.read(pocketsProvider(scope));
      expect(reloaded.saved.map((pocket) => pocket.spent), [25, 25]);
      expect(reloaded.totalSpent, 50);
    },
  );

  test(
    'a refused move restores a V2 category Pocket while keeping a budget draft',
    () async {
      final row = expense(storedId);
      await cacheMonth([row]);
      notifier()
        ..seed(
          categoryPocket: categoryPocket(mode: 'v2'),
          totalSpent: 25,
          assignments: [
            const PocketAssignment(
              expenseId: 'other-expense',
              pocketId: 'lineage-travel',
              state: PocketAssignmentState.exclude,
            ),
          ],
        )
        ..updateTotalBudget(125);
      terminalRefusal = true;
      final reported = Completer<void>();
      container.listen(appMutationErrorProvider, (_, event) {
        if (event != null && !reported.isCompleted) reported.complete();
      });

      expect(await include(row), isTrue);
      await reported.future;

      final rolledBack = container.read(pocketsProvider(scope));
      expect(rolledBack.totalBudget, 125);
      expect(rolledBack.saved.map((pocket) => pocket.spent), [25, 0]);
      expect(rolledBack.editing.map((pocket) => pocket.spent), [25, 0]);
      expect(rolledBack.totalSpent, 25);
      expect(rolledBack.assignmentIndex.isExplicitOnly(row.id), isFalse);
    },
  );

  test(
    'a refused assignment restores the row and spending without losing a budget draft',
    () async {
      final notifier =
          container.read(pocketsProvider(scope).notifier) as _DecisionPockets;
      final row = expense(storedId);
      notifier.openBudgetDraftWithUnassigned(row);
      terminalRefusal = true;
      final reported = Completer<void>();
      container.listen(appMutationErrorProvider, (_, event) {
        if (event != null && !reported.isCompleted) reported.complete();
      });
      expect(await include(row), isTrue);
      await reported.future;
      expect(rpcCalls, hasLength(1));
      final cancelled = (await database.getOutboxMutations()).single;
      expect(
        cancelled.status,
        localMutationStatusCancelled,
        reason: cancelled.lastError,
      );

      final rolledBack = container.read(pocketsProvider(scope));
      expect(rolledBack.totalBudget, 125);
      expect(rolledBack.editing.single.spent, 0);
      expect(rolledBack.saved.single.spent, 0);
      expect(rolledBack.unallocatedSpend, 25);
      expect(rolledBack.uncategorizedExpenses['travel'], [row.toJson()]);
      expect(rolledBack.assignmentIndex.isExplicitOnly(storedId), isFalse);
      expect(container.read(appMutationErrorProvider), isNotNull);
    },
  );
}
