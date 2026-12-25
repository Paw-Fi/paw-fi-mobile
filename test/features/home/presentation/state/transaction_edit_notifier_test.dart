import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockFunctionsClient extends Mock implements FunctionsClient {}

class _MockFunctionResponse extends Mock implements FunctionResponse {}

class _TestAuth extends Auth {
  _TestAuth(this._user);

  final AppUser _user;

  @override
  AppUser build() => _user;
}

class _FakeAnalyticsNotifier extends AnalyticsNotifier {
  _FakeAnalyticsNotifier(super.ref) : super() {
    state = AnalyticsData();
  }

  String? loadedUserId;
  Completer<void>? loadCompleter;

  @override
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {
    loadedUserId = userId;
    await loadCompleter?.future;
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  ProviderContainer createContainer({
    required SupabaseClient supabaseClient,
    required void Function(_FakeAnalyticsNotifier notifier)
        onAnalyticsNotifierCreated,
    MonekoDatabase? database,
  }) {
    return ProviderContainer(
      overrides: [
        authProvider.overrideWith(
          () => _TestAuth(const AppUser(uid: 'user-1', email: 'user@test.com')),
        ),
        analyticsProvider.overrideWith((ref) {
          final notifier = _FakeAnalyticsNotifier(ref);
          onAnalyticsNotifierCreated(notifier);
          return notifier;
        }),
        transactionEditSupabaseClientProvider.overrideWithValue(supabaseClient),
        if (database != null)
          localDatabaseProvider.overrideWith((ref) async => database),
      ],
    );
  }

  group('TransactionEditNotifier.updateExpense', () {
    late _MockSupabaseClient supabaseClient;
    late _MockFunctionsClient functionsClient;
    _FakeAnalyticsNotifier? analyticsNotifier;

    setUp(() {
      supabaseClient = _MockSupabaseClient();
      functionsClient = _MockFunctionsClient();
      analyticsNotifier = null;
      when(() => supabaseClient.functions).thenReturn(functionsClient);
    });

    test(
      'keeps the save successful when category retry throws after primary success',
      () async {
        final primaryResponse = _MockFunctionResponse();
        when(() => primaryResponse.data).thenReturn({
          'success': true,
          'data': {'category': 'food'},
        });

        var callCount = 0;
        final requestBodies = <Map<String, dynamic>>[];
        when(
          () => functionsClient.invoke(
            'update-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((invocation) async {
          callCount += 1;
          requestBodies.add(
            Map<String, dynamic>.from(
              invocation.namedArguments[#body] as Map<String, dynamic>,
            ),
          );
          if (callCount == 1) {
            return primaryResponse;
          }
          throw Exception('retry failed');
        });

        final container = createContainer(
          supabaseClient: supabaseClient,
          onAnalyticsNotifierCreated: (notifier) =>
              analyticsNotifier = notifier,
        );
        addTearDown(container.dispose);

        final result = await container
            .read(transactionEditProvider.notifier)
            .updateExpense('expense-1', {
          'category': 'comida y bebidas',
          'raw_text': 'Transferencia a Alcides Ruiz por Asaditos',
        });

        final state = container.read(transactionEditProvider);
        expect(result, TransactionEditResult.saved);
        expect(state.error, isNull);
        expect(state.isLoading, isFalse);
        expect(analyticsNotifier?.loadedUserId, 'user-1');
        expect(callCount, 2);
        expect(requestBodies.first['clientRecordId'], 'expense-1');
        expect(
          requestBodies.first['clientMutationId'],
          startsWith('mobile:update_transaction_expense-1_'),
        );
        expect(
          requestBodies.first['idempotencyKey'],
          requestBodies.first['clientMutationId'],
        );
        expect(
          (requestBodies.first['updates'] as Map<String, dynamic>).keys,
          containsAll(<String>['category', 'raw_text']),
        );
        expect(
          (requestBodies.last['updates'] as Map<String, dynamic>).keys,
          <String>['category'],
        );
      },
    );

    test(
      'keeps the save successful when category retry returns an error payload',
      () async {
        final primaryResponse = _MockFunctionResponse();
        when(() => primaryResponse.data).thenReturn({
          'success': true,
          'data': {'category': 'food'},
        });

        final retryResponse = _MockFunctionResponse();
        when(() => retryResponse.data).thenReturn({
          'success': false,
          'error': 'retry failed',
          'code': 'SERVER_ERROR',
          'data': {'category': 'food'},
        });

        var callCount = 0;
        final requestBodies = <Map<String, dynamic>>[];
        when(
          () => functionsClient.invoke(
            'update-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((invocation) async {
          callCount += 1;
          requestBodies.add(
            Map<String, dynamic>.from(
              invocation.namedArguments[#body] as Map<String, dynamic>,
            ),
          );
          return callCount == 1 ? primaryResponse : retryResponse;
        });

        final container = createContainer(
          supabaseClient: supabaseClient,
          onAnalyticsNotifierCreated: (notifier) =>
              analyticsNotifier = notifier,
        );
        addTearDown(container.dispose);

        final result = await container
            .read(transactionEditProvider.notifier)
            .updateExpense('expense-1', {
          'category': 'comida y bebidas',
          'raw_text': 'Transferencia a Alcides Ruiz por Asaditos',
        });

        final state = container.read(transactionEditProvider);
        expect(result, TransactionEditResult.saved);
        expect(state.error, isNull);
        expect(state.isLoading, isFalse);
        expect(analyticsNotifier?.loadedUserId, 'user-1');
        expect(callCount, 2);
        expect(
          (requestBodies.first['updates'] as Map<String, dynamic>).keys,
          containsAll(<String>['category', 'raw_text']),
        );
        expect(
          (requestBodies.last['updates'] as Map<String, dynamic>).keys,
          <String>['category'],
        );
      },
    );

    test('returns failure when the primary update response is unsuccessful',
        () async {
      final failedResponse = _MockFunctionResponse();
      when(() => failedResponse.data).thenReturn({
        'success': false,
        'error': 'Failed to update expense',
        'code': 'SERVER_ERROR',
      });

      when(
        () => functionsClient.invoke(
          'update-expense',
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) async => failedResponse);

      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
      );
      addTearDown(container.dispose);

      final result = await container
          .read(transactionEditProvider.notifier)
          .updateExpense('expense-1', {
        'category': 'comida y bebidas',
        'raw_text': 'Transferencia a Alcides Ruiz por Asaditos',
      });

      final state = container.read(transactionEditProvider);
      expect(result, TransactionEditResult.failed);
      expect(state.error, isNotNull);
      expect(state.isLoading, isFalse);
      expect(analyticsNotifier?.loadedUserId, isNull);
      verify(
        () => functionsClient.invoke(
          'update-expense',
          body: any(named: 'body'),
        ),
      ).called(1);
    });

    test('does not report success when no local row was written', () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final failedResponse = _MockFunctionResponse();
      when(() => failedResponse.data).thenReturn({
        'success': false,
        'error': 'Missing transaction',
        'code': 'NOT_FOUND',
      });
      when(
        () => functionsClient.invoke(
          'update-expense',
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) async => failedResponse);
      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
        database: database,
      );
      addTearDown(container.dispose);

      final result = await container
          .read(transactionEditProvider.notifier)
          .updateExpense('missing-expense', {'amount_cents': 1500});

      expect(result, TransactionEditResult.failed);
      verify(
        () => functionsClient.invoke(
          'update-expense',
          body: any(named: 'body'),
        ),
      ).called(1);
    });

    test(
      'returns after backend commit without waiting for full analytics reload',
      () async {
        final successResponse = _MockFunctionResponse();
        when(() => successResponse.data).thenReturn({
          'success': true,
          'data': {'category': 'groceries'},
        });
        when(
          () => functionsClient.invoke(
            'update-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((_) async => successResponse);

        final container = createContainer(
          supabaseClient: supabaseClient,
          onAnalyticsNotifierCreated: (notifier) =>
              analyticsNotifier = notifier,
        );
        addTearDown(container.dispose);

        container.read(analyticsProvider);
        final original = ExpenseEntry(
          id: 'expense-1',
          userId: 'user-1',
          date: DateTime(2026, 4, 29),
          amountCents: 1299,
          category: 'food',
          createdAt: DateTime(2026, 4, 29, 12),
        );
        analyticsNotifier!.state = AnalyticsData(
          pendingExpenses: [original],
        );
        final analyticsReload = Completer<void>();
        analyticsNotifier!.loadCompleter = analyticsReload;

        final result = await container
            .read(transactionEditProvider.notifier)
            .updateExpense('expense-1', {'category': 'groceries'});

        expect(result, TransactionEditResult.saved);
        expect(container.read(transactionEditProvider).isLoading, isFalse);
        expect(analyticsNotifier!.loadedUserId, 'user-1');
        expect(analyticsReload.isCompleted, isFalse);
        expect(
          container.read(analyticsProvider).pendingExpenses.single.category,
          'groceries',
        );

        analyticsReload.complete();
        await Future<void>.delayed(Duration.zero);
      },
    );

    test(
      'updates cached receipt URL and refreshes transaction feed after receipt replacement',
      () async {
        final successResponse = _MockFunctionResponse();
        when(() => successResponse.data).thenReturn({
          'success': true,
          'data': {'receipt_image_url': 'https://example.com/new.jpg'},
        });

        when(
          () => functionsClient.invoke(
            'update-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((_) async => successResponse);

        final container = createContainer(
          supabaseClient: supabaseClient,
          onAnalyticsNotifierCreated: (notifier) =>
              analyticsNotifier = notifier,
        );
        addTearDown(container.dispose);

        container.read(analyticsProvider);
        analyticsNotifier!.state = AnalyticsData(
          pendingExpenses: [
            ExpenseEntry(
              id: 'expense-1',
              date: DateTime(2026, 4, 29),
              amountCents: 1299,
              createdAt: DateTime(2026, 4, 29, 12),
              receiptImageUrl: 'https://example.com/old.jpg',
            ),
          ],
        );

        final originalFeedSignal =
            container.read(transactionsFeedRefreshSignalProvider);
        final originalDashboardSignal =
            container.read(dashboardRefreshSignalProvider);

        final result = await container
            .read(transactionEditProvider.notifier)
            .updateExpense('expense-1', {
          'receipt_image_url': 'https://example.com/new.jpg',
        });

        expect(result, TransactionEditResult.saved);
        expect(
          container
              .read(analyticsProvider)
              .pendingExpenses
              .single
              .receiptImageUrl,
          'https://example.com/new.jpg',
        );
        expect(
          container.read(transactionsFeedRefreshSignalProvider),
          originalFeedSignal + 1,
        );
        expect(
          container.read(dashboardRefreshSignalProvider),
          greaterThan(originalDashboardSignal),
        );
      },
    );

    test(
      'applies household expense optimistic overlay while backend update is in flight',
      () async {
        final successResponse = _MockFunctionResponse();
        when(() => successResponse.data).thenReturn({
          'success': true,
          'data': {'category': 'groceries'},
        });

        final responseCompleter = Completer<FunctionResponse>();
        when(
          () => functionsClient.invoke(
            'update-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((_) => responseCompleter.future);

        final container = createContainer(
          supabaseClient: supabaseClient,
          onAnalyticsNotifierCreated: (notifier) =>
              analyticsNotifier = notifier,
        );
        addTearDown(container.dispose);

        final original = ExpenseEntry(
          id: 'household-expense-1',
          userId: 'user-1',
          householdId: 'household-1',
          date: DateTime(2026, 5, 7),
          amountCents: 1200,
          currency: 'USD',
          category: 'food',
          createdAt: DateTime(2026, 5, 7, 10),
          type: 'expense',
        );

        final updateFuture =
            container.read(transactionEditProvider.notifier).updateExpense(
                  original.id,
                  {'category': 'groceries'},
                  originalExpense: original,
                );

        await Future<void>.delayed(Duration.zero);

        final optimistic = container.read(householdOptimisticExpensesProvider);
        expect(
          optimistic['household-1']?.single.category,
          'groceries',
        );

        responseCompleter.complete(successResponse);
        expect(await updateFuture, TransactionEditResult.saved);
      },
    );

    for (final type in ['expense', 'income']) {
      test(
          'editing an external $type to Transfers retains its financial effect in SQLite and providers',
          () async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final original = ExpenseEntry(
            id: 'external-payment',
            userId: 'user-1',
            date: DateTime(2026, 10, 6),
            createdAt: DateTime(2026, 10, 6),
            amountCents: 1000,
            currency: 'THB',
            category: 'other',
            type: type);
        await database.upsertTransactions([original]);
        final container = createContainer(
            supabaseClient: supabaseClient,
            database: database,
            onAnalyticsNotifierCreated: (notifier) =>
                analyticsNotifier = notifier);
        addTearDown(container.dispose);
        container.read(analyticsProvider);
        analyticsNotifier!.state =
            AnalyticsData(pendingExpenses: [original]);
        expect(
          await container
              .read(transactionEditProvider.notifier)
              .updateExpense(original.id, {'category': 'transfers'}),
          TransactionEditResult.queued,
        );
        final persisted = (await database.getRecentTransactions(
                userId: 'user-1', householdId: null))
            .single;
        final displayed =
            container.read(analyticsProvider).pendingExpenses.single;
        for (final entry in [persisted, displayed]) {
          expect(entry.category, 'transfers');
          expect(entry.currency, 'THB');
          expect(entry.countsTowardIncome, type == 'income');
          expect(entry.effectiveSpendingMultiplier, type == 'expense' ? 1 : 0);
          expect(entry.analyticsClass,
              type == 'income' ? 'income' : 'consumer_spend');
        }
        expect((await database.getOutboxMutations()).single.operation,
            'update_transaction');
        verifyNever(() =>
            functionsClient.invoke('update-expense', body: any(named: 'body')));
      });
    }

    test('returns after writing a canonical edit to the local outbox',
        () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);

      final original = ExpenseEntry(
        id: 'expense-1',
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime(2026, 5, 7, 10),
        type: 'expense',
      );
      await database.upsertTransactions([original]);

      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
        database: database,
      );
      addTearDown(container.dispose);

      container.read(analyticsProvider);
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [original],
      );
      final originalFeedSignal =
          container.read(transactionsFeedRefreshSignalProvider);
      final originalDashboardSignal =
          container.read(dashboardRefreshSignalProvider);

      final result = await container
          .read(transactionEditProvider.notifier)
          .updateExpense('expense-1', {'amount_cents': 1500});
      expect(
        container.read(transactionsFeedRefreshSignalProvider),
        greaterThan(originalFeedSignal),
      );
      expect(
        container.read(dashboardRefreshSignalProvider),
        greaterThan(originalDashboardSignal),
      );

      final mutations = await database.getOutboxMutations();
      final localRows = await database.getRecentTransactions(
        userId: 'user-1',
        householdId: null,
      );

      expect(result, TransactionEditResult.queued);
      expect(mutations.single.operation, 'update_transaction');
      expect(localRows.single.amountCents, 1500);
      verifyNever(
        () =>
            functionsClient.invoke('update-expense', body: any(named: 'body')),
      );
    });

    test('retargets an open optimistic sheet to the canonical local row',
        () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final optimistic = ExpenseEntry(
        id: 'optimistic_1',
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime(2026, 5, 7, 10),
        type: 'expense',
      );
      await database.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: 'mobile:create_1',
        operation: 'create',
        payload: const {'requestBody': <String, dynamic>{}},
      );
      await database.replaceOptimisticTransaction(
        optimisticId: optimistic.id,
        savedEntry: optimistic.copyWith(id: 'server_1'),
        clientMutationId: 'mobile:create_1',
      );
      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
        database: database,
      );
      addTearDown(container.dispose);
      container.read(analyticsProvider);
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [optimistic],
      );

      final result = await container
          .read(transactionEditProvider.notifier)
          .updateExpense(optimistic.id, {'amount_cents': 1500});

      final row = (await database.getRecentTransactions(
        userId: 'user-1',
        householdId: null,
      ))
          .single;
      final mutation = (await database.getOutboxMutations()).last;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      expect(result, TransactionEditResult.queued);
      expect(row.id, 'server_1');
      expect(row.amountCents, 1500);
      expect(payload['expenseId'], 'server_1');
      expect(
        container.read(analyticsProvider).pendingExpenses.single.id,
        'server_1',
      );
    });

    test(
        'updates a pending optimistic create locally without invoking update-expense against its local id',
        () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final optimistic = ExpenseEntry(
        id: 'optimistic_1',
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime(2026, 5, 7, 10),
        type: 'expense',
      );
      await database.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: 'mobile:create_1',
        operation: 'create',
        payload: const {'requestBody': <String, dynamic>{}},
      );
      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
        database: database,
      );
      addTearDown(container.dispose);
      container.read(analyticsProvider);
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [optimistic],
      );

      final result = await container
          .read(transactionEditProvider.notifier)
          .updateExpense(optimistic.id, {'amount_cents': 1500});

      final rows = await database.getRecentTransactions(
        userId: 'user-1',
        householdId: null,
      );
      expect(result, TransactionEditResult.queued);
      expect(rows.single.amountCents, 1500);
      verifyNever(
        () =>
            functionsClient.invoke('update-expense', body: any(named: 'body')),
      );
    });

    test('deletes an actively syncing optimistic create locally', () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final optimistic = ExpenseEntry(
        id: 'optimistic_1',
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime(2026, 5, 7, 10),
        type: 'expense',
      );
      await database.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: 'mobile:create_1',
        operation: 'create',
        payload: const {'requestBody': <String, dynamic>{}},
      );
      await database.markMutationSyncing('mobile:create_1');
      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
        database: database,
      );
      addTearDown(container.dispose);
      container.read(analyticsProvider);
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [optimistic],
      );

      final result = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([optimistic]);

      final mutations = await database.getOutboxMutations();
      expect(result, isTrue);
      expect(
        await database.getRecentTransactions(
            userId: 'user-1', householdId: null),
        isEmpty,
      );
      expect(
        mutations
            .singleWhere(
              (mutation) => mutation.operation == 'delete_transaction',
            )
            .status,
        localMutationStatusQueued,
      );
      verifyNever(
        () =>
            functionsClient.invoke('delete-expense', body: any(named: 'body')),
      );
    });

    test(
        'delete removes personal transaction immediately and rolls back on failure',
        () async {
      const expenseId = '11111111-1111-4111-8111-111111111111';
      final failedResponse = _MockFunctionResponse();
      when(() => failedResponse.data).thenReturn({
        'success': false,
        'error': 'network failed',
      });

      final responseCompleter = Completer<FunctionResponse>();
      when(
        () => functionsClient.invoke(
          'delete-expense',
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) => responseCompleter.future);

      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
      );
      addTearDown(container.dispose);

      final original = ExpenseEntry(
        id: expenseId,
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime(2026, 5, 7, 10),
        type: 'expense',
      );

      container.read(analyticsProvider);
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [original],
      );

      final deleteFuture = container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([original]);

      await Future<void>.delayed(Duration.zero);
      expect(container.read(analyticsProvider).pendingExpenses, isEmpty);

      responseCompleter.complete(failedResponse);
      expect(await deleteFuture, isFalse);
      expect(
        container.read(analyticsProvider).pendingExpenses.single.id,
        expenseId,
      );
    });

    test('successful household delete persists tombstone and clears caches',
        () async {
      const expenseId = '22222222-2222-4222-8222-222222222222';
      const householdId = '33333333-3333-4333-8333-333333333333';
      SharedPreferences.setMockInitialValues({
        'households:expenses:v1:$householdId:1000': 'cached-expenses',
        'households:splits:v1:$householdId:all': 'cached-splits',
        'households:settlement-payments:v1:$householdId:user-1':
            'cached-payments',
        'unrelated': 'keep',
      });
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final response = _MockFunctionResponse();
      when(() => response.data).thenReturn({'success': true});
      final requestStarted = Completer<void>();
      final responseCompleter = Completer<FunctionResponse>();
      when(
        () => functionsClient.invoke(
          'delete-expense',
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) {
        requestStarted.complete();
        return responseCompleter.future;
      });
      final original = ExpenseEntry(
        id: expenseId,
        userId: 'user-1',
        householdId: householdId,
        date: DateTime(2026, 7, 13),
        amountCents: 10000,
        currency: 'USD',
        createdAt: DateTime(2026, 7, 13),
        type: 'expense',
      );
      await database.upsertTransactions([original]);
      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
        database: database,
      );
      addTearDown(container.dispose);
      container.read(analyticsProvider);
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [original],
      );
      final originalFeedSignal =
          container.read(transactionsFeedRefreshSignalProvider);
      final originalDashboardSignal =
          container.read(dashboardRefreshSignalProvider);

      final deleteFuture = container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([original]);
      await requestStarted.future;
      expect(
        container.read(transactionsFeedRefreshSignalProvider),
        greaterThan(originalFeedSignal),
      );
      expect(
        container.read(dashboardRefreshSignalProvider),
        greaterThan(originalDashboardSignal),
      );

      responseCompleter.complete(response);
      final result = await deleteFuture;
      final deletedIds = await database.getActiveTransactionTombstoneIds(
        userId: 'user-1',
        householdId: householdId,
      );
      final preferences = await SharedPreferences.getInstance();

      expect(result, isTrue);
      expect(deletedIds, contains(expenseId));
      expect(
        preferences.getKeys().where((key) => key.contains(householdId)),
        isEmpty,
      );
      expect(preferences.getString('unrelated'), 'keep');
    });

    group('a row that only SQLite holds', () {
      const expenseId = '44444444-4444-4444-8444-444444444444';
      final original = ExpenseEntry(
        id: expenseId,
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        currency: 'TRY',
        category: 'food',
        rawText: 'akşam yemeği',
        createdAt: DateTime(2026, 5, 7, 10),
        type: 'expense',
      );
      late MonekoDatabase database;
      late ProviderContainer container;

      Future<List<ExpenseEntry>> storedRows() =>
          database.getTransactionsFeedItems(
            const LocalTransactionsFeedQuery(
                userId: 'user-1', householdId: null),
          );

      List<ExpenseEntry> pendingRows() =>
          container.read(analyticsProvider).pendingExpenses;

      setUp(() async {
        database = MonekoDatabase.inMemory();
        await database.upsertTransactions([original]);
        container = createContainer(
          supabaseClient: supabaseClient,
          onAnalyticsNotifierCreated: (notifier) =>
              analyticsNotifier = notifier,
          database: database,
        );
        container.read(analyticsProvider);
      });

      tearDown(() async {
        container.dispose();
        await database.close();
      });

      test('is edited from SQLite and queued', () async {
        expect(pendingRows(), isEmpty);

        final result = await container
            .read(transactionEditProvider.notifier)
            .updateExpense(expenseId, {'amount_cents': 1500});

        expect(result, TransactionEditResult.queued);
        // The edited row is the only one held in memory.
        expect(pendingRows().single.id, expenseId);
        expect(pendingRows().single.amountCents, 1500);
        expect(pendingRows().single.rawText, 'akşam yemeği');
        expect((await storedRows()).single.amountCents, 1500);
        final mutation = (await database.getOutboxMutations()).single;
        expect(mutation.operation, 'update_transaction');
        expect(mutation.entityId, expenseId);
      });

      test('is restored exactly when its edit cannot be stored', () async {
        final result = await container
            .read(transactionEditProvider.notifier)
            .updateExpense(
          expenseId,
          {'amount_cents': 1500},
          // Not JSON: the local write fails after the optimistic update.
          extraBody: {'unencodable': Object()},
        );

        expect(result, TransactionEditResult.failed);
        expect(container.read(transactionEditProvider).error, isNotNull);
        // It was not pending before the edit, so it is not pending after.
        expect(pendingRows(), isEmpty);
        final stored = (await storedRows()).single;
        expect(stored.id, expenseId);
        expect(stored.amountCents, 1200);
        expect(
          await database.getTransactionByIdOrClientRecordId(
            expenseId,
            syncStatus: localSyncStatusSynced,
          ),
          isNotNull,
        );
        expect(await database.hasPendingTransactionUpdatesOrDeletes(), isFalse);
        verifyNever(() =>
            functionsClient.invoke('update-expense', body: any(named: 'body')));
      });

      test('is hidden while its delete is sent and stays deleted on success',
          () async {
        final response = _MockFunctionResponse();
        when(() => response.data).thenReturn({'success': true});
        final requestStarted = Completer<void>();
        final responseCompleter = Completer<FunctionResponse>();
        when(
          () => functionsClient.invoke(
            'delete-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((_) {
          requestStarted.complete();
          return responseCompleter.future;
        });

        final deleteFuture = container
            .read(transactionEditProvider.notifier)
            .deleteExpensesOptimistically([original]);
        await requestStarted.future;
        expect(pendingRows(), isEmpty);
        expect(await storedRows(), isEmpty);

        responseCompleter.complete(response);
        expect(await deleteFuture, isTrue);
        expect(pendingRows(), isEmpty);
        expect(await storedRows(), isEmpty);
      });

      test('stays deleted, without waiting on, when its delete gets no answer',
          () async {
        when(
          () => functionsClient.invoke(
            'delete-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((_) => Completer<FunctionResponse>().future);

        fakeAsync((async) {
          bool? deleted;
          container
              .read(transactionEditProvider.notifier)
              .deleteExpensesOptimistically([original]).then(
                  (value) => deleted = value);
          async.elapse(const Duration(seconds: 29));
          expect(deleted, isNull);
          async.elapse(const Duration(seconds: 2));
          expect(deleted, isTrue);
        });

        expect(container.read(transactionEditProvider).error, isNull);
        expect(await storedRows(), isEmpty);
        // Sent again from the queue.
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusQueued,
        );
      });

      test('comes back in SQLite only when its delete is rejected', () async {
        final rejected = _MockFunctionResponse();
        when(() => rejected.data).thenReturn({
          'success': false,
          'error': 'This transaction is locked',
        });
        final requestStarted = Completer<void>();
        final responseCompleter = Completer<FunctionResponse>();
        when(
          () => functionsClient.invoke(
            'delete-expense',
            body: any(named: 'body'),
          ),
        ).thenAnswer((_) {
          requestStarted.complete();
          return responseCompleter.future;
        });

        final deleteFuture = container
            .read(transactionEditProvider.notifier)
            .deleteExpensesOptimistically([original]);
        await requestStarted.future;
        expect(await storedRows(), isEmpty);

        responseCompleter.complete(rejected);
        expect(await deleteFuture, isFalse);
        expect(container.read(transactionEditProvider).error, isNotNull);
        final stored = (await storedRows()).single;
        expect(stored.id, expenseId);
        expect(stored.amountCents, 1200);
        // It was not pending before the delete, so it is not pending after.
        expect(pendingRows(), isEmpty);
        expect(await database.hasPendingTransactionUpdatesOrDeletes(), isFalse);
      });
    });

    test('a failed edit puts back the pending row it replaced', () async {
      final rejected = _MockFunctionResponse();
      when(() => rejected.data).thenReturn({
        'success': false,
        'error': 'Invalid category',
        'code': 'VALIDATION_ERROR',
      });
      final requestStarted = Completer<void>();
      final responseCompleter = Completer<FunctionResponse>();
      when(
        () => functionsClient.invoke(
          'update-expense',
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) {
        requestStarted.complete();
        return responseCompleter.future;
      });
      final container = createContainer(
        supabaseClient: supabaseClient,
        onAnalyticsNotifierCreated: (notifier) => analyticsNotifier = notifier,
      );
      addTearDown(container.dispose);
      container.read(analyticsProvider);
      final other = ExpenseEntry(
        id: 'optimistic_other',
        userId: 'user-1',
        date: DateTime(2026, 5, 6),
        amountCents: 300,
        createdAt: DateTime(2026, 5, 6, 9),
      );
      final original = ExpenseEntry(
        id: 'optimistic_edited',
        userId: 'user-1',
        date: DateTime(2026, 5, 7),
        amountCents: 1200,
        category: 'food',
        createdAt: DateTime(2026, 5, 7, 10),
      );
      final later = ExpenseEntry(
        id: 'optimistic_later',
        userId: 'user-1',
        date: DateTime(2026, 5, 8),
        amountCents: 900,
        createdAt: DateTime(2026, 5, 8, 9),
      );
      analyticsNotifier!.state = AnalyticsData(
        pendingExpenses: [other, original, later],
      );

      final editFuture = container
          .read(transactionEditProvider.notifier)
          .updateExpense(original.id, {'category': 'groceries'});
      await requestStarted.future;
      final optimistic = container.read(analyticsProvider).pendingExpenses;
      expect(optimistic.map((entry) => entry.id),
          [other.id, original.id, later.id]);
      expect(optimistic[1].category, 'groceries');

      responseCompleter.complete(rejected);
      expect(await editFuture, TransactionEditResult.failed);
      final restored = container.read(analyticsProvider).pendingExpenses;
      expect(restored, hasLength(3));
      expect(identical(restored[0], other), isTrue);
      expect(identical(restored[1], original), isTrue);
      expect(identical(restored[2], later), isTrue);
    });
  });
}
