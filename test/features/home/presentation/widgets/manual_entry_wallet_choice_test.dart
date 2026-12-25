import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

WalletEntity _wallet(String id, String name, {bool isDefault = false}) =>
    WalletEntity(
      id: id,
      userId: 'owner',
      householdId: null,
      name: name,
      icon: 'wallet',
      color: '#6B7280',
      currency: 'USD',
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: isDefault,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
    );

const _everydayId = '33333333-3333-4333-8333-333333333333';
const _travelId = '44444444-4444-4444-8444-444444444444';

// Owner decision 2026-12-22 (OD1): a manual entry preselects the Space's
// default wallet in its currency and also offers "No wallet", which saves
// the transaction unassigned (an explicit null wallet).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final directCalls = <String, Map<String, dynamic>>{};
  var saveResponse = Completer<http.Response>();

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
        final function = request.url.pathSegments.last;
        if (function == 'save-expense' || function == 'save-income') {
          directCalls[function] =
              jsonDecode(request.body) as Map<String, dynamic>;
          return saveResponse.future;
        }
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    directCalls.clear();
    saveResponse = Completer<http.Response>();
  });

  Future<MonekoDatabase> openEntry(
    WidgetTester tester, {
    bool isIncome = false,
    bool isGuess = false,
    bool walletsFail = false,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final preferences = await SharedPreferences.getInstance();
    final wallets = [
      _wallet(_travelId, 'Travel'),
      _wallet(_everydayId, 'Everyday', isDefault: true),
    ];
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'other'],
            incomeCategories: ['income', 'other'],
          ),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        // Only USD has wallets.
        walletsByCurrencyProvider.overrideWith(
          (ref, query) async => walletsFail
              ? throw Exception('offline')
              : query.currency == 'USD'
              ? wallets
              : const [],
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUnifiedTransactionSheet(
                  context,
                  newExpense: ParsedExpense.fromJson({
                    'isIncome': isIncome,
                    'amount': 12,
                    'category': 'other',
                    'currency': 'USD',
                    'currencySymbol': r'$',
                    'currencyIsFallback': isGuess,
                    'date': '2026-12-09',
                    'merchant': 'Blue Bottle',
                  }),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return database;
  }

  Future<void> pickWallet(WidgetTester tester, String label) async {
    final row = find.text('Wallet');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    final option = find.widgetWithText(ListTile, label);
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
  }

  /// Saves, then returns the queued outbox body and the direct request body.
  Future<List<Map<String, dynamic>>> saveAndReadBodies(
    WidgetTester tester,
    MonekoDatabase database, {
    String function = 'save-expense',
  }) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    for (var turn = 0; turn < 20 && directCalls[function] == null; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump(const Duration(milliseconds: 400));

    final create = (await database.getOutboxMutations()).singleWhere(
      (mutation) => mutation.operation == 'create',
    );
    final payload = jsonDecode(create.payloadJson) as Map<String, dynamic>;
    final queued = Map<String, dynamic>.from(payload['requestBody'] as Map);
    final direct = directCalls[function];
    expect(direct, isNotNull, reason: 'the direct $function call was made');

    // A retryable answer leaves the entry queued; nothing else to verify.
    saveResponse.complete(http.Response('{}', 503));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
    return [queued, direct!];
  }

  testWidgets('the default wallet in the entry currency is preselected and '
      'saved', (tester) async {
    final database = await openEntry(tester);
    expect(find.text('Everyday'), findsOneWidget);

    for (final body in await saveAndReadBodies(tester, database)) {
      expect(body['accountId'], _everydayId);
    }
  });

  testWidgets('"No wallet" is offered and saves an explicit null wallet', (
    tester,
  ) async {
    final database = await openEntry(tester);
    await pickWallet(tester, 'No wallet');
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.text('Everyday'), findsNothing);

    for (final body in await saveAndReadBodies(tester, database)) {
      // Present and null: the server keeps it unassigned instead of binding
      // a primary wallet.
      expect(body.containsKey('accountId'), isTrue);
      expect(body['accountId'], isNull);
    }
  });

  for (final isIncome in [false, true]) {
    final function = isIncome ? 'save-income' : 'save-expense';
    testWidgets('$function leaves the wallet to the server while the wallet '
        'list is not loaded', (tester) async {
      final database = await openEntry(
        tester,
        isIncome: isIncome,
        walletsFail: true,
      );
      expect(find.text('No wallet'), findsNothing);

      for (final body in await saveAndReadBodies(
        tester,
        database,
        function: function,
      )) {
        // A missing field gets the primary wallet; null would say "No wallet".
        expect(body.containsKey('accountId'), isFalse);
      }
    });
  }

  testWidgets('another wallet can still be picked after "No wallet"', (
    tester,
  ) async {
    final database = await openEntry(tester);
    await pickWallet(tester, 'No wallet');
    await pickWallet(tester, 'Travel');
    expect(find.text('Travel'), findsOneWidget);

    for (final body in await saveAndReadBodies(tester, database)) {
      expect(body['accountId'], _travelId);
    }
  });

  testWidgets('a currency without wallets never turns into a "No wallet" '
      'choice the user did not make', (tester) async {
    final database = await openEntry(tester);
    await pickWallet(tester, 'Travel');
    Future<void> switchTo(String currency) async {
      final notifier = container.read(pendingExpenseProvider.notifier);
      notifier.state = notifier.state!.copyWith(currency: currency);
      await tester.pumpAndSettle();
    }

    await switchTo('EUR');
    await switchTo('USD');

    // The picked wallet is gone after the switch: the default again.
    expect(find.text('Everyday'), findsOneWidget);
    for (final body in await saveAndReadBodies(tester, database)) {
      expect(body['accountId'], _everydayId);
    }
  });

  Future<void> pickCurrency(WidgetTester tester, String code) async {
    final row = find.text('Currency');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    final option = find.widgetWithText(ListTile, code);
    await tester.scrollUntilVisible(
      option,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
  }

  for (final isIncome in [false, true]) {
    final function = isIncome ? 'save-income' : 'save-expense';
    testWidgets('$function marks a guessed currency, also after other edits', (
      tester,
    ) async {
      final database = await openEntry(
        tester,
        isIncome: isIncome,
        isGuess: true,
      );
      await pickWallet(tester, 'No wallet');
      final notifier = container.read(pendingExpenseProvider.notifier);
      notifier.state = notifier.state!.copyWith(amount: 15);
      await tester.pumpAndSettle();

      for (final body in await saveAndReadBodies(
        tester,
        database,
        function: function,
      )) {
        expect(body['amount'], 15);
        expect(body['currency'], 'USD');
        expect(body['currencyIsFallback'], isTrue);
      }
    });

    for (final isPicked in [false, true]) {
      testWidgets('$function calls the currency of a wallet a guess until its '
          'user picks one (picked: $isPicked)', (tester) async {
        final database = await openEntry(
          tester,
          isIncome: isIncome,
          isGuess: true,
        );
        if (isPicked) await pickWallet(tester, 'Everyday');
        for (final body in await saveAndReadBodies(
          tester,
          database,
          function: function,
        )) {
          expect(body['accountId'], _everydayId);
          expect(body['currencyIsFallback'], isPicked ? isNull : isTrue);
        }
      });
    }

    // The guessed currency itself can be picked too.
    for (final code in ['EUR', 'USD']) {
      testWidgets('$function does not call a picked $code a guess', (
        tester,
      ) async {
        final database = await openEntry(
          tester,
          isIncome: isIncome,
          isGuess: true,
        );
        await pickWallet(tester, 'No wallet');
        await pickCurrency(tester, '$code  ${code == 'EUR' ? '€' : r'$'}');
        for (final body in await saveAndReadBodies(
          tester,
          database,
          function: function,
        )) {
          expect(body['currency'], code);
          expect(body['accountId'], isNull);
          expect(body.containsKey('currencyIsFallback'), isFalse);
        }
      });
    }
  }
}
