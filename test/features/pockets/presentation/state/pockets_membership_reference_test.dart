import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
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

  void seed() {
    state = state.copyWith(
      periodMonth: DateTime(2026, 12),
      currency: 'EUR',
      isLoading: false,
      features: const PocketFeatures(
        transactionAssignments: true,
        membersCapable: true,
      ),
      saved: [
        PocketEnvelope(
          id: 'envelope-g',
          name: 'Groceries',
          budgetAmountCents: 10000,
          spent: 0,
          currency: 'EUR',
          rolloverGroupId: 'lineage-g',
          lastUpdated: DateTime(2026, 12),
          calculationMode: 'v2',
        ),
      ],
    );
  }
}

void main() {
  const seriesId = '3f1a7c52-9d4e-4b8a-a1c2-6e0f9b8d7c11';
  const storedId = '8b2d4f60-7a1c-4e3b-9f5d-2c1e0a9b8d33';
  final rpcCalls = <Map<String, dynamic>>[];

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
          return http.Response(
            '{"success": true}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 500);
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
    database = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        pocketsProvider(
          scope,
        ).overrideWith((ref) => _DecisionPockets(ref, scope)..seed()),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    database.close();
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
}
