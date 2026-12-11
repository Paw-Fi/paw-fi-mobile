import 'dart:convert';

import 'package:fake_async/fake_async.dart';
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
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Each test signs in as its own user, so the process-wide month cache of one
// test cannot answer a read of another.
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

void main() {
  // Month reads the backend received, by requested budget month.
  final monthReads = <String, int>{};
  const rpcLatency = Duration(milliseconds: 50);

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
        final month = body['p_budget_month'] as String;
        monthReads[month] = (monthReads[month] ?? 0) + 1;
        await Future<void>.delayed(rpcLatency);
        return http.Response(
          jsonEncode({
            'selected_currency': 'EUR',
            'budget': {
              'id': 'budget-$month',
              'currency': 'EUR',
              'total_budget_cents': 150000,
            },
            'envelopes': <Object>[],
            'allocations': <Object>[],
            'category_links': <Object>[],
            'total_spend_cents': 0,
            'server_revision': 1,
          }),
          200,
          headers: headers,
          request: request,
        );
      }),
    );
  });

  final october = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: DateTime(2026, 10),
    currency: 'EUR',
  );
  final september = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: DateTime(2026, 9),
    currency: 'EUR',
  );

  test('one burst of change signals reloads each mounted month once', () {
    fakeAsync((async) {
      monthReads.clear();
      final database = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _TestAuth('burst-actor')),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
        ],
      );
      for (final scope in [october, september]) {
        container.listen(pocketsProvider(scope), (_, _) {});
      }
      container.listen(localTransactionRevisionProvider, (_, _) {});

      Map<String, int> reads() => Map.of(monthReads);
      void settle() => async.elapse(const Duration(seconds: 2));
      bool anyLoading() => [
        october,
        september,
      ].any((scope) => container.read(pocketsProvider(scope)).isLoading);

      ExpenseEntry expense(String id) => ExpenseEntry(
        id: id,
        userId: 'burst-actor',
        date: DateTime(2026, 10, 3),
        amountCents: 1200,
        currency: 'EUR',
        category: 'food',
        createdAt: DateTime.utc(2026, 10, 3, 8),
      );

      settle();
      // A month reacts to a local revision once the revision has a value.
      database.upsertTransactions([expense('breakfast')]);
      settle();
      expect(container.read(localTransactionRevisionProvider).value, 1);
      expect(reads(), {'2026-10-01': 1, '2026-09-01': 1});
      expect(anyLoading(), isFalse);
      expect(container.read(pocketsProvider(october)).totalBudget, 1500);

      // One save: two refresh signals in the same turn, then the committed
      // SQLite change reaches its listeners in a later turn.
      container.read(transactionsFeedRefreshSignalProvider.notifier).state++;
      container.read(dashboardRefreshSignalProvider.notifier).state++;
      async.elapse(const Duration(milliseconds: 20));
      database.upsertTransactions([expense('lunch')]);
      async.elapse(const Duration(milliseconds: 20));
      expect(container.read(localTransactionRevisionProvider).value, 2);
      expect(reads(), {'2026-10-01': 1, '2026-09-01': 1});

      // The wait restarts with each signal and ends after the last one.
      async.elapse(
        pocketsSilentReloadDebounce - const Duration(milliseconds: 30),
      );
      expect(reads(), {'2026-10-01': 1, '2026-09-01': 1});
      settle();
      expect(reads(), {'2026-10-01': 2, '2026-09-01': 2});
      expect(anyLoading(), isFalse);

      // A later change is a new burst.
      container.read(pocketsRefreshSignalProvider.notifier).state++;
      settle();
      expect(reads(), {'2026-10-01': 3, '2026-09-01': 3});
      expect(anyLoading(), isFalse);

      container.dispose();
      database.close();
      async.flushMicrotasks();
    });
  });

  test('a signal during a reload is followed by exactly one newer reload', () {
    fakeAsync((async) {
      monthReads.clear();
      final database = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _TestAuth('in-flight-actor')),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
        ],
      );
      container.listen(pocketsProvider(october), (_, _) {});
      async.elapse(const Duration(seconds: 2));
      expect(monthReads, {'2026-10-01': 1});

      // The reload starts when the wait ends; signals that arrive while it is
      // in flight discard its result and are answered by one more reload.
      container.read(pocketsRefreshSignalProvider.notifier).state++;
      async.elapse(pocketsSilentReloadDebounce);
      expect(monthReads, {'2026-10-01': 2});
      expect(container.read(pocketsProvider(october)).isLoading, isTrue);
      container.read(pocketsRefreshSignalProvider.notifier).state++;
      container.read(pocketsRefreshSignalProvider.notifier).state++;
      async.elapse(const Duration(seconds: 2));

      expect(monthReads, {'2026-10-01': 3});
      expect(container.read(pocketsProvider(october)).isLoading, isFalse);

      container.dispose();
      database.close();
      async.flushMicrotasks();
    });
  });

  test('a disposed month leaves no reload timer behind', () {
    fakeAsync((async) {
      monthReads.clear();
      final database = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _TestAuth('dispose-actor')),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
        ],
      );
      container.listen(pocketsProvider(october), (_, _) {});
      async.elapse(const Duration(seconds: 2));
      final timersBefore = async.pendingTimers.length;

      container.read(pocketsRefreshSignalProvider.notifier).state++;
      expect(async.pendingTimers.length, timersBefore + 1);
      container.dispose();
      expect(async.pendingTimers.length, timersBefore);

      async.elapse(const Duration(seconds: 2));
      expect(monthReads, {'2026-10-01': 1});
      database.close();
      async.flushMicrotasks();
    });
  });
}
