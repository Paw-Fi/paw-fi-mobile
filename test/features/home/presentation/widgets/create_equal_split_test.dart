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
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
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

  Map<String, dynamic>? sent;

  @override
  Future<TransactionEditResult> updateExpense(
    String expenseId,
    Map<String, dynamic> updates, {
    Map<String, dynamic>? extraBody,
    ExpenseEntry? originalExpense,
    String? optimisticMerchantDomain,
  }) async {
    sent = extraBody;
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
  final expense = ExpenseEntry(
    id: '22222222-2222-4222-8222-222222222222',
    userId: 'owner',
    householdId: household.id,
    amountCents: 10000,
    currency: 'USD',
    category: 'coffee',
    date: date,
    createdAt: date,
    type: 'expense',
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

  Future<_Edit> saveNewSplit(
    WidgetTester tester,
    String type, {
    String? firstValue,
  }) async {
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
    ).thenAnswer((_) async => []);
    late _Edit edit;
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
        householdSplitsProvider.overrideWith((ref, _) => Stream.value([])),
        transactionEditProvider.overrideWith((ref) => edit = _Edit(ref)),
      ],
    );
    addTearDown(container.dispose);
    container.read(transactionEditProvider);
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
                  existingExpense: expense,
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

    final l10n = AppLocalizations.of(tester.element(find.text('Open')))!;
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    final create = find.text(l10n.createSplit);
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    final option = find.text(type);
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();

    if (firstValue != null) {
      final field = find.descendant(
        of: find.byType(CustomSplitEditor),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(field.first);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(field.first));
      await tester.pumpAndSettle();
      final keypad = find.byType(CalculatorKeypad);
      for (final digit in firstValue.split('')) {
        await tester.tap(
          find.descendant(of: keypad, matching: find.text(digit)),
        );
      }
      await tester.tap(
        find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
      );
      await tester.pumpAndSettle();
    }

    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return edit;
  }

  for (final type in ['Amount', 'Percent']) {
    testWidgets('a 50/50 split added to an expense is sent as equal: $type', (
      tester,
    ) async {
      final edit = await saveNewSplit(tester, type);
      expect(edit.sent?['customSplits'], {
        'splitType': 'equal',
        'memberSplits': [
          {'userId': 'owner'},
          {'userId': 'member'},
        ],
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  }

  for (final (type, value, message) in [
    ('Amount', '120', 'Split amounts must equal'),
    ('Percent', '120', 'Percentages must total 100%'),
  ]) {
    testWidgets('a split that does not add up is not sent: $type', (
      tester,
    ) async {
      final edit = await saveNewSplit(tester, type, firstValue: value);
      expect(edit.sent, isNull);
      expect(find.textContaining(message), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  }
}
