import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/pages/recurring_history_page.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@example.com');
}

class _TestAnalyticsNotifier extends AnalyticsNotifier {
  _TestAnalyticsNotifier(super.ref) {
    state = AnalyticsData();
  }
}

class _TestHistoryNotifier extends RecurringOccurrenceHistoryNotifier {
  _TestHistoryNotifier(this.historyState);

  final RecurringOccurrenceHistoryState historyState;

  @override
  Future<RecurringOccurrenceHistoryState> build(
    RecurringOccurrenceHistoryQuery arg,
  ) async => historyState;
}

/// Forty weekly payments of 100, read in pages like the server's.
class _LongHistoryRemote implements RecurringReadRemoteDataSource {
  _LongHistoryRemote(this.newest);

  final DateTime newest;
  bool failsOlderPages = false;

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    expect(functionName, 'list-recurring-occurrences');
    final before = body['beforeScheduledDate'] as String?;
    if (before != null && failsOlderPages) throw Exception('offline');
    final limit = body['limit'] as int;
    final rows = [
      for (var week = 0; week < 40; week++)
        formatDateOnlyYmd(
          DateTime(newest.year, newest.month, newest.day - 7 * week),
        ),
    ].where((date) => before == null || date.compareTo(before) < 0).toList();
    final page = rows.take(limit).toList();
    return {
      'success': true,
      'data': {
        'items': [
          for (final date in page)
            {
              'id': 'slot-$date',
              'recurring_id': 'recurring-1',
              'scheduled_occurrence_date': date,
              'status': 'confirmed',
              'actual_transaction_id': 'transaction-$date',
              'paid_date': date,
              'amount_cents': 10000,
              'currency': 'USD',
            },
        ],
        'has_more': rows.length > page.length,
        'next_cursor': rows.length > page.length ? page.last : null,
      },
    };
  }
}

RecurringOccurrenceSummary _occurrence({
  required String id,
  required DateTime date,
  required String status,
  String currency = 'USD',
  int amountCents = 10000,
  String? completionNotes,
}) {
  final isConfirmed = status == 'confirmed';
  return RecurringOccurrenceSummary(
    id: id,
    recurringId: 'recurring-1',
    scheduledOccurrenceDate: date,
    status: status,
    confirmationSource: isConfirmed ? 'user' : null,
    actualTransactionId: isConfirmed ? 'transaction-$id' : null,
    paidDate: isConfirmed ? date : null,
    amountCents: isConfirmed ? amountCents : null,
    currency: isConfirmed ? currency : null,
    confirmedAt: isConfirmed ? date : null,
    confirmedByUserId: isConfirmed ? 'user-1' : null,
    createdAt: date,
    updatedAt: date,
    completionNotes: completionNotes,
    completionDate: completionNotes == null ? null : date,
  );
}

void main() {
  for (final providerGenerated in [false, true]) {
    testWidgets(
      'history preserves native rows and converts the total (providerGenerated=$providerGenerated)',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final drainer = MobileOutboxDrainer(
          () async => SyncCoordinator(
            database: database,
            maxAttempts: 1,
            dispatchMutation: (_) async => throw Exception('offline'),
          ),
        );
        addTearDown(drainer.dispose);

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final nextOccurrence = today.add(const Duration(days: 30));
        final historyState = RecurringOccurrenceHistoryState(
          items: [
            _occurrence(
              id: 'skipped-1',
              date: today.subtract(const Duration(days: 30)),
              status: 'skipped',
            ),
            _occurrence(
              id: 'confirmed-1',
              date: today.subtract(const Duration(days: 60)),
              status: 'confirmed',
              currency: 'EUR',
              amountCents: 7500,
            ),
            _occurrence(
              id: 'reminder-1',
              date: today.subtract(const Duration(days: 45)),
              status: 'completed_no_transaction',
              completionNotes: 'Meter reading sent',
            ),
          ],
          hasMore: false,
          nextCursor: null,
        );
        final transaction = RecurringTransaction(
          id: 'recurring-1',
          userId: 'user-1',
          date: today.subtract(const Duration(days: 60)),
          category: 'housing',
          description: 'Rent',
          amount: 100,
          currency: 'USD',
          ownerType: 'me',
          privacyScope: 'full',
          recurrenceRule: RecurrenceRule(
            frequency: 'monthly',
            anchorDate: today.subtract(const Duration(days: 60)),
            projectionEnabled: false,
          ),
          type: 'expense',
          attachments: const [],
          createdAt: today.subtract(const Duration(days: 90)),
          serverNextOccurrenceDate: nextOccurrence,
          serverLatestActionableOccurrenceDate: nextOccurrence,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(_TestAuth.new),
              localDatabaseProvider.overrideWith((ref) async => database),
              mobileOutboxDrainerProvider.overrideWithValue(drainer),
              analyticsProvider.overrideWith(_TestAnalyticsNotifier.new),
              currencyRateTableProvider.overrideWith(
                (ref) async => const CurrencyRateTable(
                  baseCurrency: 'USD',
                  rates: {'USD': 1, 'EUR': 0.75},
                ),
              ),
              recurringOccurrenceHistoryProvider.overrideWith(
                () => _TestHistoryNotifier(historyState),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: RecurringHistoryPage(
                transaction: RecurringTransaction.fromJson({
                  ...transaction.toJson(),
                  if (providerGenerated)
                    'provider_fields': {'source': 'plaid_recurring_template'},
                }),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Paid (1)'), findsOneWidget);
        expect(find.text('Pending (1)'), findsOneWidget);
        expect(find.text('Confirm'), findsOneWidget);
        expect(find.text('Skip'), findsOneWidget);
        expect(find.text('-€75'), findsOneWidget);
        expect(find.text(r'-$75'), findsNothing);
        expect(find.text(r'-$100'), findsWidgets);
        expect(find.textContaining('Meter reading sent'), findsOneWidget);

        final reminder = find.textContaining('Meter reading sent');
        await tester.ensureVisible(reminder);
        await tester.tap(reminder);
        await tester.pumpAndSettle();
        // The reminder editor shows its notes and has no wallet or amount.
        expect(find.text('Meter reading sent'), findsNWidgets(2));
        expect(find.text('Wallet'), findsNothing);
        final undo = find.widgetWithText(OutlinedButton, 'Mark as not done');
        await tester.ensureVisible(undo);
        await tester.tap(undo);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mark as not done').last);
        await tester.pumpAndSettle();
        final payload =
            jsonDecode((await database.getOutboxMutations()).single.payloadJson)
                as Map;
        expect(payload['userId'], 'user-1');
        expect(payload['requestBody']['operation'], 'undoReminder');
        expect(
          payload['requestBody']['expectedUpdatedAt'],
          historyState.items.last.updatedAt!.toUtc().toIso8601String(),
        );
        expect(find.textContaining('Meter reading sent'), findsNothing);
      },
    );
  }

  testWidgets('every open cycle due up to today can be confirmed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final now = DateTime.now();
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    final transaction = RecurringTransaction(
      id: 'recurring-1',
      userId: 'user-1',
      date: day(-35),
      category: 'housing',
      description: 'Rent',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(frequency: 'weekly', anchorDate: day(-35)),
      type: 'expense',
      attachments: const [],
      createdAt: day(-35),
      // The payment ahead of time leaves no further one to confirm early.
      serverNextOccurrenceDate: day(14),
      serverLatestActionableOccurrenceDate: day(0),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          analyticsProvider.overrideWith(_TestAnalyticsNotifier.new),
          recurringOccurrenceHistoryProvider.overrideWith(
            () => _TestHistoryNotifier(
              RecurringOccurrenceHistoryState(
                items: [
                  for (final (offset, status) in [
                    (7, 'confirmed'),
                    (0, 'pending'),
                    (-7, 'pending'),
                    (-14, 'confirmed'),
                    (-21, 'skipped'),
                    (-28, 'completed_no_transaction'),
                    (-35, 'pending'),
                  ])
                    _occurrence(
                      id: 'slot$offset',
                      date: day(offset),
                      status: status,
                    ),
                ],
                hasMore: false,
                nextCursor: null,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecurringHistoryPage(transaction: transaction),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Confirm'), findsNWidgets(3));
    expect(find.text('Due today'), findsOneWidget);
    expect(find.text('Overdue by 7 days'), findsOneWidget);
    expect(find.text('Overdue by 35 days'), findsOneWidget);
  });

  Future<_LongHistoryRemote> pumpLongHistory(
    WidgetTester tester, {
    bool failsOlderPages = false,
  }) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final now = DateTime.now();
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    final remote = _LongHistoryRemote(day(-3))
      ..failsOlderPages = failsOlderPages;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          analyticsProvider.overrideWith(_TestAnalyticsNotifier.new),
          recurringReadRemoteDataSourceProvider.overrideWithValue(remote),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecurringHistoryPage(
            transaction: RecurringTransaction(
              id: 'recurring-1',
              userId: 'user-1',
              date: day(-3 - 7 * 39),
              category: 'housing',
              description: 'Cleaner',
              amount: 100,
              currency: 'USD',
              ownerType: 'me',
              privacyScope: 'full',
              recurrenceRule: RecurrenceRule(
                frequency: 'weekly',
                anchorDate: day(-3 - 7 * 39),
              ),
              type: 'expense',
              attachments: const [],
              createdAt: day(-300),
              serverNextOccurrenceDate: day(4),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return remote;
  }

  testWidgets('the total and the counts cover the whole history', (
    tester,
  ) async {
    await pumpLongHistory(tester);

    expect(find.text(r'-$4,000'), findsOneWidget);
    expect(find.text('Paid (40)'), findsOneWidget);
  });

  testWidgets('no total is shown while a part of the history is missing', (
    tester,
  ) async {
    final remote = await pumpLongHistory(tester, failsOlderPages: true);

    expect(find.text(r'-$3,000'), findsNothing);
    expect(find.text('Paid (30)'), findsNothing);
    expect(find.text('Paid'), findsWidgets);
    expect(find.text('—'), findsNWidgets(2));

    remote.failsOlderPages = false;
    final more = find.text('More Options');
    await tester.scrollUntilVisible(
      more,
      600,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 9000));
    await tester.pumpAndSettle();
    expect(find.text(r'-$4,000'), findsOneWidget);
    expect(find.text('Paid (40)'), findsOneWidget);
  });

  // After a restart only the local database knows of the payment.
  testWidgets(
    'a payment waiting to sync is shown as such until it is deleted',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final now = DateTime.now();
      DateTime day(int offset) =>
          DateTime(now.year, now.month, now.day + offset);
      final transaction = RecurringTransaction(
        id: 'recurring-1',
        userId: 'user-1',
        date: day(-14),
        category: 'housing',
        description: 'Rent',
        amount: 100,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'weekly',
          anchorDate: day(-14),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: day(-14),
        serverLatestActionableOccurrenceDate: day(0),
      );
      ExpenseEntry payment(int offset, {String series = 'recurring-1'}) =>
          ExpenseEntry(
            id: 'optimistic-recurring-occurrence-$series-$offset',
            userId: 'user-1',
            date: day(offset),
            amountCents: 12345,
            currency: 'USD',
            category: 'housing',
            createdAt: now,
            type: 'expense',
            parentRecurringId: series,
            scheduledOccurrenceDate: day(offset),
            recurringConfirmedAt: now,
            recurringConfirmationSource: 'user',
          );
      for (final entry in [payment(0), payment(-7, series: 'recurring-2')]) {
        await database.writeOptimisticTransaction(
          entry: entry,
          clientMutationId: 'confirm-${entry.id}',
          operation: localRecurringOccurrenceConfirmationMutationOperation,
          payload: {
            'requestBody': {
              'userId': 'user-1',
              'recurringId': entry.parentRecurringId,
              'scheduledOccurrenceDate': formatDateOnlyYmd(
                entry.scheduledOccurrenceDate!,
              ),
            },
          },
        );
      }
      late WidgetRef widgetRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_TestAuth.new),
            localDatabaseProvider.overrideWith((ref) async => database),
            analyticsProvider.overrideWith(_TestAnalyticsNotifier.new),
            recurringOccurrenceHistoryProvider.overrideWith(
              () => _TestHistoryNotifier(
                RecurringOccurrenceHistoryState(
                  items: [
                    for (final offset in [0, -7])
                      _occurrence(
                        id: 'slot$offset',
                        date: day(offset),
                        status: 'pending',
                      ),
                  ],
                  hasMore: false,
                  nextCursor: null,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (_, ref, _) {
                widgetRef = ref;
                return RecurringHistoryPage(transaction: transaction);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Only the other cycle is open.
      expect(find.text('Confirm'), findsOneWidget);
      expect(find.text('Overdue by 7 days'), findsOneWidget);
      expect(find.text('Paid · Not synced'), findsOneWidget);
      expect(find.text(r'-$123.45'), findsWidgets);

      await database.writeOptimisticTransactionDelete(
        entries: [payment(0)],
        clientMutationId: 'delete-payment',
        actingUserId: 'user-1',
        payload: {'userId': 'user-1', 'expenseIds': payment(0).id},
      );
      widgetRef.read(recurringReadRefreshSignalProvider.notifier).state++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Confirm'), findsNWidgets(2));
      expect(find.text('Paid · Not synced'), findsNothing);
    },
  );

  testWidgets('shows Ended instead of a stale next due date', (tester) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final today = DateTime(now.year, now.month, now.day);
    final endedDate = today.subtract(const Duration(days: 30));
    final historyState = RecurringOccurrenceHistoryState(
      items: [
        _occurrence(id: 'skipped-ended', date: endedDate, status: 'skipped'),
      ],
      hasMore: false,
      nextCursor: null,
    );
    final transaction = RecurringTransaction(
      id: 'recurring-1',
      userId: 'user-1',
      date: endedDate,
      category: 'housing',
      description: 'Ended rent',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: endedDate,
        endDate: today.subtract(const Duration(days: 1)),
        excludedDates: [endedDate],
      ),
      type: 'expense',
      attachments: const [],
      createdAt: endedDate,
      serverNextOccurrenceDate: endedDate,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          analyticsProvider.overrideWith(_TestAnalyticsNotifier.new),
          recurringOccurrenceHistoryProvider.overrideWith(
            () => _TestHistoryNotifier(historyState),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecurringHistoryPage(transaction: transaction),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Ended'), findsOneWidget);
  });
}
