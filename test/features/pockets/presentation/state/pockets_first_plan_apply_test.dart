import 'dart:async';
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
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_ai_budget_suggestions.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Applying an AI first plan creates exactly the proposed Pockets through the
// existing month save: names, categories (also earlier-catalogue and custom
// keys), the proposed amounts to the cent, and the plan total as the month
// budget, sent against the month's server revision.

class _TestAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'first-plan-actor', email: 'a@example.com');
}

class _IdleAnalytics extends AnalyticsNotifier {
  _IdleAnalytics(super.ref);
  @override
  void refresh(String userId) {}
}

const _emptyMonth = <String, dynamic>{
  'selected_currency': 'EUR',
  'budget': null,
  'envelopes': [],
  'allocations': [],
  'category_links': [],
  'spent_by_envelope': [],
  'total_spend_cents': 0,
  'actual_expenses': [],
  'projected_recurring_expenses': [],
  'uncategorized_totals': [],
  'uncategorized_expenses': [],
  'server_revision': 0,
};

void main() {
  final saves = <Map<String, dynamic>>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        const headers = {'content-type': 'application/json'};
        Object body = const [];
        if (request.url.path.contains('get_pockets_month')) {
          body = _emptyMonth;
        } else if (request.url.path.endsWith('save_pockets_month_v1')) {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          saves.add(params);
          final pockets = (params['p_snapshot'] as Map)['pockets'] as List;
          body = {
            'success': true,
            'revision': 1,
            'budgetId': 'budget-new',
            'canonicalPocketIds': {
              for (final pocket in pockets)
                (pocket as Map)['id']: 'env-${pockets.indexOf(pocket)}',
            },
          };
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: headers,
          request: request,
        );
      }),
    );
  });

  test('a first plan saves its Pockets with the exact proposed amounts', () {
    // An existing budget total with odd cents is split to the cent by the
    // server (EUR 500.02), so amounts are not multiples of the editor step.
    const plan = PocketsAiBudgetSuggestions(
      summary: '첫 계획',
      totalSuggestedCents: 50002,
      suggestedTotalBudgetCents: 50002,
      usesPreviousMonthPockets: false,
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'draft-1',
          pocketName: '외식',
          amountCents: 33335,
          reason: '외식 지출 기준',
          categories: ['Dining Out', '카페'],
        ),
        PocketsAiBudgetSuggestion(
          envelopeId: 'draft-2',
          pocketName: '장보기',
          amountCents: 16667,
          reason: '장보기 지출 기준',
          categories: ['groceries'],
        ),
      ],
    );
    final params = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      periodMonth: DateTime(2026, 12),
      currency: 'EUR',
      includeUpcomingRecurring: false,
    );
    fakeAsync((async) {
      final database = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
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
      container.listen(pocketsProvider(params), (_, _) {});
      async.elapse(const Duration(seconds: 2));
      expect(container.read(pocketsProvider(params)).serverRevision, 0);

      unawaited(
        applyFirstPocketPlan(
          container.read(pocketsProvider(params).notifier),
          plan,
        ),
      );
      async.elapse(const Duration(seconds: 2));

      expect(saves, hasLength(1));
      final save = saves.single;
      expect(save['p_expected_revision'], 0);
      expect(save['p_currency'], 'EUR');
      expect(save['p_scope'], 'personal');
      final snapshot = save['p_snapshot'] as Map<String, dynamic>;
      expect(snapshot['totalBudgetCents'], 50002);
      expect(snapshot['replaceMissingPockets'], isFalse);
      expect(
        (snapshot['pockets'] as List)
            .map(
              (pocket) => [
                pocket['name'],
                pocket['budgetAmountCents'],
                pocket['currency'],
                pocket['categories'],
              ],
            )
            .toList(),
        [
          [
            '외식',
            33335,
            'EUR',
            ['dining out', '카페'],
          ],
          [
            '장보기',
            16667,
            'EUR',
            ['groceries'],
          ],
        ],
      );
      container.dispose();
      database.close();
      async.flushMicrotasks();
    });
  });
}
