import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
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

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('drained manually'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

const _expenseId = '22222222-2222-4222-8222-222222222222';
const _everydayId = '33333333-3333-4333-8333-333333333333';
const _travelId = '44444444-4444-4444-8444-444444444444';
const _archivedId = '66666666-6666-4666-8666-666666666666';
const _spaceId = '11111111-1111-4111-8111-111111111111';
const _splitGroupId = '55555555-5555-4555-8555-555555555555';

final _date = DateTime(2026, 12, 9);

WalletEntity _wallet(
  String id,
  String name, {
  String? householdId,
  String currency = 'USD',
  bool isDefault = false,
}) => WalletEntity(
  id: id,
  userId: 'owner',
  householdId: householdId,
  name: name,
  icon: 'wallet',
  color: '#6B7280',
  currency: currency,
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: isDefault,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 0,
);

ExpenseEntry _expense({
  String id = _expenseId,
  String? walletId = _travelId,
  String? accountName,
  String type = 'expense',
  String? householdId,
  String? splitGroupId,
}) => ExpenseEntry(
  id: id,
  userId: 'owner',
  householdId: householdId,
  splitGroupId: splitGroupId,
  date: _date,
  amountCents: 1200,
  currency: 'USD',
  category: 'other',
  merchant: 'Blue Bottle',
  createdAt: DateTime.utc(2026, 12, 9, 9),
  type: type,
  walletId: walletId,
  accountName: accountName,
);

// Owner decision 2026-12-22 (OD19): editing a saved transaction also offers
// "No wallet". It is stored as an explicit null: the row stays and no longer
// counts in any wallet.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  Future<MonekoDatabase> openEdit(
    WidgetTester tester,
    ExpenseEntry expense, {
    bool unsynced = false,
    bool hasSpace = false,
    Object? spaceWalletsError,
    bool hasActiveWallets = true,
  }) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    if (unsynced) {
      await database.writeOptimisticTransaction(
        entry: expense,
        clientMutationId: 'create',
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'transaction': expense.toJson(),
          'requestBody': {
            'userId': 'owner',
            'idempotencyKey': 'create',
            'currency': expense.currency,
            'accountId': ?expense.walletId,
          },
        },
      );
    } else {
      await database.upsertTransactions([expense]);
    }

    final household = Household(
      id: _spaceId,
      name: 'Home',
      ownerId: 'owner',
      currency: 'USD',
      createdAt: _date,
      updatedAt: _date,
    );
    final isShared = expense.householdId != null;
    final repository = _Repository();
    when(
      () => repository.getUserHouseholds('owner'),
    ).thenAnswer((_) async => [household]);
    when(() => repository.getHouseholdMembers(_spaceId)).thenAnswer(
      (_) async => [
        for (final id in ['owner', 'member'])
          HouseholdMember(
            id: id,
            householdId: _spaceId,
            userId: id,
            userName: id,
            role: HouseholdRole.member,
            joinedAt: _date,
            createdAt: _date,
            updatedAt: _date,
          ),
      ],
    );
    final split = ExpenseSplitGroup(
      id: _splitGroupId,
      householdId: _spaceId,
      expenseId: _expenseId,
      payerUserId: 'owner',
      splitType: SplitType.equal,
      currency: 'USD',
      totalAmountCents: 1200,
      createdAt: _date,
      updatedAt: _date,
      splitLines: [
        for (final id in ['owner', 'member'])
          ExpenseSplitLine(
            id: 'line-$id',
            splitGroupId: _splitGroupId,
            userId: id,
            amountCents: 600,
            isSettled: false,
            createdAt: _date,
            updatedAt: _date,
          ),
      ],
    );
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'other'],
            incomeCategories: ['income', 'other'],
          ),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        householdRepositoryProvider.overrideWithValue(repository),
        preloadedUserHouseholdsProvider(
          'owner',
        ).overrideWith((ref) => isShared || hasSpace ? [household] : []),
        householdSplitsProvider.overrideWith((ref, _) => Stream.value([split])),
        householdScopeProvider.overrideWithValue(
          HouseholdScope(
            viewMode: isShared ? ViewMode.household : ViewMode.personal,
            selected: isShared
                ? SelectedHouseholdState(
                    householdId: _spaceId,
                    household: household,
                  )
                : const SelectedHouseholdState(),
            portfolioHouseholdIds: const {},
          ),
        ),
        walletsByCurrencyProvider.overrideWith((ref, query) async {
          // A wallet holds one currency in one Space.
          if (query.householdId != expense.householdId) {
            if (spaceWalletsError != null) throw spaceWalletsError;
            return [
              _wallet('space-cash', 'Cash', householdId: query.householdId),
              _wallet(
                'space-joint',
                'Joint',
                householdId: query.householdId,
                isDefault: true,
              ),
            ];
          }
          if (!hasActiveWallets) return [];
          return [
            _wallet(
              query.currency == 'USD' ? _travelId : 'other-travel',
              'Travel',
              householdId: query.householdId,
              currency: query.currency,
            ),
            _wallet(
              query.currency == 'USD' ? _everydayId : 'other-everyday',
              'Everyday',
              householdId: query.householdId,
              currency: query.currency,
              isDefault: true,
            ),
          ];
        }),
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
    return database;
  }

  Future<void> pickFrom(WidgetTester tester, String row, String option) async {
    final rowFinder = find.text(row);
    await tester.ensureVisible(rowFinder);
    await tester.tap(rowFinder);
    await tester.pumpAndSettle();
    final optionFinder = find.widgetWithText(ListTile, option);
    await tester.ensureVisible(optionFinder.first);
    await tester.tap(optionFinder.first);
    await tester.pumpAndSettle();
  }

  /// Changes the amount from 12.00 to 9.
  Future<void> editAmount(WidgetTester tester) async {
    final amount = find.textContaining('12', findRichText: true).first;
    await tester.ensureVisible(amount);
    await tester.tap(amount);
    await tester.pumpAndSettle();
    final keypad = find.byType(CalculatorKeypad);
    await tester.tap(
      find.descendant(
        of: keypad,
        matching: find.descendant(
          of: find.byType(InkWell),
          matching: find.text('9'),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> editNotes(WidgetTester tester) async {
    final row = find.text('Notes');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'With oat milk');
    await tester.tap(
      find.descendant(
        of: find.byType(MonekoSheetConfirmButton).last,
        matching: find.byType(IconButton),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pickCurrency(
    WidgetTester tester,
    String currency, {
    double scrollBy = -300,
  }) async {
    final row = find.text('Currency');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    final option = find.ancestor(
      of: find.textContaining('$currency  '),
      matching: find.byType(ListTile),
    );
    // The list opens at the current currency (USD), near its end.
    await tester.scrollUntilVisible(
      option,
      scrollBy,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    for (var turn = 0; turn < 20; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
  }

  /// Saves and returns the queued edit's `updates`, or null when none was
  /// queued.
  Future<Map<String, dynamic>?> save(
    WidgetTester tester,
    MonekoDatabase database,
  ) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    LocalMutationOutboxData? edit;
    for (var turn = 0; turn < 40 && edit == null; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      edit = (await database.getOutboxMutations())
          .where((mutation) => mutation.operation == 'update_transaction')
          .firstOrNull;
    }
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
    if (edit == null) return null;
    final payload = jsonDecode(edit.payloadJson) as Map<String, dynamic>;
    return Map<String, dynamic>.from(payload['updates'] as Map);
  }

  void expectUnassigned(Map<String, dynamic>? updates) {
    expect(updates, isNotNull);
    expect(updates!.containsKey('account_id'), isTrue);
    expect(updates['account_id'], isNull);
  }

  for (final (label, expense) in [
    ('expense', _expense(accountName: 'Travel')),
    ('income', _expense(accountName: 'Travel', type: 'income')),
    (
      'split expense',
      _expense(
        accountName: 'Travel',
        householdId: _spaceId,
        splitGroupId: _splitGroupId,
      ),
    ),
  ]) {
    testWidgets('a saved $label with a wallet can be edited to "No wallet"', (
      tester,
    ) async {
      final database = await openEdit(tester, expense);
      expect(find.text('Travel'), findsOneWidget);
      await pickFrom(tester, 'Wallet', 'No wallet');
      expect(find.text('No wallet'), findsOneWidget);
      expect(find.text('Travel'), findsNothing);

      expectUnassigned(await save(tester, database));

      // The row stays, without the wallet or its name.
      final stored = await database.getTransactionByIdOrClientRecordId(
        _expenseId,
      );
      expect(stored?.walletId, isNull);
      expect(stored?.accountName, isNull);
      expect(stored?.amountCents, 1200);
      expect(stored?.splitGroupId, expense.splitGroupId);
    });
  }

  testWidgets('a split expense can be moved to another wallet', (tester) async {
    final database = await openEdit(
      tester,
      _expense(householdId: _spaceId, splitGroupId: _splitGroupId),
    );
    await pickFrom(tester, 'Wallet', 'Everyday');

    expect((await save(tester, database))?['account_id'], _everydayId);
  });

  testWidgets('another wallet can still be picked after "No wallet"', (
    tester,
  ) async {
    final database = await openEdit(tester, _expense());
    await pickFrom(tester, 'Wallet', 'No wallet');
    await pickFrom(tester, 'Wallet', 'Everyday');
    expect(find.text('Everyday'), findsOneWidget);

    expect((await save(tester, database))?['account_id'], _everydayId);
  });

  testWidgets('"No wallet" stays chosen when the currency changes too', (
    tester,
  ) async {
    final database = await openEdit(tester, _expense());
    await pickFrom(tester, 'Wallet', 'No wallet');
    await pickCurrency(tester, 'EUR');
    expect(find.text('No wallet'), findsOneWidget);

    final updates = await save(tester, database);
    expect(updates?['currency'], 'EUR');
    expectUnassigned(updates);
  });

  testWidgets('changing the currency of a transaction without a wallet keeps '
      'it without one', (tester) async {
    final database = await openEdit(tester, _expense(walletId: null));
    await pickCurrency(tester, 'EUR');
    expect(find.text('No wallet'), findsOneWidget);

    // Omitting the wallet here lets the server bind its default one.
    final updates = await save(tester, database);
    expect(updates?['currency'], 'EUR');
    expectUnassigned(updates);
  });

  // The server refuses a wallet of another currency, and the entry with it: the
  // queued save keeps its own currency and wallet, and the edit that follows
  // moves both.
  testWidgets('changing the currency of an unsynced transaction never sends '
      'its old wallet with the new currency', (tester) async {
    final database = await openEdit(
      tester,
      _expense(id: 'optimistic_manual'),
      unsynced: true,
    );
    await pickCurrency(tester, 'EUR');
    expect(find.text('Everyday'), findsOneWidget);

    final updates = await save(tester, database);
    expect(updates?['currency'], 'EUR');
    expect(updates?['account_id'], 'other-everyday');
    final create = (await database.getOutboxMutations()).singleWhere(
      (mutation) => mutation.operation == 'create',
    );
    final body = (jsonDecode(create.payloadJson) as Map)['requestBody'] as Map;
    expect((body['currency'], body['accountId']), ('USD', _travelId));
  });

  for (final (label, walletId, picksNoWallet) in [
    ('without a wallet', null, false),
    ('with a wallet', _travelId, false),
    ('just set to "No wallet"', _travelId, true),
  ]) {
    testWidgets("moving a transaction $label to another Space shows and saves "
        "that Space's default wallet", (tester) async {
      final database = await openEdit(
        tester,
        _expense(walletId: walletId),
        hasSpace: true,
      );
      if (picksNoWallet) await pickFrom(tester, 'Wallet', 'No wallet');
      await pickFrom(tester, 'Space', 'Home · Shared Space');
      expect(find.text('Joint'), findsOneWidget);
      expect(find.text('No wallet'), findsNothing);

      final updates = await save(tester, database);
      expect(updates?['household_id'], _spaceId);
      expect(updates?['account_id'], 'space-joint');
    });
  }

  // Omitting the wallet would let the server bind one the user never saw.
  testWidgets("a transaction without a wallet stays without one when the new "
      "Space's wallets could not be shown", (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: null),
      hasSpace: true,
      spaceWalletsError: Exception('Failed host lookup: offline'),
    );
    await pickFrom(tester, 'Space', 'Home · Shared Space');

    final updates = await save(tester, database);
    expect(updates?['household_id'], _spaceId);
    expectUnassigned(updates);
  });

  testWidgets('"No wallet" can be picked in the new Space', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: null),
      hasSpace: true,
    );
    await pickFrom(tester, 'Space', 'Home · Shared Space');
    await pickFrom(tester, 'Wallet', 'No wallet');
    expect(find.text('No wallet'), findsOneWidget);

    final updates = await save(tester, database);
    expect(updates?['household_id'], _spaceId);
    expectUnassigned(updates);
  });

  testWidgets('looking at another Space and coming back keeps a transaction '
      'without a wallet as it was', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: null),
      hasSpace: true,
    );
    await pickFrom(tester, 'Space', 'Home · Shared Space');
    await pickFrom(tester, 'Space', 'Personal');
    expect(find.text('No wallet'), findsOneWidget);

    expect(await save(tester, database), isNull);
  });

  testWidgets('an unsynced transaction shown without a wallet can be set to '
      '"No wallet" for good', (tester) async {
    final database = await openEdit(
      tester,
      _expense(id: 'optimistic_ai', walletId: null),
      unsynced: true,
    );
    await pickFrom(tester, 'Wallet', 'No wallet');

    expectUnassigned(await save(tester, database));
  });

  testWidgets('an unchanged transaction without a wallet sends no edit', (
    tester,
  ) async {
    final database = await openEdit(tester, _expense(walletId: null));
    expect(await save(tester, database), isNull);
  });

  // The wallet list only holds active wallets. A row in an archived one keeps
  // it: binding another moves money, and the server refuses the archived id.
  for (final (label, expense) in [
    ('expense', _expense(walletId: _archivedId, accountName: 'Old card')),
    (
      'income',
      _expense(walletId: _archivedId, accountName: 'Old card', type: 'income'),
    ),
    (
      'split expense',
      _expense(
        walletId: _archivedId,
        accountName: 'Old card',
        householdId: _spaceId,
        splitGroupId: _splitGroupId,
      ),
    ),
  ]) {
    for (final hasActiveWallets in [true, false]) {
      testWidgets('editing the notes of an $label in an archived wallet '
          'keeps that wallet (other wallets: $hasActiveWallets)', (
        tester,
      ) async {
        final database = await openEdit(
          tester,
          expense,
          hasActiveWallets: hasActiveWallets,
        );
        expect(find.text('Old card'), findsOneWidget);
        expect(find.text('Everyday'), findsNothing);
        await editNotes(tester);

        final updates = await save(tester, database);
        expect(updates, isNotNull);
        expect(updates!.containsKey('account_id'), isFalse);
        final stored = await database.getTransactionByIdOrClientRecordId(
          _expenseId,
        );
        expect(stored?.walletId, _archivedId);
        expect(stored?.accountName, 'Old card');
      });
    }
  }

  // The server's split writer refuses an archived wallet, even an unchanged
  // one, and that refusal would be retried forever.
  testWidgets('changing the amount of a split expense in an archived wallet '
      'asks for a wallet first', (tester) async {
    final database = await openEdit(
      tester,
      _expense(
        walletId: _archivedId,
        accountName: 'Old card',
        householdId: _spaceId,
        splitGroupId: _splitGroupId,
      ),
    );
    await editAmount(tester);
    await tapSave(tester);
    expect(find.text('Choose a wallet in this currency.'), findsOneWidget);
    expect(await database.getOutboxMutations(), isEmpty);

    await tester.pump(const Duration(seconds: 8));
    await pickFrom(tester, 'Wallet', 'Everyday');
    final updates = await save(tester, database);
    expect(updates?['amount_cents'], 900);
    expect(updates?['account_id'], _everydayId);
  });

  testWidgets('changing the amount of an unsplit expense keeps its archived '
      'wallet', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
    );
    await editAmount(tester);

    final updates = await save(tester, database);
    expect(updates?['amount_cents'], 900);
    expect(updates!.containsKey('account_id'), isFalse);
  });

  testWidgets('an unchanged transaction in an archived wallet sends no edit', (
    tester,
  ) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
    );
    expect(await save(tester, database), isNull);
  });

  testWidgets('an archived wallet can be left for another one and picked '
      'again', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
    );
    await pickFrom(tester, 'Wallet', 'Everyday');
    expect(find.text('Old card'), findsNothing);
    await pickFrom(tester, 'Wallet', 'Old card');
    expect(find.text('Old card'), findsOneWidget);

    expect(await save(tester, database), isNull);
  });

  testWidgets('a transaction in an archived wallet can move to another '
      'wallet', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
    );
    await pickFrom(tester, 'Wallet', 'Everyday');

    expect((await save(tester, database))?['account_id'], _everydayId);
  });

  testWidgets('a transaction in an archived wallet can be set to "No wallet" '
      'where the currency has no other wallet', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
      hasActiveWallets: false,
    );
    await pickFrom(tester, 'Wallet', 'No wallet');
    expect(find.text('No wallet'), findsOneWidget);

    expectUnassigned(await save(tester, database));
  });

  testWidgets('changing the currency of a transaction in an archived wallet '
      "moves it to that currency's default wallet", (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
    );
    await pickCurrency(tester, 'EUR');
    expect(find.text('Everyday'), findsOneWidget);

    final updates = await save(tester, database);
    expect(updates?['currency'], 'EUR');
    expect(updates?['account_id'], 'other-everyday');
  });

  // Sent alone, the same currency makes the server bind its default wallet.
  testWidgets('trying another currency and coming back keeps the archived '
      'wallet', (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
    );
    await pickCurrency(tester, 'EUR');
    await pickCurrency(tester, 'USD', scrollBy: 300);
    expect(find.text('Old card'), findsOneWidget);
    await editNotes(tester);

    final updates = await save(tester, database);
    expect(updates, isNotNull);
    expect(updates!.keys, isNot(contains('currency')));
    expect(updates.keys, isNot(contains('account_id')));
  });

  testWidgets('moving a transaction in an archived wallet to another Space '
      "saves that Space's default wallet", (tester) async {
    final database = await openEdit(
      tester,
      _expense(walletId: _archivedId, accountName: 'Old card'),
      hasSpace: true,
    );
    await pickFrom(tester, 'Space', 'Home · Shared Space');
    expect(find.text('Joint'), findsOneWidget);

    final updates = await save(tester, database);
    expect(updates?['household_id'], _spaceId);
    expect(updates?['account_id'], 'space-joint');
  });

  testWidgets('editing another field never sends an unchanged wallet', (
    tester,
  ) async {
    // It may have been archived, or changed elsewhere, since this list loaded.
    final database = await openEdit(tester, _expense(accountName: 'Travel'));
    await editNotes(tester);

    final updates = await save(tester, database);
    expect(updates, isNotNull);
    expect(updates!.containsKey('account_id'), isFalse);
  });
}
