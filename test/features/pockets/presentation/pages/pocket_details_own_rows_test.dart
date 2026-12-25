import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/pages/pocket_details_page.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'actor', email: '');
}

class _QuietAnalytics extends AnalyticsNotifier {
  _QuietAnalytics(super.ref);

  @override
  void refresh(String userId) {}
}

class _NoWallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => [];
}

class _LoadedPockets extends PocketsNotifier {
  _LoadedPockets(super.ref, super.params, PocketsState loaded) {
    state = loaded;
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}
}

/// The month's transactions, filtered as the server does: no category means
/// every category.
class _MonthFeed extends TransactionsFeedService {
  _MonthFeed(this.rows);

  final List<ExpenseEntry> rows;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    final categories = query.selectedCategories;
    return TransactionsFeedPageResult(
      items: [
        for (final row in rows)
          if (categories == null ||
              categories.isEmpty ||
              categories.contains(row.category))
            row,
      ],
      hasMore: false,
      nextCursor: null,
    );
  }

  @override
  Future<TransactionsFeedSummary> fetchSummary(TransactionsFeedQuery query) =>
      const EmptyTransactionsFeedService().fetchSummary(query);
}

void main() {
  final month = DateTime(2026, 12);
  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: month,
    currency: 'EUR',
    selectedCurrencies: const ['EUR'],
  );

  ExpenseEntry expense(String id, String merchant, String category, int day) =>
      ExpenseEntry(
        id: id,
        userId: 'actor',
        amountCents: 1200,
        currency: 'EUR',
        category: category,
        merchant: merchant,
        rawText: merchant,
        date: DateTime(2026, 12, day),
        createdAt: DateTime(2026, 12, day, 10),
        type: 'expense',
      );
  final own = expense('own', 'セブンイレブン', 'groceries', 3);
  final elsewhere = expense('moved', 'Rewe', 'groceries', 4);
  final other = expense('other', 'Кофейня', 'coffee', 5);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });

  Future<void> openPocket(
    WidgetTester tester, {
    required List<String> categories,
    required List<ExpenseEntry> ownRows,
  }) async {
    final pocket = PocketEnvelope(
      id: 'food',
      name: 'food',
      budgetAmountCents: 40000,
      spent: 12.0 * ownRows.length,
      currency: 'EUR',
      lastUpdated: month,
    );
    final prefs = await SharedPreferences.getInstance();
    final database = MonekoDatabase.inMemory();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        networkReachabilityProvider.overrideWith((ref) => const Stream.empty()),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        analyticsProvider.overrideWith(_QuietAnalytics.new),
        scopedWalletsProvider.overrideWith(_NoWallets.new),
        transactionsFeedServiceProvider.overrideWithValue(
          _MonthFeed([own, elsewhere, other]),
        ),
        pocketsProvider(scope).overrideWith(
          (ref) => _LoadedPockets(
            ref,
            scope,
            PocketsState.initial().copyWith(
              isLoading: false,
              currency: 'EUR',
              periodMonth: month,
              budgetId: 'budget',
              serverRevision: 1,
              totalBudget: 400,
              savedTotalBudget: 400,
              saved: [pocket],
              editing: [pocket],
              envelopeCategories: {'food': categories},
              savedEnvelopeCategories: {'food': categories},
            ),
          ),
        ),
        // What the Pocket itself counts.
        pocketDetailsProvider.overrideWith(
          (ref, query) => PocketDetailsData(
            transactions: [for (final row in ownRows) row.toJson()],
            aggregateTransactions: [for (final row in ownRows) row.toJson()],
            linkedCategories: categories,
            categorySpending: [],
            dailySpending: [],
            totalSpentLastMonth: 0,
            projectedSpend: 0,
            dailyAverage: 0,
            rolloverHistory: [],
            rolloverBreakdown: null,
          ),
        ),
      ],
    );
    addTearDown(database.close);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PocketDetailsPage(pocketId: 'food', scopeParams: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists an own row and not one that is in another Pocket', (
    tester,
  ) async {
    await openPocket(tester, categories: ['groceries'], ownRows: [own]);

    expect(find.text('セブンイレブン'), findsOneWidget);
    expect(find.text('Rewe'), findsNothing);
  });

  testWidgets('without categories it does not list the whole month', (
    tester,
  ) async {
    await openPocket(tester, categories: [], ownRows: []);

    for (final merchant in ['セブンイレブン', 'Rewe', 'Кофейня']) {
      expect(find.text(merchant), findsNothing);
    }
  });
}
