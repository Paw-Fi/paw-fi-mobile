import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';

import 'package:moneko/core/monitoring/performance_monitor.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/utils/settlement_net_calculator.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';

const _householdId = '00000000-0000-0000-0000-000000000001';

class _TestAuth extends Auth {
  _TestAuth(this.userId);
  final String userId;

  @override
  AppUser build() => AppUser(uid: userId, email: 'test@example.com');
}

class _NoNetworkRepository implements HouseholdRepository {
  @override
  Future<List<ExpenseSplitGroup>> getHouseholdSplits(
          {required String householdId, String? startDate, String? endDate}) =>
      throw StateError('No network should be used for this offline read');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingRepository implements HouseholdRepository {
  final pending = Completer<List<ExpenseSplitGroup>>();
  final dispatched = Completer<void>();
  @override
  Future<List<ExpenseSplitGroup>> getHouseholdSplits(
      {required String householdId, String? startDate, String? endDate}) {
    if (!dispatched.isCompleted) dispatched.complete();
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Answers every read with what the server holds at that moment.
class _ServerRepository implements HouseholdRepository {
  _ServerRepository(this.server);
  List<ExpenseSplitGroup> server;

  @override
  Future<List<ExpenseSplitGroup>> getHouseholdSplits(
          {required String householdId,
          String? startDate,
          String? endDate}) async =>
      server;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The split of one shared expense between this user and a partner.
ExpenseSplitGroup _sharedSplit(int mine, int partner) {
  final now = DateTime(2026, 12, 1);
  ExpenseSplitLine line(String userId, int cents) => ExpenseSplitLine(
        id: 'line-$userId',
        splitGroupId: 'group',
        userId: userId,
        amountCents: cents,
        isSettled: false,
        createdAt: now,
        updatedAt: now,
      );
  return ExpenseSplitGroup(
    id: 'group',
    householdId: _householdId,
    expenseId: 'expense',
    payerUserId: 'user',
    splitType: SplitType.amount,
    currency: 'USD',
    totalAmountCents: mine + partner,
    createdAt: now,
    updatedAt: now,
    splitLines: [line('user', mine), line('partner', partner)],
  );
}

ExpenseEntry _expense(String id) {
  final now = DateTime(2024, 1, 1);
  return ExpenseEntry(
    id: id,
    householdId: _householdId,
    date: now,
    amountCents: 100,
    currency: 'USD',
    createdAt: now,
  );
}

ExpenseSplitGroup _splitGroup(String id,
    {String? expenseId, DateTime? date, String? participant}) {
  final now = date ?? DateTime(2024, 1, 1);
  return ExpenseSplitGroup(
    id: id,
    householdId: _householdId,
    expenseId: expenseId ?? 'e$id',
    payerUserId: 'u1',
    splitType: SplitType.equal,
    currency: 'USD',
    totalAmountCents: 100,
    createdAt: now,
    updatedAt: now,
    splitLines: [
      if (participant != null)
        ExpenseSplitLine(
          id: 'line-$id',
          splitGroupId: id,
          userId: participant,
          amountCents: 100,
          isSettled: false,
          createdAt: now,
          updatedAt: now,
        ),
    ],
  );
}

void main() {
  group('a local split and a later change by a partner', () {
    const params = HouseholdSplitsParams(householdId: _householdId);
    late MonekoDatabase database;
    late _ServerRepository repository;
    late ProviderContainer container;

    List<int?> shownCents() => [
          for (final line in container
              .read(householdSplitsProvider(params))
              .requireValue
              .single
              .splitLines!)
            line.amountCents,
        ];

    /// Another member's change reaches the server, and this device reads.
    Future<void> partnerChangesTo(int mine, int partner) async {
      repository.server = [_sharedSplit(mine, partner)];
      container
          .read(householdRemoteMutationRefreshSignalProvider(_householdId)
              .notifier)
          .state++;
      await pumpEventQueue();
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await cacheHouseholdSplitsSnapshot(
          userId: 'user', params: params, splits: [_sharedSplit(50, 50)]);
      database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      // The server already holds this user's change to 60 / 40.
      repository = _ServerRepository([_sharedSplit(60, 40)]);
      container = ProviderContainer(overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdRepositoryProvider.overrideWithValue(repository),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
        localDatabaseProvider.overrideWith((ref) async => database),
      ]);
      addTearDown(container.dispose);
      // As in the app, where the shell listens to it: read anew on every
      // run of the split list it would report "unknown" first, every time.
      container.listen(networkReachabilityProvider, (_, __) {});
      await container.read(networkReachabilityProvider.future);
      await container.read(localDatabaseProvider.future);
      container
          .read(householdOptimisticSplitsProvider.notifier)
          .addSplitGroup(_householdId, _sharedSplit(60, 40));
    });

    test('is shown once the own change was sent', () async {
      final subscription =
          container.listen(householdSplitsProvider(params), (_, __) {});
      addTearDown(subscription.close);
      await pumpEventQueue();
      expect(shownCents(), [60, 40]);

      await partnerChangesTo(70, 30);

      expect(shownCents(), [70, 30]);
      expect(container.read(householdOptimisticSplitsProvider), isEmpty);
    });

    test('stays behind the own change while that waits to be sent', () async {
      await database.enqueueMutation(
        clientMutationId: 'edit-1',
        entityType: 'transaction',
        entityId: 'expense',
        operation: 'update_transaction',
        payload: const <String, dynamic>{},
      );
      // The server does not have the change yet.
      repository.server = [_sharedSplit(50, 50)];
      final subscription =
          container.listen(householdSplitsProvider(params), (_, __) {});
      addTearDown(subscription.close);
      await pumpEventQueue();
      expect(shownCents(), [60, 40]);

      await partnerChangesTo(70, 30);
      expect(shownCents(), [60, 40]);

      // The own change is sent, and the partner changes the split again:
      // the next read shows it at once.
      await database.markMutationSynced('edit-1');
      await partnerChangesTo(80, 20);
      expect(shownCents(), [80, 20]);
      expect(container.read(householdOptimisticSplitsProvider), isEmpty);
    });

    test('stays behind a save that has not reached the outbox yet', () async {
      final notifier =
          container.read(householdOptimisticSplitsProvider.notifier);
      notifier.hold('expense');
      repository.server = [_sharedSplit(50, 50)];
      final subscription =
          container.listen(householdSplitsProvider(params), (_, __) {});
      addTearDown(subscription.close);
      await pumpEventQueue();
      expect(shownCents(), [60, 40]);
      expect(container.read(householdOptimisticSplitsProvider), isNotEmpty);

      notifier.release('expense');
      await partnerChangesTo(70, 30);
      expect(shownCents(), [70, 30]);
    });

    test('is not given up for a list read before the change was sent',
        () async {
      await database.enqueueMutation(
        clientMutationId: 'edit-1',
        entityType: 'transaction',
        entityId: 'expense',
        operation: 'update_transaction',
        payload: const <String, dynamic>{},
      );
      final slow = _PendingRepository();
      final slowContainer = ProviderContainer(overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdRepositoryProvider.overrideWithValue(slow),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
        localDatabaseProvider.overrideWith((ref) async => database),
      ]);
      addTearDown(slowContainer.dispose);
      await slowContainer.read(networkReachabilityProvider.future);
      await slowContainer.read(localDatabaseProvider.future);
      slowContainer
          .read(householdOptimisticSplitsProvider.notifier)
          .addSplitGroup(_householdId, _sharedSplit(60, 40));
      final subscription =
          slowContainer.listen(householdSplitsProvider(params), (_, __) {});
      addTearDown(subscription.close);
      await slow.dispatched.future;

      // The change is sent while the read from before it is on its way.
      await database.markMutationSynced('edit-1');
      slow.pending.complete([_sharedSplit(50, 50)]);
      await pumpEventQueue();

      expect(
        slowContainer.read(householdOptimisticSplitsProvider)[_householdId],
        hasLength(1),
      );
    });
  });

  test('an actor retains its own offline split snapshot', () async {
    SharedPreferences.setMockInitialValues({});
    const params = HouseholdSplitsParams(householdId: _householdId);
    await cacheHouseholdSplitsSnapshot(
        userId: 'user', params: params, splits: [_splitGroup('cached')]);
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('user')),
      householdRepositoryProvider.overrideWith((ref) => _NoNetworkRepository()),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
    ]);
    addTearDown(container.dispose);
    await container.read(networkReachabilityProvider.future);
    expect(
        (await container.read(householdSplitsProvider(params).future))
            .single
            .id,
        'cached');
    // Another account on the same phone sees nothing of it.
    final other = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('other-user')),
      householdRepositoryProvider.overrideWith((ref) => _NoNetworkRepository()),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
    ]);
    addTearDown(other.dispose);
    await other.read(networkReachabilityProvider.future);
    expect(await other.read(householdSplitsProvider(params).future), isEmpty);
    await clearHouseholdTransactionPersistentCacheForHousehold(_householdId);
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getKeys().where((key) => key.startsWith('households:splits:v2:')),
        isEmpty);
  });

  test('an invalidated background split read cannot repopulate its cache',
      () async {
    SharedPreferences.setMockInitialValues({});
    const params = HouseholdSplitsParams(householdId: _householdId);
    await cacheHouseholdSplitsSnapshot(
        userId: 'user', params: params, splits: [_splitGroup('cached')]);
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getKeys().single;
    final payload = jsonDecode(prefs.getString(key)!) as Map<String, dynamic>;
    payload['cached_at'] = DateTime(2020).toIso8601String();
    await prefs.setString(key, jsonEncode(payload));
    final repository = _PendingRepository();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('user')),
      householdRepositoryProvider.overrideWith((ref) => repository),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
    ]);
    addTearDown(container.dispose);
    await container.read(networkReachabilityProvider.future);
    expect(
        (await container.read(householdSplitsProvider(params).future))
            .single
            .id,
        'cached');
    await repository.dispatched.future;
    container.invalidate(householdSplitsProvider(params));
    await clearHouseholdTransactionPersistentCacheForHousehold(_householdId);
    repository.pending.complete([_splitGroup('late')]);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getString(key), isNull);
  });

  test('settlement replaces cached splits with newer splits after startup',
      () async {
    SharedPreferences.setMockInitialValues({});
    const params = HouseholdSplitsParams(householdId: _householdId);
    final oldSplit =
        _splitGroup('nov-08', date: DateTime(2026, 11, 8), participant: 'user');
    final newSplit =
        _splitGroup('nov-09', date: DateTime(2026, 11, 9), participant: 'user');
    await cacheHouseholdSplitsSnapshot(
        userId: 'user', params: params, splits: [oldSplit]);
    final repository = _PendingRepository();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('user')),
      householdRepositoryProvider.overrideWithValue(repository),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
      householdPendingDeletedExpenseIdsProvider
          .overrideWith((ref, id) async => {}),
      householdSettlementPaymentsProvider.overrideWith(
        (ref, id) async => const <SettlementPaymentRecord>[],
      ),
    ]);
    addTearDown(container.dispose);
    await container.read(networkReachabilityProvider.future);
    final pendingSplit = _splitGroup('pending', participant: 'user');
    container
        .read(householdOptimisticSplitsProvider.notifier)
        .addSplitGroup(_householdId, pendingSplit);

    final provider = householdPairwiseSettlementBalancesV2Provider(
        PairwiseSettlementBalancesParams(
            householdId: _householdId, currency: 'USD'));
    final updated = Completer<int>();
    final subscription = container.listen(provider, (_, next) {
      final balances = next.valueOrNull;
      if (balances != null &&
          balances.single.netCents != 200 &&
          !updated.isCompleted) {
        updated.complete(balances.single.netCents);
      }
    });
    addTearDown(subscription.close);
    expect((await container.read(provider.future)).single.netCents, 200);

    repository.pending.complete([oldSplit, newSplit]);
    expect(await updated.future.timeout(const Duration(seconds: 1)), 300);
  });

  test('a persisted split snapshot cannot cross an actor boundary', () async {
    SharedPreferences.setMockInitialValues({});
    const params = HouseholdSplitsParams(householdId: _householdId);
    await cacheHouseholdSplitsSnapshot(
        userId: 'first-user',
        params: params,
        splits: [_splitGroup('first-user')]);
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('second-user')),
      householdRepositoryProvider.overrideWith((ref) => _NoNetworkRepository()),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
    ]);
    addTearDown(container.dispose);
    await container.read(networkReachabilityProvider.future);
    expect(
        await container.read(householdSplitsProvider(params).future), isEmpty);
  });

  test('household deduplication cannot reuse a different actor cache',
      () async {
    for (final userId in ['first-user', 'second-user']) {
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(() => _TestAuth(userId)),
        householdExpensesProvider
            .overrideWith((ref, params) async => [_expense(userId)]),
        householdSplitsProvider
            .overrideWith((ref, params) => Stream.value([_splitGroup(userId)])),
      ]);
      addTearDown(container.dispose);
      expect(
        (await container.read(cachedHouseholdExpensesProvider(
                    const HouseholdExpensesParams(householdId: _householdId))
                .future))
            .single
            .id,
        userId,
      );
      expect(
        (await container.read(cachedHouseholdSplitsProvider(
                    const HouseholdSplitsParams(householdId: _householdId))
                .future))
            .single
            .id,
        userId,
      );
    }
  });

  test('a single deduplicated failure has no orphan error future', () async {
    final deduplicator = RequestDeduplicator<int>();
    await expectLater(
      deduplicator.deduplicate('read', () async => throw StateError('failed')),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);
  });

  test('invalidated failed reads settle all existing waiters', () async {
    final deduplicator = RequestDeduplicator<int>();
    final pending = Completer<int>();
    final first = deduplicator.deduplicate('read', () => pending.future);
    final second = deduplicator.deduplicate('read', () async => 999);
    final assertions = Future.wait([
      expectLater(first.timeout(const Duration(seconds: 1)), throwsStateError),
      expectLater(second.timeout(const Duration(seconds: 1)), throwsStateError),
    ]);
    deduplicator.invalidate('read');
    pending.completeError(StateError('failed'));
    await assertions;
    expect(await deduplicator.deduplicate('read', () async => 42), 42);
  });

  test('an early deletion-read error is consumed while expenses are pending',
      () async {
    final pending = Completer<List<ExpenseEntry>>();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('user')),
      householdExpensesProvider.overrideWith((ref, params) => pending.future),
      householdDeletedExpenseIdsProvider.overrideWith(
        (ref, householdId) async => throw StateError('deletion read failed'),
      ),
    ]);
    addTearDown(container.dispose);
    const params = HouseholdExpensesParams(householdId: _householdId);
    final assertion = expectLater(
        container.read(cachedHouseholdExpensesProvider(params).future),
        throwsStateError);
    await container.pump();
    pending.complete([]);
    await assertion;
  });

  setUp(() {
    PerformanceMonitor.reset();
    CacheInvalidator().invalidateAll();
  });

  test('cached expenses keep an unmounted base request alive until completion',
      () async {
    final pending = Completer<List<ExpenseEntry>>();
    var disposed = false;
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _TestAuth('user')),
      householdExpensesProvider.overrideWith((ref, params) {
        ref.onDispose(() => disposed = true);
        return pending.future;
      }),
    ]);
    addTearDown(container.dispose);
    const params = HouseholdExpensesParams(householdId: _householdId);
    final result =
        container.read(cachedHouseholdExpensesProvider(params).future);
    await container.pump();
    expect(disposed, isFalse);
    pending.complete([_expense('loaded')]);
    expect((await result).single.id, 'loaded');
  });

  test('recognizes only missing recurring occurrence columns for fallback', () {
    expect(
      isMissingRecurringOccurrenceColumnError(
        const PostgrestException(
          message: 'column expenses.scheduled_occurrence_date does not exist',
          code: '42703',
        ),
      ),
      isTrue,
    );
    expect(
      isMissingRecurringOccurrenceColumnError(
        const PostgrestException(
          message: 'column expenses.category does not exist',
          code: '42703',
        ),
      ),
      isFalse,
    );
  });

  test('a missing merchant relationship still returns household expenses',
      () async {
    final requests = <String>[];
    final client = SupabaseClient(
      'https://example.test',
      'test-anon',
      httpClient: MockClient((request) async {
        final selection = request.url.queryParameters['select']!;
        requests.add(selection);
        expect(request.url.queryParameters['household_id'], 'eq.$_householdId');
        const headers = {'content-type': 'application/json'};
        if (selection.contains('merchants(')) {
          return http.Response(
            jsonEncode({
              'code': 'PGRST200',
              'message': "Could not find a relationship between 'expenses' "
                  "and 'merchants' in the schema cache",
            }),
            400,
            headers: headers,
            request: request,
          );
        }
        return http.Response(
          jsonEncode([
            {
              ..._expense('posted-expense').toJson(),
              'merchant_id': 'canonical-merchant',
              'merchant_structured_name': 'Local Café',
              'scheduled_occurrence_date': '2024-01-01',
            },
          ]),
          200,
          headers: headers,
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);

    final result = await fetchHouseholdExpensesWithCompatibility(
      fetchExpenses: (selectFields) => client
          .from('expenses')
          .select(selectFields)
          .eq('household_id', _householdId),
      ownsRead: () => true,
    );

    expect(requests, hasLength(2));
    expect(requests.last, contains('scheduled_occurrence_date'));
    expect(result.includesMerchantMetadata, isFalse);
    final row = ExpenseEntry.fromJson(result.rows.single);
    expect(row.id, 'posted-expense');
    expect(row.merchantId, 'canonical-merchant');
    expect(row.merchantStructuredName, 'Local Café');
    expect(row.scheduledOccurrenceDate, DateTime(2024));
  });

  for (final recurringErrorFirst in [true, false]) {
    final first = recurringErrorFirst ? 'occurrence column' : 'merchant join';
    test('supports both missing fields when the $first fails first', () async {
      const merchantError = PostgrestException(
        message: "Could not find a relationship between 'expenses' "
            "and 'merchants' in the schema cache",
        code: 'PGRST200',
      );
      const occurrenceError = PostgrestException(
        message: 'column expenses.scheduled_occurrence_date does not exist',
        code: '42703',
      );
      final errors = recurringErrorFirst
          ? [occurrenceError, merchantError]
          : [merchantError, occurrenceError];
      final requests = <String>[];
      final result = await fetchHouseholdExpensesWithCompatibility(
        fetchExpenses: (selectFields) async {
          requests.add(selectFields);
          if (errors.isNotEmpty) throw errors.removeAt(0);
          return [_expense('posted-expense').toJson()];
        },
        ownsRead: () => true,
      );

      expect(requests, hasLength(3));
      expect(requests[1].contains('merchants('), recurringErrorFirst);
      expect(requests[1].contains('scheduled_occurrence_date'),
          !recurringErrorFirst);
      expect(requests.last, isNot(contains('merchants(')));
      expect(requests.last, isNot(contains('scheduled_occurrence_date')));
      expect(result.rows.single['id'], 'posted-expense');
    });
  }

  test('an unrelated relationship error preserves the original failure',
      () async {
    const error = PostgrestException(
      message: "Could not find a relationship between 'expenses' "
          "and 'receipts' in the schema cache",
      code: 'PGRST200',
    );
    var requests = 0;
    await expectLater(
      fetchHouseholdExpensesWithCompatibility(
        fetchExpenses: (_) async {
          requests++;
          throw error;
        },
        ownsRead: () => true,
      ),
      throwsA(same(error)),
    );
    expect(requests, 1);
  });

  test(
      'cachedHouseholdExpensesProvider refreshes after invalidate even with an in-flight request',
      () async {
    final firstCompleter = Completer<List<ExpenseEntry>>();
    var fetchCount = 0;

    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdExpensesProvider.overrideWith((ref, params) async {
          fetchCount += 1;
          if (fetchCount == 1) {
            return firstCompleter.future;
          }
          return [_expense('new')];
        }),
      ],
    );
    addTearDown(container.dispose);

    const params = HouseholdExpensesParams(householdId: _householdId);
    // Start in-flight request. Suppress its error — disposing the underlying
    // provider mid-load is expected to throw.
    final future1 = container
        .read(cachedHouseholdExpensesProvider(params).future)
        .catchError((_) => <ExpenseEntry>[]);

    container
        .read(cacheInvalidatorProvider)
        .invalidateHouseholdData(_householdId);
    container.invalidate(householdExpensesProvider);
    container.invalidate(cachedHouseholdExpensesProvider);
    await Future<void>.delayed(Duration.zero);

    final result2 = await container
        .read(cachedHouseholdExpensesProvider(params).future)
        .timeout(const Duration(seconds: 1));
    expect(result2.map((e) => e.id).toList(), ['new']);

    firstCompleter.complete([_expense('old')]);
    await future1;

    final result3 =
        await container.read(cachedHouseholdExpensesProvider(params).future);
    expect(result3.map((e) => e.id).toList(), ['new']);
    expect(fetchCount, 2);
  });

  test(
      'cachedHouseholdSplitsProvider refreshes after invalidate even with an in-flight request',
      () async {
    final firstCompleter = Completer<List<ExpenseSplitGroup>>();
    var fetchCount = 0;

    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdSplitsProvider.overrideWith((ref, params) {
          fetchCount += 1;
          if (fetchCount == 1) {
            return Stream.fromFuture(firstCompleter.future);
          }
          return Stream.value([_splitGroup('new')]);
        }),
      ],
    );
    addTearDown(container.dispose);

    const params = HouseholdSplitsParams(householdId: _householdId);
    // Start in-flight request. Suppress its error — disposing the underlying
    // provider mid-load is expected to throw.
    final future1 = container
        .read(cachedHouseholdSplitsProvider(params).future)
        .catchError((_) => <ExpenseSplitGroup>[]);

    container
        .read(cacheInvalidatorProvider)
        .invalidateHouseholdData(_householdId);
    container.invalidate(householdSplitsProvider);
    container.invalidate(cachedHouseholdSplitsProvider);
    await Future<void>.delayed(Duration.zero);

    final result2 = await container
        .read(cachedHouseholdSplitsProvider(params).future)
        .timeout(const Duration(seconds: 1));
    expect(result2.map((e) => e.id).toList(), ['new']);

    firstCompleter.complete([_splitGroup('old')]);
    await future1;

    final result3 =
        await container.read(cachedHouseholdSplitsProvider(params).future);
    expect(result3.map((e) => e.id).toList(), ['new']);
    expect(fetchCount, 2);
  });

  test(
      'cachedHouseholdSplitsProvider does not prune an optimistic split returned by its merged source',
      () async {
    final provisional = _splitGroup(
      'optimistic_split_optimistic-expense',
      expenseId: 'optimistic-expense',
    );
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdSplitsProvider.overrideWith((ref, params) async* {
          // The base provider intentionally overlays this same provisional
          // group onto its remote/cache result.
          yield [provisional];
        }),
      ],
    );
    addTearDown(container.dispose);

    const params = HouseholdSplitsParams(householdId: _householdId);
    container
        .read(householdOptimisticSplitsProvider.notifier)
        .addSplitGroup(_householdId, provisional);

    final result = await container.read(
      cachedHouseholdSplitsProvider(params).future,
    );

    expect(result, [provisional]);
    expect(
      container.read(householdOptimisticSplitsProvider)[_householdId],
      [provisional],
    );
  });

  test(
      'cachedHouseholdExpensesProvider does not prune an optimistic entry returned by its merged source',
      () async {
    final provisional = _expense('optimistic-expense');
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdExpensesProvider.overrideWith((ref, params) async {
          // The base provider intentionally overlays this same provisional
          // entry onto its remote/cache result.
          return [provisional];
        }),
      ],
    );
    addTearDown(container.dispose);

    const params = HouseholdExpensesParams(householdId: _householdId);
    container
        .read(householdOptimisticExpensesProvider.notifier)
        .addExpense(_householdId, provisional);

    final result = await container.read(
      cachedHouseholdExpensesProvider(params).future,
    );

    expect(result, [provisional]);
    expect(
      container.read(householdOptimisticExpensesProvider)[_householdId],
      [provisional],
    );
  });

  test('cached providers exclude persisted transaction tombstones', () async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _TestAuth('user')),
        householdDeletedExpenseIdsProvider.overrideWith(
          (ref, householdId) async => const {'deleted-expense'},
        ),
        householdExpensesProvider.overrideWith(
          (ref, params) async => [
            _expense('kept-expense'),
            _expense('deleted-expense'),
          ],
        ),
        householdSplitsProvider.overrideWith(
          (ref, params) => Stream.value([
            _splitGroup('kept-expense', expenseId: 'kept-expense'),
            _splitGroup('deleted-expense', expenseId: 'deleted-expense'),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);

    const expenseParams = HouseholdExpensesParams(householdId: _householdId);
    const splitParams = HouseholdSplitsParams(householdId: _householdId);
    final expenses = await container.read(
      cachedHouseholdExpensesProvider(expenseParams).future,
    );
    final splits = await container.read(
      cachedHouseholdSplitsProvider(splitParams).future,
    );

    expect(expenses.map((expense) => expense.id), ['kept-expense']);
    expect(splits.map((split) => split.expenseId), ['kept-expense']);
  });
}
