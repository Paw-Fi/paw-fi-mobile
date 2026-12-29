import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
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

class _Remote implements RecurringReadRemoteDataSource {
  List<Map<String, dynamic>> series = [];

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async => {
    'success': true,
    'data': {'items': series, 'has_more': false},
  };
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
    bool isActive = true,
  }) => {
    'id': name,
    'user_id': _user,
    'date': formatDateOnlyYmd(inDays(-60)),
    'amount_cents': 1000,
    'currency': 'USD',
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
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await signInForTest(_user);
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
      ],
    );
    addTearDown(container.dispose);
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
}
