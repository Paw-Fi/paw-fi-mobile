import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Repository extends Mock implements HouseholdRepository {}

class _Edit extends TransactionEditNotifier {
  _Edit(super.ref);

  @override
  Future<TransactionEditResult> updateExpense(
    String expenseId,
    Map<String, dynamic> updates, {
    Map<String, dynamic>? extraBody,
    ExpenseEntry? originalExpense,
    String? optimisticMerchantDomain,
  }) async {
    return TransactionEditResult.saved;
  }
}

void main() {
  final date = DateTime(2026, 10, 3, 9);
  final household = Household(
    id: '11111111-1111-4111-8111-111111111111',
    name: 'Shared Space',
    ownerId: 'owner',
    currency: 'USD',
    autoSplitConfig: const {
      'splitType': 'percentage',
      'memberSplits': [
        {'userId': 'owner', 'percentage': 70},
        {'userId': 'member', 'percentage': 30},
      ],
    },
    createdAt: date,
    updatedAt: date,
  );
  final members = [
    for (final id in ['owner', 'member'])
      HouseholdMember(
        id: id,
        householdId: household.id,
        userId: id,
        userName: id,
        role: HouseholdRole.member,
        joinedAt: date,
        createdAt: date,
        updatedAt: date,
      ),
  ];
  ExpenseEntry incomeWith({String? splitGroupId}) => ExpenseEntry(
    id: '22222222-2222-4222-8222-222222222222',
    userId: 'owner',
    householdId: household.id,
    amountCents: 10000,
    currency: 'USD',
    category: 'salary',
    date: date,
    createdAt: date,
    type: 'income',
    splitGroupId: splitGroupId,
  );
  final income = incomeWith(splitGroupId: 'group');

  final split = ExpenseSplitGroup(
    id: 'group',
    householdId: household.id,
    expenseId: income.id,
    payerUserId: 'owner',
    splitType: SplitType.percentage,
    currency: 'USD',
    totalAmountCents: 10000,
    createdAt: date,
    updatedAt: date,
    isIncome: true,
    splitLines: [
      for (final (id, percentage) in [('owner', 70), ('member', 30)])
        ExpenseSplitLine(
          id: id,
          splitGroupId: 'group',
          userId: id,
          amountCents: percentage * 100,
          percentage: percentage.toDouble(),
          isSettled: false,
          createdAt: date,
          updatedAt: date,
        ),
    ],
  );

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
        (_) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  Future<ProviderContainer> open(
    WidgetTester tester,
    ExpenseEntry income,
    List<ExpenseSplitGroup> splits,
  ) async {
    SharedPreferences.setMockInitialValues({
      'selected_household_id:owner': household.id,
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = _Repository();
    when(
      () => repository.getUserHouseholds('owner'),
    ).thenAnswer((_) async => [household]);
    when(
      () => repository.getHouseholdMembers(household.id),
    ).thenAnswer((_) async => members);
    when(
      () => repository.getHouseholdSplits(householdId: household.id),
    ).thenAnswer((_) async => splits);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        householdRepositoryProvider.overrideWithValue(repository),
        preloadedUserHouseholdsProvider(
          'owner',
        ).overrideWith((ref) => [household]),
        householdScopeProvider.overrideWithValue(
          HouseholdScope(
            viewMode: ViewMode.household,
            selected: SelectedHouseholdState(
              householdId: household.id,
              household: household,
            ),
            portfolioHouseholdIds: const {},
          ),
        ),
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        householdSplitsProvider.overrideWith((ref, _) => Stream.value(splits)),
        transactionEditProvider.overrideWith(_Edit.new),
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
                  existingExpense: income,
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
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('an income that is not split is called an income', (
    tester,
  ) async {
    await open(tester, incomeWith(), []);

    expect(
      find.text(
        'This income is not yet split. Configure how to split it below.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('This expense'), findsNothing);
  });

  testWidgets('editing a shared income shows and queues no debt', (
    tester,
  ) async {
    final container = await open(tester, income, [split]);

    expect(find.textContaining('30.00'), findsOneWidget);
    expect(find.textContaining('Owes'), findsNothing);
    // Nobody paid: it was received.
    expect(find.text('Who received it?'), findsOneWidget);
    expect(find.text('Who paid?'), findsNothing);

    final option = find.text('Percent');
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    // The editor reports a change after a short pause.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final queued = container
        .read(householdOptimisticSplitsProvider)[household.id]!
        .single;
    expect(queued.splitType, SplitType.percentage);
    expect(queued.splitLines, hasLength(2));
    expect(queued.isIncome, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
