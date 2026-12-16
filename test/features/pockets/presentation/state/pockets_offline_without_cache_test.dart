import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Opening Pockets offline for a month this device never loaded has no
// trustworthy value. It must show the page's error and retry, never an empty
// month (a ₩0 budget and a "create a budget" prompt from which a plan could
// be created over the server's), and load the month once back online. A month
// that was loaded before keeps showing while offline.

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

const _payload = <String, dynamic>{
  'selected_currency': 'KRW',
  'budget': {
    'id': 'budget-oct',
    'currency': 'KRW',
    'total_budget_cents': 50000000,
  },
  'envelopes': [
    {
      'id': 'env-food',
      'name': '식비',
      'currency': 'KRW',
      'budget_amount_cents': 50000000,
      'rollover_group_id': 'pocket-food',
      'available_budget_cents': 50000000,
      'spent_cents': 1234500,
      'remaining_cents': 48765500,
      'calculation_mode': 'v2',
      'currency_tracking': 'base',
    },
  ],
  'allocations': [
    {'envelope_id': 'env-food', 'amount_cents': 50000000},
  ],
  'category_links': [
    {'envelope_id': 'env-food', 'category': 'groceries'},
  ],
  'spent_by_envelope': [
    {'envelope_id': 'env-food', 'spent_cents': 1234500},
  ],
  'total_spend_cents': 1234500,
  'actual_expenses': [],
  'projected_recurring_expenses': [],
  'uncategorized_totals': [],
  'uncategorized_expenses': [],
  'server_revision': 3,
};

void main() {
  var monthReads = 0;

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
        monthReads += 1;
        return http.Response(
          jsonEncode(_payload),
          200,
          headers: headers,
          request: request,
        );
      }),
    );
  });

  final params = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: DateTime(2026, 10),
    currency: 'KRW',
    includeUpcomingRecurring: false,
  );

  /// Runs [body] with a Pockets provider whose device starts [online] or not.
  void withPockets(
    String actor, {
    required bool online,
    required void Function(
      FakeAsync async,
      ProviderContainer container,
      StreamController<bool> reachability,
    )
    body,
  }) {
    fakeAsync((async) {
      final database = MonekoDatabase.inMemory();
      final reachability = StreamController<bool>.broadcast();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _TestAuth(actor)),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith(
            (ref) => reachability.stream,
          ),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
        ],
      );
      container.listen(networkReachabilityProvider, (_, _) {});
      async.flushMicrotasks();
      reachability.add(online);
      async.flushMicrotasks();
      container.listen(pocketsProvider(params), (_, _) {});
      async.elapse(const Duration(seconds: 2));
      body(async, container, reachability);
      container.dispose();
      unawaited(reachability.close());
      database.close();
      async.flushMicrotasks();
    });
  }

  test('offline without a cached month shows an error, never an empty '
      'month, and loads once back online', () {
    withPockets(
      'offline-no-cache-actor',
      online: false,
      body: (async, container, reachability) {
        final offline = container.read(pocketsProvider(params));
        expect(monthReads, 0);
        expect(offline.isLoading, isFalse);
        expect(offline.error, pocketsOfflineUnavailableError);
        expect(
          offline.hasDisplayData,
          isFalse,
          reason: 'no zero budget or empty month is presented as data',
        );

        reachability.add(true);
        async.elapse(const Duration(seconds: 2));
        final online = container.read(pocketsProvider(params));
        expect(monthReads, 1);
        expect(online.error, isNull);
        expect(online.budgetId, 'budget-oct');
        expect(online.saved.single.name, '식비');
        expect(online.totalBudget, 500000);
      },
    );
  });

  test('a month loaded before keeps showing while offline', () {
    monthReads = 0;
    const actor = 'offline-cached-actor';
    withPockets(
      actor,
      online: true,
      body: (async, container, reachability) {
        expect(container.read(pocketsProvider(params)).budgetId, 'budget-oct');
      },
    );
    expect(monthReads, 1);
    withPockets(
      actor,
      online: false,
      body: (async, container, reachability) {
        final cached = container.read(pocketsProvider(params));
        expect(cached.error, isNull);
        expect(cached.budgetId, 'budget-oct');
        expect(cached.saved.single.name, '식비');
      },
    );
    expect(monthReads, 1, reason: 'served from the cache, not the network');
  });

  test('the offline state reads as "Error loading budgets" in Korean', () {
    final korean = lookupAppLocalizations(const Locale('ko'));
    expect(
      pocketsLoadErrorMessage(korean, pocketsOfflineUnavailableError),
      korean.errorLoadingBudgets,
    );
    expect(korean.errorLoadingBudgets, '예산 불러오기 오류');
    expect(pocketsLoadErrorMessage(korean, 'Server error.'), 'Server error.');
  });
}
