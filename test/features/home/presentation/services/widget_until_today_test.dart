import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/services/home_widget_snapshot.dart';
import 'package:moneko/core/services/widget_service.dart';
import 'package:moneko/core/sync/ios_siri_transaction_defaults_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/services/widget_sync_manager.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';

class _User extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'zoe@example.test');
}

class _Ready extends AppInitializationV2 {
  @override
  AppInitializationState build() => AppInitializationState(
    state: AppInitState.initialized,
    data: InitData(user: null, timestamp: DateTime(2026, 12, 1)),
  );
}

class _NoSpaces extends StateNotifier<AsyncValue<List<Household>>>
    implements UserHouseholdsNotifier {
  _NoSpaces() : super(const AsyncData([]));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Month extends StateNotifier<PocketsState> implements PocketsNotifier {
  _Month(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ExpenseEntry _row(
  String id,
  DateTime date,
  int cents,
  String category, {
  String currency = 'EUR',
  bool refund = false,
}) => ExpenseEntry.fromJson({
  'id': id,
  'user_id': 'user-1',
  'date': date.toIso8601String().substring(0, 10),
  'created_at': '2026-04-18T09:00:00Z',
  'amount_cents': cents,
  'currency': currency,
  'category': category,
  'type': refund ? 'income' : 'expense',
  if (refund) 'analytics_spending_multiplier': -1,
  if (refund) 'analytics_counts_toward_income': false,
  if (refund) 'analytics_is_final': true,
});

PocketEnvelope _pocket(
  String id,
  double spent, {
  String currency = 'EUR',
  String? tracking,
}) => PocketEnvelope(
  id: id,
  name: id,
  budgetAmountCents: 50000,
  spent: spent,
  currency: currency,
  currencyTracking: tracking,
  rolloverGroupId: 'stable-$id',
  lastUpdated: DateTime(2026),
);

PocketsState _month(DateTime start, double total, List<PocketEnvelope> saved) =>
    PocketsState.initial().copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: start,
      nativeBudgetByCurrency: {'EUR': 100000},
      totalBudget: 1000,
      savedTotalBudget: 1000,
      aggregateTotalSpent: total,
      saved: saved,
      editing: saved,
      envelopeCategories: {
        'food': ['groceries'],
        'fun': ['shopping'],
        'travel': ['travel'],
      },
    );

void main() {
  final day = DateTime(2026, 4, 21);

  test('a Pocket leaves out what it counts from later days', () {
    final pockets = [
      _pocket('food', 450),
      _pocket('fun', 60),
      _pocket('travel', 100, tracking: 'all'),
    ];
    final state = _month(DateTime(2026, 4, 17), 610, pockets).copyWith(
      assignments: const [
        // Taken out of Food and put in Fun by hand.
        PocketAssignment(
          expenseId: 'moved',
          pocketId: 'stable-food',
          state: PocketAssignmentState.exclude,
        ),
        PocketAssignment(
          expenseId: 'moved',
          pocketId: 'stable-fun',
          state: PocketAssignmentState.include,
        ),
      ],
    );
    Map<String?, double> spent(HomeWidgetSnapshot snapshot) => {
      for (final pocket in snapshot.pockets) pocket.id: pocket.spent,
    };
    final snapshot = buildHomeWidgetSnapshot(
      userId: 'user-1',
      state: state,
      spentUntilToday: 215,
      laterEntries: [
        _row('later', day, 30000, 'groceries'),
        _row('moved', day, 2000, 'groceries'),
        _row('refund', day, 1500, 'shopping', refund: true),
        _row('dollars', day, 5000, 'travel', currency: 'USD'),
        // Food only counts euros.
        _row('foreign', day, 9900, 'groceries', currency: 'USD'),
      ],
      rates: const {'USD': 1, 'EUR': 0.5},
    )!;
    expect(snapshot.totalSpent, 215);
    expect(spent(snapshot), {'food': 150, 'fun': 55, 'travel': 75});
    expect(snapshot.pockets.first.budget, 500);

    // Nothing later: the month's own figures, to the cent.
    final whole = buildHomeWidgetSnapshot(userId: 'user-1', state: state)!;
    expect(whole.totalSpent, 610);
    expect(spent(whole), {'food': 450, 'fun': 60, 'travel': 100});
  });

  testWidgets('the phone widget stops at today, also before the entries load', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    WidgetService.resetWrites();
    final storage = <String, Object?>{};
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('home_widget');
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (call.method == 'getWidgetData') return storage[args['id']];
      if (call.method == 'saveWidgetData') {
        storage[args['id'] as String] = args['data'];
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    // The financial month starts today or shortly before, so tomorrow is
    // always in it.
    final now = DateTime.now().toUtc();
    final today = DateTime(now.year, now.month, now.day);
    DateTime inDays(int days) =>
        DateTime(today.year, today.month, today.day + days);
    final entries = StateProvider<List<ExpenseEntry>?>((ref) => null);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_User.new),
        appInitializationV2Provider.overrideWith(_Ready.new),
        iosSiriTransactionDefaultsSyncProvider.overrideWithValue(null),
        userHouseholdsProvider('user-1').overrideWith((_) => _NoSpaces()),
        walletAuthHeadersProvider.overrideWithValue(null),
        financialMonthStartDayStateProvider.overrideWithValue(
          AsyncData(today.day > 28 ? 28 : today.day),
        ),
        selectedHomeCurrencyCodeProvider.overrideWithValue('EUR'),
        currencyRateTableProvider.overrideWith(
          (ref) async =>
              const CurrencyRateTable(baseCurrency: 'EUR', rates: {'EUR': 1}),
        ),
        appPreferredTimezoneProvider.overrideWithValue('UTC'),
        pocketsProvider.overrideWith(
          (_, params) =>
              _Month(_month(params.periodMonth!, 400, [_pocket('food', 400)])),
        ),
        includeUpcomingRecurringInPocketsProvider.overrideWith((ref) => false),
        dashboardCalendarTransactionsProvider.overrideWith((ref, query) async {
          final rows = ref.watch(entries);
          return rows ?? await Completer<List<ExpenseEntry>>().future;
        }),
        dashboardLocalOverlayTransactionsProvider.overrideWith((ref, q) => []),
        recurringOccurrenceProjectionResolutionProvider.overrideWith(
          (ref, q) => const RecurringOccurrenceProjectionResolution(),
        ),
        localTransactionRevisionProvider.overrideWith((_) => Stream.value(0)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WidgetSyncManager()),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    // The month's 400 could still drop, so nothing is published yet.
    await settle();
    expect(storage['widget_snapshot_personal_EUR'], isNull);

    container.read(entries.notifier).state = [
      _row('today', today, 10000, 'groceries'),
      _row('tomorrow', inDays(1), 30000, 'groceries'),
    ];
    await settle();
    final saved =
        jsonDecode(storage['widget_snapshot_personal_EUR']! as String)
            as Map<String, dynamic>;
    expect(saved['totalSpent'], contains('100'));
    expect(saved['remainingBudget'], contains('900'));
    expect(saved['progress'], .1);
    expect((saved['pockets'] as List).single['spent'], 100);
    expect((saved['topCategories'] as List).single['spent'], 100);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
