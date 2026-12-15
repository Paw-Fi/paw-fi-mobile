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
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _FakePockets extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _FakePockets(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PocketEnvelope _pocket(String id, String lineage, String name) =>
    PocketEnvelope(
      id: id,
      name: name,
      budgetAmountCents: 10000,
      spent: 0,
      currency: 'USD',
      rolloverGroupId: lineage,
      lastUpdated: DateTime(2026, 12),
      calculationMode: 'v2',
    );

PocketsState _pockets({bool admitted = true}) =>
    PocketsState.initial().copyWith(
      isLoading: false,
      currency: 'USD',
      features: admitted
          ? const PocketFeatures(
              transactionAssignments: true,
              membersCapable: true,
            )
          : PocketFeatures.none,
      saved: [
        _pocket('env-g', 'lineage-g', 'Groceries'),
        _pocket('env-t', 'lineage-t', 'Travel'),
      ],
    );

const _fixedGroceries = AiInputPocketContext(
  pocket: AiInputPocket(
    id: 'lineage-g',
    name: 'Groceries',
    color: '#22AA44',
    isFixed: true,
  ),
  accountType: ActiveWalletType.personal,
  householdId: null,
);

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    directCalls.clear();
    saveResponse = Completer<http.Response>();
  });

  Future<MonekoDatabase> openEntry(
    WidgetTester tester, {
    AiInputPocketContext? pocketContext,
    bool admitted = true,
    bool isIncome = false,
  }) async {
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
        homePeriodNowProvider.overrideWithValue(DateTime(2026, 12, 9)),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
        pocketsProvider.overrideWith(
          (ref, params) => _FakePockets(_pockets(admitted: admitted)),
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
                  newExpense: ParsedExpense(
                    isIncome: isIncome,
                    amount: 12,
                    category: isIncome ? 'income' : 'other',
                    currency: 'EUR',
                    currencySymbol: '€',
                    date: DateTime(2026, 12, 9),
                    merchant: 'Corner shop',
                  ),
                  pocketContext: pocketContext,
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

  /// Saves, then returns the queued outbox body and the direct request body.
  Future<(Map<String, dynamic>, Map<String, dynamic>)> save(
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
    final mutations = await database.getOutboxMutations();
    final create = mutations.singleWhere(
      (mutation) => mutation.operation == 'create',
    );
    final payload = jsonDecode(create.payloadJson) as Map<String, dynamic>;
    expect(payload['functionName'], function);
    final queued = Map<String, dynamic>.from(payload['requestBody'] as Map);
    final direct = directCalls[function];
    expect(direct, isNotNull);

    final pending = pendingPocketAssignmentsFromOutbox(
      mutations,
      userId: 'owner',
    );
    if (queued['pocketId'] != null) {
      expect(pending.single.expenseId, create.entityId);
      expect(pending.single.pocketId, queued['pocketId']);
      expect(pending.single.state, PocketAssignmentState.include);
    } else {
      expect(pending, isEmpty);
    }

    saveResponse.complete(http.Response('{}', 503));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
    return (queued, direct!);
  }

  testWidgets('from a Pocket: the Pocket is shown fixed and saved atomically '
      'with the expense, in any currency', (tester) async {
    final database = await openEntry(tester, pocketContext: _fixedGroceries);
    final pocketRow = find.text('Groceries');
    await tester.ensureVisible(pocketRow.first);
    expect(find.text('Pocket'), findsOneWidget);
    expect(find.text('Pocket (optional)'), findsNothing);

    final (queued, direct) = await save(tester, database);
    for (final body in [queued, direct]) {
      expect(body['pocketId'], 'lineage-g');
      expect(body['currency'], 'EUR');
      expect(body.containsKey('householdId'), isFalse);
    }
  });

  testWidgets('from Home: automatic tracking can be overridden', (
    tester,
  ) async {
    final database = await openEntry(tester);
    final row = find.text('Pocket (optional)');
    await tester.ensureVisible(row);
    expect(find.text('Track automatically'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel').last);
    await tester.pumpAndSettle();
    expect(find.text('Travel'), findsOneWidget);

    final (queued, direct) = await save(tester, database);
    for (final body in [queued, direct]) {
      expect(body['pocketId'], 'lineage-t');
    }
  });

  testWidgets('from Home: switching back to automatic clears the override', (
    tester,
  ) async {
    final database = await openEntry(tester);
    final row = find.text('Pocket (optional)');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel').last);
    await tester.pumpAndSettle();
    expect(find.text('Travel'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Track automatically').last);
    await tester.pumpAndSettle();
    expect(find.text('Track automatically'), findsOneWidget);

    final (queued, direct) = await save(tester, database);
    expect(queued.containsKey('pocketId'), isFalse);
    expect(direct.containsKey('pocketId'), isFalse);
  });

  testWidgets('without admission nothing changes', (tester) async {
    final database = await openEntry(tester, admitted: false);
    expect(find.text('Pocket (optional)'), findsNothing);
    final (queued, direct) = await save(tester, database);
    expect(queued.containsKey('pocketId'), isFalse);
    expect(direct.containsKey('pocketId'), isFalse);
  });

  testWidgets('income is never added to a Pocket', (tester) async {
    final database = await openEntry(
      tester,
      pocketContext: _fixedGroceries,
      isIncome: true,
    );
    expect(find.text('Pocket'), findsNothing);
    final (queued, direct) = await save(
      tester,
      database,
      function: 'save-income',
    );
    expect(queued.containsKey('pocketId'), isFalse);
    expect(direct.containsKey('pocketId'), isFalse);
  });
}
