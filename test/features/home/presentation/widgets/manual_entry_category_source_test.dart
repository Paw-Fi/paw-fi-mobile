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
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _otherSpace = '11111111-1111-4111-8111-111111111111';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

LocalCategoryPreference _preference({
  String userId = 'owner',
  String? householdId,
  String label = 'blue  BOTTLE',
  String category = 'groceries',
}) => LocalCategoryPreference(
  userId: userId,
  householdId: householdId,
  id: 'pref-$label',
  transactionType: 'expense',
  anchorKind: 'merchant',
  label: label,
  category: category,
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The direct `save-expense` / `save-income` calls, held open so the queued
  // outbox body can be read before the server answers.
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    directCalls.clear();
    saveResponse = Completer<http.Response>();
  });

  Future<MonekoDatabase> openEntry(
    WidgetTester tester, {
    List<LocalCategoryPreference> personal = const [],
    List<LocalCategoryPreference> otherSpace = const [],
    String? merchant = 'Blue Bottle',
    String? description,
    bool isIncome = false,
  }) async {
    // Tall enough for the category picker's options to clear its search bar.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.replaceCategoryPreferencesFromRemote(
      userId: 'owner',
      householdId: null,
      preferences: personal,
      rememberedDescriptions: const [],
    );
    await database.replaceCategoryPreferencesFromRemote(
      userId: 'owner',
      householdId: _otherSpace,
      preferences: otherSpace,
      rememberedDescriptions: const [],
    );
    // Merchant history that the removed save-time prediction would have used.
    final history = DateTime(2026, 11, 1);
    await database.upsertTransactions([
      for (var index = 0; index < 4; index++)
        ExpenseEntry(
          id: '22222222-2222-4222-8222-22222222222$index',
          userId: 'owner',
          amountCents: 500,
          currency: 'USD',
          category: 'groceries',
          merchant: 'Blue Bottle',
          date: history,
          createdAt: history,
          type: 'expense',
        ),
    ]);

    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['coffee', 'groceries', 'other'],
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
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUnifiedTransactionSheet(
                  context,
                  newExpense: ParsedExpense(
                    isIncome: isIncome,
                    amount: 12,
                    category: isIncome ? 'income' : 'other',
                    currency: 'USD',
                    currencySymbol: '\$',
                    date: DateTime(2026, 12, 9),
                    merchant: merchant,
                    description: description,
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

  Future<void> pickCategory(WidgetTester tester, String label) async {
    final category = find.text('Category');
    await tester.ensureVisible(category);
    await tester.tap(category);
    await tester.pumpAndSettle();
    final option = find.text(label).last;
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
  }

  /// Saves, then returns the queued outbox body and the direct request body.
  Future<(Map<String, dynamic>, Map<String, dynamic>)> saveAndReadBodies(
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
    // The local write, the outbox read and the request cross real and fake
    // async boundaries; give each a turn.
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
    expect(payload['functionName'], function);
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
    return (queued, direct!);
  }

  testWidgets('an untouched picker sends "default" and is never replaced from '
      'merchant history', (tester) async {
    final database = await openEntry(tester);
    expect(find.text('Other'), findsWidgets);

    final (queued, direct) = await saveAndReadBodies(tester, database);
    for (final body in [queued, direct]) {
      expect(body['category'], 'other');
      expect(body['categorySource'], 'default');
      expect(body['merchant'], 'Blue Bottle');
    }
  });

  testWidgets(
    'a matching remembered category is shown before saving and sent as '
    '"suggested"',
    (tester) async {
      final database = await openEntry(tester, personal: [_preference()]);
      // Visible in the picker row before the user saves.
      expect(find.text('Groceries'), findsOneWidget);

      final (queued, direct) = await saveAndReadBodies(tester, database);
      for (final body in [queued, direct]) {
        expect(body['category'], 'groceries');
        expect(body['categorySource'], 'suggested');
      }
    },
  );

  testWidgets('a new entry asks the server to confirm it to the saver only', (
    tester,
  ) async {
    final database = await openEntry(tester);

    final (queued, direct) = await saveAndReadBodies(tester, database);
    for (final body in [queued, direct]) {
      expect(body['actorNotification'], {'version': 1});
    }
  });

  testWidgets('a deliberate "Other" is kept and sent as "user"', (
    tester,
  ) async {
    final database = await openEntry(tester, personal: [_preference()]);
    expect(find.text('Groceries'), findsOneWidget);
    await pickCategory(tester, 'Other');
    expect(find.text('Groceries'), findsNothing);

    final (queued, direct) = await saveAndReadBodies(tester, database);
    for (final body in [queued, direct]) {
      expect(body['category'], 'other');
      expect(body['categorySource'], 'user');
    }
  });

  testWidgets('a category the user picks is sent as "user"', (tester) async {
    final database = await openEntry(tester);
    await pickCategory(tester, 'Groceries');

    final (queued, direct) = await saveAndReadBodies(tester, database);
    for (final body in [queued, direct]) {
      expect(body['category'], 'groceries');
      expect(body['categorySource'], 'user');
    }
  });

  testWidgets('another Space or another user never pre-fills this entry', (
    tester,
  ) async {
    final database = await openEntry(
      tester,
      otherSpace: [_preference(householdId: _otherSpace)],
    );
    await database.replaceCategoryPreferencesFromRemote(
      userId: 'someone-else',
      householdId: null,
      preferences: [_preference(userId: 'someone-else')],
      rememberedDescriptions: const [],
    );
    expect(find.text('Groceries'), findsNothing);

    final (queued, direct) = await saveAndReadBodies(tester, database);
    for (final body in [queued, direct]) {
      expect(body['category'], 'other');
      expect(body['categorySource'], 'default');
    }
  });

  testWidgets('a non-Latin remembered merchant pre-fills its category', (
    tester,
  ) async {
    final database = await openEntry(
      tester,
      merchant: 'セブンイレブン',
      personal: [_preference(label: 'セブンイレブン', category: 'groceries')],
    );
    expect(find.text('Groceries'), findsOneWidget);

    final (queued, direct) = await saveAndReadBodies(tester, database);
    for (final body in [queued, direct]) {
      expect(body['category'], 'groceries');
      expect(body['categorySource'], 'suggested');
      expect(body['merchant'], 'セブンイレブン');
    }
  });

  testWidgets('income entries queue categorySource for save-income', (
    tester,
  ) async {
    final database = await openEntry(tester, isIncome: true, merchant: null);
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump(const Duration(milliseconds: 400));

    // Income has one request body: the queued one the outbox sends.
    final create = (await database.getOutboxMutations()).singleWhere(
      (mutation) => mutation.operation == 'create',
    );
    final payload = jsonDecode(create.payloadJson) as Map<String, dynamic>;
    expect(payload['functionName'], 'save-income');
    expect(payload['requestBody']['category'], 'income');
    expect(payload['requestBody']['categorySource'], 'default');
    expect(payload['requestBody']['actorNotification'], {'version': 1});
    // The outbox sends that body; a retryable answer leaves it queued.
    saveResponse.complete(http.Response('{}', 503));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });
}
