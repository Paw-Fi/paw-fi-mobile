import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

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
import 'package:moneko/features/auth/presentation/states/auth_session_renewed_provider.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Production incident (2026-12): a slow `get_pockets_month_v4` turned into a
// request storm because every Pocket month instance re-read on every refresh
// signal, per currency, without sharing, limits or backoff. These tests drive
// the real notifier against a mocked backend.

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

enum _Backend { healthy, statementTimeout, permissionDenied, sessionExpired }

void main() {
  // Month reads the backend received, as `budget month|currency`.
  final reads = <String>[];
  var backend = _Backend.healthy;
  var inFlight = 0;
  var maxInFlight = 0;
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
        final currency = body['p_currency'] as String;
        reads.add('$month|$currency');
        inFlight++;
        maxInFlight = math.max(maxInFlight, inFlight);
        await Future<void>.delayed(rpcLatency);
        inFlight--;
        http.Response error(int status, String code, String message) =>
            http.Response(
              jsonEncode({
                'code': code,
                'message': message,
                'details': null,
                'hint': null,
              }),
              status,
              headers: headers,
              request: request,
            );
        return switch (backend) {
          _Backend.statementTimeout => error(
            500,
            '57014',
            'canceling statement due to statement timeout',
          ),
          _Backend.permissionDenied => error(
            403,
            '42501',
            'permission denied for this budget',
          ),
          _Backend.sessionExpired => error(401, 'PGRST303', 'JWT expired'),
          _Backend.healthy => http.Response(
            jsonEncode({
              'selected_currency': currency,
              'budget': {
                'id': 'budget-$month-$currency',
                'currency': currency,
                'total_budget_cents': 100000,
              },
              'envelopes': <Object>[],
              'allocations': <Object>[],
              'category_links': <Object>[],
              'total_spend_cents': 25000,
              'server_revision': 1,
            }),
            200,
            headers: headers,
            request: request,
          ),
        };
      }),
    );
  });

  PocketsScopeParams month(
    int monthNumber, {
    String currency = 'EUR',
    List<String>? selectedCurrencies,
  }) => PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: DateTime(2026, monthNumber),
    currency: currency,
    selectedCurrencies: selectedCurrencies,
    includeUpcomingRecurring: false,
  );

  /// Runs [body] for a fresh signed-in [actor] whose gate clock follows the
  /// fake time.
  void withPockets(
    String actor,
    void Function(FakeAsync async, ProviderContainer container) body,
  ) {
    fakeAsync((async) {
      reads.clear();
      backend = _Backend.healthy;
      inFlight = 0;
      maxInFlight = 0;
      final start = DateTime(2026, 12, 17, 9);
      final database = MonekoDatabase.inMemory();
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
          currencyRateTableProvider.overrideWith(
            (ref) async => const CurrencyRateTable(
              baseCurrency: 'USD',
              rates: {'USD': 1, 'EUR': .5},
              isStale: false,
            ),
          ),
          pocketsMonthRequestGateProvider.overrideWithValue(
            PocketsMonthRequestGate(clock: () => start.add(async.elapsed)),
          ),
        ],
      );
      body(async, container);
      container.dispose();
      database.close();
      async.flushMicrotasks();
    });
  }

  void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

  void signalChange(ProviderContainer container) =>
      container.read(dashboardRefreshSignalProvider.notifier).state++;

  test('identical overlapping reads from different month instances share '
      'one RPC', () {
    withPockets('shared-read-actor', (async, container) {
      // The Home ring reads EUR + USD; the Pockets grid reads native EUR.
      final multi = month(10, selectedCurrencies: const ['EUR', 'USD']);
      final native = month(10);
      container.listen(pocketsProvider(multi), (_, _) {});
      container.listen(pocketsProvider(native), (_, _) {});
      settle(async);

      expect(reads..sort(), ['2026-10-01|EUR', '2026-10-01|USD']);
      expect(container.read(pocketsProvider(multi)).hasDisplayData, isTrue);
      expect(
        container.read(pocketsProvider(native)).budgetId,
        'budget-2026-10-01-EUR',
      );
    });
  });

  test('no more than two month reads run at once and the month on screen '
      'goes before preloads', () {
    withPockets('limited-actor', (async, container) {
      container.read(pocketsForegroundMonthProvider.notifier).state = DateTime(
        2026,
        10,
      );
      // Preloads first, the month on screen last.
      for (final number in [5, 6, 7, 8, 9, 10]) {
        container.listen(pocketsProvider(month(number)), (_, _) {});
      }
      settle(async);

      expect(maxInFlight, 2);
      expect(reads, hasLength(6));
      expect(
        reads.indexOf('2026-10-01|EUR'),
        lessThan(3),
        reason: 'it waits for one running read, not for every preload',
      );
      expect(
        container.read(pocketsProvider(month(10))).budgetId,
        'budget-2026-10-01-EUR',
      );
    });
  });

  test('after a timed-out read, change signals do not re-read the month '
      'until the backoff expires; an explicit retry reads at once', () {
    withPockets('backoff-actor', (async, container) {
      backend = _Backend.statementTimeout;
      final october = month(10);
      container.listen(pocketsProvider(october), (_, _) {});
      settle(async);
      expect(reads, ['2026-10-01|EUR']);
      final failed = container.read(pocketsProvider(october));
      expect(failed.error, isNotNull);
      expect(failed.isLoading, isFalse);
      expect(failed.hasDisplayData, isFalse);

      // Within the first 5 s step: refreshes, rebuilds and tab switches send
      // nothing and the failure stays visible.
      signalChange(container);
      settle(async);
      expect(reads, hasLength(1));
      expect(container.read(pocketsProvider(october)).error, failed.error);
      expect(container.read(pocketsProvider(october)).isLoading, isFalse);

      // Once it expires, the next signal reads again (and fails again).
      async.elapse(const Duration(seconds: 2));
      signalChange(container);
      settle(async);
      expect(reads, hasLength(2));

      // The second step is 15 s.
      async.elapse(const Duration(seconds: 10));
      signalChange(container);
      settle(async);
      expect(reads, hasLength(2));

      // Try again (the grid's retry and pull-to-refresh) bypasses it.
      backend = _Backend.healthy;
      unawaited(container.read(pocketsProvider(october).notifier).refresh());
      settle(async);
      expect(reads, hasLength(3));
      final recovered = container.read(pocketsProvider(october));
      expect(recovered.error, isNull);
      expect(recovered.budgetId, 'budget-2026-10-01-EUR');
    });
  });

  test('a month loaded before stays visible when a refresh fails', () {
    withPockets('stale-visible-actor', (async, container) {
      final october = month(10);
      container.listen(pocketsProvider(october), (_, _) {});
      settle(async);
      expect(container.read(pocketsProvider(october)).totalBudget, 1000);

      backend = _Backend.statementTimeout;
      signalChange(container);
      settle(async);
      expect(reads, hasLength(2));
      var state = container.read(pocketsProvider(october));
      expect(state.error, isNotNull);
      expect(state.isLoading, isFalse);
      expect(state.budgetId, 'budget-2026-10-01-EUR');
      expect(state.totalBudget, 1000);

      // Backing off keeps the same month on screen without another read.
      signalChange(container);
      settle(async);
      expect(reads, hasLength(2));
      state = container.read(pocketsProvider(october));
      expect(state.budgetId, 'budget-2026-10-01-EUR');
      expect(state.totalBudget, 1000);
      expect(state.isLoading, isFalse);
    });
  });

  test('months that load successfully still re-read on every change', () {
    withPockets('healthy-signal-actor', (async, container) {
      container.listen(pocketsProvider(month(10)), (_, _) {});
      settle(async);
      signalChange(container);
      settle(async);
      container.read(transactionsFeedRefreshSignalProvider.notifier).state++;
      settle(async);
      expect(reads, ['2026-10-01|EUR', '2026-10-01|EUR', '2026-10-01|EUR']);
    });
  });

  test('a refused read is not retried automatically, only explicitly', () {
    withPockets('refused-actor', (async, container) {
      backend = _Backend.permissionDenied;
      final october = month(10);
      container.listen(pocketsProvider(october), (_, _) {});
      settle(async);
      expect(reads, hasLength(1));
      expect(container.read(pocketsProvider(october)).error, isNotNull);

      async.elapse(const Duration(minutes: 10));
      signalChange(container);
      settle(async);
      expect(reads, hasLength(1));

      unawaited(container.read(pocketsProvider(october).notifier).refresh());
      settle(async);
      expect(reads, hasLength(2));
    });
  });

  test('Home pull-to-refresh lets backing-off months read again', () {
    withPockets('pull-actor', (async, container) {
      backend = _Backend.statementTimeout;
      container.listen(pocketsProvider(month(10)), (_, _) {});
      settle(async);
      expect(reads, hasLength(1));

      backend = _Backend.healthy;
      container.read(pocketsMonthRequestGateProvider).resetBackoff();
      signalChange(container);
      settle(async);
      expect(reads, hasLength(2));
      expect(container.read(pocketsProvider(month(10))).error, isNull);
    });
  });

  test('a read refused by an expired session is re-read once the session '
      'is renewed', () {
    withPockets('session-renewal-actor', (async, container) {
      // A resume resync ran before the token refresh.
      backend = _Backend.sessionExpired;
      final october = month(10);
      container.listen(pocketsProvider(october), (_, _) {});
      settle(async);
      expect(reads, hasLength(1));
      expect(container.read(pocketsProvider(october)).error, isNotNull);

      // Backing off, not blocked for the session.
      signalChange(container);
      settle(async);
      expect(reads, hasLength(1));

      backend = _Backend.healthy;
      container.read(authSessionRenewedSignalProvider.notifier).state++;
      settle(async);
      expect(reads, hasLength(2));
      final renewed = container.read(pocketsProvider(october));
      expect(renewed.error, isNull);
      expect(renewed.budgetId, 'budget-2026-10-01-EUR');

      // A routine token refresh with nothing backing off reads nothing.
      container.read(authSessionRenewedSignalProvider.notifier).state++;
      settle(async);
      expect(reads, hasLength(2));
    });
  });
}
