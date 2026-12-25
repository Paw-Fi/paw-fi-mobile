import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/pages/category_details_page.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'test@example.com');
}

ExpenseEntry _row(String merchant, int cents, int day, {int multiplier = 1}) {
  final date = DateTime(2025, 1, day);
  return ExpenseEntry(
    id: 'row-$merchant-$day',
    userId: 'user_1',
    date: date,
    amountCents: cents,
    currency: 'USD',
    type: 'expense',
    category: 'groceries',
    merchant: merchant,
    createdAt: date,
    analyticsSpendingMultiplier: multiplier,
  );
}

/// The list gets the first page; the other rows come with the second one.
class _TwoPageFeedService extends EmptyTransactionsFeedService {
  const _TwoPageFeedService(this.first, this.second);

  final List<ExpenseEntry> first;
  final List<ExpenseEntry> second;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    if (cursor != null) {
      return TransactionsFeedPageResult(
        items: second,
        hasMore: false,
        nextCursor: null,
      );
    }
    return TransactionsFeedPageResult(
      items: first,
      hasMore: second.isNotEmpty,
      nextCursor: second.isEmpty
          ? null
          : TransactionsFeedCursor(
              date: first.last.date,
              createdAt: first.last.createdAt,
              id: first.last.id,
            ),
    );
  }
}

void main() {
  Future<void> openPage(
    WidgetTester tester,
    TransactionsFeedService service,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_MockAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          localDatabaseProvider.overrideWith((ref) async => database),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
          transactionsFeedServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CategoryDetailsPage(
            categoryKey: 'groceries',
            initialDateFilter: DateRangeFilter.allTime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The summary's top merchant, then the ranking: these names have a tooltip,
  /// those of the list do not.
  List<String?> merchants(WidgetTester tester) => [
    for (final tooltip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
      if (tooltip.child is Text) tooltip.message,
  ];

  testWidgets('top merchants count the rows the list has not loaded yet', (
    tester,
  ) async {
    await openPage(
      tester,
      _TwoPageFeedService(
        [_row('Lidl', 1000, 20)],
        [_row('ร้านผัก', 9000, 10), _row('Lidl', 500, 9)],
      ),
    );

    expect(merchants(tester), ['ร้านผัก', 'ร้านผัก', 'Lidl']);
    expect(find.text(r'$90'), findsOneWidget);
    expect(find.text(r'$15'), findsOneWidget);
  });

  testWidgets('a refund lowers what was spent at its merchant', (tester) async {
    await openPage(
      tester,
      _TwoPageFeedService([
        _row('Lidl', 5000, 20),
        _row('Lidl', 4000, 19, multiplier: -1),
        _row('Aldi', 3000, 18),
        _row('Globus', 2500, 17, multiplier: -1),
      ], const []),
    );

    expect(merchants(tester), ['Aldi', 'Aldi', 'Lidl']);
    expect(find.text(r'$30'), findsOneWidget);
    expect(find.text(r'$10'), findsOneWidget);
  });
}
