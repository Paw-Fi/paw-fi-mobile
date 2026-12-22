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
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_vi.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

// Ticket: a Vietnamese user tapped save on a new manual entry before entering
// an amount and got an error toast offering "Report issue".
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
        if (function == 'save-expense') {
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    directCalls.clear();
    saveResponse = Completer<http.Response>();
  });

  Future<MonekoDatabase> openManualEntry(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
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
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('vi'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                // The same draft the manual-entry action opens.
                onPressed: () => showUnifiedTransactionSheet(
                  context,
                  newExpense: ParsedExpense(
                    amount: 0,
                    category: 'other',
                    currency: 'VND',
                    currencySymbol: '₫',
                    date: DateTime(2026, 12, 19),
                  ),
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

  Future<void> tapSave(WidgetTester tester) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
  }

  testWidgets('saving without an amount opens the amount keypad and offers no '
      'issue report; a VND amount then saves in full', (tester) async {
    final database = await openManualEntry(tester);
    final vi = AppLocalizationsVi();

    await tapSave(tester);

    expect(find.text(vi.pleaseEnterAValidAmountGreaterThan0), findsOneWidget);
    expect(find.text(vi.reportIssue), findsNothing);
    expect(find.byType(CalculatorKeypad), findsOneWidget);
    expect(await database.getOutboxMutations(), isEmpty);
    expect(directCalls, isEmpty);

    // 250000 VND typed on the keypad (Vietnamese decimal key is ",").
    expect(find.text(','), findsOneWidget);
    for (final digit in ['2', '5', '0', '0', '0', '0']) {
      await tester.tap(
        find.descendant(
          of: find.byType(CalculatorKeypad),
          matching: find.text(digit),
        ),
      );
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(find.byType(CalculatorKeypad), findsNothing);

    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    for (
      var turn = 0;
      turn < 20 && directCalls['save-expense'] == null;
      turn++
    ) {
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
    expect(payload['requestBody']['amount'], 250000);
    expect(payload['requestBody']['currency'], 'VND');

    saveResponse.complete(http.Response('{}', 503));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });
}
