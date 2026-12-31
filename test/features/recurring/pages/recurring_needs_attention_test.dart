import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';
import 'package:moneko/features/recurring/pages/recurring_transactions_page.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_page_command_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_transaction_card.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_pill_tabs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../helpers/signed_in_session.dart';

const _user = 'user-1';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _user, email: 'user@example.com');
}

/// Answers as the server does: the asked currencies, by the next date, a page
/// at a time.
class _Remote implements RecurringReadRemoteDataSource {
  List<Map<String, dynamic>> series = [];

  /// Per request: its currencies, in the order they were asked for.
  final asked = <String>[];

  /// Holds back or fails the answer to requests for these currencies.
  final Map<String, Future<void>> answersAfter = {};

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    final currencies = body['currencies'] as List;
    asked.add(currencies.join(','));
    await answersAfter[currencies.join(',')];
    String position(Map<String, dynamic> item) =>
        '${item['next_occurrence_date']} ${item['id']}';
    final after = body['afterId'] == null
        ? ''
        : '${body['afterNextOccurrenceDate']} ${body['afterId']}';
    final rest = [
      for (final item in series)
        if (currencies.contains(item['currency']) &&
            position(item).compareTo(after) > 0)
          item,
    ]..sort((a, b) => position(a).compareTo(position(b)));
    final items = rest.take(body['limit'] as int).toList();
    final hasMore = items.length < rest.length;
    return {
      'success': true,
      'data': {
        'items': items,
        'has_more': hasMore,
        'next_cursor': hasMore
            ? {
                'next_occurrence_date': items.last['next_occurrence_date'],
                'id': items.last['id'],
              }
            : null,
      },
    };
  }
}

void main() {
  final now = DateTime.now();
  DateTime inDays(int days) => DateTime(now.year, now.month, now.day + days);
  final late = inDays(-2);

  Map<String, dynamic> series(
    String name, {
    DateTime? latestOpen,
    int open = 0,
    int nextInDays = 5,
    String type = 'expense',
    String currency = 'USD',
    bool isActive = true,
    bool isReminder = false,
  }) => {
    'id': name,
    'user_id': _user,
    'date': formatDateOnlyYmd(inDays(-60)),
    'amount_cents': 1000,
    'currency': currency,
    'category': 'bills',
    'raw_text': name,
    'type': type,
    'is_recurring': true,
    'owner_type': 'me',
    'privacy_scope': 'full',
    'created_at': '2026-01-01T00:00:00Z',
    'attachments': const [],
    'recurrence_rule': {
      'frequency': 'monthly',
      'interval': 1,
      'anchor_date': formatDateOnlyYmd(inDays(-60)),
      if (!isActive) 'end_date': formatDateOnlyYmd(inDays(-10)),
      if (isReminder) 'is_reminder': true,
    },
    'next_occurrence_date': formatDateOnlyYmd(inDays(nextInDays)),
    'latest_actionable_occurrence_date': latestOpen == null
        ? null
        : formatDateOnlyYmd(latestOpen),
    'actionable_count': open,
  };

  late MonekoDatabase database;
  late _Remote remote;
  late ProviderContainer container;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      // What is changed here waits to be sent.
      httpClient: MockClient(
        (request) async => request.url.path.contains('/functions/')
            ? throw const SocketException('offline')
            : http.Response('', 400),
      ),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  Future<void> pumpOnly(
    WidgetTester tester, {
    RecurringPushVisit? visit,
    RecurringPageCommand? command,
    bool isGuestPreview = false,
  }) async {
    tester.view.physicalSize = const Size(390, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (!isGuestPreview) await signInForTest(_user);
    // The introduction of the page has been seen.
    SharedPreferences.setMockInitialValues({
      'onboarding_tour_completed_recurring_transactions_v1': true,
    });
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_TestAuth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        recurringReadRemoteDataSourceProvider.overrideWithValue(remote),
        currencyRateTableProvider.overrideWith(
          (ref) async => const CurrencyRateTable(
            baseCurrency: 'USD',
            rates: CurrencyRates.rates,
          ),
        ),
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
        ),
        previewModeProvider.overrideWith(
          (ref) => PreviewModeNotifier(initiallyActive: isGuestPreview),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(mainShellTabIndexProvider.notifier).state = 1;
    container.read(recurringPushVisitProvider.notifier).state = visit;
    container.read(recurringPageCommandProvider.notifier).state = command;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecurringTransactionsPage(),
        ),
      ),
    );
  }

  Future<void> pump(WidgetTester tester, {RecurringPushVisit? visit}) async {
    await pumpOnly(tester, visit: visit);
    await tester.pumpAndSettle();
    // The Spaces are read a little later.
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }

  setUp(() {
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    remote = _Remote();
  });

  /// The visible groups with their series, from top to bottom.
  Map<String, List<String>> groups(WidgetTester tester) {
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    final headers = [
      for (final title in [
        'NEEDS ATTENTION',
        'DUE IN 7 DAYS',
        'DUE THIS MONTH',
        'DUE LATER',
      ])
        if (find.text(title).evaluate().isNotEmpty)
          (title, top(find.text(title))),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    final cards = find.byType(RecurringTransactionCard);
    final result = {for (final (title, _) in headers) title: <String>[]};
    for (var index = 0; index < cards.evaluate().length; index++) {
      final card = cards.at(index);
      final header = headers.lastWhere((entry) => entry.$2 < top(card)).$1;
      result[header]!.add(
        tester.widget<RecurringTransactionCard>(card).transaction.id,
      );
    }
    return result;
  }

  RecurringTransaction shown(WidgetTester tester, String name) => tester
      .widgetList<RecurringTransactionCard>(
        find.byType(RecurringTransactionCard),
      )
      .firstWhere((card) => card.transaction.id == name)
      .transaction;

  testWidgets('due and unconfirmed payments come first', (tester) async {
    remote.series = [
      series('Settled', nextInDays: 3),
      // Nothing is open: the server names the next payment, to pay it early.
      series('Next', latestOpen: inDays(4), nextInDays: 4),
      series('Announced', latestOpen: inDays(5), open: 1),
      series('Today', latestOpen: inDays(0), open: 1, nextInDays: 6),
      series('Late', latestOpen: late, open: 1, nextInDays: 28),
      series('Stopped', latestOpen: late, open: 1, isActive: false),
    ];
    await pump(tester);
    final shown = groups(tester);
    expect(shown.keys.first, 'NEEDS ATTENTION');
    expect(shown['NEEDS ATTENTION'], ['Today', 'Late']);
    expect(shown['DUE IN 7 DAYS'], ['Settled', 'Next', 'Announced']);
  });

  testWidgets('without one there is no such group', (tester) async {
    remote.series = [series('Settled')];
    await pump(tester);
    expect(groups(tester).keys, ['DUE IN 7 DAYS']);
  });

  testWidgets('a payment confirmed on this device leaves the group at once', (
    tester,
  ) async {
    remote.series = [
      series('Late', latestOpen: late, open: 1),
      series('Two open', latestOpen: late, open: 2, nextInDays: 6),
    ];
    await pump(tester);
    expect(groups(tester)['NEEDS ATTENTION'], ['Late', 'Two open']);

    // Offline: the server's list still says that both are open.
    for (final name in ['Late', 'Two open']) {
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: 'payment of $name',
          userId: _user,
          date: late,
          amountCents: 1000,
          currency: 'USD',
          category: 'bills',
          type: 'expense',
          createdAt: now,
          parentRecurringId: name,
          scheduledOccurrenceDate: late,
        ),
        clientMutationId: 'confirm $name',
        operation: 'confirm_recurring_occurrence',
        payload: const {},
      );
    }
    container.read(recurringReadRefreshSignalProvider.notifier).state += 1;
    await tester.pumpAndSettle();
    expect(groups(tester), {
      'NEEDS ATTENTION': ['Two open'],
      'DUE IN 7 DAYS': ['Late'],
    });
  });

  testWidgets('a push about several payments shows every kind of series', (
    tester,
  ) async {
    remote.series = [
      series('Rent', latestOpen: late, open: 1),
      series('Salary', type: 'income'),
    ];
    await pump(tester);
    final income = find.descendant(
      of: find.byType(MonekoPillTabs),
      matching: find.text('Income'),
    );
    await tester.ensureVisible(income);
    await tester.tap(income);
    await tester.pumpAndSettle();
    expect(find.text('Rent'), findsNothing);

    container.read(recurringPageCommandProvider.notifier).state =
        const RecurringPageCommand(recurringId: null, requestId: 1);
    await tester.pumpAndSettle();
    expect(find.text('Rent'), findsOneWidget);
    expect(container.read(selectedRecurringTabProvider), 0);
    expect(container.read(recurringPageCommandProvider), isNull);
  });

  group('Income on Home shows the income series', () {
    const showIncome = RecurringPageCommand(
      recurringId: null,
      classification: RecurringClassification.income,
    );
    void expectIncome(WidgetTester tester) {
      expect(
        tester
            .widget<MonekoPillTabs>(find.byType(MonekoPillTabs))
            .selectedIndex,
        RecurringClassification.income.index,
      );
      expect(container.read(recurringPageCommandProvider), isNull);
      final shown = tester
          .widgetList<RecurringTransactionCard>(
            find.byType(RecurringTransactionCard),
          )
          .map((card) => card.transaction.type)
          .toSet();
      expect(shown, {'income'});
    }

    testWidgets('on the first visit of the page', (tester) async {
      remote.series = [series('Rent'), series('Salary', type: 'income')];
      await pumpOnly(tester, command: showIncome);
      await tester.pumpAndSettle();
      expectIncome(tester);
      expect(find.text('Salary'), findsOneWidget);
    });

    testWidgets('again after another list was chosen', (tester) async {
      remote.series = [series('Rent'), series('Salary', type: 'income')];
      await pump(tester);
      expect(find.text('Rent'), findsOneWidget);
      for (var visit = 0; visit < 2; visit++) {
        container.read(recurringPageCommandProvider.notifier).state =
            showIncome;
        await tester.pumpAndSettle();
        expectIncome(tester);

        final all = find.descendant(
          of: find.byType(MonekoPillTabs),
          matching: find.text('All'),
        );
        await tester.ensureVisible(all);
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(find.text('Rent'), findsOneWidget);
      }
    });

    testWidgets('to a guest in the preview', (tester) async {
      await pumpOnly(tester, command: showIncome, isGuestPreview: true);
      await tester.pumpAndSettle();
      expectIncome(tester);
    });
  });

  group('the list a push about several payments opens', () {
    const push = RecurringPushVisit(
      householdId: null,
      currencies: ['EUR', 'JPY', 'USD'],
    );

    testWidgets('has all of them, whatever their currency', (tester) async {
      remote.series = [
        series('Late in USD', latestOpen: late, open: 1, nextInDays: 28),
        series('Settled in USD', nextInDays: 3),
        series('Late in EUR', latestOpen: late, open: 1, currency: 'EUR'),
        series('Settled in EUR', nextInDays: 3, currency: 'EUR'),
        series(
          'Late in JPY',
          latestOpen: late,
          open: 1,
          type: 'income',
          currency: 'JPY',
          nextInDays: 12,
        ),
      ];
      await pump(tester);
      const selectedOnly = {
        'NEEDS ATTENTION': ['Late in USD'],
        'DUE IN 7 DAYS': ['Settled in USD'],
      };
      expect(groups(tester), selectedOnly);
      List<String> totals() => [
        for (final text in tester.widgetList<Text>(find.byType(Text)))
          if (text.data case final value? when value.contains('active')) value,
      ];
      final selectedTotals = totals();
      expect(selectedTotals, isNotEmpty);

      container.read(recurringPushVisitProvider.notifier).state = push;
      await tester.pumpAndSettle();
      expect(groups(tester), {
        'NEEDS ATTENTION': ['Late in EUR', 'Late in JPY', 'Late in USD'],
        'DUE IN 7 DAYS': ['Settled in USD'],
      });
      // They are told apart, and only they are added.
      expect(
        tester
            .widgetList<RecurringTransactionCard>(
              find.byType(RecurringTransactionCard),
            )
            .every((card) => card.showCurrencyFlag),
        isTrue,
      );
      expect(totals(), selectedTotals);
      expect(container.read(homeFilterProvider).normalizedSelectedCurrencies, [
        'USD',
      ]);

      // Another tab ends it, also when the user comes back.
      for (final tab in [0, 1]) {
        container.read(mainShellTabIndexProvider.notifier).state = tab;
        await tester.pumpAndSettle();
        expect(groups(tester), selectedOnly);
      }
    });

    testWidgets('has those far down the list', (tester) async {
      remote.series = [
        // One of each kind, or the page looks for one on the next pages.
        series('Salary', type: 'income'),
        series('Water the plants', isReminder: true),
        for (var index = 0; index < 230; index++)
          series('Settled ${index.toString().padLeft(3, '0')}', nextInDays: 9),
        series('Late once a year', latestOpen: late, open: 1, nextInDays: 363),
      ];
      await pump(tester);
      expect(groups(tester).keys, isNot(contains('NEEDS ATTENTION')));
      container.read(recurringPushVisitProvider.notifier).state = push;
      await tester.pumpAndSettle();
      expect(groups(tester)['NEEDS ATTENTION'], ['Late once a year']);

      // Also while the server does not answer the next time.
      remote.answersAfter['EUR,JPY,USD'] = Completer<void>().future;
      container.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(groups(tester)['NEEDS ATTENTION'], ['Late once a year']);
    });

    testWidgets('loses one as soon as it is confirmed', (tester) async {
      remote.series = [
        series('Late in EUR', latestOpen: late, open: 1, currency: 'EUR'),
        series('Settled in USD', nextInDays: 3),
      ];
      await pump(tester, visit: push);
      expect(groups(tester)['NEEDS ATTENTION'], ['Late in EUR']);
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: 'payment',
          userId: _user,
          date: late,
          amountCents: 1000,
          currency: 'EUR',
          category: 'bills',
          type: 'expense',
          createdAt: now,
          parentRecurringId: 'Late in EUR',
          scheduledOccurrenceDate: late,
        ),
        clientMutationId: 'confirm',
        operation: 'confirm_recurring_occurrence',
        payload: const {},
      );
      container.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      await tester.pumpAndSettle();
      expect(groups(tester), {
        'DUE IN 7 DAYS': ['Settled in USD'],
      });
    });

    testWidgets('keeps one that was edited, not one paid or skipped', (
      tester,
    ) async {
      final settled = series('Settled', nextInDays: 3, currency: 'EUR');
      remote.series = [
        for (final name in ['Edited', 'Skipped', 'Paid'])
          series(
            name,
            latestOpen: inDays(-60),
            open: 1,
            nextInDays: 3,
            currency: 'EUR',
          ),
        settled,
      ];
      await pump(tester, visit: push);
      expect(groups(tester).keys, ['NEEDS ATTENTION']);
      expect(groups(tester).values.single, hasLength(3));

      final edited = shown(tester, 'Edited');
      final skipped = shown(tester, 'Skipped');
      final paid = shown(tester, 'Paid');
      container
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: 'not due',
            transaction: RecurringTransaction.fromJson(settled),
          );
      for (final change in [
        () => container
            .read(recurringTransactionSaveProvider.notifier)
            .updateRecurringExpense(
              userId: _user,
              expenseId: edited.id,
              originalTransaction: edited,
              amount: 12,
              category: edited.category,
              currency: edited.currency,
              startDate: edited.date,
              frequency: 'monthly',
            ),
        () => container
            .read(recurringTransactionsProvider(null).notifier)
            .skipOccurrence(
              _user,
              skipped.id,
              inDays(-60),
              transaction: skipped,
            ),
        () => container
            .read(recurringOccurrenceConfirmationProvider)
            .confirm(
              RecurringOccurrenceConfirmationCommand(
                userId: _user,
                recurringTransaction: paid,
                scheduledOccurrenceDate: inDays(-60),
                paidDate: now,
                amountCents: 1000,
                accountId: null,
              ),
            ),
      ]) {
        unawaited(change());
        await tester.pumpAndSettle();
      }
      // In a later group, as in the normal list.
      expect(groups(tester).keys, isNot(contains('NEEDS ATTENTION')));
      expect(groups(tester).values.single, ['Edited']);
      expect(shown(tester, 'Edited').amount, 12);
      // Sending them runs into its limit.
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('leaves what was changed in either list as it is', (
      tester,
    ) async {
      remote.series = [
        series('Gym', nextInDays: 3),
        series('Trial', nextInDays: 4),
        series('Late in EUR', latestOpen: late, open: 1, currency: 'EUR'),
      ];
      await pump(tester, visit: push);
      final changes = container.read(
        recurringSeriesOptimisticProvider.notifier,
      );
      void delete(String name) => changes.commit(
        changes.remove(
          mutationId: 'delete $name',
          recurringId: name,
          householdId: null,
        ),
      );
      // The server has the changes, and only one list its new answer.
      Future<void> readWithout(String currencies) async {
        remote.answersAfter
          ..clear()
          ..[currencies] = Completer<void>().future;
        container.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        for (var frame = 0; frame < 5; frame++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }

      for (final edited in [
        shown(tester, 'Gym'),
        shown(
          tester,
          'Late in EUR',
        ).copyWith(clearServerLatestActionableOccurrenceDate: true),
        // Its page is not loaded.
        RecurringTransaction.fromJson(series('New', nextInDays: 5)),
      ]) {
        changes.commit(
          changes.upsert(
            mutationId: 'edit ${edited.id}',
            transaction: edited.copyWith(amount: 12),
          ),
        );
      }
      delete('Trial');
      remote.series = [
        for (final item in [remote.series.first, remote.series.last])
          {...item, 'amount_cents': 1200},
      ];
      await readWithout('USD');
      expect(groups(tester), {
        'NEEDS ATTENTION': ['Late in EUR'],
        'DUE IN 7 DAYS': ['Gym', 'New'],
      });
      for (final name in ['Late in EUR', 'Gym', 'New']) {
        expect(shown(tester, name).amount, 12);
      }

      delete('Late in EUR');
      remote.series = [remote.series.first];
      await readWithout('EUR,JPY,USD');
      expect(groups(tester), {
        'DUE IN 7 DAYS': ['Gym', 'New'],
      });
    });

    testWidgets('is not empty before they are known', (tester) async {
      remote.series = [
        series('Late in EUR', latestOpen: late, open: 1, currency: 'EUR'),
      ];
      final answer = Completer<void>();
      remote.answersAfter['EUR,JPY,USD'] = answer.future;
      await pumpOnly(tester, visit: push);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(EmptyRecurringState), findsNothing);
      answer.complete();
      await tester.pumpAndSettle();
      expect(groups(tester), {
        'NEEDS ATTENTION': ['Late in EUR'],
      });
    });

    testWidgets('is the one of its Space, and works without a connection', (
      tester,
    ) async {
      remote.series = [
        series('Late in EUR', latestOpen: late, open: 1, currency: 'EUR'),
        series('Late in USD', latestOpen: late, open: 1, nextInDays: 6),
      ];
      await pump(
        tester,
        visit: const RecurringPushVisit(
          householdId: 'another Space',
          currencies: ['EUR'],
        ),
      );
      expect(groups(tester)['NEEDS ATTENTION'], ['Late in USD']);
      expect(remote.asked.toSet(), {'USD'});

      remote.answersAfter['EUR,JPY,USD'] = Future<void>.error('offline')
        ..ignore();
      container.read(recurringPushVisitProvider.notifier).state = push;
      await tester.pumpAndSettle();
      expect(groups(tester)['NEEDS ATTENTION'], ['Late in USD']);
      // It says that some are missing.
      expect(find.text('Error loading data'), findsOneWidget);

      // With a connection again.
      remote.answersAfter.clear();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(groups(tester)['NEEDS ATTENTION'], ['Late in EUR', 'Late in USD']);
      expect(find.text('Error loading data'), findsNothing);
    });
  });
}
