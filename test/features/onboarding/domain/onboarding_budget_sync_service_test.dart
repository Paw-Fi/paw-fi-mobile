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
        final table = request.url.pathSegments.last;
        if (request.method == 'GET' && table == 'budgets') {
          // The month already has a USD budget with Pockets, and no EUR one.
          final currency = request.url.queryParameters['currency'];
          return http.Response(
            jsonEncode(
              currency == null || currency == 'eq.USD'
                  ? [
                      {'id': 'usd-budget'},
                    ]
                  : [],
            ),
            200,
            headers: json,
            request: request,
          );
        }
        if (request.method == 'GET') {
          return http.Response('[]', 200, headers: json, request: request);
        }
        if (request.method == 'POST' && table == 'budgets') {
          return http.Response(
            '{"id":"eur-budget"}',
            201,
            headers: json,
            request: request,
          );
        }
        if (request.method == 'POST' && table == 'budget_envelopes') {
          return http.Response(
            '{"id":"eur-envelope"}',
            201,
            headers: json,
            request: request,
          );
        }
        return http.Response('', 201, request: request);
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

    await tester.runAsync(
      () => OnboardingBudgetSyncService.createStarterBudget(
        ref: widgetRef,
        scopeParams: PocketsScopeParams(
          scope: PocketsScopeType.personal,
          periodMonth: DateTime(2026, 12, 1),
        ),
        userId: 'user-1',
        selectedCurrency: 'EUR',
        totalBudget: 1000,
        pockets: [
          PocketTemplate(
            name: 'Groceries',
            weight: 1,
            iconName: 'local_grocery_store',
            suggestedCategories: const ['groceries'],
          ),
        ],
        builtinCategoryNames: const {'groceries'},
      ),
    );

    final budgetLookups = requests.where(
      (request) =>
          request.method == 'GET' && request.url.pathSegments.last == 'budgets',
    );
    expect(
      budgetLookups.map((request) => request.url.queryParameters['currency']),
      everyElement('eq.EUR'),
    );
    // The USD budget is neither rewritten nor emptied; a EUR budget is
    // created beside it.
    expect(
      requests.where((request) => request.url.query.contains('usd-budget')),
      isEmpty,
    );
    final created = requests.singleWhere(
      (request) =>
          request.method == 'POST' &&
          request.url.pathSegments.last == 'budgets',
    );
    expect(jsonDecode(created.body)['currency'], 'EUR');
  });
}
