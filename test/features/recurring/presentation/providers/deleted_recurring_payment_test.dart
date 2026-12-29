import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/utils/reopened_recurring_slots.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _series = '00000000-0000-4000-8000-0000000000a1';
const _otherSeries = '00000000-0000-4000-8000-0000000000a2';
const _payment = '00000000-0000-4000-8000-0000000000b1';
const _otherPayment = '00000000-0000-4000-8000-0000000000b2';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

/// Deleting the transaction of a confirmed recurring payment makes the payment
/// unpaid again (OD14). The server does it with the delete; the app shows it
/// at once, and puts everything back when the delete is refused.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final due = today.subtract(const Duration(days: 2));
  final next = DateTime(due.year, due.month, due.day + 7);
  final dueKey = formatDateOnlyYmd(due);

  final sent = <({String function, Map<String, dynamic> body})>[];
  var online = false;
  var refuse = false;
  var skippedFirst = false;
  var source = 'user';
  // What the server answers a change of a recorded payment, and lists as
  // stored rows.
  (int, Map<String, dynamic>)? occurrenceReply;
  List<Map<String, dynamic>>? stored = [];
  Future<void> Function()? beforeReply;
  List<Map<String, dynamic>>? seriesRows;
  var lifecycleContext = <String, dynamic>{};

  Map<String, dynamic> seriesJson(String id, {bool excluded = true}) => {
    'id': id,
    'user_id': 'owner',
    'household_id': null,
    'date': formatDateOnlyYmd(DateTime(due.year, due.month, due.day - 7)),
    'amount_cents': 1000,
    'currency': 'USD',
    'category': 'bills',
    'raw_text': 'Gym',
    'type': 'expense',
    'is_recurring': true,
    'analytics_is_final': true,
    'analytics_spending_multiplier': 0,
    'owner_type': 'me',
    'privacy_scope': 'full',
    'has_history': true,
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
    'attachments': const [],
    'recurrence_rule': {
      'frequency': 'weekly',
      'interval': 1,
      'anchor_date': formatDateOnlyYmd(
        DateTime(due.year, due.month, due.day - 7),
      ),
      // As the server stores it: every recorded slot is excluded.
      'excluded_dates': [
        formatDateOnlyYmd(DateTime(due.year, due.month, due.day - 7)),
        if (excluded) dueKey,
      ],
    },
    'next_occurrence_date': formatDateOnlyYmd(next),
    'latest_actionable_occurrence_date': null,
    'actionable_count': 0,
    'current_month_confirmed_amount_delta_cents': 0,
  };

  Map<String, dynamic> ledgerJson(String series, String payment) => {
    'id': '$series-slot',
    'recurring_id': series,
    'scheduled_occurrence_date': dueKey,
    'status': 'confirmed',
    'confirmation_source': source,
    'actual_transaction_id': payment,
    'paid_date': dueKey,
    'amount_cents': 1000,
    'currency': 'USD',
    'confirmed_at': '2026-01-01T00:00:00Z',
    'confirmed_by_user_id': 'owner',
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
    'was_skipped_before_confirmation': skippedFirst,
  };

  ExpenseEntry payment({String id = _payment, String series = _series}) =>
      ExpenseEntry(
        id: id,
        userId: 'owner',
        date: due,
        amountCents: 1000,
        currency: 'USD',
        category: 'bills',
        rawText: 'Gym',
        type: 'expense',
        createdAt: DateTime.utc(2026, 1, 1),
        parentRecurringId: series,
        scheduledOccurrenceDate: due,
        recurringConfirmationSource: source == 'user' ? null : source,
      );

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
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final function = request.url.pathSegments.last;
        final body = request.body.isEmpty
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        sent.add((function: function, body: body));
        if (!online) throw http.ClientException('offline', request.url);
        if (function == 'delete-expense') {
          return refuse
              ? reply(request, 403, {
                  'success': false,
                  'code': 'UNAUTHORIZED',
                  'error': 'refused',
                })
              : reply(request, 200, {'success': true, 'deletedCount': 1});
        }
        if (function == 'mobile_sync_rows_v1' && stored != null) {
          return reply(request, 200, {'rows': stored});
        }
        if (function.endsWith('-recurring-occurrence') &&
            occurrenceReply != null) {
          final answer = occurrenceReply!;
          await beforeReply?.call();
          return reply(request, answer.$1, answer.$2);
        }
        if (function == 'expenses' && seriesRows != null) {
          final rows = seriesRows!;
          await beforeReply?.call();
          return reply(request, 200, rows);
        }
        if (function == 'list_recurring_series_lifecycle_context_v1') {
          return reply(request, 200, lifecycleContext);
        }
        return reply(request, 503, {'error': 'unavailable'});
      }),
    );
  });

  late MonekoDatabase db;
  late ProviderContainer container;

  const scope = RecurringReadScope(
    userId: 'owner',
    householdId: null,
    currencies: ['USD'],
  );
  const pageQuery = RecurringSeriesPageQuery(scope: scope);
  const historyQuery = RecurringOccurrenceHistoryQuery(
    userId: 'owner',
    recurringId: _series,
  );

  var zoneReads = 0;
  ProviderContainer open() {
    final opened = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
        appPreferredTimezoneProvider.overrideWith((_) {
          zoneReads++;
          return null;
        }),
        networkReachabilityProvider.overrideWith((_) => Stream.value(false)),
      ],
    );
    opened.listen(recurringSeriesPageProvider(pageQuery), (_, _) {});
    opened.listen(recurringOccurrenceHistoryProvider(historyQuery), (_, _) {});
    opened.listen(recurringTransactionsProvider(null), (_, _) {});
    return opened;
  }

  Future<void> settle() async {
    for (var turn = 0; turn < 40; turn++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<void> start({bool twoSeries = false, bool paid = true}) async {
    sent.clear();
    online = false;
    refuse = false;
    occurrenceReply = null;
    beforeReply = null;
    seriesRows = null;
    lifecycleContext = {};
    stored = [payment().toJson()];
    db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final series = [_series, if (twoSeries) _otherSeries];
    await db.upsertJsonCache(
      namespace: 'recurring_series_page_v1',
      cacheKey: 'owner|personal|USD|first|50',
      payload: {
        'items': [for (final id in series) seriesJson(id, excluded: paid)],
        'has_more': false,
        'next_cursor': null,
      },
    );
    await db.upsertJsonCache(
      namespace: 'recurring_occurrence_page_v2',
      cacheKey: 'owner|$_series|first|30',
      payload: {
        'items': [if (paid) ledgerJson(_series, _payment)],
        'has_more': false,
        'next_cursor': null,
      },
    );
    await db.upsertTransactions([
      for (final id in series)
        ExpenseEntry.fromJson(seriesJson(id, excluded: paid)),
      if (paid) payment(),
      if (twoSeries) payment(id: _otherPayment, series: _otherSeries),
    ]);
    container = open();
    addTearDown(() => container.dispose());
    await container.read(networkReachabilityProvider.future);
    await container
        .read(recurringTransactionsProvider(null).notifier)
        .loadRecurringTransactions('owner');
    await settle();
  }

  List<String> forecast([String series = _series]) => [
    for (final slot in projectRecurringTransactionsAsExpenseEntries(
      recurringTransactions:
          (container
                      .read(recurringTransactionsProvider(null))
                      .data
                      .valueOrNull ??
                  const <RecurringTransaction>[])
              .where((item) => item.id == series)
              .toList(),
      rangeStart: due,
      rangeEnd: due,
      includeUnconfirmedOccurrences: true,
    ))
      formatDateOnlyYmd(slot.date),
  ];
  RecurringSeriesSummary summary([String series = _series]) => container
      .read(recurringSeriesPageProvider(pageQuery))
      .requireValue
      .items
      .singleWhere((item) => item.transaction.id == series);
  List<String> history() => [
    for (final item
        in container
            .read(recurringOccurrenceHistoryProvider(historyQuery))
            .requireValue
            .items)
      item.status,
  ];
  Future<bool> delete(List<ExpenseEntry> rows) async {
    final done = await container
        .read(transactionEditProvider.notifier)
        .deleteExpensesOptimistically(rows);
    await settle();
    return done;
  }

  var hours = 0;
  Future<void> drain() async {
    // Past every retry delay of the drain before.
    hours += 1;
    final live = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await SyncCoordinator(
      database: db,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelledWithStack: live.onMutationCancelledWithStack,
      onMutationSyncDelayed: live.onMutationSyncDelayed,
      now: () => DateTime.now().add(Duration(hours: hours)),
    ).drainOutbox();
    await settle();
  }

  final inWallet = ExpenseEntry.fromJson({
    ...payment().toJson(),
    'account_id': 'wallet',
    'account_name': 'Cash',
    'account_icon': 'cash',
    'account_color': '#112233',
  });

  RecurringOccurrenceTimelineItem recorded([ExpenseEntry? row]) =>
      RecurringOccurrenceTimelineItem(
        occurrenceId: '$_series-slot',
        actualTransactionId: _payment,
        actualTransaction: row ?? payment(),
        scheduledOccurrenceDate: due,
        status: 'confirmed',
        paidDate: due,
        amountCents: 1000,
        currency: 'USD',
      );
  Future<void> edit({
    int amountCents = 1500,
    bool future = false,
    bool noWallet = false,
  }) async {
    final result = await container
        .read(recurringOccurrenceUpdateProvider)
        .update(
          RecurringOccurrenceUpdateCommand(
            userId: 'owner',
            recurringTransaction: summary().transaction,
            occurrence: noWallet ? recorded(inWallet) : recorded(),
            clearAccount: noWallet,
            paidDate: due,
            amountCents: amountCents,
            accountId: null,
            updateFutureAmount: future,
          ),
        );
    expect(result.isQueued, isTrue, reason: result.error);
    await settle();
  }

  RecurringOccurrenceConfirmationCommand paying({int amountCents = 1000}) =>
      RecurringOccurrenceConfirmationCommand(
        userId: 'owner',
        recurringTransaction: summary().transaction,
        scheduledOccurrenceDate: due,
        paidDate: today,
        amountCents: amountCents,
        accountId: null,
        allowUnassignedAccount: true,
      );
  // The confirmation that paid the slot first, long since sent.
  Future<void> paidHereBefore() async {
    await db.enqueueMutation(
      clientMutationId: paying().idempotencyKey,
      entityType: 'transaction',
      entityId: paying().optimisticId,
      operation: recurringOccurrenceConfirmationOperation,
      payload: const {},
    );
    await db.markMutationSynced(paying().idempotencyKey);
  }

  Future<List<String>> pendingOperations() async => [
    for (final mutation
        in (await db.getOutboxMutations()).toList()
          ..sort((a, b) => a.id - b.id))
      if (!{
        localMutationStatusSynced,
        localMutationStatusCancelled,
      }.contains(mutation.status))
        mutation.operation,
  ];
  int calls(String function) =>
      sent.where((call) => call.function == function).length;
  const gone = (
    400,
    <String, dynamic>{
      'success': false,
      'code': 'OCCURRENCE_NOT_CONFIRMED',
      'error': 'This occurrence is not confirmed',
    },
  );

  void expectPaid() {
    expect(forecast(), isEmpty);
    expect(summary().latestActionableOccurrenceDate, isNull);
    expect(summary().actionableCount, 0);
    expect(summary().nextOccurrenceDate, next);
    expect(history(), ['confirmed']);
  }

  void expectUnpaid([String series = _series]) {
    expect(forecast(series), [dueKey]);
    expect(summary(series).latestActionableOccurrenceDate, due);
    expect(summary(series).actionableCount, 1);
  }

  setUp(() {
    skippedFirst = false;
    source = 'user';
  });

  test('deleted offline: the payment is due again at once', () async {
    await start();
    expectPaid();

    expect(await delete([payment()]), isTrue);

    expectUnpaid();
    expect(history(), isEmpty);
    expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
    // The delete resets the payment on the server; nothing else is sent.
    expect(
      sent
          .where((call) => call.function.contains('occurrence'))
          .where((call) => call.function != 'list-recurring-occurrences'),
      isEmpty,
    );
    expect(
      (await db.getOutboxMutations()).single.operation,
      'delete_transaction',
    );
  });

  test('what is due follows the zone every screen reads', () async {
    zoneReads = 0;
    await start();
    await delete([payment()]);
    expectUnpaid();
    expect(zoneReads, 1);
  });

  test('stays due after a restart offline', () async {
    await start();
    await delete([payment()]);

    container.dispose();
    container = open();
    await container.read(networkReachabilityProvider.future);
    await container
        .read(recurringTransactionsProvider(null).notifier)
        .loadRecurringTransactions('owner');
    await settle();

    expectUnpaid();
    expect(history(), isEmpty);
  });

  test('a bulk delete reopens the payment of every series', () async {
    await start(twoSeries: true);
    await delete([payment(), payment(id: _otherPayment, series: _otherSeries)]);
    expectUnpaid();
    expectUnpaid(_otherSeries);
  });

  test('a slot skipped before it was paid is skipped again', () async {
    skippedFirst = true;
    await start();
    await delete([payment()]);
    expect(forecast(), isEmpty);
    expect(summary().latestActionableOccurrenceDate, isNull);
    expect(history(), ['skipped']);
  });

  test('a payment made before its series leaves nothing due', () async {
    source = 'linked';
    await start();
    await delete([payment()]);
    expect(forecast(), isEmpty);
    expect(summary().latestActionableOccurrenceDate, isNull);
    expect(summary().actionableCount, 0);
    expect(history(), isEmpty);
    expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);

    online = true;
    refuse = true;
    await drain();
    expectPaid();
    final restored = await db.getTransactionByIdOrClientRecordId(_payment);
    expect(restored?.isLinkedToRecurring, isTrue);
  });

  test('a refused delete puts the exact paid state back', () async {
    await start();
    online = true;
    refuse = true;
    expect(await delete([payment()]), isFalse);
    expectPaid();
    expect(await db.getTransactionByIdOrClientRecordId(_payment), isNotNull);
  });

  test(
    'a queued delete refused later puts the exact paid state back',
    () async {
      await start();
      await delete([payment()]);
      expectUnpaid();
      online = true;
      refuse = true;
      await drain();
      expectPaid();
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNotNull);
    },
  );

  test('stays due once the server has confirmed the delete', () async {
    await start();
    online = true;
    expect(await delete([payment()]), isTrue);
    // A completed delete resets the loaded series; a mounted screen reloads.
    await container
        .read(recurringTransactionsProvider(null).notifier)
        .loadRecurringTransactions('owner');
    expectUnpaid();
    expect(history(), isEmpty);
    expect(
      sent.where((call) => call.function == 'delete-expense'),
      hasLength(1),
    );
  });

  test(
    'paid again offline: the new confirmation is sent after the delete',
    () async {
      await start();
      // The confirmation that paid the slot first, long since sent.
      final series = summary().transaction;
      RecurringOccurrenceConfirmationCommand command() =>
          RecurringOccurrenceConfirmationCommand(
            userId: 'owner',
            recurringTransaction: series,
            scheduledOccurrenceDate: due,
            paidDate: today,
            amountCents: 1000,
            accountId: null,
            allowUnassignedAccount: true,
          );
      await db.enqueueMutation(
        clientMutationId: command().idempotencyKey,
        entityType: 'transaction',
        entityId: command().optimisticId,
        operation: recurringOccurrenceConfirmationOperation,
        payload: const {},
      );
      await db.markMutationSynced(command().idempotencyKey);

      await delete([payment()]);
      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(command());
      await settle();

      expect(result.isQueued, isTrue, reason: result.error);
      expect(forecast(), isEmpty);
      expect(history(), ['confirmed']);
      expect(summary().latestActionableOccurrenceDate, isNull);
      final pending = [
        for (final mutation in await db.getOutboxMutations())
          if (mutation.status != localMutationStatusSynced) mutation,
      ]..sort((a, b) => a.id - b.id);
      expect(pending.map((mutation) => mutation.operation), [
        'delete_transaction',
        recurringOccurrenceConfirmationOperation,
      ]);
      // Only the delete may go first; the confirmation waits for it.
      final ready = await db.getSchedulableOutboxMutations();
      expect(ready.map((mutation) => mutation.operation), [
        'delete_transaction',
      ]);
    },
  );

  test('moving the payment to another date keeps the slot paid', () async {
    await start();
    await container.read(transactionEditProvider.notifier).updateExpense(
      _payment,
      {'date': formatDateOnlyYmd(today)},
      originalExpense: payment(),
    );
    await settle();
    expectPaid();
  });

  group('a queued change of a payment the server no longer has', () {
    Future<void> expectGone() async {
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
      expect(await pendingOperations(), isEmpty);
      expect(history(), isEmpty);
      final month = await db.getMonthlySummary(
        scopeKey: localScopeKey(userId: 'owner', householdId: null),
        month: DateTime(due.year, due.month),
        currency: 'USD',
      );
      expect(month?.expenseCents ?? 0, 0);
    }

    test('an edit does not bring the payment back', () async {
      await start();
      await edit();
      online = true;
      occurrenceReply = gone;
      stored = [seriesJson(_series, excluded: false)];
      sent.clear();
      await drain();

      await expectGone();
      final asked = sent
          .where((call) => call.function == 'mobile_sync_rows_v1')
          .expand((call) => call.body['p_ids'] as List);
      expect(asked, containsAll([_payment, _series]));
      final error = container.read(appMutationErrorProvider);
      expect(error?.code, 'OCCURRENCE_NOT_CONFIRMED');
    });

    test('an undo does not bring the payment back', () async {
      await start();
      final result = await container
          .read(recurringOccurrenceUnconfirmProvider)
          .unconfirm(
            RecurringOccurrenceUnconfirmCommand(
              userId: 'owner',
              recurringTransaction: summary().transaction,
              occurrence: recorded(),
            ),
          );
      expect(result.isQueued, isTrue);
      online = true;
      occurrenceReply = gone;
      stored = [];
      await drain();
      await expectGone();
    });

    test('without an answer about the row, it still stays gone', () async {
      await start();
      await edit(future: true);
      online = true;
      occurrenceReply = gone;
      beforeReply = () async => online = false;
      // The reads after the refusal fail: `online` is off by then.
      await drain();
      await expectGone();
      final series = await db.getTransactionByIdOrClientRecordId(_series);
      expect(series?.amountCents, 1000, reason: 'the new amount was refused');
    });

    test('a payment the server still lists is shown as it is there', () async {
      await start();
      await edit();
      online = true;
      occurrenceReply = gone;
      stored = [
        {...payment().toJson(), 'amount_cents': 700},
      ];
      await drain();
      final row = await db.getTransactionByIdOrClientRecordId(_payment);
      expect(row?.amountCents, 700);
      expect(
        await db.getActiveTransactionTombstoneIds(userId: 'owner'),
        isEmpty,
      );
    });

    test('a newer server copy of the payment brings it back', () async {
      await start();
      await edit();
      online = true;
      occurrenceReply = gone;
      stored = null;
      await drain();
      await expectGone();
      // A read that is not the sync can be older than the refusal.
      await db.upsertTransactions([payment()]);
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
      // Back on the server, such as with a bank account enabled again.
      await db.upsertTransactions([
        ExpenseEntry.fromJson({...payment().toJson(), 'sync_revision': 9}),
      ]);
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNotNull);
      expect(
        await db.getActiveTransactionTombstoneIds(userId: 'owner'),
        isEmpty,
      );
    });

    test('an edit made before the payment had its server ID', () async {
      await start();
      final local = payment(id: 'optimistic-payment');
      await db.writeOptimisticTransaction(
        entry: local,
        clientMutationId: 'pay',
        operation: recurringOccurrenceConfirmationOperation,
        payload: {
          'requestBody': {
            'recurringId': _series,
            'scheduledOccurrenceDate': dueKey,
          },
        },
      );
      await db.writeOptimisticTransactionUpdate(
        originalEntry: local,
        updatedEntry: local.copyWith(amountCents: 1500),
        clientMutationId: 'edit',
        operation: 'update_recurring_occurrence',
        payload: {
          'requestBody': {
            'userId': 'owner',
            'recurringId': _series,
            'scheduledOccurrenceDate': dueKey,
          },
        },
      );
      await db.replaceOptimisticTransaction(
        optimisticId: local.id,
        savedEntry: payment(id: _otherPayment),
        clientMutationId: 'pay',
      );
      final edit = (await db.getOutboxMutations()).singleWhere(
        (item) => item.clientMutationId == 'edit',
      );
      expect(edit.entityId, _otherPayment);
      expect(await db.dropMissingRecurringPayment(edit), isTrue);
      expect(
        await db.getTransactionByIdOrClientRecordId(_otherPayment),
        isNull,
      );
    });

    test('dropped after the delete landed, the slot stays open', () async {
      await start();
      await edit(future: true);
      final queued = (await db.getOutboxMutations()).single;
      await db.writeOptimisticTransactionDelete(
        entries: [payment()],
        clientMutationId: 'delete',
        payload: const {'userId': 'owner', 'expenseIds': _payment},
        actingUserId: 'owner',
      );
      await db.markOptimisticTransactionDeleteSynced(
        clientMutationId: 'delete',
      );
      expect(await db.dropMissingRecurringPayment(queued), isFalse);
      final series = await db.getTransactionByIdOrClientRecordId(_series);
      expect(series?.amountCents, 1000);
      expect(
        series?.recurrenceRuleJson?['excluded_dates'],
        isNot(contains(dueKey)),
      );
    });

    test('any other refusal restores the exact paid state', () async {
      await start();
      await edit();
      online = true;
      occurrenceReply = (
        400,
        {'success': false, 'code': 'VALIDATION_ERROR', 'error': 'refused'},
      );
      await drain();
      expectPaid();
      final row = await db.getTransactionByIdOrClientRecordId(_payment);
      expect(row?.amountCents, 1000);
    });

    test('an edit that reached another payment drops the old row', () async {
      await start();
      await edit();
      online = true;
      occurrenceReply = (
        200,
        {
          'success': true,
          'data': {'transaction': payment(id: _otherPayment).toJson()},
        },
      );
      await drain();
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
      expect(await pendingOperations(), isEmpty);
    });
  });

  group('deleting a payment with a queued edit', () {
    test('the edit is never sent and does not come back', () async {
      await start();
      await edit();
      await delete([payment()]);
      expect(await pendingOperations(), [
        'update_recurring_occurrence',
        'delete_transaction',
      ]);
      final ready = await db.getSchedulableOutboxMutations();
      expect(ready.map((item) => item.operation), ['delete_transaction']);

      sent.clear();
      online = true;
      occurrenceReply = gone;
      stored = [seriesJson(_series, excluded: false)];
      await drain();

      expect(calls('delete-expense'), 1);
      expect(calls('update-recurring-occurrence'), 0);
      expect(await pendingOperations(), isEmpty);
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
      final series = await db.getTransactionByIdOrClientRecordId(_series);
      expect(series?.amountCents, 1000);
      expect(container.read(appMutationErrorProvider), isNull);
    });

    test('deleted online, the edit is dropped as well', () async {
      await start();
      await edit();
      // Failed once, so it waits for a later retry.
      online = true;
      occurrenceReply = (503, {'error': 'unavailable'});
      await drain();
      sent.clear();
      occurrenceReply = gone;
      stored = [];
      await delete([payment()]);
      // Dropped together with the delete, not at some later retry.
      expect(await pendingOperations(), isEmpty);
      await drain();
      expect(calls('update-recurring-occurrence'), 0);
      expect(await pendingOperations(), isEmpty);
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
      expect(container.read(appMutationErrorProvider), isNull);
    });

    for (final direct in [true, false]) {
      test(
        'a delete refused ${direct ? 'at once' : 'later'} brings the edit back',
        () async {
          await start();
          await edit();
          final edited = await db.getTransactionByIdOrClientRecordId(_payment);
          online = direct;
          refuse = true;
          await delete([edited!]);
          if (!direct) {
            online = true;
            occurrenceReply = (503, {'error': 'unavailable'});
            await drain();
          }
          final row = await db.getTransactionByIdOrClientRecordId(_payment);
          expect(row?.amountCents, 1500);
          expect(row?.clientMutationId, edited.clientMutationId);
          expect(await pendingOperations(), ['update_recurring_occurrence']);
          expect(history(), ['confirmed']);

          occurrenceReply = (
            200,
            {
              'success': true,
              'data': {
                'transaction': {...payment().toJson(), 'amount_cents': 1500},
              },
            },
          );
          await drain();
          expect(await pendingOperations(), isEmpty);
          expect(
            (await db.getTransactionByIdOrClientRecordId(
              _payment,
            ))?.amountCents,
            1500,
          );
        },
      );
    }

    group('chosen "No wallet"', () {
      (String?, String?, String?, String?) wallet(ExpenseEntry? row) => (
        row?.walletId,
        row?.accountName,
        row?.accountIcon,
        row?.accountColor,
      );
      const none = (null, null, null, null);

      // Deleted from a list that already shows the edit, or from one that
      // still shows the payment as it was before.
      for (final stale in [false, true]) {
        test('comes back with the edit${stale ? ', old list' : ''}', () async {
          await start();
          await db.upsertTransactions([inWallet]);
          await edit(noWallet: true);
          final edited = (await db.getTransactionByIdOrClientRecordId(
            _payment,
          ))!;
          expect(wallet(edited), none);
          await delete([stale ? inWallet : edited]);
          online = true;
          refuse = true;
          stored = null;
          occurrenceReply = (503, {'error': 'unavailable'});
          await drain();

          final row = await db.getTransactionByIdOrClientRecordId(_payment);
          expect(wallet(row), none);
          expect(row?.amountCents, 1500);
          expect(row?.clientMutationId, edited.clientMutationId);

          sent.clear();
          occurrenceReply = (
            200,
            {
              'success': true,
              'data': {
                'transaction': {...payment().toJson(), 'amount_cents': 1500},
              },
            },
          );
          await drain();
          final body = sent
              .singleWhere(
                (call) => call.function == 'update-recurring-occurrence',
              )
              .body;
          expect(body, containsPair('accountId', null));
          expect(
            wallet(await db.getTransactionByIdOrClientRecordId(_payment)),
            none,
          );
        });
      }

      test('sent ahead of the delete with new future amounts', () async {
        await start();
        await db.upsertTransactions([inWallet]);
        await edit(noWallet: true, future: true);
        await delete([inWallet]);
        sent.clear();
        online = true;
        occurrenceReply = (503, {'error': 'unavailable'});
        await drain();
        final body = sent
            .firstWhere(
              (call) => call.function == 'update-recurring-occurrence',
            )
            .body;
        expect(body, containsPair('accountId', null));
        expect(body, containsPair('updateFutureAmount', true));
      });

      test('refused with the delete, the wallet is back', () async {
        await start();
        await db.upsertTransactions([inWallet]);
        await edit(noWallet: true, future: true);
        await delete([
          (await db.getTransactionByIdOrClientRecordId(_payment))!,
        ]);
        online = true;
        refuse = true;
        stored = null;
        occurrenceReply = (400, {...gone.$2, 'code': 'VALIDATION_ERROR'});
        await drain();
        expect(wallet(await db.getTransactionByIdOrClientRecordId(_payment)), (
          'wallet',
          'Cash',
          'cash',
          '#112233',
        ));
      });

      test('kept when the payment gets its server ID', () async {
        await start();
        final local = payment(id: 'optimistic-payment');
        const slot = {'recurringId': _series};
        await db.writeOptimisticTransaction(
          entry: local,
          clientMutationId: 'pay',
          operation: recurringOccurrenceConfirmationOperation,
          payload: {
            'requestBody': {...slot, 'scheduledOccurrenceDate': dueKey},
          },
        );
        await db.writeOptimisticTransactionUpdate(
          originalEntry: local,
          updatedEntry: local.copyWith(amountCents: 1500),
          clientMutationId: 'edit',
          operation: 'update_recurring_occurrence',
          payload: {
            'requestBody': {
              ...slot,
              'scheduledOccurrenceDate': dueKey,
              'accountId': null,
            },
          },
        );
        await db.replaceOptimisticTransaction(
          optimisticId: local.id,
          savedEntry: payment(id: _otherPayment),
          clientMutationId: 'pay',
        );
        final edit = (await db.getOutboxMutations()).singleWhere(
          (item) => item.clientMutationId == 'edit',
        );
        expect(
          (jsonDecode(edit.payloadJson) as Map)['requestBody'],
          containsPair('accountId', null),
        );
      });
    });

    test('an edit already being sent keeps its place', () async {
      await start();
      await edit();
      online = true;
      occurrenceReply = gone;
      stored = [];
      List<String>? ready;
      beforeReply = () async {
        beforeReply = null;
        online = false;
        await delete([payment()]);
        ready = [
          for (final item in await db.getSchedulableOutboxMutations())
            if (item.status != localMutationStatusSyncing) item.operation,
        ];
        online = true;
      };
      await drain();
      expect(ready, isEmpty, reason: 'the delete waits for the answer');
      expect(calls('delete-expense'), greaterThan(0));
      expect(await pendingOperations(), isEmpty);
      expect(await db.getTransactionByIdOrClientRecordId(_payment), isNull);
      expect(container.read(appMutationErrorProvider), isNull);
    });
  });

  group('deleting a payment whose edit also changed future amounts', () {
    Map<String, dynamic> applied() => {
      'success': true,
      'data': {
        'transaction': {...payment().toJson(), 'amount_cents': 1500},
      },
    };
    Future<ExpenseEntry?> row(String id) =>
        db.getTransactionByIdOrClientRecordId(id);
    Future<void> editThenDelete() async {
      await edit(future: true);
      await delete([(await row(_payment))!]);
      // The edit resets the loaded series; a mounted screen reloads.
      await container
          .read(recurringTransactionsProvider(null).notifier)
          .loadRecurringTransactions('owner');
    }

    test('the edit is sent first and the new amount stays', () async {
      await start();
      await editThenDelete();
      expectUnpaid();
      expect(await row(_payment), isNull);
      expect((await row(_series))?.amountCents, 1500);
      expect(summary().transaction.amount, 15);
      expect(await pendingOperations(), [
        'update_recurring_occurrence',
        'delete_transaction',
      ]);
      final ready = await db.getSchedulableOutboxMutations();
      expect(ready.map((item) => item.operation), [
        'update_recurring_occurrence',
      ]);

      sent.clear();
      online = true;
      occurrenceReply = (200, applied());
      stored = [];
      await drain();
      expect(
        sent
            .map((call) => call.function)
            .where((name) => name.contains('-expense') || name.contains('-rec'))
            .take(2),
        ['update-recurring-occurrence', 'delete-expense'],
      );
      expect(await pendingOperations(), isEmpty);
      expect(await row(_payment), isNull);
      expect((await row(_series))?.amountCents, 1500);
      // Confirmed: the next server copy of the series may replace it.
      expect(
        await db.getTransactionByIdOrClientRecordId(
          _series,
          syncStatus: localSyncStatusSynced,
        ),
        isNotNull,
      );
    });

    test('paid again: edit, delete, new payment', () async {
      await start();
      await paidHereBefore();
      await editThenDelete();
      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(paying(amountCents: 1500));
      expect(result.isQueued, isTrue, reason: result.error);
      await settle();
      expect(await pendingOperations(), [
        'update_recurring_occurrence',
        'delete_transaction',
        recurringOccurrenceConfirmationOperation,
      ]);
      final ready = await db.getSchedulableOutboxMutations();
      expect(ready.map((item) => item.operation), [
        'update_recurring_occurrence',
      ]);
      sent.clear();
      online = true;
      occurrenceReply = (200, applied());
      stored = [];
      await drain();
      expect(
        sent
            .map((call) => call.function)
            .where(
              (name) =>
                  name == 'delete-expense' ||
                  name.endsWith('-recurring-occurrence'),
            ),
        [
          'update-recurring-occurrence',
          'delete-expense',
          'confirm-recurring-occurrence',
        ],
      );
    });

    test('deleted online, the delete joins the queue behind it', () async {
      await start();
      await edit(future: true);
      final edited = (await row(_payment))!;
      sent.clear();
      online = true;
      occurrenceReply = (503, {'error': 'unavailable'});
      expect(await delete([edited]), isTrue);
      expect(calls('delete-expense'), 0);
      expect(await row(_payment), isNull);
      occurrenceReply = (200, applied());
      stored = [];
      await drain();
      expect(calls('delete-expense'), 1);
      expect(await pendingOperations(), isEmpty);
      expect(await row(_payment), isNull);
      expect((await row(_series))?.amountCents, 1500);
    });

    for (final (code, status) in [
      ('VALIDATION_ERROR', 'refused'),
      ('OCCURRENCE_NOT_CONFIRMED', 'refused as missing'),
    ]) {
      test(
        'the edit $status: the delete still goes, the user is told',
        () async {
          await start();
          await editThenDelete();
          sent.clear();
          online = true;
          occurrenceReply = (400, {...gone.$2, 'code': code});
          stored = null;
          await drain();
          expect(calls('delete-expense'), 1);
          expect(await pendingOperations(), isEmpty);
          expect(await row(_payment), isNull);
          expect((await row(_series))?.amountCents, 1000);
          final told = container.read(appMutationErrorProvider);
          expect(told?.feature, 'recurring');
          expect(told?.code, isNull, reason: 'says the change was not saved');
        },
      );
    }

    test('both refused: the payment is back as before the edit', () async {
      await start();
      await editThenDelete();
      online = true;
      refuse = true;
      occurrenceReply = (400, {...gone.$2, 'code': 'VALIDATION_ERROR'});
      stored = null;
      await drain();
      expect((await row(_payment))?.amountCents, 1000);
      expect((await row(_series))?.amountCents, 1000);
      final shown = container
          .read(recurringOccurrenceHistoryProvider(historyQuery))
          .requireValue
          .items
          .single;
      expect((shown.status, shown.amountCents), ('confirmed', 1000));
    });

    for (final deleted in [true, false]) {
      test('two such edits refused${deleted ? ' with the delete' : ''}: '
          'the first amount is back', () async {
        await start();
        await edit(future: true);
        await edit(amountCents: 1700, future: true);
        if (deleted) await delete([(await row(_payment))!]);
        online = true;
        refuse = true;
        occurrenceReply = (400, {...gone.$2, 'code': 'VALIDATION_ERROR'});
        stored = null;
        await drain();
        expect(await pendingOperations(), isEmpty);
        expect((await row(_series))?.amountCents, 1000);
        expect(summary().transaction.amount, 10);
        expect((await row(_payment))?.amountCents, 1000);
        expect(
          sent
              .where((call) => call.function == 'mobile_sync_rows_v1')
              .expand((call) => call.body['p_ids'] as List),
          contains(_series),
        );
      });
    }

    test('first edit refused, second kept: a refused delete restores the '
        'second', () async {
      await start();
      await edit(future: true);
      await edit(amountCents: 1700, future: true);
      await delete([(await row(_payment))!]);
      final queued = (await db.getOutboxMutations()).toList()
        ..sort((a, b) => a.id - b.id);
      await db.markMutationCancelled(
        clientMutationId: queued.first.clientMutationId,
        error: 'refused',
      );
      await db.markTransactionMutationExhausted(mutation: queued.first);
      final [_, second, delete_] = (await db.getOutboxMutations()).toList()
        ..sort((a, b) => a.id - b.id);
      final kept =
          (jsonDecode(delete_.payloadJson) as Map)['originalEntries'] as List;
      expect((kept.single as Map)['amount_cents'], 1700);
      final before = jsonDecode(second.payloadJson) as Map;
      expect((before['originalEntry'] as Map)['amount_cents'], 1000);
      expect((before['relatedOriginalEntry'] as Map)['amount_cents'], 1000);
    });

    test('server errors: both wait and are shown as not synced', () async {
      await start();
      await editThenDelete();
      online = true;
      occurrenceReply = (503, {'error': 'unavailable'});
      final states = container.listen(transactionSyncStatesProvider, (_, _) {});
      for (var attempt = 0; attempt < 8; attempt++) {
        await drain();
      }
      sent.clear();
      expect(await pendingOperations(), [
        'update_recurring_occurrence',
        'delete_transaction',
      ]);
      await settle();
      expect(states.read().requireValue, {
        _payment: TransactionSyncState.notSynced,
        _series: TransactionSyncState.notSynced,
      });
      expect(
        container.read(appMutationErrorProvider)?.feature,
        transactionSyncDelayedFeature,
      );
    });

    test('an earlier edit of the payment keeps its place too', () async {
      await start();
      await edit(amountCents: 1200);
      await editThenDelete();
      final ready = await db.getSchedulableOutboxMutations();
      expect(ready, hasLength(1));
      expect(jsonDecode(ready.single.payloadJson)['requestBody']['amount'], 12);
    });
  });

  test('deleted from a list without the series link: same order', () async {
    await start();
    await paidHereBefore();
    // Home's recent list does not carry the link; the stored row does.
    final shown = ExpenseEntry.fromJson(
      payment().toJson()
        ..remove('parent_recurring_id')
        ..remove('scheduled_occurrence_date'),
    );
    await delete([shown]);
    expectUnpaid();
    await container
        .read(recurringOccurrenceConfirmationProvider)
        .confirm(paying());
    await settle();
    expect(await pendingOperations(), [
      'delete_transaction',
      recurringOccurrenceConfirmationOperation,
    ]);
    final ready = await db.getSchedulableOutboxMutations();
    expect(ready.map((item) => item.operation), ['delete_transaction']);
  });

  test('from such a list, a payment made before its series leaves nothing due '
      'either', () async {
    source = 'linked';
    await start();
    await delete([
      ExpenseEntry.fromJson(
        payment().toJson()
          ..remove('parent_recurring_id')
          ..remove('scheduled_occurrence_date')
          ..remove('recurring_confirmation_source'),
      ),
    ]);
    expect(forecast(), isEmpty);
    expect(summary().actionableCount, 0);
  });

  test('refused from such a list, the row keeps its series link', () async {
    await start();
    online = true;
    refuse = true;
    stored = null;
    await delete([
      ExpenseEntry.fromJson(
        payment().toJson()..remove('scheduled_occurrence_date'),
      ),
    ]);
    final row = await db.getTransactionByIdOrClientRecordId(_payment);
    expect(row?.scheduledOccurrenceDate, due);
    expectPaid();
  });

  test('the server says whether a series with history can be deleted', () async {
    await start();
    online = true;
    seriesRows = [seriesJson(_series)];
    for (final canDelete in [true, false]) {
      lifecycleContext = {
        _series: {'has_history': true, 'can_delete': canDelete},
      };
      await container
          .read(recurringTransactionsProvider(null).notifier)
          .loadRecurringTransactions('owner');
      await settle();
      final series = container
          .read(recurringTransactionsProvider(null))
          .data
          .requireValue
          .single;
      expect(series.hasHistory, isTrue);
      expect(series.isDeletable, canDelete);
    }
  });

  test('a series answer read before the delete landed keeps it due', () async {
    await start();
    await delete([payment()]);
    online = true;
    seriesRows = [seriesJson(_series)];
    beforeReply = () async {
      beforeReply = null;
      final queued = (await db.getOutboxMutations()).single;
      await db.markOptimisticTransactionDeleteSynced(
        clientMutationId: queued.clientMutationId,
      );
    };
    await container
        .read(recurringTransactionsProvider(null).notifier)
        .loadRecurringTransactions('owner');
    await settle();
    expect(calls('expenses'), greaterThan(0));
    expect(forecast(), [dueKey]);
    final series = (await db.getRecurringTransactions(
      userId: 'owner',
      householdId: null,
    )).single;
    expect(
      series.recurrenceRuleJson?['excluded_dates'],
      isNot(contains(dueKey)),
    );
  });

  test('paid again after the delete was sent: not due', () async {
    await start();
    await paidHereBefore();
    online = true;
    await delete([payment()]);
    online = false;
    final result = await container
        .read(recurringOccurrenceConfirmationProvider)
        .confirm(paying());
    expect(result.isQueued, isTrue, reason: result.error);
    await settle();
    expect(history(), ['confirmed']);
    expect(summary().latestActionableOccurrenceDate, isNull);
    expect(summary().actionableCount, 0);
  });

  test('a delete queued by the previous version is shown too', () async {
    await start();
    await db.writeOptimisticTransactionDelete(
      entries: [payment()],
      clientMutationId: 'old-delete',
      payload: const {'userId': 'owner', 'expenseIds': _payment},
      actingUserId: 'owner',
    );
    container.dispose();
    container = open();
    await container.read(networkReachabilityProvider.future);
    await container
        .read(recurringTransactionsProvider(null).notifier)
        .loadRecurringTransactions('owner');
    await settle();
    expectUnpaid();

    online = true;
    final before = container.read(recurringReadRefreshSignalProvider);
    await drain();
    expect(calls('delete-expense'), 1);
    expect(
      container.read(recurringReadRefreshSignalProvider),
      greaterThan(before),
    );
  });

  group('the recurring month total', () {
    // A 10.00 series whose payment this month was 12.00.
    int total({
      required bool readBeforeDelete,
      required bool paidAgain,
      int shown = 200,
    }) {
      final slotDate = DateTime(2026, 12, 20);
      final json = seriesJson(_series);
      final series = RecurringTransaction.fromJson({
        ...json,
        'recurrence_rule': {
          ...json['recurrence_rule'] as Map<String, dynamic>,
          'excluded_dates': [if (readBeforeDelete) '2026-12-20'],
        },
      });
      return withReopenedSummaries(
        [
          RecurringSeriesSummary(
            transaction: series,
            nextOccurrenceDate: null,
            latestActionableOccurrenceDate: null,
            currentMonthConfirmedAmountDeltaCents: shown,
          ),
        ],
        [
          LocalReopenedRecurringSlot(
            recurringId: _series,
            date: slotDate,
            amountCents: 1200,
            isPaidAgain: paidAgain,
          ),
        ],
        read: [series],
        userNow: () => DateTime(2026, 12, 22),
      ).single.currentMonthConfirmedAmountDeltaCents;
    }

    test('loses the deleted payment', () {
      expect(total(readBeforeDelete: true, paidAgain: false), 0);
    });
    test('counts a payment made again once', () {
      // The old payment's 2.00 from the server and the new one's.
      expect(total(readBeforeDelete: true, paidAgain: true, shown: 400), 200);
    });
    test('is left alone when the server already reset the slot', () {
      expect(total(readBeforeDelete: false, paidAgain: false, shown: 0), 0);
    });
    test('loses a payment made and deleted before any sync', () async {
      await start(paid: false);
      Future<int> shown() async {
        await settle();
        return summary().currentMonthConfirmedAmountDeltaCents;
      }

      final before = await shown();
      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(paying(amountCents: 1200));
      if (due.month == today.month) expect(await shown(), before + 200);
      final row = await db.getTransactionByIdOrClientRecordId(
        result.optimisticId!,
      );
      await delete([row!]);
      expect(await shown(), before);

      // A change of another payment of the series counts on its own.
      final series = summary().transaction;
      container
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: 'another payment',
            transaction: series,
            currentMonthConfirmedAmountDeltaCents: 100,
          );
      container.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      expect(await shown(), before + 100);
    });
  });
}
