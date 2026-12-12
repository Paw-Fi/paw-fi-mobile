import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Projected recurring amounts in a legacy Pocket follow one rule: the server's
// `projected_recurring_expenses` count by category when the recurring setting
// is on, whether or not the month already has actual rows.

class _TestAuth extends Auth {
  _TestAuth(this.uid);
  final String uid;
  @override
  AppUser build() => AppUser(uid: uid, email: '$uid@example.com');
}

class _IdleAnalytics extends AnalyticsNotifier {
  _IdleAnalytics(super.ref);
  @override
  void refresh(String userId) {}
}

class _FeedService extends TransactionsFeedService {
  _FeedService(this.items);
  final List<ExpenseEntry> items;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async => TransactionsFeedPageResult(
    items: items,
    hasMore: false,
    nextCursor: null,
  );

  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) async {
    final categories = query.selectedCategories;
    if (categories == null) return items;
    return items.where((item) => categories.contains(item.category)).toList();
  }

  @override
  Future<TransactionsFeedSummary> fetchSummary(
    TransactionsFeedQuery query,
  ) async => const TransactionsFeedSummary.empty();
}

const _rentProjection = <String, dynamic>{
  'id': 'recurring_rent-series_20261015',
  'recurring_id': 'rent-series',
  'date': '2026-10-15',
  'amount_cents': 30000,
  'currency': 'EUR',
  'category': 'bills',
  'type': 'expense',
  'is_recurring': false,
};

/// The server month read: a legacy Bills Pocket (EUR 500) and, when the
/// setting is on, the rent forecast that the server already counts in
/// `spent_by_envelope` and `total_spend_cents`.
Map<String, dynamic> _payload({
  required bool includeProjected,
  List<Map<String, dynamic>> actualRows = const [],
}) {
  final projected = includeProjected ? [_rentProjection] : const [];
  int sumCategory(String category) => [...actualRows, ...projected]
      .where((row) => row['category'] == category)
      .fold<int>(0, (sum, row) => sum + (row['amount_cents'] as int));
  final total = [
    ...actualRows,
    ...projected,
  ].fold<int>(0, (sum, row) => sum + (row['amount_cents'] as int));
  final billsSpent = sumCategory('bills');
  final unassigned = [
    for (final row in actualRows)
      if (row['category'] != 'bills') row,
  ];
  return {
    'selected_currency': 'EUR',
    'budget': {
      'id': 'budget-oct',
      'currency': 'EUR',
      'total_budget_cents': 50000,
    },
    'envelopes': [
      {
        'id': 'env-bills',
        'name': 'Bills',
        'currency': 'EUR',
        'budget_amount_cents': 50000,
        'rollover_group_id': 'pocket-bills',
        'available_budget_cents': 50000,
        'spent_cents': billsSpent,
        'remaining_cents': 50000 - billsSpent,
        'calculation_mode': 'legacy',
        'currency_tracking': 'base',
      },
    ],
    'allocations': [
      {'envelope_id': 'env-bills', 'amount_cents': 50000},
    ],
    'category_links': [
      {'envelope_id': 'env-bills', 'category': 'bills'},
    ],
    'spent_by_envelope': [
      {'envelope_id': 'env-bills', 'spent_cents': billsSpent},
    ],
    'total_spend_cents': total,
    'actual_expenses': actualRows,
    'projected_recurring_expenses': projected,
    'uncategorized_totals': [
      for (final row in unassigned)
        {'category': row['category'], 'amount_cents': row['amount_cents']},
    ],
    'uncategorized_expenses': [
      for (final row in unassigned)
        {
          'category': row['category'],
          'expenses': [row],
        },
    ],
    'server_revision': 1,
  };
}

/// A USD read of the same month: a legacy Software Pocket (USD 100) and a
/// USD 20 subscription forecast.
Map<String, dynamic> _usdPayload() => {
  'selected_currency': 'USD',
  'budget': {
    'id': 'budget-oct-usd',
    'currency': 'USD',
    'total_budget_cents': 10000,
  },
  'envelopes': [
    {
      'id': 'env-software',
      'name': 'Software',
      'currency': 'USD',
      'budget_amount_cents': 10000,
      'rollover_group_id': 'pocket-software',
      'available_budget_cents': 10000,
      'spent_cents': 2000,
      'remaining_cents': 8000,
      'calculation_mode': 'legacy',
      'currency_tracking': 'base',
    },
  ],
  'allocations': [
    {'envelope_id': 'env-software', 'amount_cents': 10000},
  ],
  'category_links': [
    {'envelope_id': 'env-software', 'category': 'software'},
  ],
  'spent_by_envelope': [
    {'envelope_id': 'env-software', 'spent_cents': 2000},
  ],
  'total_spend_cents': 2000,
  'actual_expenses': const [],
  'projected_recurring_expenses': [
    {
      'id': 'recurring_saas-series_20261005',
      'recurring_id': 'saas-series',
      'date': '2026-10-05',
      'amount_cents': 2000,
      'currency': 'USD',
      'category': 'software',
      'type': 'expense',
      'is_recurring': false,
    },
  ],
  'uncategorized_totals': const [],
  'uncategorized_expenses': const [],
  'server_revision': 1,
};

ExpenseEntry _expense(
  String id, {
  required String category,
  required int amountCents,
  DateTime? date,
  String? parentRecurringId,
  DateTime? scheduledOccurrenceDate,
}) => ExpenseEntry(
  id: id,
  userId: 'actor',
  date: date ?? DateTime(2026, 10, 3),
  amountCents: amountCents,
  currency: 'EUR',
  category: category,
  type: 'expense',
  parentRecurringId: parentRecurringId,
  scheduledOccurrenceDate: scheduledOccurrenceDate,
  createdAt: DateTime.utc(2026, 10, 3, 8),
);

Map<String, dynamic> _row(ExpenseEntry expense) => {
  'id': expense.id,
  'date': '2026-10-03',
  'amount_cents': expense.amountCents,
  'currency': 'EUR',
  'category': expense.category,
  'type': 'expense',
  'is_recurring': false,
};

void main() {
  var nextPayloads = <String, Map<String, dynamic>>{};
  final includeFlags = <bool>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        const headers = {'content-type': 'application/json'};
        if (!request.url.path.contains('get_pockets_month')) {
          return http.Response('[]', 200, headers: headers, request: request);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        includeFlags.add(body['p_include_projected_recurring'] as bool);
        return http.Response(
          jsonEncode(nextPayloads[body['p_currency']] ?? nextPayloads['EUR']),
          200,
          headers: headers,
          request: request,
        );
      }),
    );
  });

  PocketsState load({
    required String actor,
    required List<ExpenseEntry> feed,
    required Map<String, dynamic> payload,
    Map<String, dynamic>? usdPayload,
    bool includeUpcomingRecurring = true,
    String? detailsPocketId,
    void Function(PocketDetailsData? details)? onDetails,
  }) {
    late PocketsState loaded;
    fakeAsync((async) {
      nextPayloads = {
        'EUR': payload,
        if (usdPayload != null) 'USD': usdPayload,
      };
      includeFlags.clear();
      final database = MonekoDatabase.inMemory();
      final params = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 10),
        currency: 'EUR',
        selectedCurrencies: usdPayload == null ? null : const ['EUR', 'USD'],
        includeUpcomingRecurring: includeUpcomingRecurring,
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _TestAuth(actor)),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
          transactionsFeedServiceProvider.overrideWith(
            (ref) => _FeedService(feed),
          ),
          // 1 USD = 0.5 EUR.
          currencyRateTableProvider.overrideWith(
            (ref) async => const CurrencyRateTable(
              baseCurrency: 'USD',
              rates: {'USD': 1, 'EUR': .5},
              isStale: false,
            ),
          ),
        ],
      );
      container.listen(pocketsProvider(params), (_, _) {});
      async.elapse(const Duration(seconds: 2));
      loaded = container.read(pocketsProvider(params));
      if (detailsPocketId != null) {
        final details = pocketDetailsProvider(
          PocketTransactionsParams(
            pocketId: detailsPocketId,
            scopeParams: params,
          ),
        );
        container.listen(details, (_, _) {});
        async.elapse(const Duration(seconds: 2));
        onDetails?.call(container.read(details).valueOrNull);
      }
      container.dispose();
      database.close();
      async.flushMicrotasks();
    });
    return loaded;
  }

  double billsSpent(PocketsState state) =>
      state.saved.singleWhere((pocket) => pocket.id == 'env-bills').spent;

  test('an empty month counts the server forecast in the Pocket', () {
    final state = load(
      actor: 'empty-month-actor',
      feed: const [],
      payload: _payload(includeProjected: true),
    );

    expect(state.isLoading, isFalse);
    expect(billsSpent(state), 300);
    expect(state.totalSpent, 300);
  });

  test('an unrelated transaction does not remove the forecast', () {
    final breakfast = _expense(
      'breakfast',
      category: 'food',
      amountCents: 1200,
    );
    final state = load(
      actor: 'one-transaction-actor',
      feed: [breakfast],
      payload: _payload(includeProjected: true, actualRows: [_row(breakfast)]),
    );

    expect(state.isLoading, isFalse);
    final bills = state.saved.singleWhere((pocket) => pocket.id == 'env-bills');
    expect(bills.spent, 300);
    expect(bills.remainingCents, 20000);
    expect(state.totalSpent, 312);
    expect(state.unallocatedSpend, closeTo(12, 0.001));
  });

  test('the setting off leaves forecasts out with or without transactions', () {
    final breakfast = _expense(
      'breakfast',
      category: 'food',
      amountCents: 1200,
    );
    final empty = load(
      actor: 'setting-off-empty-actor',
      feed: const [],
      payload: _payload(includeProjected: false),
      includeUpcomingRecurring: false,
    );
    expect(includeFlags, everyElement(isFalse));
    final withTransaction = load(
      actor: 'setting-off-transaction-actor',
      feed: [breakfast],
      payload: _payload(includeProjected: false, actualRows: [_row(breakfast)]),
      includeUpcomingRecurring: false,
    );

    expect(billsSpent(empty), 0);
    expect(billsSpent(withTransaction), 0);
    expect(withTransaction.totalSpent, 12);
  });

  test('several currencies: cards stay native, the header converts', () {
    final breakfast = _expense(
      'breakfast',
      category: 'food',
      amountCents: 1200,
    );
    final state = load(
      actor: 'multi-currency-actor',
      feed: [breakfast],
      payload: _payload(includeProjected: true, actualRows: [_row(breakfast)]),
      usdPayload: _usdPayload(),
    );

    expect(state.isLoading, isFalse);
    final software = state.saved.singleWhere(
      (pocket) => pocket.id == 'env-software',
    );
    expect(billsSpent(state), 300);
    expect(software.spent, 20);
    expect(software.currency, 'USD');
    expect(state.aggregateSpentByEnvelopeId['env-software'], 10);
    // EUR 12 + EUR 300 + USD 20 (EUR 10).
    expect(state.totalSpent, 322);
  });

  test('Pocket Details lists the forecast its card counts', () {
    final groceries = _expense(
      'groceries',
      category: 'bills',
      amountCents: 4500,
    );
    final breakfast = _expense(
      'breakfast',
      category: 'food',
      amountCents: 1200,
    );
    PocketDetailsData? details;
    final state = load(
      actor: 'details-actor',
      feed: [groceries, breakfast],
      payload: _payload(
        includeProjected: true,
        actualRows: [_row(groceries), _row(breakfast)],
      ),
      detailsPocketId: 'env-bills',
      onDetails: (value) => details = value,
    );

    expect(billsSpent(state), 345);
    expect(details, isNotNull);
    expect(details!.transactions.map((row) => row['id']), [
      'recurring_rent-series_20261015',
      'groceries',
    ]);
    expect(
      details!.categorySpending.fold<double>(0, (sum, c) => sum + c.amount),
      345,
    );
    // Daily pace and its forecast stay actual-only.
    expect(details!.dailyAverage, closeTo(45 / 31, 0.0001));
  });

  test('a local actual for the forecast occurrence is counted once', () {
    // The rent was confirmed on this device and has not synced: the server
    // still projects the occurrence, the feed already has the actual.
    final rentPaid = _expense(
      'optimistic_rent_paid',
      category: 'bills',
      amountCents: 31000,
      date: DateTime(2026, 10, 16),
      parentRecurringId: 'rent-series',
      scheduledOccurrenceDate: DateTime(2026, 10, 15),
    );
    final state = load(
      actor: 'pending-confirmation-actor',
      feed: [rentPaid],
      payload: _payload(includeProjected: true),
    );

    expect(billsSpent(state), 310);
    expect(state.totalSpent, 310);
  });

  group('rebuildPocketSpendingFromLocalFeed', () {
    PocketsState loadedState() => PocketsState(
      isLoading: false,
      saved: [_bills(spent: 300)],
      editing: [_bills(spent: 300)],
      periodMonth: DateTime(2026, 10),
      previousBudget: 0,
      hasPreviousMonthPockets: false,
      currency: 'EUR',
      totalBudget: 500,
      savedTotalBudget: 500,
      aggregateTotalSpent: 300,
      unallocatedSpend: 0,
      uncategorized: const [],
      uncategorizedExpenses: const {},
      envelopeCategories: const {
        'env-bills': ['bills'],
      },
      projectedRecurringExpenses: const [_rentProjection],
    );

    test('a complete local feed keeps the server forecast', () {
      final rebuilt = rebuildPocketSpendingFromLocalFeed(
        state: loadedState(),
        expenses: [_expense('lunch', category: 'food', amountCents: 800)],
        isComplete: true,
        projectedExpenses: pocketProjectedRecurringExpenses(
          rows: loadedState().projectedRecurringExpenses,
          actualExpenses: [
            _expense('lunch', category: 'food', amountCents: 800),
          ],
        ),
      );

      expect(rebuilt.saved.single.spent, 300);
      expect(rebuilt.totalSpent, 308);
      expect(rebuilt.unallocatedSpend, closeTo(8, 0.001));
    });

    test('the cache keeps the server forecast rows', () {
      final restored = PocketsState.fromCacheJson(loadedState().toCacheJson());
      expect(restored.projectedRecurringExpenses, [_rentProjection]);
      final older = Map<String, dynamic>.of(loadedState().toCacheJson())
        ..remove('projected_recurring_expenses');
      expect(
        PocketsState.fromCacheJson(older).projectedRecurringExpenses,
        isEmpty,
      );
    });
  });

  group('pocketProjectedRecurringExpenses', () {
    test('keeps server rows that no actual row has replaced', () {
      final projected = pocketProjectedRecurringExpenses(
        rows: const [_rentProjection],
        actualExpenses: [_expense('lunch', category: 'food', amountCents: 800)],
      );
      expect(projected.single.id, 'recurring_rent-series_20261015');
      expect(projected.single.spendingEffect, 300);
      expect(projected.single.isRecurring, isFalse);
    });

    test('drops a forecast whose occurrence already has an actual', () {
      final linked = pocketProjectedRecurringExpenses(
        rows: const [_rentProjection],
        actualExpenses: [
          _expense(
            'rent-paid',
            category: 'bills',
            amountCents: 31000,
            date: DateTime(2026, 10, 16),
            parentRecurringId: 'rent-series',
            scheduledOccurrenceDate: DateTime(2026, 10, 15),
          ),
        ],
      );
      final identical = pocketProjectedRecurringExpenses(
        rows: const [_rentProjection],
        actualExpenses: [
          ExpenseEntry.fromJson({..._rentProjection, 'id': 'manual-rent'}),
        ],
      );
      expect(linked, isEmpty);
      expect(identical, isEmpty);
    });

    test('never counts projected income', () {
      final projected = pocketProjectedRecurringExpenses(
        rows: [
          {..._rentProjection, 'type': 'income'},
        ],
        actualExpenses: const [],
      );
      expect(projected, isEmpty);
    });
  });
}

PocketEnvelope _bills({required double spent}) => PocketEnvelope(
  id: 'env-bills',
  name: 'Bills',
  budgetAmountCents: 50000,
  spent: spent,
  currency: 'EUR',
  lastUpdated: DateTime(2026, 10, 1),
);
