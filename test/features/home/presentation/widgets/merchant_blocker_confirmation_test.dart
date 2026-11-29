import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/pages/merchant_selection_page.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('offline fixture'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

void main() {
  var createRequests = 0;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(), detectSessionInUri: false),
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/rest/v1/')) {
          return http.Response('[]', 200,
              headers: {'content-type': 'application/json'});
        }
        if (request.url.path.endsWith('save-expense')) {
          createRequests++;
        }
        if (request.url.path.endsWith('merchant-user-search')) {
          final body = jsonDecode(request.body) as Map;
          return http.Response(
              jsonEncode(body['action'] == 'search'
                  ? {
                      'success': true,
                      'candidates': [
                        {
                          'name': 'Confirmed',
                          'domain': 'example.com',
                          'source': 'logo_dev'
                        }
                      ]
                    }
                  : {
                      'success': true,
                      'merchant': {
                        'id': 'merchant-1',
                        'canonical_name': 'Confirmed',
                        'domain': 'example.com'
                      }
                    }),
              200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({'success': false}), 503,
            headers: {'content-type': 'application/json'});
      }),
    );
  });

  Future<void> openExpenseSheet(WidgetTester tester,
      ProviderContainer container, ParsedExpense parsed) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
            builder: (context) => Scaffold(
                    body: TextButton(
                  onPressed: () =>
                      showUnifiedTransactionSheet(context, newExpense: parsed),
                  child: const Text('Open'),
                ))),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'failed local commit retains the draft and retry taps send one create',
      (tester) async {
    final preferences = await SharedPreferences.getInstance();
    final handle = sqlite.sqlite3.openInMemory();
    final database = MonekoDatabase.fromExistingDatabaseForTesting(handle);
    var gate = Completer<MonekoDatabase>();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_Auth.new),
      sharedPreferencesProvider.overrideWithValue(preferences),
      appUserContactProvider.overrideWithValue(null),
      localDatabaseProvider.overrideWith((ref) => gate.future),
      mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
      preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
      walletsByCurrencyProvider.overrideWith((ref, query) async => []),
    ]);
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await openExpenseSheet(
        tester,
        container,
        ParsedExpense(
          amount: 146,
          category: 'shopping',
          currency: 'INR',
          currencySymbol: '₹',
          merchant: 'Lenskart',
          date: DateTime(2026, 11, 21),
        ));
    createRequests = 0;
    handle.execute('''
      CREATE TRIGGER reject_create BEFORE INSERT ON local_mutation_outbox
      BEGIN SELECT RAISE(ABORT, 'simulated storage failure'); END
    ''');
    final confirm = find.byIcon(Icons.check_rounded).last;
    await tester.tap(confirm);
    gate.complete(database);
    await tester.pumpAndSettle();
    expect(container.read(pendingExpenseProvider)?.merchant, 'Lenskart');
    expect(confirm, findsOneWidget);
    expect(await database.getOutboxMutations(), isEmpty);
    expect(
        await database.getRecentTransactions(
            userId: 'owner', householdId: null),
        isEmpty);
    expect(createRequests, 0);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    handle.execute('DROP TRIGGER reject_create');
    gate = Completer<MonekoDatabase>();
    container.invalidate(localDatabaseProvider);
    // Both callbacks arrive before the button redraws in its loading state.
    await tester.tap(confirm);
    await tester.tap(confirm);
    gate.complete(database);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pumpAndSettle();
    expect(await database.getOutboxMutations(), hasLength(1));
    expect(createRequests, 1);
    final rows = await database.getRecentTransactions(
        userId: 'owner', householdId: null);
    expect(rows.single.amountCents, 14600);
    expect(container.read(pendingExpenseProvider), isNull);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpWidget(const SizedBox());
  });

  for (final income in [false, true]) {
    testWidgets(
        'queued portfolio save preserves private scope (income=$income)',
        (tester) async {
      const portfolio = '20000000-0000-4000-8000-000000000002';
      final database = MonekoDatabase.inMemory();
      final preferences = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
        preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        householdScopeProvider.overrideWithValue(const HouseholdScope(
          viewMode: ViewMode.household,
          selected: SelectedHouseholdState(householdId: portfolio),
          portfolioHouseholdIds: {portfolio},
        )),
      ]);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      await openExpenseSheet(
          tester,
          container,
          ParsedExpense(
            isIncome: income,
            amount: 146,
            category: income ? 'salary' : 'shopping',
            currency: 'INR',
            currencySymbol: '₹',
            date: DateTime(2026, 11, 21),
          ));
      await tester.tap(find.byIcon(Icons.check_rounded).last);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
      final payload =
          jsonDecode((await database.getOutboxMutations()).single.payloadJson)
              as Map;
      final request = payload['requestBody'] as Map;
      expect(request['householdId'], portfolio);
      expect(request['isPortfolio'], true);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final income in [false, true]) {
    for (final edit in ['none', 'custom', 'identity', 'dismiss']) {
      testWidgets(
          'confirmation income=$income merchant edit=$edit clears only explicit correction',
          (tester) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final database = MonekoDatabase.inMemory();
        final container = ProviderContainer(overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUserContactProvider.overrideWithValue(null),
          localDatabaseProvider.overrideWith((ref) async => database),
          mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
          preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
          walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        ]);
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        final parsed = ParsedExpense(
          isIncome: income,
          amount: 12.34,
          category: income ? 'salary' : 'groceries',
          currency: 'JPY',
          currencySymbol: 'JPY',
          date: DateTime(2026, 10, 3),
          merchant: '原文の相手',
          description: '記録',
          merchantAutoResolutionBlocked: true,
          merchantCandidates: const [
            ParsedMerchantCandidate(name: 'Confirmed', domain: 'example.com')
          ],
        );
        await openExpenseSheet(tester, container, parsed);
        if (edit != 'none') {
          await tester.ensureVisible(find.text('原文の相手'));
          await tester.tap(find.text('原文の相手'));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
              tester.element(find.byType(MerchantSelectionPage)))!;
          if (edit == 'dismiss') {
            await tester.tap(find.byIcon(Icons.close_rounded));
          } else {
            await tester
                .tap(find.text(edit == 'custom' ? '原文の相手' : 'Confirmed').last);
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              await tester.tap(find.text(l10n.done));
            });
            for (var attempt = 0;
                attempt < 100 && find.text(l10n.cancel).evaluate().isEmpty;
                attempt++) {
              await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 20)));
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(find.text(l10n.cancel), findsOneWidget);
            await tester.pumpAndSettle();
            await tester.tap(find.text(l10n.cancel));
          }
          await tester.pumpAndSettle();
        }
        final blocked = edit == 'none' || edit == 'dismiss';
        expect(
            container
                .read(pendingExpenseProvider)!
                .merchantAutoResolutionBlocked,
            blocked);
        await tester.tap(find.byIcon(Icons.check_rounded).last);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pumpAndSettle();
        final payload =
            jsonDecode((await database.getOutboxMutations()).single.payloadJson)
                as Map;
        final request = payload['requestBody'] as Map;
        expect(
            payload['functionName'], income ? 'save-income' : 'save-expense');
        expect(request.containsKey('merchantAutoResolutionBlocked'), blocked);
        if (blocked) expect(request['merchantAutoResolutionBlocked'], true);
        final savedRows = await database.getRecentTransactions(
          userId: 'owner',
          householdId: null,
        );
        expect(request['clientCreatedAt'],
            savedRows.single.createdAt.toUtc().toIso8601String());
        expect(request['amount'], 12.34);
        expect(request['currency'], 'JPY');
        expect(request['description'], '記録');
        expect(request['merchant'], edit == 'identity' ? null : '原文の相手');
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
