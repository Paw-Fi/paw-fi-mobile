import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/widgets/currency_selector_modal.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_page_command_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';

class _PlusSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
        id: 'subscription',
        userId: 'viewer',
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime(2026),
      );
}

class _FreeSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData(contact: UserContact(id: 'contact', verified: true));
  }
}

Finder currencyRow(String code) => find.byKey(Key(code));

Finder withinCurrency(String code, Finder child) =>
    find.descendant(of: currencyRow(code), matching: child);

Finder currencyCheckbox(String code) =>
    withinCurrency(code, find.byIcon(Icons.check_box_rounded));

Future<CurrencyPreferenceService> openPicker(
  WidgetTester tester, {
  required List<String> currencies,
  required Future<Map<String, int>> counts,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = CurrencyPreferenceService(
    preferences: await SharedPreferences.getInstance(),
  );
  await preferences.setSpaceSelection('viewer', 'family', currencies);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      currencyPreferenceServiceProvider.overrideWithValue(preferences),
      activeCurrencyFilterSpaceProvider.overrideWithValue((
        scope: (userId: 'viewer', spaceId: 'family'),
        defaultCurrency: 'EUR',
      )),
      subscriptionNotifierProvider.overrideWith(_PlusSubscription.new),
      dashboardCurrencySummariesProvider.overrideWith((ref) async => []),
      dashboardCurrencyTransactionCountsProvider.overrideWith((ref) => counts),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => showCurrencySelectorModal(
              context,
              ref,
              filterActiveSpace: true,
            ),
            child: const Text('Open picker'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open picker'));
  await tester.pumpAndSettle();
  return preferences;
}

void main() {
  testWidgets('removing the primary promotes the busiest included currency',
      (tester) async {
    final preferences = await openPicker(
      tester,
      currencies: ['EUR', 'GBP', 'CAD', 'USD'],
      counts:
          Future.value({'EUR': 38, 'GBP': 5, 'CAD': 7, 'USD': 20, 'JPY': 99}),
    );

    await tester.ensureVisible(currencyCheckbox('EUR'));
    await tester.tap(currencyCheckbox('EUR'));
    await tester.pumpAndSettle();
    expect(withinCurrency('USD', find.text('Primary')), findsOneWidget);
    expect(currencyCheckbox('EUR'), findsNothing);
    expect(currencyCheckbox('JPY'), findsNothing);
    expect(preferences.getSpaceSelection('viewer', 'family'),
        ['EUR', 'GBP', 'CAD', 'USD']);

    final makePrimary = withinCurrency('CAD', find.text('Make Primary'));
    await tester.ensureVisible(makePrimary);
    await tester.tap(makePrimary);
    await tester.pumpAndSettle();
    expect(withinCurrency('CAD', find.text('Primary')), findsOneWidget);

    final usDollarRow = withinCurrency('USD', find.text('USD'));
    await tester.ensureVisible(usDollarRow);
    await tester.tap(usDollarRow);
    await tester.pumpAndSettle();
    expect(currencyCheckbox('USD'), findsNothing);
    expect(withinCurrency('CAD', find.text('Primary')), findsOneWidget);

    // Opened by a push: from now on the lists show what is picked here.
    final container = ProviderScope.containerOf(
        tester.element(find.byType(CurrencySelectorScreen)));
    container.read(recurringPushVisitProvider.notifier).state =
        const RecurringPushVisit(householdId: 'family', currencies: ['JPY']);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(preferences.getSpaceSelection('viewer', 'family'), ['CAD', 'GBP']);
    expect(container.read(recurringPushVisitProvider), isNull);
  });

  testWidgets('a currency with entries can be chosen although it is not offered',
      (tester) async {
    final counts = Completer<Map<String, int>>();
    final preferences = await openPicker(
      tester,
      currencies: ['EUR'],
      counts: counts.future,
    );
    expect(currencyRow('ISK'), findsNothing);

    // The order of the list is fixed before the counts arrive.
    counts.complete({'EUR': 3, 'ISK': 2});
    await tester.pumpAndSettle();
    expect(withinCurrency('ISK', find.textContaining('\$')), findsNothing);
    await tester.tap(withinCurrency(
        'ISK', find.byIcon(Icons.check_box_outline_blank_rounded)));
    await tester.pumpAndSettle();
    await tester.tap(withinCurrency('ISK', find.text('Make Primary')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(preferences.getSpaceSelection('viewer', 'family'), ['ISK', 'EUR']);
  });

  testWidgets('a chosen currency can be removed after its entries are gone',
      (tester) async {
    await openPicker(
      tester,
      currencies: ['EUR', 'ISK'],
      counts: Future.value({'EUR': 3}),
    );
    await tester.tap(currencyCheckbox('ISK'));
    await tester.pumpAndSettle();
    expect(currencyCheckbox('ISK'), findsNothing);
  });

  testWidgets('ties use selection order and late counts keep the draft primary',
      (tester) async {
    final counts = Completer<Map<String, int>>();
    await openPicker(
      tester,
      currencies: ['EUR', 'GBP', 'CAD', 'USD'],
      counts: counts.future,
    );

    final euroRow = withinCurrency('EUR', find.text('EUR'));
    await tester.ensureVisible(euroRow);
    await tester.tap(euroRow);
    await tester.pumpAndSettle();
    expect(withinCurrency('GBP', find.text('Primary')), findsOneWidget);

    counts.complete({'GBP': 1, 'CAD': 20, 'USD': 20});
    await tester.pumpAndSettle();
    expect(withinCurrency('GBP', find.text('Primary')), findsOneWidget);

    await tester.ensureVisible(currencyCheckbox('GBP'));
    await tester.tap(currencyCheckbox('GBP'));
    await tester.pumpAndSettle();
    expect(withinCurrency('CAD', find.text('Primary')), findsOneWidget);

    await tester.ensureVisible(currencyCheckbox('CAD'));
    await tester.tap(currencyCheckbox('CAD'));
    await tester.pumpAndSettle();
    expect(withinCurrency('USD', find.text('Primary')), findsOneWidget);
    expect(
      withinCurrency(
        'USD',
        find.byTooltip('At least one currency must stay visible.'),
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(currencyCheckbox('USD'));
    await tester.tap(currencyCheckbox('USD'));
    await tester.pumpAndSettle();
    expect(currencyCheckbox('USD'), findsOneWidget);
    expect(withinCurrency('USD', find.text('Primary')), findsOneWidget);
  });

  group('a currency nobody picked', () {
    final updates = <Object?>[];
    late ProviderContainer container;
    late CurrencyPreferenceService preferences;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'anon',
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
          detectSessionInUri: false,
          autoRefreshToken: false,
        ),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/update-preferred-currency')) {
            updates.add((jsonDecode(request.body) as Map)['currency']);
          }
          return http.Response('{}', 500);
        }),
      );
      String part(Map<String, Object?> json) =>
          base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
      final expiry = DateTime.utc(2100).millisecondsSinceEpoch ~/ 1000;
      await Supabase.instance.client.auth.setInitialSession(jsonEncode({
        'access_token':
            '${part({'alg': 'HS256'})}.${part({'sub': 'viewer', 'exp': expiry})}.c2ln',
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': expiry,
        'refresh_token': 'refresh',
        'user': {
          'id': 'viewer',
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z',
          'app_metadata': <String, Object?>{},
          'user_metadata': <String, Object?>{},
        },
      }));
    });

    Future<void> openAccountPicker(
      WidgetTester tester, {
      required List<String> shown,
      required SubscriptionNotifier Function() subscription,
    }) async {
      updates.clear();
      const widgets = MethodChannel('home_widget');
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(widgets, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(widgets, null));
      SharedPreferences.setMockInitialValues({});
      preferences = CurrencyPreferenceService(
        preferences: await SharedPreferences.getInstance(),
      );
      container = ProviderContainer(overrides: [
        currencyPreferenceServiceProvider.overrideWithValue(preferences),
        activeCurrencyFilterSpaceProvider.overrideWithValue(null),
        analyticsProvider.overrideWith(_Analytics.new),
        subscriptionNotifierProvider.overrideWith(subscription),
        dashboardCurrencySummariesProvider.overrideWith((ref) async => []),
        dashboardCurrencyTransactionCountsProvider
            .overrideWith((ref) async => {'EUR': 5}),
      ]);
      addTearDown(container.dispose);
      container.read(homeFilterProvider.notifier).setAccountDefaults(
            HomeFilterState(
              selectedCurrency: shown.first,
              selectedCurrencies: shown,
            ),
          );
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showCurrencySelectorModal(context, ref),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
    }

    Future<void> expectStillNoChoice() async {
      final defaults =
          container.read(homeFilterProvider.notifier).accountDefaults;
      expect(defaults.selectedCurrency, 'USD');
      expect(defaults.normalizedSelectedCurrencies ?? ['USD'], ['USD']);
      expect(defaults.hasExplicitCurrency, isFalse);
      expect(
        container.read(analyticsProvider).contact?.preferredCurrency,
        isNull,
      );
      expect(container.read(analyticsProvider).preferredCurrency, isNull);
      expect(await preferences.getSelectedCurrency(), isNull);
    }

    testWidgets('is not one either after another pick failed to save',
        (tester) async {
      await openAccountPicker(
        tester,
        shown: ['USD'],
        subscription: _PlusSubscription.new,
      );
      final euroRow = withinCurrency('EUR', find.text('EUR'));
      await tester.ensureVisible(euroRow);
      await tester.tap(euroRow);
      await tester.pumpAndSettle();
      final makePrimary = withinCurrency('EUR', find.text('Make Primary'));
      await tester.ensureVisible(makePrimary);
      await tester.tap(makePrimary);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      // The request is encoded on a real isolate.
      for (var turn = 0; turn < 40 && updates.isEmpty; turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      expect(updates, ['EUR']);
      await expectStillNoChoice();
      expect(await preferences.getSelectedCurrencies(), isNull);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    testWidgets('is not one either once the free plan leaves only it',
        (tester) async {
      await openAccountPicker(
        tester,
        shown: ['USD', 'EUR'],
        subscription: _FreeSubscription.new,
      );
      expect(updates, isEmpty);
      await expectStillNoChoice();
    });
  });
}
