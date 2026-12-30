import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/presentation/providers/pending_reminder_history_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_snapshot_math.dart';

void main() {
  late Future<http.Response> Function(http.Request request) requestHandler;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) => requestHandler(request)),
    );
  });

  test(
    'household recurring expense persists native split request and outbox',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      Map<String, dynamic>? capturedBody;
      requestHandler = (request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return _successResponse(request, capturedBody!);
      };
      final container = _container(database);
      addTearDown(container.dispose);

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .saveRecurringExpense(
            userId: 'user_1',
            amount: 120,
            category: 'groceries',
            currency: 'USD',
            startDate: DateTime(2026, 2, 1),
            frequency: 'monthly',
            dueTime: '09:00:00',
            description: 'Household groceries',
            merchant: 'Fresh Market',
            householdId: 'household_1',
            customSplitType: SplitType.amount,
            customSplits: _amountSplits(),
            payerUserId: 'user_2',
            accountId: 'wallet_usd',
          );

      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final requestBody = payload['requestBody'] as Map<String, dynamic>;
      final localRows = await database.getRecurringTransactions(
        userId: 'user_1',
        householdId: 'household_1',
      );

      expect(saved?.currency, 'USD');
      expect(saved?.householdId, 'household_1');
      expect(localRows.single.currency, 'USD');
      expect(localRows.single.amountCents, 12000);
      expect(localRows.single.merchant, 'Fresh Market');
      expect(localRows.single.walletId, 'wallet_usd');
      expect(mutation.operation, 'create');
      expect(mutation.status, localMutationStatusSynced);
      expect(requestBody['payerUserId'], 'user_2');
      expect(requestBody['merchant'], 'Fresh Market');
      expect(requestBody['customSplits'], _amountSplitPayload);
      expect((requestBody['recurrence_rule'] as Map)['due_time'], '09:00:00');
      expect(localRows.single.recurrenceRuleJson?['due_time'], '09:00:00');
      expect(capturedBody?['customSplits'], _amountSplitPayload);
      expect(capturedBody?['merchant'], 'Fresh Market');
    },
  );

  for (final isIncome in [false, true]) {
    for (final accountId in [null, 'wallet_usd']) {
      test('an offline ${isIncome ? 'income' : 'expense'} series replays '
          'that its currency was a guess (wallet: $accountId)', () async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        requestHandler = (_) => throw const SocketException('offline');
        final container = _container(database);
        addTearDown(container.dispose);
        final notifier = container.read(
          recurringTransactionSaveProvider.notifier,
        );
        isIncome
            ? await notifier.saveRecurringIncome(
                userId: 'user_1',
                amount: 120,
                category: 'income:salary',
                currency: 'USD',
                currencyIsFallback: true,
                startDate: DateTime(2026, 2, 1),
                frequency: 'monthly',
                accountId: accountId,
              )
            : await notifier.saveRecurringExpense(
                userId: 'user_1',
                amount: 120,
                category: 'groceries',
                currency: 'USD',
                currencyIsFallback: true,
                startDate: DateTime(2026, 2, 1),
                frequency: 'monthly',
                accountId: accountId,
              );

        Map<String, dynamic>? replayed;
        requestHandler = (request) async {
          if (request.url.path.contains('/functions/v1/save-')) {
            replayed = jsonDecode(request.body) as Map<String, dynamic>;
            return _successResponse(request, replayed!);
          }
          return http.Response('[]', 200, request: request);
        };
        final live = await container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        await SyncCoordinator(
          database: database,
          // Past every retry delay.
          now: () => DateTime.now().add(const Duration(minutes: 10)),
          dispatchMutation: live.dispatchMutation,
          onMutationCancelled: live.onMutationCancelled,
        ).drainOutbox();
        expect(replayed?['currency'], 'USD');
        expect(replayed?['currencyIsFallback'], isTrue);
      });
    }
  }

  for (final isIncome in [false, true]) {
    for (final isWalletKnown in [true, false]) {
      test('an ${isIncome ? 'income' : 'expense'} series without a wallet says '
          'so only when that is known ($isWalletKnown)', () async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        requestHandler = (_) => throw const SocketException('offline');
        final container = _container(database);
        addTearDown(container.dispose);
        final notifier = container.read(
          recurringTransactionSaveProvider.notifier,
        );
        final save = isIncome
            ? notifier.saveRecurringIncome
            : notifier.saveRecurringExpense;
        await Function.apply(save, const [], {
          #userId: 'user_1',
          #amount: 120.0,
          #category: isIncome ? 'income:salary' : 'groceries',
          #currency: 'USD',
          #startDate: DateTime(2026, 2, 1),
          #frequency: 'monthly',
          #isWalletKnown: isWalletKnown,
        });

        final mutation = (await database.getOutboxMutations()).single;
        final payload = jsonDecode(mutation.payloadJson) as Map;
        final body = payload['requestBody'] as Map;
        expect(body.containsKey('accountId'), isWalletKnown);
        expect(body['accountId'], isNull);
      });
    }
  }

  // The sheet has closed: a refused series must not be undone and lost.
  for (final isIncome in [false, true]) {
    for (final (code, status, message) in [
      ('UNAUTHORIZED', localMutationStatusNeedsReview, spaceAccessRevokedCode),
      (
        savedNotAccessibleCode,
        localMutationStatusCancelled,
        savedNotAccessibleCode,
      ),
    ]) {
      test('a recurring ${isIncome ? 'income' : 'expense'} saved online to a '
          'Space the user left is settled by the outbox ($code)', () async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        requestHandler = (request) async => http.Response(
          jsonEncode({'success': false, 'code': code, 'error': 'Forbidden'}),
          403,
          headers: {'content-type': 'application/json'},
          request: request,
        );
        final container = _container(database);
        addTearDown(container.dispose);
        final notifier = container.read(
          recurringTransactionSaveProvider.notifier,
        );
        final saved = isIncome
            ? await notifier.saveRecurringIncome(
                userId: 'user_1',
                amount: 120,
                category: 'income:salary',
                currency: 'USD',
                startDate: DateTime(2026, 2, 1),
                frequency: 'monthly',
                householdId: 'household_1',
              )
            : await notifier.saveRecurringExpense(
                userId: 'user_1',
                amount: 120,
                category: 'groceries',
                currency: 'USD',
                startDate: DateTime(2026, 2, 1),
                frequency: 'monthly',
                householdId: 'household_1',
              );
        expect(saved, isNotNull);
        await container.read(mobileOutboxDrainerProvider).drain();

        final create = (await database.getOutboxMutations()).single;
        expect(create.status, status);
        expect(create.lastError, message);
        expect(container.read(appMutationErrorProvider)?.code, message);
      });
    }
  }

  test(
    'single income occurrence queues the atomic override before replay',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (_) => throw const SocketException('offline');
      final container = _container(database);
      addTearDown(container.dispose);
      final recurring = _recurring(
        householdId: 'household_1',
        type: 'income',
        category: 'income:salary',
      );

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateSingleIncomeOccurrence(
            userId: 'user_1',
            recurringSeries: recurring,
            occurrenceDateToSkip: DateTime(2026, 2, 1),
            amount: 120,
            category: 'income:salary',
            currency: 'USD',
            date: DateTime(2026, 2, 2),
            description: 'February salary',
            merchant: 'Employer',
            source: 'Payroll',
            householdId: 'household_1',
            accountId: 'wallet_usd',
          );

      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final requestBody = payload['requestBody'] as Map<String, dynamic>;

      expect(saved?.amount, 120);
      expect(
        mutation.operation,
        localRecurringOccurrenceConfirmationMutationOperation,
      );
      expect(payload['functionName'], 'save-recurring-occurrence-override');
      expect(requestBody['source'], 'Payroll');
      expect(requestBody['category'], 'income:salary');
      expect(requestBody['currency'], 'USD');
      expect(requestBody['accountId'], 'wallet_usd');

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusFailed,
      );
    },
  );

  test(
    'bank-generated occurrence can queue a manual confirmation offline',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final container = _container(database);
      addTearDown(container.dispose);
      requestHandler = (_) => throw const SocketException('offline');
      final recurring = RecurringTransaction.fromJson({
        ..._recurring(householdId: null).toJson(),
        'provider': null,
        'provider_fields': {'source': 'plaid_recurring_template'},
      });
      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(
            RecurringOccurrenceConfirmationCommand(
              userId: 'user_1',
              recurringTransaction: recurring,
              scheduledOccurrenceDate: recurring.date,
              paidDate: recurring.date,
              amountCents: 11760,
              accountId: 'wallet_usd',
            ),
          );
      expect(result.isQueued, isTrue);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusFailed,
      );
    },
  );

  test(
    'confirmed local occurrence cannot queue a second confirmation',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final container = _container(database);
      addTearDown(container.dispose);
      final today = DateTime.now();
      final recurring = _recurring(householdId: null, date: today);
      await database.upsertTransactions([
        ExpenseEntry(
          id: 'confirmed-occurrence',
          userId: 'user_1',
          date: today,
          amountCents: 10000,
          currency: 'USD',
          category: 'housing',
          createdAt: today,
          type: 'expense',
          parentRecurringId: recurring.id,
          scheduledOccurrenceDate: today,
          recurringConfirmedAt: today,
          recurringConfirmationSource: 'user',
        ),
      ]);

      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(
            RecurringOccurrenceConfirmationCommand(
              userId: 'user_1',
              recurringTransaction: recurring,
              scheduledOccurrenceDate: today,
              paidDate: today,
              amountCents: 11000,
              accountId: 'wallet_usd',
            ),
          );

      expect(result.isQueued, isTrue);
      expect(result.optimisticId, 'confirmed-occurrence');
      expect(await database.getOutboxMutations(), isEmpty);
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          'confirmed-occurrence',
        ))?.amountCents,
        10000,
      );
    },
  );

  test('next future occurrence preconfirmation stays local-first', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    requestHandler = (_) => throw const SocketException('offline');
    final container = _container(database);
    addTearDown(container.dispose);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final scheduledDate = today.add(const Duration(days: 30));
    final paidDate = scheduledDate.add(const Duration(days: 10));
    final recurring = _recurring(
      householdId: null,
      date: today,
    ).copyWith(serverNextOccurrenceDate: scheduledDate);

    final command = RecurringOccurrenceConfirmationCommand(
      userId: 'user_1',
      recurringTransaction: recurring,
      scheduledOccurrenceDate: scheduledDate,
      paidDate: paidDate,
      amountCents: 10000,
      accountId: 'wallet_usd',
      allowNextPreconfirmation: true,
    );
    final result = await container
        .read(recurringOccurrenceConfirmationProvider)
        .confirm(command);

    expect(result.isQueued, isTrue);
    final localEntry = await database.getTransactionByIdOrClientRecordId(
      command.optimisticId,
    );
    expect(formatDateOnlyYmd(localEntry!.date), formatDateOnlyYmd(paidDate));
    expect(
      formatDateOnlyYmd(localEntry.scheduledOccurrenceDate!),
      formatDateOnlyYmd(scheduledDate),
    );
    final laterScheduledDate = scheduledDate.add(const Duration(days: 30));
    final secondResult = await container
        .read(recurringOccurrenceConfirmationProvider)
        .confirm(
          RecurringOccurrenceConfirmationCommand(
            userId: 'user_1',
            recurringTransaction: recurring.copyWith(
              serverNextOccurrenceDate: laterScheduledDate,
            ),
            scheduledOccurrenceDate: laterScheduledDate,
            paidDate: laterScheduledDate,
            amountCents: 10000,
            accountId: 'wallet_usd',
            allowNextPreconfirmation: true,
          ),
        );
    expect(secondResult.isQueued, isFalse);
    await _waitForAsync(() async {
      final mutations = await database.getOutboxMutations();
      return mutations.length == 1 &&
          mutations.single.status == localMutationStatusFailed;
    });
  });

  test(
    'stale reconfirmation preserves the original queued occurrence',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (_) => throw const SocketException('offline');
      final container = _container(database);
      addTearDown(container.dispose);
      final today = DateTime.now();
      final recurring = _recurring(householdId: null, date: today);
      final firstCommand = RecurringOccurrenceConfirmationCommand(
        userId: 'user_1',
        recurringTransaction: recurring,
        scheduledOccurrenceDate: today,
        paidDate: today,
        amountCents: 10000,
        accountId: 'wallet_usd',
      );

      final firstResult = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(firstCommand);
      expect(firstResult.isQueued, isTrue);
      await _waitForAsync(() async {
        final mutations = await database.getOutboxMutations();
        return mutations.length == 1 &&
            mutations.single.status == localMutationStatusFailed;
      });
      final originalMutation = (await database.getOutboxMutations()).single;
      final originalPayload =
          jsonDecode(originalMutation.payloadJson) as Map<String, dynamic>;

      final staleResult = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(
            RecurringOccurrenceConfirmationCommand(
              userId: 'user_1',
              recurringTransaction: recurring,
              scheduledOccurrenceDate: today,
              paidDate: today,
              amountCents: 12500,
              accountId: 'wallet_usd',
            ),
          );

      expect(staleResult.isQueued, isTrue);
      expect(staleResult.optimisticId, firstCommand.optimisticId);
      await container.read(mobileOutboxDrainerProvider).drain();
      final preservedEntry = await database.getTransactionByIdOrClientRecordId(
        firstCommand.optimisticId,
      );
      expect(preservedEntry, isNotNull);
      final preserved = preservedEntry!;
      expect(preserved.amountCents, 10000);
      expect(preserved.parentRecurringId, recurring.id);
      expect(
        formatDateOnlyYmd(preserved.scheduledOccurrenceDate!),
        formatDateOnlyYmd(today),
      );
      expect(preserved.clientMutationId, firstCommand.idempotencyKey);
      final preservedMutations = await database.getOutboxMutations();
      expect(preservedMutations, hasLength(1));
      expect(
        preservedMutations.single.clientMutationId,
        originalMutation.clientMutationId,
      );
      expect(preservedMutations.single.entityId, originalMutation.entityId);
      expect(preservedMutations.single.operation, originalMutation.operation);
      expect(
        preservedMutations.single.payloadJson,
        originalMutation.payloadJson,
      );
      expect(
        (originalPayload['requestBody'] as Map<String, dynamic>)['amount'],
        100.0,
      );

      final canonicalEntry = preserved.copyWith(
        id: 'canonical-occurrence',
        clientRecordId: firstCommand.optimisticId,
        clientMutationId: null,
      );
      await database.upsertTransactions([canonicalEntry]);
      await database.markTransactionMutationExhausted(
        mutation: originalMutation,
      );

      final remainingOccurrences = await database
          .getTransactionsByScheduledOccurrenceRange(
            userId: 'user_1',
            householdId: null,
            parentRecurringId: recurring.id,
            startDate: today,
            endDate: today,
          );
      expect(
        remainingOccurrences.map((entry) => entry.id),
        isNot(contains(firstCommand.optimisticId)),
      );
      final retainedCanonical = await database
          .getTransactionByIdOrClientRecordId(canonicalEntry.id);
      expect(retainedCanonical?.amountCents, 10000);
      expect(retainedCanonical?.parentRecurringId, recurring.id);
    },
  );

  test(
    'simultaneous confirmations preserve the first occurrence mutation',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (_) => throw const SocketException('offline');
      final container = _container(database);
      addTearDown(container.dispose);
      final today = DateTime.now();
      final recurring = _recurring(householdId: null, date: today);
      final firstCommand = RecurringOccurrenceConfirmationCommand(
        userId: 'user_1',
        recurringTransaction: recurring,
        scheduledOccurrenceDate: today,
        paidDate: today,
        amountCents: 10000,
        accountId: 'wallet_usd',
      );
      final secondCommand = RecurringOccurrenceConfirmationCommand(
        userId: 'user_1',
        recurringTransaction: recurring,
        scheduledOccurrenceDate: today,
        paidDate: today,
        amountCents: 12500,
        accountId: 'wallet_usd',
      );

      final results = await Future.wait([
        container
            .read(recurringOccurrenceConfirmationProvider)
            .confirm(firstCommand),
        container
            .read(recurringOccurrenceConfirmationProvider)
            .confirm(secondCommand),
      ]);

      expect(
        results.map((result) => result.optimisticId).toSet(),
        hasLength(1),
      );
      await _waitForAsync(() async {
        final mutations = await database.getOutboxMutations();
        return mutations.length == 1 &&
            mutations.single.status == localMutationStatusFailed;
      });
      final retainedEntry = await database.getTransactionByIdOrClientRecordId(
        firstCommand.optimisticId,
      );
      expect(retainedEntry?.amountCents, 10000);
      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      expect((payload['requestBody'] as Map<String, dynamic>)['amount'], 100.0);
    },
  );

  test('materialized occurrence suppresses its stale recurring CTA', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final container = _container(database);
    addTearDown(container.dispose);
    final scheduledDate = DateTime(2026, 9, 12);
    await database.upsertTransactions([
      ExpenseEntry(
        id: 'confirmed-occurrence',
        userId: 'user_1',
        date: scheduledDate,
        amountCents: 10000,
        currency: 'USD',
        category: 'housing',
        createdAt: scheduledDate,
        type: 'expense',
        parentRecurringId: 'recurring_1',
        scheduledOccurrenceDate: scheduledDate,
        recurringConfirmedAt: scheduledDate,
        recurringConfirmationSource: 'user',
      ),
    ]);

    final isMaterialized = await container.read(
      recurringOccurrenceMaterializedProvider(
        RecurringOccurrenceMaterializationQuery(
          userId: 'user_1',
          householdId: null,
          recurringId: 'recurring_1',
          scheduledOccurrenceDate: scheduledDate,
        ),
      ).future,
    );

    expect(isMaterialized, isTrue);
  });

  test(
    'deleting a recurring series removes its materialized occurrences locally',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (request) async => http.Response(
        jsonEncode({'success': true}),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      final container = _container(database);
      addTearDown(container.dispose);
      final recurring = _recurring(householdId: 'household_1');
      final actual = _entry(recurring).copyWith(
        id: 'actual-occurrence-1',
        isRecurring: false,
        parentRecurringId: recurring.id,
        scheduledOccurrenceDate: DateTime(2026, 2, 1),
      );
      await database.upsertTransactions([actual]);
      final notifier = container.read(
        recurringTransactionsProvider('household_1').notifier,
      );
      notifier.addRecurring(recurring);

      final result = await notifier.deleteRecurring(
        'user_1',
        recurring.id,
        transaction: recurring,
      );

      expect(result.success, isTrue);
      expect(
        await database.getTransactionsByParentRecurringId(
          userId: 'user_1',
          householdId: 'household_1',
          parentRecurringId: recurring.id,
        ),
        isEmpty,
      );
    },
  );

  test('deleting a series keeps the payments made before it', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    requestHandler = (request) async => http.Response(
      jsonEncode({'success': true}),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
    var pulls = 0;
    final container = _container(database, onPull: () => pulls++);
    addTearDown(container.dispose);
    final recurring = _recurring(householdId: 'household_1');
    ExpenseEntry payment(String id, String? source) =>
        _entry(recurring).copyWith(
          id: id,
          isRecurring: false,
          parentRecurringId: recurring.id,
          scheduledOccurrenceDate: DateTime(2026, 2, 1),
          recurringConfirmationSource: source,
        );
    await database.upsertTransactions([payment('before', 'linked')]);
    final notifier = container.read(
      recurringTransactionsProvider('household_1').notifier,
    );
    notifier.addRecurring(recurring);

    final result = await notifier.deleteRecurring(
      'user_1',
      recurring.id,
      transaction: recurring,
    );

    expect(result.success, isTrue);
    expect(
      await database.getTransactionByIdOrClientRecordId(
        'before',
        visibleOnly: true,
      ),
      isNotNull,
    );
    expect(pulls, 1, reason: 'its link to the series ended on the server');
  });

  group('pages show a recurring change at once and ask the server when it is '
      'stored:', () {
    final original = _recurring(householdId: 'household_1');
    final originalIncome = _recurring(
      householdId: 'household_1',
      type: 'income',
      category: 'income:salary',
    );
    Future<Object?> save(ProviderContainer container, {required bool income}) {
      final notifier = container.read(
        recurringTransactionSaveProvider.notifier,
      );
      return (income
          ? notifier.saveRecurringIncome
          : notifier.saveRecurringExpense)(
        userId: 'user_1',
        amount: 120,
        category: income ? 'income:salary' : 'housing',
        currency: 'USD',
        startDate: DateTime(2026, 2, 1),
        frequency: 'monthly',
        householdId: 'household_1',
      );
    }

    Future<Object?> edit(ProviderContainer container, {required bool income}) {
      final notifier = container.read(
        recurringTransactionSaveProvider.notifier,
      );
      return (income
          ? notifier.updateRecurringIncome
          : notifier.updateRecurringExpense)(
        userId: 'user_1',
        expenseId: original.id,
        originalTransaction: income ? originalIncome : original,
        amount: 150,
        category: income ? 'income:salary' : 'housing',
        currency: 'USD',
        startDate: DateTime(2026, 2, 1),
        frequency: 'monthly',
        householdId: 'household_1',
        previousHouseholdId: 'household_1',
      );
    }

    for (final (name, change)
        in <(String, Future<Object?> Function(ProviderContainer))>[
          ('a new expense', (container) => save(container, income: false)),
          ('a new income', (container) => save(container, income: true)),
          ('an edited expense', (container) => edit(container, income: false)),
          ('an edited income', (container) => edit(container, income: true)),
          (
            'a deleted series',
            (container) => container
                .read(recurringTransactionsProvider('household_1').notifier)
                .deleteRecurring('user_1', original.id, transaction: original),
          ),
          (
            'a confirmed payment',
            (container) async {
              final now = DateTime.now();
              final today = DateTime(now.year, now.month, now.day);
              await container
                  .read(recurringOccurrenceConfirmationProvider)
                  .confirm(
                    RecurringOccurrenceConfirmationCommand(
                      userId: 'user_1',
                      recurringTransaction: _recurring(
                        householdId: 'household_1',
                        date: today,
                      ),
                      scheduledOccurrenceDate: today,
                      paidDate: today,
                      amountCents: 10000,
                      accountId: 'wallet_usd',
                    ),
                  );
              return container.read(mobileOutboxDrainerProvider).drain();
            },
          ),
        ]) {
      test(name, () async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final container = _container(database);
        addTearDown(container.dispose);
        int feed() => container.read(transactionsFeedRefreshSignalProvider);
        int totals() => serverTotalsStep(container.read);
        final feedBefore = feed(), totalsBefore = totals();
        int? feedWhenSent, totalsWhenSent;
        Map<String, dynamic>? stored;
        requestHandler = (request) async {
          feedWhenSent = feed();
          totalsWhenSent = totals();
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['updates'] == null && body['amount'] == null) {
            return http.Response(
              jsonEncode({'success': true}),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          final response = _successResponse(request, body);
          stored = (jsonDecode(response.body) as Map)['data'];
          if (body['recurringId'] == null) return response;
          // The server answers with the whole payment, its series included.
          stored = {
            ...stored!,
            'is_recurring': false,
            'parent_recurring_id': body['recurringId'],
            'scheduled_occurrence_date': body['scheduledOccurrenceDate'],
            'recurring_confirmed_at': '2026-02-01T00:00:00.000Z',
            'recurring_confirmation_source': 'user',
          };
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'transaction': stored},
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        };

        await change(container);

        expect(feedWhenSent, feedBefore + 1);
        expect(totalsWhenSent, totalsBefore);
        // Once for the feed and once for the dashboard signal.
        expect(totals(), totalsBefore + 2);

        // The pull that follows brings the same row: nothing new.
        if (stored == null) return;
        final revision = database.transactionRevision;
        await database.upsertTransactions([ExpenseEntry.fromJson(stored!)]);
        expect(database.transactionRevision, revision);
      });
    }
  });

  test(
    'terminal recurring deletion restores materialized occurrences locally',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (request) async => _terminalResponse(request);
      final container = _container(database);
      addTearDown(container.dispose);
      final recurring = _recurring(householdId: 'household_1');
      final actual = _entry(recurring).copyWith(
        id: 'actual-occurrence-1',
        isRecurring: false,
        parentRecurringId: recurring.id,
        scheduledOccurrenceDate: DateTime(2026, 2, 1),
      );
      await database.upsertTransactions([actual]);
      final notifier = container.read(
        recurringTransactionsProvider('household_1').notifier,
      );
      notifier.addRecurring(recurring);

      final result = await notifier.deleteRecurring(
        'user_1',
        recurring.id,
        transaction: recurring,
      );

      expect(result.success, isFalse);
      final restoredOccurrences = await database
          .getTransactionsByParentRecurringId(
            userId: 'user_1',
            householdId: 'household_1',
            parentRecurringId: recurring.id,
          );
      expect(restoredOccurrences.single.id, actual.id);
      expect(restoredOccurrences.single.parentRecurringId, recurring.id);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
    },
  );

  for (final code in ['NOT_FOUND', null]) {
    test('deleting a series answered 404 with code $code', () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (request) async =>
          request.url.path.endsWith('/delete-recurring-template')
          ? http.Response(
              jsonEncode({'success': false, if (code != null) 'code': code}),
              404,
              headers: {'content-type': 'application/json'},
              request: request,
            )
          : _terminalResponse(request);
      final container = _container(database);
      addTearDown(container.dispose);
      final recurring = _recurring(householdId: 'household_1');
      final notifier = container.read(
        recurringTransactionsProvider('household_1').notifier,
      );
      notifier.addRecurring(recurring);

      final result = await notifier.deleteRecurring(
        'user_1',
        recurring.id,
        transaction: recurring,
      );

      // Only NOT_FOUND says that the series is already deleted.
      expect(result.success, code != null);
      expect(
        (await database.getOutboxMutations()).single.status,
        code != null
            ? localMutationStatusSynced
            : localMutationStatusCancelled,
      );
    });
  }

  group('a series change made while an earlier one waits to sync', () {
    late MonekoDatabase database;
    late ProviderContainer container;
    late bool online;
    late List<String> requests;
    late Map<String, Map<String, dynamic>> stored;

    setUp(() {
      database = MonekoDatabase.inMemory();
      container = _container(database);
      online = false;
      requests = [];
      stored = {};
      requestHandler = (request) async {
        if (!online) throw const SocketException('offline');
        final name = request.url.path.split('/').last;
        if (!request.url.path.contains('/functions/v1/')) {
          return http.Response('[]', 200, request: request);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final updates = body['updates'] as Map<String, dynamic>?;
        final target =
            body['expenseId'] ?? body['recurringId'] ?? body['operation'];
        final cents = updates?['amount_cents'];
        requests.add([name, ?target, ?cents].join(' '));
        // The stored row, as the server returns it.
        http.Response storeRow(String id, Map<String, dynamic> from) {
          final reply =
              jsonDecode(_successResponse(request, from).body)
                  as Map<String, dynamic>;
          final row = reply['data'] as Map<String, dynamic>
            ..['id'] = id
            ..['is_recurring'] = true;
          row['amount_cents'] = ((row['amount'] as num) * 100).round();
          stored[id] = row;
          return http.Response(
            jsonEncode(reply),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }

        if (name == 'save-expense') return storeRow(_storedSeriesId, body);
        if (syncRecordIdChecksum('$target') == null &&
            target != 'recurring_1') {
          return http.Response(
            jsonEncode({'success': false, 'code': 'VALIDATION_ERROR'}),
            400,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (name == 'delete-recurring-template') {
          stored.remove(target);
          return http.Response(
            jsonEncode({'success': true}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (name != 'update-expense') return _terminalResponse(request);
        return storeRow('$target', body);
      };
    });
    tearDown(() async {
      container.dispose();
      await database.close();
    });

    Future<RecurringTransaction?> edit(
      RecurringTransaction series,
      double amount, {
      String? householdId,
      List<MemberSplit>? splits,
    }) {
      final notifier = container.read(
        recurringTransactionSaveProvider.notifier,
      );
      return (series.type == 'income'
          ? notifier.updateRecurringIncome
          : notifier.updateRecurringExpense)(
        userId: 'user_1',
        expenseId: series.id,
        amount: amount,
        category: series.category,
        currency: 'USD',
        startDate: series.date,
        frequency: 'monthly',
        householdId: householdId ?? series.householdId,
        previousHouseholdId: series.householdId,
        customSplitType: splits == null ? null : SplitType.amount,
        customSplits: splits,
        payerUserId: splits == null ? null : 'user_1',
        accountId: 'wallet_usd',
      );
    }

    Future<RecurringTransaction> storedSeries({
      String type = 'expense',
      String? householdId,
    }) async {
      final series = _recurring(
        type: type,
        category: type == 'income' ? 'income:salary' : 'housing',
        householdId: householdId,
      );
      await database.upsertTransactions([_entry(series)]);
      container
          .read(recurringTransactionsProvider(householdId).notifier)
          .addRecurring(series);
      return series;
    }

    // Changes start a sync of their own; let it end first.
    Future<void> settle() =>
        container.read(mobileOutboxDrainerProvider).drain();

    Future<void> sync() async {
      await settle();
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await SyncCoordinator(
        database: database,
        // Past every retry delay.
        now: () => DateTime.now().add(const Duration(minutes: 10)),
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
      ).drainOutbox();
    }

    for (final type in ['expense', 'income']) {
      test('the last $type edit wins', () async {
        final series = await storedSeries(type: type);
        expect((await edit(series, 12))?.amount, 12);
        online = true;
        expect((await edit(series, 15))?.amount, 15);
        await sync();

        expect(requests, [
          'update-expense recurring_1 1200',
          'update-expense recurring_1 1500',
        ]);
        expect(stored[series.id]?['amount'], 15);
        final row = await database.getTransactionByIdOrClientRecordId(
          series.id,
        );
        expect(row?.amountCents, 1500);
        expect(
          (await database.getOutboxMutations())
              .map((row) => row.status)
              .toSet(),
          {localMutationStatusSynced},
        );
      });
    }

    test('a move to a Space with a split follows the waiting edit', () async {
      final series = await storedSeries();
      await edit(series, 12);
      online = true;
      await edit(
        series,
        120,
        householdId: 'household_1',
        splits: _amountSplits(),
      );
      await sync();

      expect(requests, [
        'update-expense recurring_1 1200',
        'update-expense recurring_1 12000',
      ]);
      expect(stored[series.id]?['household_id'], 'household_1');
      final last = (await database.getOutboxMutations()).last;
      final body =
          (jsonDecode(last.payloadJson) as Map<String, dynamic>)['extraBody']
              as Map<String, dynamic>;
      expect(body['customSplits'], _amountSplitPayload);
    });

    test('a delete follows the waiting edit', () async {
      final series = await storedSeries();
      await edit(series, 12);
      online = true;
      final result = await container
          .read(recurringTransactionsProvider(null).notifier)
          .deleteRecurring('user_1', series.id, transaction: series);
      expect(result.success, isTrue);
      await sync();

      expect(requests, [
        'update-expense recurring_1 1200',
        'delete-recurring-template recurring_1',
      ]);
      expect(
        await database.getTransactionByIdOrClientRecordId(series.id),
        isNull,
      );
    });

    test('an online edit with nothing waiting is still sent at once', () async {
      final series = await storedSeries();
      online = true;
      await edit(series, 15);
      expect(requests, ['update-expense recurring_1 1500']);
    });

    Future<RecurringTransaction> createOffline({DateTime? date}) async =>
        (await container
            .read(recurringTransactionSaveProvider.notifier)
            .saveRecurringExpense(
              userId: 'user_1',
              amount: 9.99,
              category: 'subscriptions',
              currency: 'USD',
              startDate: date ?? DateTime(2026, 2, 1),
              frequency: 'monthly',
              accountId: 'wallet_usd',
            ))!;

    const scope = RecurringReadScope(
      userId: 'user_1',
      householdId: null,
      currencies: ['USD'],
    );
    List<String> shown() => [
      for (final item
          in container
              .read(recurringSeriesOptimisticProvider.notifier)
              .apply(scope, const []))
        item.transaction.id,
    ];

    for (final reconnectsFirst in [false, true]) {
      test('a series created and deleted offline stays deleted '
          '(deleted ${reconnectsFirst ? 'back online' : 'offline'})', () async {
        final series = await createOffline();
        online = reconnectsFirst;
        final result = await container
            .read(recurringTransactionsProvider(null).notifier)
            .deleteRecurring('user_1', series.id, transaction: series);
        expect(result.success, isTrue);
        online = true;
        await sync();

        expect(requests, [
          'save-expense',
          'delete-recurring-template $_storedSeriesId',
        ]);
        expect(stored, isEmpty);
        expect(shown(), isEmpty);
        expect(
          await database.getRecurringTransactions(
            userId: 'user_1',
            householdId: null,
          ),
          isEmpty,
        );
        expect(container.read(appMutationErrorProvider), isNull);
      });
    }

    for (final deletedOffline in [true, false]) {
      test('a series deleted from a screen opened before it was stored is '
          'deleted on the server '
          '(deleted ${deletedOffline ? 'offline' : 'online'})', () async {
        final series = await createOffline();
        online = true;
        await sync();
        expect(stored.keys, [_storedSeriesId]);
        // The screen still names the series by its local ID.
        online = !deletedOffline;
        final result = await container
            .read(recurringTransactionsProvider(null).notifier)
            .deleteRecurring('user_1', series.id, transaction: series);
        expect(result.success, isTrue);
        expect(shown(), isEmpty);
        online = true;
        await sync();

        expect(requests, [
          'save-expense',
          'delete-recurring-template $_storedSeriesId',
        ]);
        expect(stored, isEmpty);
        expect(shown(), isEmpty);
        expect(
          await database.getRecurringTransactions(
            userId: 'user_1',
            householdId: null,
          ),
          isEmpty,
        );
        expect(container.read(appMutationErrorProvider), isNull);
      });
    }

    test('a delete waits for a save the server could not answer', () async {
      final series = await createOffline();
      await container
          .read(recurringTransactionsProvider(null).notifier)
          .deleteRecurring('user_1', series.id, transaction: series);
      // The save fails and backs off; the delete must not go out alone.
      await settle();
      online = true;
      await settle();
      expect(requests, isEmpty);
      expect(
        (await database.getOutboxMutations()).last.status,
        localMutationStatusQueued,
      );
    });

    test('a refused save leaves nothing to delete, and says so once', () async {
      final series = await createOffline();
      await container
          .read(recurringTransactionsProvider(null).notifier)
          .deleteRecurring('user_1', series.id, transaction: series);
      requestHandler = (request) async {
        requests.add(request.url.path.split('/').last);
        return http.Response(
          jsonEncode({'success': false, 'code': 'VALIDATION_ERROR'}),
          400,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      };
      await sync();
      expect(requests, isNot(contains('delete-recurring-template')));
      expect((await database.getOutboxMutations()).map((row) => row.status), [
        localMutationStatusCancelled,
        localMutationStatusSynced,
      ]);
    });

    test('a series created and edited offline is stored with the edit and '
        'shown once', () async {
      final series = await createOffline();
      await edit(series, 15);
      expect(shown(), [series.id]);
      online = true;
      await sync();

      expect(requests, [
        'save-expense',
        'update-expense $_storedSeriesId 1500',
      ]);
      expect(stored[_storedSeriesId]?['amount'], 15);
      expect(shown(), [_storedSeriesId]);
    });

    test('a payment, a skip and a stop queued for a series created offline '
        'wait for it and name the stored series', () async {
      final today = DateTime.now();
      final series = await createOffline(
        date: DateTime(today.year, today.month, today.day),
      );
      final paid = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(
            RecurringOccurrenceConfirmationCommand(
              userId: 'user_1',
              recurringTransaction: series,
              scheduledOccurrenceDate: series.date,
              paidDate: series.date,
              amountCents: 999,
              accountId: 'wallet_usd',
            ),
          );
      expect(paid.isQueued, isTrue);
      await container
          .read(recurringTransactionsProvider(null).notifier)
          .skipOccurrence(
            'user_1',
            series.id,
            series.getNextOccurrence(series.date),
            transaction: series,
          );
      await database.enqueueMutation(
        clientMutationId: 'stop-1',
        entityType: 'recurring_occurrence',
        entityId: series.id,
        operation: 'invoke_function',
        payload: {
          'userId': 'user_1',
          'functionName': 'recurring-lifecycle',
          'requestBody': {'recurringId': series.id, 'operation': 'stop'},
        },
      );
      await settle();
      Future<List<String>> ready() async => [
        for (final row in await database.getSchedulableOutboxMutations())
          row.operation,
      ];
      expect(await ready(), ['create']);

      // The stop shows as pending while it waits.
      expect(
        await container.read(
          pendingRecurringSeriesLifecycleProvider('user_1').future,
        ),
        {series.id},
      );
      final create = (await database.getOutboxMutations()).first;
      await database.replaceOptimisticTransaction(
        optimisticId: series.id,
        savedEntry: _entry(series.copyWith(id: _storedSeriesId)),
        clientMutationId: create.clientMutationId,
      );
      expect(await ready(), [
        localRecurringOccurrenceConfirmationMutationOperation,
        'skip_recurring_occurrence',
        'invoke_function',
      ]);
      for (final row in (await database.getOutboxMutations()).skip(1)) {
        final body =
            (jsonDecode(row.payloadJson) as Map<String, dynamic>)['requestBody']
                as Map<String, dynamic>;
        expect(body['recurringId'], _storedSeriesId, reason: row.operation);
      }
      // The payment still fills its slot.
      expect(
        await database.getTransactionsByScheduledOccurrenceRange(
          userId: 'user_1',
          householdId: null,
          parentRecurringId: _storedSeriesId,
          startDate: series.date,
          endDate: series.date,
        ),
        hasLength(1),
      );
    });

    test('a save answered again after its series was deleted does not bring '
        'it back', () async {
      final series = await createOffline();
      await container
          .read(recurringTransactionsProvider(null).notifier)
          .deleteRecurring('user_1', series.id, transaction: series);
      final create = (await database.getOutboxMutations()).first;
      for (var answer = 0; answer < 2; answer++) {
        expect(
          await database.replaceOptimisticTransaction(
            optimisticId: series.id,
            savedEntry: _entry(series.copyWith(id: _storedSeriesId)),
            clientMutationId: create.clientMutationId,
          ),
          isNull,
        );
      }
      expect(
        await database.getTransactionByIdOrClientRecordId(_storedSeriesId),
        isNull,
      );
    });
  });

  test('a series with history refused with 403 is reported by its code, not as '
      'a permission failure', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    requestHandler = (request) async =>
        request.url.path.endsWith('/delete-recurring-template')
        ? http.Response(
            jsonEncode({
              'success': false,
              'code': 'RECURRING_HAS_HISTORY',
              'error':
                  'A recurring series with history cannot be deleted. '
                  'Stop it instead.',
            }),
            403,
            headers: {'content-type': 'application/json'},
            request: request,
          )
        : _terminalResponse(request);
    final container = _container(database);
    addTearDown(container.dispose);
    final recurring = _recurring(householdId: 'household_1');
    final notifier = container.read(
      recurringTransactionsProvider('household_1').notifier,
    );
    notifier.addRecurring(recurring);

    final result = await notifier.deleteRecurring(
      'user_1',
      recurring.id,
      transaction: recurring,
    );

    expect(result.success, isFalse);
    expect(result.code, 'RECURRING_HAS_HISTORY');
    expect(result.error, isNot(contains('permission')));
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
  });

  test('after a history refusal the cached series offers Stop, not Delete, '
      'without a new read', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final recurring = _recurring(householdId: 'household_1');
    const scope = RecurringReadScope(
      userId: 'user_1',
      householdId: 'household_1',
      currencies: ['USD'],
    );
    // The list as last read, before the first occurrence was due.
    await database.upsertJsonCache(
      namespace: 'recurring_series_page_v1',
      cacheKey: 'user_1|household_1|USD|first|50',
      payload: {
        'items': [
          {...recurring.toJson(), 'has_history': false},
        ],
        'has_more': false,
      },
    );
    // Recurring reads cannot reach the server here (no session), so the
    // list can only learn the history from the refusal itself.
    requestHandler = (request) async {
      return request.url.path.endsWith('/delete-recurring-template')
          ? http.Response(
              jsonEncode({
                'success': false,
                'code': 'RECURRING_HAS_HISTORY',
                'error': 'A recurring series with history cannot be deleted.',
              }),
              403,
              headers: {'content-type': 'application/json'},
              request: request,
            )
          : _terminalResponse(request);
    };
    final container = _container(database);
    addTearDown(container.dispose);
    const query = RecurringSeriesPageQuery(scope: scope);
    expect(
      (await container.read(recurringSeriesPageProvider(query).future))
          .items
          .single
          .transaction
          .hasHistory,
      isFalse,
      reason: 'Delete is offered before the refusal',
    );

    final result = await container
        .read(recurringTransactionsProvider('household_1').notifier)
        .deleteRecurring('user_1', recurring.id, transaction: recurring);

    expect(result.code, 'RECURRING_HAS_HISTORY');
    // The list and the sheet hide Delete and show Stop schedule when
    // hasHistory is true (recurring_series_group_sliver, add_recurring_sheet).
    final series = (await container.read(
      recurringSeriesPageProvider(query).future,
    )).items.single.transaction;
    expect(series.hasHistory, isTrue);
  });

  test(
    'current-month occurrence edit adjusts the recurring header before replay',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (_) => throw const SocketException('offline');
      final container = _container(database);
      addTearDown(container.dispose);
      final now = effectiveNow(preferredTimezone: null);
      final currentMonth = DateTime(now.year, now.month, 1);
      final recurring = _recurring(
        householdId: 'household_1',
        date: currentMonth,
      );
      final actual = _entry(recurring).copyWith(
        id: 'actual-occurrence-1',
        isRecurring: false,
        parentRecurringId: recurring.id,
        scheduledOccurrenceDate: currentMonth,
        amountCents: 8000,
      );

      final result = await container
          .read(recurringOccurrenceUpdateProvider)
          .update(
            RecurringOccurrenceUpdateCommand(
              userId: 'user_1',
              recurringTransaction: recurring,
              occurrence: RecurringOccurrenceTimelineItem(
                occurrenceId: 'occurrence-1',
                scheduledOccurrenceDate: currentMonth,
                status: 'confirmed',
                actualTransaction: actual,
                amountCents: 8000,
                currency: 'USD',
              ),
              paidDate: currentMonth,
              amountCents: 9000,
              accountId: 'wallet_usd',
            ),
          );

      final headerSummary =
          container.read(recurringSeriesOptimisticProvider.notifier).apply(
            const RecurringReadScope(
              userId: 'user_1',
              householdId: 'household_1',
              currencies: ['USD'],
            ),
            [
              RecurringSeriesSummary(
                transaction: recurring,
                nextOccurrenceDate: DateTime(now.year, now.month + 1, 1),
                latestActionableOccurrenceDate: null,
                currentMonthConfirmedAmountDeltaCents: -2000,
              ),
            ],
          ).single;

      expect(result.isQueued, isTrue);
      expect(headerSummary.currentMonthConfirmedAmountDeltaCents, -1000);

      // Let the intentionally offline background drain finish before disposing
      // the in-memory database.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusFailed,
      );
    },
  );

  test(
    'HTTP terminal confirmation rolls back once across database restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'recurring-restart-',
      );
      final path = '${directory.path}/local.sqlite';
      var database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      var container = _container(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
        await directory.delete(recursive: true);
      });
      var requests = 0;
      requestHandler = (request) async {
        requests += 1;
        return http.Response(
          jsonEncode({
            'success': false,
            'code': 'OCCURRENCE_NOT_MANUALLY_CONFIRMABLE',
            'error': 'OCCURRENCE_NOT_MANUALLY_CONFIRMABLE',
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      };
      final recurring = _recurring(householdId: null);
      final command = RecurringOccurrenceConfirmationCommand(
        userId: 'user_1',
        recurringTransaction: recurring,
        scheduledOccurrenceDate: recurring.date,
        paidDate: recurring.date,
        amountCents: 11760,
        accountId: 'wallet_usd',
      );
      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(command);
      expect(result.isQueued, isTrue);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(
        await database.getTransactionByIdOrClientRecordId(command.optimisticId),
        isNull,
      );
      expect(container.read(appMutationErrorProvider)?.feature, 'recurring');

      container.dispose();
      await database.close();
      database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      container = _container(database);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(requests, 1);
      expect(container.read(appMutationErrorProvider), isNull);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(
        await database.getTransactionByIdOrClientRecordId(command.optimisticId),
        isNull,
      );
    },
  );

  for (final providerBacked in [false, true]) {
    test(
      'recurring wallet accounting providerBacked=$providerBacked survives reconciliation and restart',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'recurring-wallet-',
        );
        final path = '${directory.path}/local.sqlite';
        var database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        var container = _container(database, personalWalletTest: true);
        addTearDown(() async {
          container.dispose();
          await database.close();
          await directory.delete(recursive: true);
        });
        final now = effectiveNow(preferredTimezone: null);
        final date = DateTime(now.year, now.month, 1);
        final recurring = _recurring(householdId: null, date: date).copyWith(
          currency: 'CAD',
          accountId: 'wallet_cad',
          providerRecurring: true,
        );
        final command = RecurringOccurrenceConfirmationCommand(
          userId: 'user_1',
          recurringTransaction: recurring,
          scheduledOccurrenceDate: date,
          paidDate: date,
          amountCents: 11760,
          accountId: 'wallet_cad',
        );
        final query = WalletsScopeQuery(
          userId: 'user_1',
          householdId: null,
          selectedCurrency: 'CAD',
          selectedCurrencies: const ['CAD'],
          currentMonthStart: date,
        );
        final wallet = WalletEntity(
          id: 'wallet_cad',
          userId: 'user_1',
          householdId: null,
          name: 'Card',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'CAD',
          openingBalanceCents: 20000,
          currentBalanceCents: providerBacked ? 0 : 20000,
          goalAmountCents: null,
          isDefault: false,
          isSystem: false,
          isArchived: false,
          hasProviderBalance: providerBacked,
          linkedBankAccountId: providerBacked ? 'bank-cad' : null,
        );
        final cacheKey = walletsListCacheKey(
          userId: query.userId,
          householdId: null,
          selectedCurrency: 'CAD',
          selectedCurrencies: const ['CAD'],
          currentMonthStart: date,
        );
        Future<void> expectBalances(int balance, int spent) async {
          await container.read(networkReachabilityProvider.future);
          container.read(walletsListSessionCacheProvider.notifier).state = {
            cacheKey: [wallet],
          };
          await _waitForAsync(() async {
            final state = await container.read(
              walletsPageStateProvider(query).future,
            );
            final snapshot = state.cachedSnapshotsByMonth[date];
            return snapshot?.walletBalances[wallet.id] == balance &&
                snapshot?.spentTotalCents == spent;
          });
          final state = await container.read(
            walletsPageStateProvider(query).future,
          );
          final snapshot = state.cachedSnapshotsByMonth[date]!;
          final entries = await database
              .getTransactionsByScheduledOccurrenceRange(
                userId: 'user_1',
                householdId: null,
                parentRecurringId: recurring.id,
                startDate: date,
                endDate: date,
              );
          // These are the production sources used by the overview/stack and detail.
          final detailBalance = providerBacked
              ? snapshot.walletBalances[wallet.id]
              : buildWalletSnapshot(
                  wallets: [wallet],
                  transactions: entries,
                  endExclusive: DateTime(now.year, now.month, now.day + 1),
                ).walletBalances[wallet.id];
          expect(detailBalance, balance);
        }

        requestHandler = (_) => throw const SocketException('offline');
        await expectBalances(providerBacked ? 0 : 20000, 0);
        expect(
          (await container
                  .read(recurringOccurrenceConfirmationProvider)
                  .confirm(command))
              .isQueued,
          isTrue,
        );
        await container.read(mobileOutboxDrainerProvider).drain();
        await expectBalances(providerBacked ? -11760 : 8240, 11760);
        container.dispose();
        await database.close();
        database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        container = _container(database, personalWalletTest: true);
        await expectBalances(providerBacked ? -11760 : 8240, 11760);
        final local = await database.getTransactionByIdOrClientRecordId(
          command.optimisticId,
        );
        requestHandler = (request) async => http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'transaction': local!
                  .copyWith(id: 'canonical-wallet-actual')
                  .toJson(),
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
        await database.markMutationFailed(
          clientMutationId: command.idempotencyKey,
          error: 'retry now',
          retryAfter: DateTime.now().subtract(const Duration(seconds: 1)),
        );
        await container.read(mobileOutboxDrainerProvider).drain();
        await expectBalances(providerBacked ? 0 : 8240, 11760);
        container.dispose();
        await database.close();
        database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        container = _container(database, personalWalletTest: true);
        await expectBalances(providerBacked ? 0 : 8240, 11760);
        final result = await container
            .read(recurringOccurrenceConfirmationProvider)
            .confirm(command);
        expect(result.optimisticId, 'canonical-wallet-actual');
        await container.read(mobileOutboxDrainerProvider).drain();
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
      },
    );
  }

  for (final status in [0, 400, 401, 403, 429, 503]) {
    test(
      'HTTP $status retryable confirmation survives restart and reconciles only once',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'recurring-retry-',
        );
        final path = '${directory.path}/local.sqlite';
        var database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        var container = _container(database);
        addTearDown(() async {
          container.dispose();
          await database.close();
          await directory.delete(recursive: true);
        });
        final recurring = _recurring(householdId: null);
        final command = RecurringOccurrenceConfirmationCommand(
          userId: 'user_1',
          recurringTransaction: recurring,
          scheduledOccurrenceDate: recurring.date,
          paidDate: recurring.date,
          amountCents: 11760,
          accountId: 'wallet_usd',
        );
        // Even a domain-looking body cannot make a gateway/server failure terminal.
        requestHandler = (request) async {
          if (status == 0) throw const SocketException('offline');
          return http.Response(
            jsonEncode({
              'success': false,
              'code': status == 400 || status == 403
                  ? 'UNKNOWN_ERROR'
                  : 'OCCURRENCE_FAILED',
            }),
            status,
            headers: {'content-type': 'application/json'},
          );
        };
        await container
            .read(recurringOccurrenceConfirmationProvider)
            .confirm(command);
        await container.read(mobileOutboxDrainerProvider).drain();
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusFailed,
        );
        expect(container.read(appMutationErrorProvider), isNull);
        expect(
          (await database.getTransactionByIdOrClientRecordId(
            command.optimisticId,
          ))?.recurringConfirmedAt,
          isNotNull,
        );

        container.dispose();
        await database.close();
        database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        container = _container(database);
        final restored = await database.getTransactionByIdOrClientRecordId(
          command.optimisticId,
        );
        expect(restored?.recurringConfirmedAt, isNotNull);
        var successes = 0;
        requestHandler = (request) async {
          successes += 1;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'transaction': restored!
                    .copyWith(id: 'canonical-actual')
                    .toJson(),
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        };
        await database.markMutationFailed(
          clientMutationId: command.idempotencyKey,
          error: 'retry now',
          retryAfter: DateTime.now().subtract(const Duration(seconds: 1)),
        );
        await container.read(mobileOutboxDrainerProvider).drain();
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
        container.dispose();
        await database.close();
        database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        container = _container(database);
        final reconfirmation = await container
            .read(recurringOccurrenceConfirmationProvider)
            .confirm(command);
        expect(reconfirmation.optimisticId, 'canonical-actual');
        await container.read(mobileOutboxDrainerProvider).drain();
        final actuals = await database
            .getTransactionsByScheduledOccurrenceRange(
              userId: 'user_1',
              householdId: null,
              parentRecurringId: recurring.id,
              startDate: recurring.date,
              endDate: recurring.date,
            );
        expect(actuals.single.id, 'canonical-actual');
        expect(actuals.single.recurringConfirmedAt, isNotNull);
        expect(successes, 1);
        expect(container.read(appMutationErrorProvider), isNull);
      },
    );
  }

  for (final crashStage in ['queued', 'syncing', 'reconciled']) {
    test(
      'SQLite reopen recovers confirmation interrupted at $crashStage',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'recurring-kill-',
        );
        final path = '${directory.path}/local.sqlite';
        var database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        var container = _container(database);
        addTearDown(() async {
          container.dispose();
          await database.close();
          await directory.delete(recursive: true);
        });
        final recurring = _recurring(householdId: null);
        final command = RecurringOccurrenceConfirmationCommand(
          userId: 'user_1',
          recurringTransaction: recurring,
          scheduledOccurrenceDate: recurring.date,
          paidDate: recurring.date.subtract(const Duration(days: 1)),
          amountCents: 11760,
          accountId: 'wallet_usd',
        );
        final local = _entry(recurring).copyWith(
          id: command.optimisticId,
          isRecurring: false,
          date: command.paidDate,
          amountCents: command.amountCents,
          parentRecurringId: recurring.id,
          scheduledOccurrenceDate: command.scheduledOccurrenceDate,
          recurringConfirmedAt: DateTime.now(),
          recurringConfirmationSource: 'user',
          clientRecordId: command.optimisticId,
          clientMutationId: command.idempotencyKey,
        );
        // Stop at the same durable boundary the controller commits before HTTP.
        await database.writeOptimisticTransaction(
          entry: local,
          clientMutationId: command.idempotencyKey,
          operation: localRecurringOccurrenceConfirmationMutationOperation,
          payload: {
            'idempotencyKey': command.idempotencyKey,
            'clientMutationId': command.idempotencyKey,
            'requestBody': command.toRequestBody(),
          },
        );
        if (crashStage != 'queued') {
          await database.markMutationSyncing(command.idempotencyKey);
        }
        if (crashStage == 'reconciled') {
          await database.replaceOptimisticTransaction(
            optimisticId: command.optimisticId,
            savedEntry: local.copyWith(id: 'canonical-kill-actual'),
            clientMutationId: command.idempotencyKey,
          );
          // The coordinator's later mark-synced call has not happened.
        }
        container.dispose();
        await database.close();
        database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        container = _container(database);
        var requests = 0;
        requestHandler = (_) async {
          requests += 1;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'transaction': local
                    .copyWith(id: 'canonical-kill-actual')
                    .toJson(),
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        };
        if (crashStage == 'syncing') {
          final mutation = (await database.getOutboxMutations()).single;
          final beforeExpiry = mutation.updatedAt.add(
            const Duration(minutes: 9),
          );
          expect(await database.nextRetryableMutation(beforeExpiry), isNull);
          expect(
            resolveNextMobileOutboxRetryDelay([mutation], now: beforeExpiry),
            const Duration(minutes: 1),
          );
          expect(
            await database.nextRetryableMutation(
              mutation.updatedAt.add(localMutationSyncLease),
            ),
            isNotNull,
          );
        }
        await container.read(mobileOutboxDrainerProvider).drain();
        expect(requests, crashStage == 'reconciled' ? 0 : 1);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
        final actuals = await database
            .getTransactionsByScheduledOccurrenceRange(
              userId: command.userId,
              householdId: null,
              parentRecurringId: recurring.id,
              startDate: command.scheduledOccurrenceDate,
              endDate: command.scheduledOccurrenceDate,
            );
        expect(actuals.single.id, 'canonical-kill-actual');
        expect(actuals.single.date, command.paidDate);
        expect(actuals.single.recurringConfirmedAt, isNotNull);
        expect(container.read(appMutationErrorProvider), isNull);
      },
    );
  }

  test(
    'lost server response replays the same confirmation after SQLite reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'recurring-timeout-',
      );
      final path = '${directory.path}/local.sqlite';
      var database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      var container = _container(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
        await directory.delete(recursive: true);
      });
      final recurring = _recurring(householdId: null);
      final command = RecurringOccurrenceConfirmationCommand(
        userId: 'user_1',
        recurringTransaction: recurring,
        scheduledOccurrenceDate: recurring.date,
        paidDate: recurring.date,
        amountCents: 11760,
        accountId: 'wallet_usd',
      );
      String? firstBody;
      http.Response? committedResponse;
      var requests = 0;
      requestHandler = (request) async {
        requests += 1;
        firstBody = request.body;
        final local = await database.getTransactionByIdOrClientRecordId(
          command.optimisticId,
        );
        committedResponse = http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'transaction': local!
                  .copyWith(id: 'canonical-timeout-actual')
                  .toJson(),
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
        throw const SocketException('response lost after server commit');
      };
      await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(command);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusFailed,
      );
      container.dispose();
      await database.close();
      database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      container = _container(database);
      requestHandler = (request) async {
        requests += 1;
        expect(jsonDecode(request.body), jsonDecode(firstBody!));
        return committedResponse!;
      };
      await database.deferMutation(command.idempotencyKey);
      await container.read(mobileOutboxDrainerProvider).drain();
      container.dispose();
      await database.close();
      database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      container = _container(database);
      await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(command);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(requests, 2);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          command.optimisticId,
        ))?.id,
        'canonical-timeout-actual',
      );
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  test(
    'legacy generic failure survives ten retries and SQLite reopens',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'recurring-outage-',
      );
      final path = '${directory.path}/local.sqlite';
      var database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      var container = _container(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
        await directory.delete(recursive: true);
      });
      final recurring = _recurring(householdId: null);
      final command = RecurringOccurrenceConfirmationCommand(
        userId: 'user_1',
        recurringTransaction: recurring,
        scheduledOccurrenceDate: recurring.date,
        paidDate: recurring.date.subtract(const Duration(days: 1)),
        amountCents: 11760,
        accountId: 'wallet_usd',
      );
      requestHandler = (_) async => http.Response(
        jsonEncode({'success': false, 'code': 'OCCURRENCE_FAILED'}),
        400,
        headers: {'content-type': 'application/json'},
      );
      await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(command);
      for (var attempt = 1; attempt <= 10; attempt++) {
        await container.read(mobileOutboxDrainerProvider).drain();
        final mutation = (await database.getOutboxMutations()).single;
        expect(mutation.status, localMutationStatusFailed);
        expect(mutation.attemptCount, attempt);
        expect(container.read(appMutationErrorProvider), isNull);
        container.dispose();
        await database.close();
        database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path),
        );
        container = _container(database);
        final restored = await database.getTransactionByIdOrClientRecordId(
          command.optimisticId,
        );
        expect(
          restored?.scheduledOccurrenceDate,
          command.scheduledOccurrenceDate,
        );
        expect(restored?.date, command.paidDate);
        await database.deferMutation(command.idempotencyKey);
      }
      final restored = await database.getTransactionByIdOrClientRecordId(
        command.optimisticId,
      );
      var requests = 0;
      requestHandler = (_) async {
        requests += 1;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'transaction': restored!
                  .copyWith(id: 'canonical-outage-actual')
                  .toJson(),
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      };
      await container.read(mobileOutboxDrainerProvider).drain();
      container.dispose();
      await database.close();
      database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open(path),
      );
      container = _container(database);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(requests, 1);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          command.optimisticId,
        ))?.id,
        'canonical-outage-actual',
      );
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  for (final status in [200, 403]) {
    test(
      'HTTP $status terminal occurrence update rolls back instead of remaining queued',
      () async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        requestHandler = (request) async => http.Response(
          _terminalResponse(request).body,
          status,
          headers: {'content-type': 'application/json'},
        );
        final container = _container(database);
        addTearDown(container.dispose);
        final recurring = _recurring(householdId: 'household_1');
        final actual = _entry(recurring).copyWith(
          id: 'actual-occurrence-1',
          isRecurring: false,
          parentRecurringId: recurring.id,
          scheduledOccurrenceDate: DateTime(2026, 2, 1),
          amountCents: 8000,
        );
        await database.upsertTransactions([actual]);

        final result = await container
            .read(recurringOccurrenceUpdateProvider)
            .update(
              RecurringOccurrenceUpdateCommand(
                userId: 'user_1',
                recurringTransaction: recurring,
                occurrence: RecurringOccurrenceTimelineItem(
                  occurrenceId: 'occurrence-1',
                  scheduledOccurrenceDate: DateTime(2026, 2, 1),
                  status: 'confirmed',
                  actualTransaction: actual,
                  amountCents: 8000,
                  currency: 'USD',
                ),
                paidDate: DateTime(2026, 2, 2),
                amountCents: 9000,
                accountId: 'wallet_usd',
              ),
            );

        expect(result.isQueued, isTrue);
        await _waitForAsync(() async {
          final mutation = (await database.getOutboxMutations()).single;
          return mutation.status == localMutationStatusCancelled;
        });

        final restored = await database.getTransactionByIdOrClientRecordId(
          actual.id,
        );
        expect(restored?.amountCents, 8000);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusCancelled,
        );
      },
    );
  }

  test(
    'retryable recurring split failure remains queued and visible',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (_) => throw const SocketException('offline');
      final container = _container(database);
      addTearDown(container.dispose);

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .saveRecurringExpense(
            userId: 'user_1',
            amount: 120,
            category: 'groceries',
            currency: 'USD',
            startDate: DateTime(2026, 2, 1),
            frequency: 'monthly',
            dueTime: '09:00:00',
            householdId: 'household_1',
            customSplitType: SplitType.amount,
            customSplits: _amountSplits(),
            payerUserId: 'user_1',
            accountId: 'wallet_usd',
          );

      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final visible = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .requireValue;

      expect(saved, isNotNull);
      expect(saved?.currency, 'USD');
      expect(visible.single.id, saved?.id);
      expect(mutation.status, localMutationStatusQueued);
      expect(
        (payload['requestBody'] as Map<String, dynamic>)['customSplits'],
        _amountSplitPayload,
      );
    },
  );

  test('household recurring income persists custom splits and payer', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    Map<String, dynamic>? capturedBody;
    requestHandler = (request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _successResponse(request, capturedBody!);
    };
    final container = _container(database);
    addTearDown(container.dispose);

    final saved = await container
        .read(recurringTransactionSaveProvider.notifier)
        .saveRecurringIncome(
          userId: 'user_1',
          amount: 120,
          category: 'income:salary',
          currency: 'USD',
          startDate: DateTime(2026, 2, 1),
          frequency: 'monthly',
          dueTime: '09:00:00',
          householdId: 'household_1',
          customSplitType: SplitType.amount,
          customSplits: _amountSplits(),
          payerUserId: 'user_2',
          accountId: 'wallet_usd',
        );

    final mutation = (await database.getOutboxMutations()).single;
    final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
    final requestBody = payload['requestBody'] as Map<String, dynamic>;

    expect(saved?.type, 'income');
    expect(saved?.payerUserId, 'user_2');
    expect(requestBody['customSplits'], _amountSplitPayload);
    expect(requestBody['payerUserId'], 'user_2');
    expect(capturedBody?['customSplits'], _amountSplitPayload);
    expect((requestBody['recurrence_rule'] as Map)['due_time'], '09:00:00');
  });

  test('same-household recurring edit queues splitUpdate', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final original = _recurring(
      householdId: 'household_1',
      splitGroupId: 'split_1',
      dueTime: '09:00:00',
    );
    await database.upsertTransactions([_entry(original)]);
    Map<String, dynamic>? capturedBody;
    requestHandler = (request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      capturedBody = body;
      return _successResponse(request, body);
    };
    final container = _container(database);
    addTearDown(container.dispose);
    container
        .read(recurringTransactionsProvider('household_1').notifier)
        .addRecurring(original);

    final saved = await container
        .read(recurringTransactionSaveProvider.notifier)
        .updateRecurringExpense(
          userId: 'user_1',
          expenseId: original.id,
          amount: 150,
          category: 'utilities',
          currency: 'USD',
          startDate: DateTime(2026, 3, 1),
          frequency: 'monthly',
          householdId: 'household_1',
          previousHouseholdId: 'household_1',
          customSplitType: SplitType.percentage,
          customSplits: _percentageSplits(),
          payerUserId: 'user_2',
          reSplitRequested: true,
          accountId: 'wallet_usd',
        );

    final mutation = (await database.getOutboxMutations()).single;
    final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
    final extraBody = payload['extraBody'] as Map<String, dynamic>;

    expect(saved?.amount, 150);
    expect(saved?.payerUserId, 'user_2');
    expect(extraBody['splitUpdate'], _percentageSplitPayload);
    expect(extraBody['reSplitRequested'], isTrue);
    expect(extraBody, isNot(contains('customSplits')));
    expect(capturedBody?['reSplitRequested'], isTrue);
    expect(
      ((payload['updates'] as Map)['recurrence_rule'] as Map)['due_time'],
      '09:00:00',
    );
    // An edit that does not change the type leaves it to the server, so a
    // queued or stale edit cannot undo a conversion made on another device.
    expect(
      (payload['updates'] as Map)['recurrence_rule'] as Map,
      isNot(contains('is_reminder')),
    );
    expect(saved?.recurrenceRule?.dueTime, '09:00:00');
    expect(mutation.status, localMutationStatusSynced);
  });

  test('same-household recurring edit creates a missing split group', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final original = _recurring(householdId: 'household_1');
    await database.upsertTransactions([_entry(original)]);
    requestHandler = (request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _successResponse(request, body);
    };
    final container = _container(database);
    addTearDown(container.dispose);
    container
        .read(recurringTransactionsProvider('household_1').notifier)
        .addRecurring(original);

    await container
        .read(recurringTransactionSaveProvider.notifier)
        .updateRecurringExpense(
          userId: 'user_1',
          expenseId: original.id,
          amount: 100,
          category: 'housing',
          currency: 'USD',
          startDate: DateTime(2026, 2, 1),
          frequency: 'monthly',
          householdId: 'household_1',
          previousHouseholdId: 'household_1',
          customSplitType: SplitType.amount,
          customSplits: _amountSplits(),
          payerUserId: 'user_1',
          createSplitGroup: true,
          accountId: 'wallet_usd',
        );

    final mutation = (await database.getOutboxMutations()).single;
    final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
    final extraBody = payload['extraBody'] as Map<String, dynamic>;
    expect(extraBody['customSplits'], _amountSplitPayload);
    expect(extraBody, isNot(contains('splitUpdate')));
  });

  test('same-household recurring income edit queues splitUpdate', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final original = _recurring(
      householdId: 'household_1',
      type: 'income',
      category: 'income:salary',
      splitGroupId: 'split_income_1',
    );
    await database.upsertTransactions([_entry(original)]);
    Map<String, dynamic>? capturedBody;
    requestHandler = (request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      capturedBody = body;
      return _successResponse(request, body);
    };
    final container = _container(database);
    addTearDown(container.dispose);
    container
        .read(recurringTransactionsProvider('household_1').notifier)
        .addRecurring(original);

    final saved = await container
        .read(recurringTransactionSaveProvider.notifier)
        .updateRecurringIncome(
          userId: 'user_1',
          expenseId: original.id,
          amount: 150,
          category: 'income:salary',
          currency: 'USD',
          startDate: DateTime(2026, 3, 1),
          frequency: 'monthly',
          householdId: 'household_1',
          previousHouseholdId: 'household_1',
          customSplitType: SplitType.percentage,
          customSplits: _percentageSplits(),
          payerUserId: 'user_2',
          reSplitRequested: true,
          accountId: 'wallet_usd',
        );

    final mutation = (await database.getOutboxMutations()).single;
    final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
    final extraBody = payload['extraBody'] as Map<String, dynamic>;

    expect(saved?.type, 'income');
    expect(saved?.payerUserId, 'user_2');
    expect(extraBody['splitUpdate'], _percentageSplitPayload);
    expect(extraBody['reSplitRequested'], isTrue);
    expect(extraBody, isNot(contains('customSplits')));
    expect(capturedBody?['reSplitRequested'], isTrue);
  });

  test(
    'personal recurring edit moves to household and queues customSplits',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring();
      await database.upsertTransactions([_entry(original)]);
      requestHandler = (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return _successResponse(request, body);
      };
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider(null).notifier)
          .addRecurring(original);

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateRecurringExpense(
            userId: 'user_1',
            expenseId: original.id,
            amount: 120,
            category: 'groceries',
            currency: 'USD',
            startDate: DateTime(2026, 2, 1),
            frequency: 'monthly',
            householdId: 'household_1',
            previousHouseholdId: null,
            customSplitType: SplitType.amount,
            customSplits: _amountSplits(),
            payerUserId: 'user_1',
            accountId: 'wallet_usd',
          );

      final personal = container
          .read(recurringTransactionsProvider(null))
          .data
          .requireValue;
      final household = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .requireValue;
      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final extraBody = payload['extraBody'] as Map<String, dynamic>;

      expect(saved?.householdId, 'household_1');
      expect(personal.where((item) => item.id == original.id), isEmpty);
      expect(household.single.id, original.id);
      expect(extraBody['customSplits'], _amountSplitPayload);
      expect(extraBody, isNot(contains('splitUpdate')));
    },
  );

  test(
    'household recurring edit moves to personal scope without split data',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(householdId: 'household_1');
      await database.upsertTransactions([_entry(original)]);
      requestHandler = (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return _successResponse(request, body);
      };
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider('household_1').notifier)
          .addRecurring(original);

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateRecurringExpense(
            userId: 'user_1',
            expenseId: original.id,
            amount: 80,
            category: 'subscriptions',
            currency: 'USD',
            startDate: DateTime(2026, 4, 1),
            frequency: 'monthly',
            householdId: null,
            previousHouseholdId: 'household_1',
            accountId: 'wallet_usd',
          );

      final household = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .requireValue;
      final personal = container
          .read(recurringTransactionsProvider(null))
          .data
          .requireValue;
      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final extraBody = payload['extraBody'] as Map<String, dynamic>;

      expect(saved?.householdId, isNull);
      expect(household, isEmpty);
      expect(personal.single.id, original.id);
      expect(extraBody, isNot(contains('customSplits')));
      expect(extraBody, isNot(contains('splitUpdate')));
    },
  );

  test(
    'terminal recurring split rejection restores SQLite and cancels outbox',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(householdId: 'household_1');
      await database.upsertTransactions([_entry(original)]);
      requestHandler = (request) async => http.Response(
        jsonEncode({
          'success': false,
          'error': 'Split total does not match amount',
          'code': 'VALIDATION_ERROR',
          'status': 400,
        }),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider('household_1').notifier)
          .addRecurring(original);

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateRecurringExpense(
            userId: 'user_1',
            expenseId: original.id,
            amount: 150,
            category: 'utilities',
            currency: 'USD',
            startDate: DateTime(2026, 3, 1),
            frequency: 'monthly',
            householdId: 'household_1',
            previousHouseholdId: 'household_1',
            customSplitType: SplitType.percentage,
            customSplits: _percentageSplits(),
            payerUserId: 'user_2',
            accountId: 'wallet_usd',
          );

      final mutation = (await database.getOutboxMutations()).single;
      final localRows = await database.getRecurringTransactions(
        userId: 'user_1',
        householdId: 'household_1',
      );
      final visible = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .requireValue
          .single;

      expect(saved, isNull);
      expect(visible.amount, original.amount);
      expect(visible.category, original.category);
      expect(localRows.single.amountCents, 10000);
      expect(localRows.single.category, 'housing');
      expect(mutation.status, localMutationStatusCancelled);
    },
  );

  test(
    'terminal recurring income split rejection restores local state',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(
        householdId: 'household_1',
        type: 'income',
        category: 'income:salary',
      );
      await database.upsertTransactions([_entry(original)]);
      requestHandler = (request) async => _terminalResponse(request);
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider('household_1').notifier)
          .addRecurring(original);

      final saved = await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateRecurringIncome(
            userId: 'user_1',
            expenseId: original.id,
            amount: 150,
            category: 'income:salary',
            currency: 'USD',
            startDate: DateTime(2026, 3, 1),
            frequency: 'monthly',
            householdId: 'household_1',
            previousHouseholdId: 'household_1',
            customSplitType: SplitType.percentage,
            customSplits: _percentageSplits(),
            payerUserId: 'user_2',
            accountId: 'wallet_usd',
          );

      final mutation = (await database.getOutboxMutations()).single;
      final localRows = await database.getRecurringTransactions(
        userId: 'user_1',
        householdId: 'household_1',
      );
      final visible = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .requireValue
          .single;

      expect(saved, isNull);
      expect(visible.amount, original.amount);
      expect(localRows.single.amountCents, 10000);
      expect(localRows.single.type, 'income');
      expect(mutation.status, localMutationStatusCancelled);
    },
  );

  test(
    'older rejected recurring edit cannot overwrite a newer pending edit',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(householdId: 'household_1');
      await database.upsertTransactions([_entry(original)]);
      final requests = <http.Request>[];
      final responses = <Completer<http.Response>>[];
      requestHandler = (request) {
        requests.add(request);
        final response = Completer<http.Response>();
        responses.add(response);
        return response.future;
      };
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider('household_1').notifier)
          .addRecurring(original);
      final notifier = container.read(
        recurringTransactionSaveProvider.notifier,
      );

      final olderUpdate = notifier.updateRecurringExpense(
        userId: 'user_1',
        expenseId: original.id,
        amount: 120,
        category: 'utilities',
        currency: 'USD',
        startDate: DateTime(2026, 3, 1),
        frequency: 'monthly',
        householdId: 'household_1',
        previousHouseholdId: 'household_1',
        customSplitType: SplitType.percentage,
        customSplits: _percentageSplits(),
        payerUserId: 'user_1',
        accountId: 'wallet_usd',
      );
      await _waitFor(() => responses.length == 1);

      final newerUpdate = notifier.updateRecurringExpense(
        userId: 'user_1',
        expenseId: original.id,
        amount: 180,
        category: 'utilities',
        currency: 'USD',
        startDate: DateTime(2026, 3, 1),
        frequency: 'monthly',
        householdId: 'household_1',
        previousHouseholdId: 'household_1',
        customSplitType: SplitType.percentage,
        customSplits: _percentageSplits(),
        payerUserId: 'user_1',
        accountId: 'wallet_usd',
      );
      await _waitFor(() => responses.length == 2);

      responses[0].complete(_terminalResponse(requests[0]));
      expect(await olderUpdate, isNull);

      final visibleAfterOlderFailure = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .requireValue
          .single;
      final localAfterOlderFailure = await database.getRecurringTransactions(
        userId: 'user_1',
        householdId: 'household_1',
      );
      expect(visibleAfterOlderFailure.amount, 180);
      expect(localAfterOlderFailure.single.amountCents, 18000);

      final newerBody = jsonDecode(requests[1].body) as Map<String, dynamic>;
      responses[1].complete(_successResponse(requests[1], newerBody));
      expect((await newerUpdate)?.amount, 180);
    },
  );

  test(
    'reminder completion receipt fits the server limit with real ids',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      requestHandler = (_) => throw const SocketException('offline');
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_ReminderAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final reminder = RecurringTransaction(
        id: _reminderSeriesId,
        userId: _reminderUserId,
        date: today,
        category: 'housing',
        description: 'Pay rent',
        amount: 0,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: today,
          isReminder: true,
          projectionEnabled: false,
        ),
        type: 'expense',
        attachments: const [],
        createdAt: today,
        updatedAt: today,
      );

      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(
            RecurringOccurrenceConfirmationCommand(
              userId: _reminderUserId,
              recurringTransaction: reminder,
              scheduledOccurrenceDate: today,
              paidDate: today,
              amountCents: 0,
              accountId: null,
            ),
          );

      expect(result.isQueued, isTrue);
      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final body = payload['requestBody'] as Map<String, dynamic>;
      final requestId = body['idempotencyKey'] as String;
      expect(body['operation'], 'completeReminder');
      expect(requestId, mutation.clientMutationId);
      // recurring-lifecycle rejects receipt IDs over 128 characters.
      expect(requestId.length, lessThanOrEqualTo(128));
      expect(
        requestId,
        startsWith('reminder:$_reminderSeriesId:${formatDateOnlyYmd(today)}:'),
      );
    },
  );
  group('a refused recurring edit is checked against the server', () {
    // While the edit was in flight its row was pending, so a sync pull skipped
    // another device's delete or newer revision of it. The rollback must not
    // leave the pre-edit copy standing as confirmed.
    const seriesId = '8b0f3c2e-5d1a-4e7b-9c6f-2a3b4c5d6e7f';
    final rowReads = <Object?>[];

    Future<http.Response> server(
      http.Request request, {
      required bool refuseWithStatus,
      Map<String, dynamic>? newerRow,
    }) async {
      if (request.url.path.endsWith('/rest/v1/rpc/mobile_sync_rows_v1')) {
        rowReads.add((jsonDecode(request.body) as Map)['p_ids']);
        return http.Response(
          jsonEncode({
            'rows': [?newerRow],
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }
      if (refuseWithStatus) {
        return http.Response(
          jsonEncode({
            'success': false,
            'error': 'Invalid',
            'code': 'VALIDATION_ERROR',
          }),
          400,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }
      return _terminalResponse(request);
    }

    Future<List<ExpenseEntry>> run({
      required String type,
      required bool refuseWithStatus,
      Map<String, dynamic>? newerRow,
    }) async {
      rowReads.clear();
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(
        type: type,
        category: type == 'income' ? 'income:salary' : 'housing',
      ).copyWith(id: seriesId);
      await database.upsertTransactions([_entry(original)]);
      requestHandler = (request) => server(
        request,
        refuseWithStatus: refuseWithStatus,
        newerRow: newerRow,
      );
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider(null).notifier)
          .addRecurring(original);
      final notifier = container.read(
        recurringTransactionSaveProvider.notifier,
      );
      final saved = type == 'income'
          ? await notifier.updateRecurringIncome(
              userId: 'user_1',
              expenseId: seriesId,
              amount: 150,
              category: 'income:salary',
              currency: 'USD',
              startDate: DateTime(2026, 2, 1),
              frequency: 'monthly',
              householdId: null,
              previousHouseholdId: null,
              accountId: 'wallet_usd',
            )
          : await notifier.updateRecurringExpense(
              userId: 'user_1',
              expenseId: seriesId,
              amount: 150,
              category: 'housing',
              currency: 'USD',
              startDate: DateTime(2026, 2, 1),
              frequency: 'monthly',
              householdId: null,
              previousHouseholdId: null,
              accountId: 'wallet_usd',
            );
      expect(saved, isNull);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(rowReads, [
        [seriesId],
      ]);
      return database.getRecurringTransactions(
        userId: 'user_1',
        householdId: null,
      );
    }

    Map<String, dynamic> newer(String type) => {
      ..._entry(
        _recurring(
          type: type,
          category: type == 'income' ? 'income:salary' : 'housing',
        ).copyWith(id: seriesId, amount: 123),
      ).toJson(),
      'sync_revision': 7,
    };

    test(
      'expense, refused in the reply: deleted elsewhere stays gone',
      () async {
        expect(await run(type: 'expense', refuseWithStatus: false), isEmpty);
      },
    );

    test('expense, refused by status: the newer series is kept', () async {
      final rows = await run(
        type: 'expense',
        refuseWithStatus: true,
        newerRow: newer('expense'),
      );
      expect(rows.single.amountCents, 12300);
    });

    test('income, refused in the reply: the newer series is kept', () async {
      final rows = await run(
        type: 'income',
        refuseWithStatus: false,
        newerRow: newer('income'),
      );
      expect(rows.single.amountCents, 12300);
    });

    test('income, refused by status: deleted elsewhere stays gone', () async {
      expect(await run(type: 'income', refuseWithStatus: true), isEmpty);
    });
  });
}

ProviderContainer _container(
  MonekoDatabase database, {
  bool personalWalletTest = false,
  void Function()? onPull,
}) {
  return ProviderContainer(
    overrides: [
      authProvider.overrideWith(_TestAuth.new),
      localDatabaseProvider.overrideWith((ref) async => database),
      if (onPull != null)
        serverSavedRowsPullProvider.overrideWithValue(() async => onPull()),
      householdScopeProvider.overrideWithValue(
        HouseholdScope(
          viewMode: personalWalletTest ? ViewMode.personal : ViewMode.household,
          selected: SelectedHouseholdState(
            householdId: personalWalletTest ? null : 'household_1',
          ),
          portfolioHouseholdIds: const {},
        ),
      ),
      if (personalWalletTest) ...[
        networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
        currencyRateTableProvider.overrideWith(
          (ref) async => CurrencyRateTable(
            baseCurrency: 'CAD',
            rates: const {'CAD': 1},
            fetchedAt: DateTime.now(),
          ),
        ),
        transactionsFeedServiceProvider.overrideWithValue(
          _RecurringDatabaseFeed(database),
        ),
      ],
    ],
  );
}

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'user@example.com');
}

const _storedSeriesId = '7d1f0a52-3c4b-4e6a-9b8d-2f5e6a7c8b90';
const _reminderUserId = '6f1c2a9e-4b7d-4c3a-9e2f-8a1b3c4d5e6f';
const _reminderSeriesId = 'a3b9c8d7-e6f5-4a1b-8c2d-3e4f5a6b7c8d';

class _ReminderAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: _reminderUserId, email: 'user@example.com');
}

class _RecurringDatabaseFeed extends EmptyTransactionsFeedService {
  const _RecurringDatabaseFeed(this.database);
  final MonekoDatabase database;
  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) =>
      database.getTransactionsByScheduledOccurrenceRange(
        userId: query.userId,
        householdId: query.householdId,
        parentRecurringId: 'recurring_1',
        startDate: DateTime(2000),
        endDate: DateTime(9999),
      );
}

List<MemberSplit> _amountSplits() => [
  MemberSplit(member: _member('user_1'), amount: 70),
  MemberSplit(member: _member('user_2'), amount: 50),
];

List<MemberSplit> _percentageSplits() => [
  MemberSplit(member: _member('user_1'), percentage: 60),
  MemberSplit(member: _member('user_2'), percentage: 40),
];

HouseholdMember _member(String userId) {
  final now = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: 'member_$userId',
    householdId: 'household_1',
    userId: userId,
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

RecurringTransaction _recurring({
  String? householdId,
  String type = 'expense',
  String category = 'housing',
  String? splitGroupId,
  String? dueTime,
  DateTime? date,
}) {
  final resolvedDate = date ?? DateTime(2026, 2, 1);
  return RecurringTransaction(
    id: 'recurring_1',
    userId: 'user_1',
    date: resolvedDate,
    category: category,
    description: 'Rent',
    amount: 100,
    currency: 'USD',
    ownerType: 'me',
    privacyScope: 'full',
    householdId: householdId,
    payerUserId: householdId == null ? null : 'user_1',
    splitGroupId: splitGroupId,
    accountId: 'wallet_usd',
    recurrenceRule: RecurrenceRule(
      frequency: 'monthly',
      anchorDate: resolvedDate,
      dueTime: dueTime,
    ),
    type: type,
    attachments: const [],
    createdAt: resolvedDate,
    updatedAt: resolvedDate,
  );
}

ExpenseEntry _entry(RecurringTransaction recurring) {
  return ExpenseEntry(
    id: recurring.id,
    userId: recurring.userId!,
    householdId: recurring.householdId,
    date: recurring.date,
    amountCents: (recurring.amount * 100).round(),
    currency: recurring.currency,
    category: recurring.category,
    createdAt: recurring.createdAt,
    rawText: recurring.description,
    walletId: recurring.accountId,
    type: recurring.type,
    isRecurring: true,
    recurrenceRuleJson: recurring.recurrenceRule?.toJson(),
  );
}

http.Response _successResponse(
  http.Request request,
  Map<String, dynamic> body,
) {
  final updates = body['updates'] as Map<String, dynamic>?;
  final amount = updates == null
      ? (body['amount'] as num).toDouble()
      : (updates['amount_cents'] as num).toDouble() / 100;
  final recurrenceRule = updates?['recurrence_rule'] ?? body['recurrence_rule'];
  final category = updates?['category'] ?? body['category'];
  final type = category.toString().startsWith('income:') ? 'income' : 'expense';
  return http.Response(
    jsonEncode({
      'success': true,
      'data': {
        'id': body['expenseId'] ?? body['clientRecordId'],
        'user_id': body['userId'],
        'date': updates?['date'] ?? body['date'],
        'category': category,
        'description': updates?['raw_text'] ?? body['description'],
        'raw_text': updates?['raw_text'] ?? body['description'],
        'merchant': updates?['merchant'] ?? body['merchant'],
        'amount': amount,
        'amount_cents': (amount * 100).round(),
        'is_recurring': true,
        'sync_revision': 7,
        'currency': updates?['currency'] ?? body['currency'],
        'owner_type': body['ownerType'] ?? 'me',
        'privacy_scope': body['privacyScope'] ?? 'full',
        'household_id': updates?['household_id'] ?? body['householdId'],
        'payer_user_id': updates?['payer_user_id'] ?? body['payerUserId'],
        'account_id': updates?['account_id'] ?? body['accountId'],
        'recurrence_rule': recurrenceRule,
        'type': type,
        'created_at': '2026-02-01T00:00:00.000Z',
        'updated_at': '2026-02-02T00:00:00.000Z',
      },
    }),
    200,
    headers: {'content-type': 'application/json'},
    request: request,
  );
}

http.Response _terminalResponse(http.Request request) => http.Response(
  jsonEncode({
    'success': false,
    'error': 'Split total does not match amount',
    'code': 'VALIDATION_ERROR',
    'status': 400,
  }),
  200,
  headers: {'content-type': 'application/json'},
  request: request,
);

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}

Future<void> _waitForAsync(Future<bool> Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for asynchronous condition');
}

const _amountSplitPayload = {
  'splitType': 'amount',
  'memberSplits': [
    {'userId': 'user_1', 'amount': 70.0},
    {'userId': 'user_2', 'amount': 50.0},
  ],
};

const _percentageSplitPayload = {
  'splitType': 'percentage',
  'memberSplits': [
    {'userId': 'user_1', 'percentage': 60.0},
    {'userId': 'user_2', 'percentage': 40.0},
  ],
};
