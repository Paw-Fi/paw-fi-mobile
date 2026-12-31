import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/utils/member_spending_attribution.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'creator', email: 'c@example.com');
}

class _Repository extends Mock implements HouseholdRepository {}

const _flat = '11111111-1111-4111-8111-111111111111';
const _trip = '22222222-2222-4222-8222-222222222222';
final _date = DateTime(2026, 12, 9);

Household _space(String id, String name, {required bool autoSplit}) =>
    Household(
      id: id,
      name: name,
      ownerId: 'creator',
      currency: 'USD',
      autoSplitEnabled: autoSplit,
      createdAt: _date,
      updatedAt: _date,
    );

/// Owner decision 2026-12-31: where automatic splitting is off, everybody in
/// the Space sees a new entry and its creator bears all of it.
void main() {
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
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          request.url.path.contains('/functions/') ? 503 : 200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });

  late ProviderContainer container;
  late MonekoDatabase database;
  late List<Household> spaces;

  Future<void> open(
    WidgetTester tester, {
    required bool autoSplit,
    bool isIncome = false,
  }) async {
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final flat = _space(_flat, 'Flat', autoSplit: autoSplit);
    spaces = [flat, _space(_trip, 'Trip', autoSplit: false)];
    final repository = _Repository();
    when(
      () => repository.getUserHouseholds('creator'),
    ).thenAnswer((_) async => spaces);
    when(() => repository.getHouseholdMembers(any())).thenAnswer(
      (call) async => [
        for (final id in ['creator', 'partner'])
          HouseholdMember(
            id: 'member-$id',
            householdId: call.positionalArguments.single as String,
            userId: id,
            userName: id,
            role: HouseholdRole.member,
            joinedAt: _date,
            createdAt: _date,
            updatedAt: _date,
          ),
      ],
    );
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        sharedPreferencesProvider.overrideWithValue(preferences),
        householdRepositoryProvider.overrideWithValue(repository),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'other'],
            incomeCategories: ['income', 'other'],
          ),
        ),
        preloadedUserHouseholdsProvider(
          'creator',
        ).overrideWith((ref) => spaces),
        householdScopeProvider.overrideWithValue(
          HouseholdScope(
            viewMode: ViewMode.household,
            selected: SelectedHouseholdState(
              householdId: _flat,
              household: flat,
            ),
            portfolioHouseholdIds: const {},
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
                    amount: 100,
                    category: 'other',
                    currency: 'USD',
                    currencySymbol: r'$',
                    date: _date,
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
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  /// Saves; what the outbox sends, and what each member bears until then.
  Future<(Map<String, dynamic>, Map<String, int>)> save(
    WidgetTester tester,
  ) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final create = (await database.getOutboxMutations()).singleWhere(
      (mutation) => mutation.operation == 'create',
    );
    final entry = await database.getTransactionByIdOrClientRecordId(
      create.entityId,
    );
    final shares = computeSplitAwareMemberSpendingTotals(
      transactions: [entry!],
      from: _date,
      to: _date,
      splits: [
        ...?container.read(
          householdOptimisticSplitsProvider,
        )[entry.householdId],
      ],
      selectedCurrency: 'USD',
    ).totalSpentByUserCents;
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    final payload = jsonDecode(create.payloadJson) as Map<String, dynamic>;
    return (payload['requestBody'] as Map<String, dynamic>, shares);
  }

  for (final isIncome in [false, true]) {
    testWidgets('a new ${isIncome ? 'income' : 'expense'} is not split unless '
        'asked for', (tester) async {
      await open(tester, autoSplit: false, isIncome: isIncome);
      expect(find.byType(CustomSplitEditor), findsNothing);
      expect(find.text('Create Split'), findsOneWidget);

      final (body, shares) = await save(tester);
      expect(body['householdId'], _flat);
      expect(body.keys, isNot(contains('customSplits')));
      expect(body.keys, isNot(contains('payerUserId')));
      expect(shares, isIncome ? isEmpty : {'creator': 10000});
    });
  }

  testWidgets('it is split when the user asks for it', (tester) async {
    await open(tester, autoSplit: false);
    await tap(tester, find.text('Create Split'));
    expect(find.byType(CustomSplitEditor), findsOneWidget);

    final (body, shares) = await save(tester);
    expect((body['customSplits'] as Map)['splitType'], 'equal');
    expect(body['payerUserId'], 'creator');
    expect(shares, {'creator': 5000, 'partner': 5000});
  });

  testWidgets('a split of one Space does not follow to one that makes none', (
    tester,
  ) async {
    await open(tester, autoSplit: true);
    expect(find.byType(CustomSplitEditor), findsOneWidget);
    await tap(tester, find.text('Space'));
    await tap(tester, find.text('Trip · Shared Space').last);
    expect(find.byType(CustomSplitEditor), findsNothing);

    final (body, shares) = await save(tester);
    expect(body['householdId'], _trip);
    expect(body.keys, isNot(contains('customSplits')));
    expect(shares, {'creator': 10000});
  });

  testWidgets(
    'the equal split shown before the setting was known is not sent',
    (tester) async {
      await open(tester, autoSplit: true);
      expect(find.byType(CustomSplitEditor), findsOneWidget);
      spaces = [_space(_flat, 'Flat', autoSplit: false)];
      await container.read(userHouseholdsProvider('creator').notifier).load();

      final (body, shares) = await save(tester);
      expect(body['householdId'], _flat);
      expect(body.keys, isNot(contains('customSplits')));
      expect(shares, {'creator': 10000});
    },
  );

  testWidgets('a payer chosen before the setting was known is kept', (
    tester,
  ) async {
    await open(tester, autoSplit: true);
    tester
        .widget<GroupSplitEditorSection>(find.byType(GroupSplitEditorSection))
        .onPayerChanged('partner');
    await tester.pump();
    spaces = [_space(_flat, 'Flat', autoSplit: false)];
    await container.read(userHouseholdsProvider('creator').notifier).load();

    final (body, _) = await save(tester);
    expect(body['payerUserId'], 'partner');
    expect((body['customSplits'] as Map)['splitType'], 'equal');
  });

  testWidgets('with automatic splitting on it is split', (tester) async {
    await open(tester, autoSplit: true);
    expect(find.text('Create Split'), findsNothing);

    final (body, shares) = await save(tester);
    expect((body['customSplits'] as Map)['splitType'], 'equal');
    expect(shares, {'creator': 5000, 'partner': 5000});
  });
}
