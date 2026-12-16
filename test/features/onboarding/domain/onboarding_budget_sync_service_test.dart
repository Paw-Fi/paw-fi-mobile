import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/onboarding/domain/onboarding_budget_sync_service.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref);

  @override
  void refresh(String userId) {}
}

void main() {
  final requests = <http.Request>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        const json = {'content-type': 'application/json'};
        final name = request.url.pathSegments.last;
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        if (name == 'get_pockets_month_v4') {
          // The month already has USD Pockets, and no EUR plan.
          final isUsd = params['p_currency'] == 'USD';
          return http.Response(
            jsonEncode({
              'server_revision': isUsd ? 7 : 0,
              'budget': isUsd ? {'id': 'usd-budget'} : null,
              'envelopes': isUsd
                  ? [
                      {'id': 'usd-pocket', 'currency': 'USD'},
                    ]
                  : [],
            }),
            200,
            headers: json,
            request: request,
          );
        }
        if (name == 'save_pockets_month_v1') {
          return http.Response(
            jsonEncode({
              'success': true,
              'revision': 1,
              'budgetId': 'eur-budget',
              'canonicalPocketIds': {'optimistic-onboarding-0': 'eur-pocket'},
            }),
            200,
            headers: json,
            request: request,
          );
        }
        throw StateError('Unexpected ${request.method} ${request.url}');
      }),
    );
  });

  testWidgets('starter Pockets never rewrite another currency budget', (
    tester,
  ) async {
    late WidgetRef widgetRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [analyticsProvider.overrideWith(_Analytics.new)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              widgetRef = ref;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    final outcome = await tester.runAsync(
      () => OnboardingBudgetSyncService.createStarterBudget(
        ref: widgetRef,
        scopeParams: PocketsScopeParams(
          scope: PocketsScopeType.personal,
          periodMonth: DateTime(2026, 12, 1),
        ),
        userId: 'user-1',
        selectedCurrency: 'eur',
        totalBudget: 1000,
        pockets: [
          PocketTemplate(
            name: 'Groceries',
            weight: 1,
            iconName: 'local_grocery_store',
            suggestedCategories: const ['groceries'],
          ),
        ],
      ),
    );

    expect(outcome, StarterBudgetOutcome.created);
    // Only the EUR month is read and saved; the USD budget and its Pockets
    // are never part of a request.
    final params = [
      for (final request in requests)
        jsonDecode(request.body) as Map<String, dynamic>,
    ];
    expect(params.map((p) => p['p_currency']), everyElement('EUR'));
    expect(requests.where((r) => r.body.contains('usd-')), isEmpty);
    final snapshot = params.last['p_snapshot'] as Map<String, dynamic>;
    expect(snapshot['budgetId'], isNull);
    expect(snapshot['pockets'], [containsPair('currency', 'EUR')]);
  });
}
