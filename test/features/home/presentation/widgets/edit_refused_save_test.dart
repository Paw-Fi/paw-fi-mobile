import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/pocket_save_review_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _id = 'optimistic_refused';
const _key = 'mobile:optimistic_refused';
const _space = 'space-1';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Members implements HouseholdRepository {
  _Members({this.fails = false});
  final bool fails;

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async {
    if (fails) throw const SocketException('offline');
    return [
      for (final id in ['owner', 'partner', 'child'])
        HouseholdMember(
          id: 'member-$id',
          householdId: householdId,
          userId: id,
          role: HouseholdRole.member,
          joinedAt: DateTime(2026),
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Edit on a refused entry opens the entry form with everything as it was
/// entered; saving corrects the same queued row under the same key.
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
        (request) async => http.Response(
          request.url.pathSegments.last.startsWith('save-') ? '{}' : '[]',
          request.url.pathSegments.last.startsWith('save-') ? 503 : 200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  /// Holds [body], opens its review and taps Edit.
  Future<MonekoDatabase> openEditor(
    WidgetTester tester, {
    Map<String, dynamic> body = const {},
    Map<String, dynamic> extraPayload = const {},
    bool isIncome = false,
    bool membersFail = false,
    bool walletsLoad = true,
    int? editedAmountCents,
  }) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    db.bindTransactionSession('owner');
    final entry = ExpenseEntry(
      id: _id,
      userId: 'owner',
      householdId: body['householdId'] as String?,
      amountCents: 9000,
      currency: 'EUR',
      date: DateTime(2026, 12, 7),
      createdAt: DateTime.utc(2026, 12, 7, 9, 30, 15),
      category: 'groceries',
      merchant: '午饭',
      rawText: '和同事',
      walletId: body['accountId'] as String?,
      type: isIncome ? 'income' : 'expense',
    );
    final held = await tester.runAsync(() async {
      await db.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: _key,
        operation: 'create',
        payload: {
          'functionName': isIncome ? 'save-income' : 'save-expense',
          'requestBody': {
            'userId': 'owner',
            'clientRecordId': _id,
            'clientMutationId': _key,
            'idempotencyKey': _key,
            'amount': 90,
            'currency': 'EUR',
            'category': 'groceries',
            'categorySource': 'suggested',
            'merchant': '午饭',
            'description': '和同事',
            'date': '2026-12-07',
            'clientCreatedAt': '2026-12-07T09:30:15.000Z',
            ...body,
          },
          'transaction': entry.toJson(),
          ...extraPayload,
        },
      );
      await db.markMutationNeedsReviewIfPayloadMatches(
        clientMutationId: _key,
        expectedPayloadJson: (await db.getOutboxMutations()).single.payloadJson,
        error: const ManualReviewLocalMutationException(saveRefusedCode),
      );
      if (editedAmountCents != null) {
        // Made offline, before the refusal; it waits for the create.
        await db.writeOptimisticTransactionUpdate(
          originalEntry: entry,
          updatedEntry: entry.copyWith(amountCents: editedAmountCents),
          clientMutationId: 'mobile:edit',
          payload: {
            'userId': 'owner',
            'expenseId': _id,
            'updates': {'amount_cents': editedAmountCents},
          },
        );
      }
      return (await db.getReviewedTransactionCreates('owner')).single;
    });
    final preferences = await SharedPreferences.getInstance();
    final space = Household(
      id: _space,
      name: 'Home',
      ownerId: 'owner',
      currency: 'EUR',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appPreferredTimezoneProvider.overrideWithValue('UTC'),
        localDatabaseProvider.overrideWith((ref) async => db),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'other'],
            incomeCategories: ['income', 'other'],
          ),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        preloadedUserHouseholdsProvider('owner').overrideWith((ref) => [space]),
        householdRepositoryProvider.overrideWithValue(
          _Members(fails: membersFail),
        ),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        walletsByCurrencyProvider.overrideWith(
          (ref, query) async => [
            if (!walletsLoad) ...await Completer<List<WalletEntity>>().future,
            for (final id in ['wallet-main', 'wallet-chosen'])
              WalletEntity(
                id: id,
                userId: 'owner',
                householdId: query.householdId,
                name: id,
                icon: 'wallet',
                color: '#000000',
                currency: 'EUR',
                openingBalanceCents: 0,
                goalAmountCents: null,
                isDefault: id == 'wallet-main',
                isSystem: false,
                isArchived: false,
                currentBalanceCents: 0,
              ),
          ],
        ),
        homePeriodNowProvider.overrideWithValue(DateTime(2026, 12, 9)),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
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
                onPressed: () => PocketSaveReviewSheet.show(context, held!),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Not saved yet'), findsOneWidget);
    expect(find.text('Could not be saved'), findsOneWidget);
    expect(find.textContaining('午饭'), findsOneWidget);
    expect(find.textContaining('Dec 7, 2026'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Not saved yet'), findsNothing);
    return db;
  }

  /// Saves the form; returns the single outbox row's payload.
  Future<Map<String, dynamic>> save(
    WidgetTester tester,
    MonekoDatabase db,
  ) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    for (var turn = 0; turn < 10; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
    final row = (await db.getOutboxMutations()).singleWhere(
      (mutation) => mutation.operation == 'create',
    );
    expect(row.clientMutationId, _key);
    expect(row.entityId, _id);
    expect(row.status, isNot(localMutationStatusNeedsReview));
    return jsonDecode(row.payloadJson) as Map<String, dynamic>;
  }

  testWidgets('the entry keeps what was entered and its save key', (
    tester,
  ) async {
    final db = await openEditor(
      tester,
      body: {'accountId': 'wallet-chosen'},
      extraPayload: {'aiCaptureId': 'capture-1'},
    );
    expect(find.text('wallet-chosen'), findsOneWidget);
    final payload = await save(tester, db);
    final sent = payload['requestBody'] as Map;
    expect(sent['idempotencyKey'], _key);
    expect(sent['amount'], 90);
    expect(sent['currency'], 'EUR');
    expect(sent['merchant'], '午饭');
    expect(sent['description'], '和同事');
    expect(sent['category'], 'groceries');
    expect(sent['categorySource'], 'suggested');
    expect(sent['date'], '2026-12-07');
    expect(sent['clientCreatedAt'], '2026-12-07T09:30:15.000Z');
    expect(sent['accountId'], 'wallet-chosen');
    expect(sent.containsKey('householdId'), isFalse);
    expect(payload['aiCaptureId'], 'capture-1');
    final rows = await db.getTransactionsFeedItems(
      const LocalTransactionsFeedQuery(userId: 'owner', householdId: null),
    );
    expect(rows.map((row) => row.id), [_id]);
    expect(rows.single.clientMutationId, _key);
  });

  testWidgets('the wallet is kept when the wallets have not loaded yet', (
    tester,
  ) async {
    final db = await openEditor(
      tester,
      walletsLoad: false,
      body: {'accountId': 'wallet-chosen'},
    );
    final sent = (await save(tester, db))['requestBody'] as Map;
    expect(sent['accountId'], 'wallet-chosen');
  });

  testWidgets('an edit made before the refusal is shown and saved with it', (
    tester,
  ) async {
    final db = await openEditor(tester, editedAmountCents: 12000);
    final sent = (await save(tester, db))['requestBody'] as Map;
    expect(sent['amount'], 120);
    expect(
      (await db.getOutboxMutation('mobile:edit'))?.status,
      localMutationStatusCancelled,
      reason: 'sent later it would undo the correction',
    );
  });

  testWidgets('the Pocket is kept when the Pockets cannot be shown', (
    tester,
  ) async {
    final db = await openEditor(
      tester,
      body: {'pocketId': 'pocket-1'},
      extraPayload: {
        'pocketSelection': {'id': 'pocket-1', 'name': 'Lunch'},
      },
    );
    final sent = (await save(tester, db))['requestBody'] as Map;
    expect(sent['pocketId'], 'pocket-1');
  });

  testWidgets('a Private Space entry stays there before the Spaces load', (
    tester,
  ) async {
    final db = await openEditor(
      tester,
      body: {'householdId': 'private-1', 'isPortfolio': true},
    );
    final sent = (await save(tester, db))['requestBody'] as Map;
    expect(sent['householdId'], 'private-1');
    expect(sent['isPortfolio'], isTrue);
  });

  testWidgets('an income stays an income without a wallet', (tester) async {
    final db = await openEditor(
      tester,
      isIncome: true,
      body: {'category': 'income', 'accountId': null},
    );
    final payload = await save(tester, db);
    expect(payload['functionName'], 'save-income');
    final sent = payload['requestBody'] as Map;
    expect(sent.containsKey('accountId'), isTrue);
    expect(sent['accountId'], isNull);
  });

  testWidgets('the receipt stays attached', (tester) async {
    final directory = Directory.systemTemp.createTempSync('refused-receipt');
    addTearDown(() => directory.deleteSync(recursive: true));
    final receipt = File('${directory.path}/$_id.image')
      ..writeAsBytesSync(const [1, 2, 3]);
    final db = await openEditor(
      tester,
      extraPayload: {'localReceiptImagePath': receipt.path},
    );
    final payload = await save(tester, db);
    expect(payload['localReceiptImagePath'], receipt.path);
    expect(
      (payload['transaction'] as Map)['localReceiptImagePath'],
      receipt.path,
    );
  });

  for (final (kind, isIncome, splits, expected) in [
    for (final isIncome in [false, true])
      (
        isIncome ? 'uneven split of an income' : 'uneven split',
        isIncome,
        {
          'splitType': 'amount',
          'memberSplits': [
            {'userId': 'owner', 'amount': 20},
            {'userId': 'partner', 'amount': 70},
          ],
        },
        {'owner': 20, 'partner': 70, 'child': 0},
      ),
    (
      'equal split of two of three members',
      false,
      {
        'splitType': 'equal',
        'memberSplits': [
          {'userId': 'owner'},
          {'userId': 'partner'},
        ],
      },
      {'owner': 1, 'partner': 1, 'child': null},
    ),
  ]) {
    testWidgets('an $kind and its payer are kept', (tester) async {
      final db = await openEditor(
        tester,
        isIncome: isIncome,
        body: {
          'householdId': _space,
          'isPortfolio': false,
          'payerUserId': 'partner',
          'customSplits': splits,
        },
      );
      final payload = await save(tester, db);
      expect(
        payload['functionName'],
        isIncome ? 'save-income' : 'save-expense',
      );
      final sent = payload['requestBody'] as Map;
      expect(sent['householdId'], _space);
      expect(sent['payerUserId'], 'partner');
      final saved = sent['customSplits'] as Map;
      final field = saved['splitType'] == 'amount' ? 'amount' : 'shares';
      expect({
        for (final split in saved['memberSplits'] as List)
          split['userId']: split[field],
      }, expected);
    });
  }

  testWidgets('a split is kept when the members cannot be loaded', (
    tester,
  ) async {
    const splits = {
      'splitType': 'amount',
      'memberSplits': [
        {'userId': 'owner', 'amount': 20},
        {'userId': 'partner', 'amount': 70},
      ],
    };
    final db = await openEditor(
      tester,
      membersFail: true,
      body: {
        'householdId': _space,
        'isPortfolio': false,
        'payerUserId': 'partner',
        'customSplits': splits,
      },
    );
    final sent = (await save(tester, db))['requestBody'] as Map;
    expect(sent['customSplits'], splits);
    expect(sent['payerUserId'], 'partner');
  });
}
