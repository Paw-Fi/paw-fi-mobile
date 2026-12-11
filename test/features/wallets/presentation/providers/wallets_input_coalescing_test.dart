import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';

class _HeldFeed extends EmptyTransactionsFeedService {
  final gates = <Completer<List<ExpenseEntry>>>[];

  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) {
    final gate = Completer<List<ExpenseEntry>>();
    gates.add(gate);
    return gate.future;
  }
}

class _WalletsDataService extends Mock implements WalletsDataService {}

void main() {
  late MonekoDatabase database;
  late ProviderContainer container;
  late _HeldFeed feed;
  late WalletsScopeQuery scope;

  setUp(() async {
    database = MonekoDatabase.inMemory();
    feed = _HeldFeed();
    final now = effectiveNow(preferredTimezone: 'UTC');
    scope = WalletsScopeQuery(
      userId: 'user-1',
      householdId: null,
      selectedCurrency: 'USD',
      currentMonthStart: DateTime(now.year, now.month, 1),
    );
    container = ProviderContainer(overrides: [
      appPreferredTimezoneProvider.overrideWith((ref) => 'UTC'),
      walletAuthHeadersProvider.overrideWith((ref) => null),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      localDatabaseProvider.overrideWith((ref) async => database),
      transactionsFeedServiceProvider.overrideWithValue(feed),
      currencyRateTableProvider
          .overrideWith((ref) async => const CurrencyRateTable(
                baseCurrency: 'USD',
                rates: {'USD': 1},
              )),
      householdScopeProvider.overrideWithValue(const HouseholdScope(
        viewMode: ViewMode.personal,
        selected: SelectedHouseholdState(),
        portfolioHouseholdIds: <String>{},
      )),
    ]);
    container.read(walletsListSessionCacheProvider.notifier).state = {
      walletsListCacheKey(
        userId: scope.userId,
        householdId: scope.householdId,
        selectedCurrency: scope.selectedCurrency,
        selectedCurrencies: scope.normalizedSelectedCurrencies,
        currentMonthStart: scope.currentMonthStart,
      ): const <WalletEntity>[],
    };
    await container.read(localDatabaseProvider.future);
    await pumpEventQueue();
  });

  tearDown(() async {
    for (final gate in feed.gates) {
      if (!gate.isCompleted) gate.complete(const []);
    }
    await pumpEventQueue();
    container.dispose();
    await database.close();
  });

  test('a one-shot monthly wallet snapshot stays alive until it settles',
      () async {
    final service = _WalletsDataService();
    final held = Completer<WalletsMonthSnapshot>();
    final query =
        WalletsMonthQuery(scope: scope, monthStart: scope.currentMonthStart);
    when(() => service.fetchMonthSnapshot(query))
        .thenAnswer((_) => held.future);
    final reportContainer = ProviderContainer(overrides: [
      walletAuthHeadersProvider
          .overrideWithValue(const {'Authorization': 'test'}),
      walletsDataServiceProvider.overrideWithValue(service),
    ]);
    addTearDown(reportContainer.dispose);
    final provider = walletsMonthSnapshotProvider(query);
    final future = reportContainer.read(provider.future);
    final snapshot = WalletsMonthSnapshot(
      monthStart: scope.currentMonthStart,
      monthEndExclusive: DateTime(
          scope.currentMonthStart.year, scope.currentMonthStart.month + 1),
      incomeTotalCents: 500,
      spentTotalCents: 100,
      netWorthCents: 400,
      walletBalances: const {'wallet': 400},
    );
    final result = expectLater(future, completion(same(snapshot)));

    await reportContainer.pump();
    expect(reportContainer.exists(provider), isTrue);
    held.complete(snapshot);
    await result;
    await reportContainer.pump();
    expect(reportContainer.exists(provider), isFalse);
  });

  test('concurrent history and current snapshot share exact legacy inputs',
      () async {
    final loader = container.read(walletsLegacyDataLoaderProvider);
    final history = loader.fetchHistory(scope);
    final snapshot = loader.fetchMonthSnapshot(WalletsMonthQuery(
      scope: scope,
      monthStart: scope.currentMonthStart,
    ));
    await pumpEventQueue();
    expect(feed.gates.length, 1);
    feed.gates.single.complete(const []);
    await Future.wait([history, snapshot]);
    final subsequent = loader.fetchHistory(scope);
    await pumpEventQueue();
    expect(feed.gates.length, 2);
    feed.gates.last.complete(const []);
    await subsequent;
  });

  test('a historical snapshot shares the ledger read and keeps its own dates',
      () async {
    final loader = container.read(walletsLegacyDataLoaderProvider);
    final previousMonth = DateTime(
        scope.currentMonthStart.year, scope.currentMonthStart.month - 1, 1);
    ExpenseEntry spend(String id, DateTime date, int cents) => ExpenseEntry(
          id: id,
          userId: scope.userId,
          amountCents: cents,
          currency: 'USD',
          category: 'food',
          type: 'expense',
          date: date,
          createdAt: date,
        );
    final current = loader.fetchMonthSnapshot(WalletsMonthQuery(
      scope: scope,
      monthStart: scope.currentMonthStart,
    ));
    final historical = loader.fetchMonthSnapshot(WalletsMonthQuery(
      scope: scope,
      monthStart: previousMonth,
    ));
    await pumpEventQueue();
    // One undated ledger read serves both; each counts up to its own end.
    expect(feed.gates.length, 1);
    feed.gates.single.complete([
      spend('this-month', scope.currentMonthStart, 700),
      spend('last-month', previousMonth, 300),
    ]);
    final snapshots = await Future.wait([current, historical]);
    expect(snapshots[0].spentTotalCents, 700);
    expect(snapshots[1].spentTotalCents, 300);
  });

  test('a committed transaction revision cannot join older wallet inputs',
      () async {
    final loader = container.read(walletsLegacyDataLoaderProvider);
    final older = loader.fetchHistory(scope);
    await pumpEventQueue();
    expect(feed.gates.length, 1);
    final revision = database.transactionRevision;
    await database.upsertTransactions([
      ExpenseEntry(
        id: 'new',
        userId: scope.userId,
        amountCents: 5000,
        currency: 'USD',
        category: 'food',
        type: 'expense',
        date: scope.currentMonthStart,
        createdAt: scope.currentMonthStart,
      )
    ]);
    expect(database.transactionRevision, greaterThan(revision));
    final newer = loader.fetchHistory(scope);
    await pumpEventQueue();
    expect(feed.gates.length, 2);
    feed.gates.last.complete(const []);
    await newer;
    feed.gates.first.complete(const []);
    await older;
  });
}
