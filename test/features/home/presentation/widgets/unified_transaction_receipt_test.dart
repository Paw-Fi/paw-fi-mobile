import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/transaction_receipt_image.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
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

class _ReceiptSave extends ExpenseSaveNotifier {
  _ReceiptSave(super.ref);

  final uploads = <String>[];
  Completer<String?> upload = Completer<String?>();

  @override
  Future<String?> uploadReceiptImage(File imageFile, String userId) {
    uploads.add(imageFile.path);
    return upload.future;
  }
}

class _Edit extends TransactionEditNotifier {
  _Edit(super.ref);

  final patches = <Map<String, dynamic>>[];
  Map<String, dynamic>? requestOptions;
  Completer<TransactionEditResult>? updateResult;

  @override
  Future<TransactionEditResult> updateExpense(
    String expenseId,
    Map<String, dynamic> updates, {
    Map<String, dynamic>? extraBody,
    ExpenseEntry? originalExpense,
    String? optimisticMerchantDomain,
  }) async {
    patches.add(Map.of(updates));
    requestOptions = extraBody;
    return updateResult == null
        ? TransactionEditResult.saved
        : await updateResult!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pickerChannel = MethodChannel('plugins.flutter.io/image_picker');
  final receiptPath = File(
    'lib/assets/images/category/coffee.png',
  ).absolute.path;
  final date = DateTime(2026, 11, 5, 10, 30);
  final expense = ExpenseEntry(
    id: '11111111-1111-4111-8111-111111111111',
    userId: 'owner',
    amountCents: 1200,
    currency: 'USD',
    category: 'coffee',
    date: date,
    createdAt: date,
    type: 'expense',
  );
  late Completer<String?> pickedPhoto;
  late List<MethodCall> pickerCalls;
  late _ReceiptSave save;
  late _Edit edit;
  late bool sheetClosed;
  PlatformException? pickerError;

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    pickedPhoto = Completer<String?>();
    pickerCalls = [];
    sheetClosed = false;
    pickerError = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pickerChannel, (call) async {
          pickerCalls.add(call);
          final path = await pickedPhoto.future;
          if (pickerError != null) throw pickerError!;
          return path;
        });
  });

  tearDown(() async {
    if (!pickedPhoto.isCompleted) {
      pickedPhoto.complete(null);
      await Future<void>.delayed(Duration.zero);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pickerChannel, null);
  });

  Future<void> openSheet(
    WidgetTester tester, {
    MonekoDatabase? database,
    ExpenseEntry? edited,
    bool useRealEditor = false,
    List<WalletEntity> wallets = const [],
    HouseholdScope scope = const HouseholdScope(
      viewMode: ViewMode.personal,
      selected: SelectedHouseholdState(),
      portfolioHouseholdIds: {},
    ),
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        if (database != null) ...[
          localDatabaseProvider.overrideWith((ref) async => database),
          // Keep queued writes in the outbox so the test can read them.
          mobileOutboxDrainerProvider.overrideWithValue(
            MobileOutboxDrainer(() => Completer<SyncCoordinator>().future),
          ),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: ['car repairs', 'groceries'],
              incomeCategories: [],
            ),
          ),
        ],
        sharedPreferencesProvider.overrideWithValue(preferences),
        preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
        householdScopeProvider.overrideWithValue(scope),
        walletsByCurrencyProvider.overrideWith((ref, query) async => wallets),
        expenseSaveNotifierProvider.overrideWith(
          (ref) => save = _ReceiptSave(ref),
        ),
        if (!useRealEditor)
          transactionEditProvider.overrideWith((ref) => edit = _Edit(ref)),
      ],
    );
    addTearDown(container.dispose);
    save = container.read(expenseSaveNotifierProvider.notifier) as _ReceiptSave;
    if (!useRealEditor) {
      edit = container.read(transactionEditProvider.notifier) as _Edit;
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  await showUnifiedTransactionSheet(
                    context,
                    existingExpense:
                        edited ??
                        (database == null
                            ? expense
                            : expense.copyWith(category: 'car repairs')),
                  );
                  sheetClosed = true;
                },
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

  Future<void> openCamera(WidgetTester tester) async {
    await openSheet(tester);
    await tester.ensureVisible(find.text('Add Receipt Photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Receipt Photo'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.text('Open')))!;
    await tester.tap(find.text(l10n.takePhotoWithCamera));
    await tester.pumpAndSettle();
    expect(pickerCalls.single.method, 'pickImage');
    expect((pickerCalls.single.arguments as Map)['source'], 0);
  }

  Future<void> confirmPhoto(WidgetTester tester) async {
    pickedPhoto.complete(receiptPath);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    expect(sheetClosed, isFalse);
    expect(
      tester
          .widget<TransactionReceiptImage>(find.byType(TransactionReceiptImage))
          .localImagePath,
      receiptPath,
    );
    expect(save.uploads, isEmpty);
    expect(edit.patches, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> saveSheet(WidgetTester tester) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> selectGroceries(WidgetTester tester) async {
    final category = find.text('Category');
    await tester.ensureVisible(category);
    await tester.tap(category);
    await tester.pumpAndSettle();
    final groceries = find.text('Groceries');
    await tester.ensureVisible(groceries);
    await tester.tap(groceries);
    await tester.pumpAndSettle();
  }

  Future<void> changeCategoryAndSave(WidgetTester tester) async {
    await selectGroceries(tester);
    edit.updateResult = Completer<TransactionEditResult>();
    await saveSheet(tester);
    expect(edit.patches.single['category'], 'groceries');
    edit.updateResult!.complete(TransactionEditResult.saved);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  final promptCases = <(String, ExpenseEntry, String)>[
    (
      'merchant',
      expense.copyWith(
        category: 'car repairs',
        merchant: 'Blue Bottle',
        rawText: 'flat white',
      ),
      'Blue Bottle',
    ),
    (
      'description only',
      expense.copyWith(category: 'car repairs', rawText: 'weekly shop'),
      'weekly shop',
    ),
    (
      'Japanese merchant',
      expense.copyWith(category: 'car repairs', merchant: 'セブンイレブン'),
      'セブンイレブン',
    ),
    (
      'Arabic description',
      expense.copyWith(category: 'car repairs', rawText: 'قهوة الصباح'),
      'قهوة الصباح',
    ),
  ];

  for (final (name, edited, label) in promptCases) {
    for (final remember in [false, true]) {
      testWidgets('category edit asks to remember it for the $name; '
          'Yes: $remember', (tester) async {
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        await openSheet(tester, database: database, edited: edited);
        await changeCategoryAndSave(tester);

        expect(find.text('Remember this category?'), findsOneWidget);
        expect(
          find.text('$label will be saved as Groceries from now on.'),
          findsOneWidget,
        );
        expect(await database.getOutboxMutations(), isEmpty);
        await tester.tap(find.text(remember ? 'Yes' : 'No'));
        await tester.pumpAndSettle();

        final mutations = await database.getOutboxMutations();
        final remembered = await database.getCategoryPreferences(
          userId: 'owner',
          householdId: null,
        );
        if (remember) {
          expect(mutations.single.operation, 'set_preference');
          expect(
            (jsonDecode(mutations.single.payloadJson) as Map)['requestBody'],
            {
              'action': 'set_preference',
              'expenseId': expense.id,
              'category': 'groceries',
            },
          );
          // Visible in the local cache before the server answers.
          expect(remembered.single.label, label);
          expect(remembered.single.category, 'groceries');
          expect(remembered.single.isPending, isTrue);
        } else {
          expect(mutations, isEmpty);
          expect(remembered, isEmpty);
        }
        // Neither answer writes a category rule or the legacy confirmation.
        expect(
          await database.getCategoryRemapPreferences(userId: 'owner'),
          isEmpty,
        );
        expect(edit.requestOptions?['confirmCategoryPreference'], isNot(true));
        await tester.pump(const Duration(seconds: 8));
        expect(sheetClosed, isTrue);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('no prompt without a merchant or description', (tester) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await openSheet(tester, database: database);
    await changeCategoryAndSave(tester);

    expect(find.text('Remember this category?'), findsNothing);
    expect(await database.getOutboxMutations(), isEmpty);
    await tester.pump(const Duration(seconds: 8));
    expect(sheetClosed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an edit of a transaction without a wallet does not bind one', (
    tester,
  ) async {
    const defaultWallet = WalletEntity(
      id: 'wallet-default',
      userId: 'owner',
      householdId: null,
      name: 'Everyday',
      icon: 'wallet',
      color: '#6B7280',
      currency: 'USD',
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: true,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
    );
    await openSheet(tester, wallets: const [defaultWallet]);
    await tester.pumpAndSettle();
    // The sheet says the transaction has no wallet, not the default's name.
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.text('Everyday'), findsNothing);

    await selectGroceries(tester);
    await saveSheet(tester);
    await tester.pumpAndSettle();

    final patch = edit.patches.single;
    expect(patch['category'], 'groceries');
    expect(patch.containsKey('account_id'), isFalse);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('queued category edit closes and is reported as done', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await openSheet(tester, database: database, useRealEditor: true);
    await selectGroceries(tester);
    await saveSheet(tester);
    await tester.pumpAndSettle();

    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusQueued);
    expect(
      (jsonDecode(mutation.payloadJson) as Map)['updates']['category'],
      'groceries',
    );
    // Optimistic: the queued edit is durable locally, so no "Pending" toast.
    expect(sheetClosed, isTrue);
    expect(find.text('Expense updated successfully'), findsOneWidget);
    expect(find.text('Pending'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  group('a Save with nothing changed', () {
    const portfolioId = '22222222-2222-4222-8222-222222222222';
    const portfolioScope = HouseholdScope(
      viewMode: ViewMode.household,
      selected: SelectedHouseholdState(householdId: portfolioId),
      portfolioHouseholdIds: {portfolioId},
    );
    // Production 6.0.0: a portfolio expense without a wallet, saved after its
    // Pocket was changed from the sheet's own row, sent `updates: {}` and was
    // refused ("Failed to update expense").
    final portfolioExpense = expense.copyWith(householdId: portfolioId);

    testWidgets('in portfolio view is reported as done without a request', (
      tester,
    ) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      await openSheet(
        tester,
        database: database,
        edited: portfolioExpense,
        useRealEditor: true,
        scope: portfolioScope,
      );
      await saveSheet(tester);
      await tester.pumpAndSettle();

      expect(await database.getOutboxMutations(), isEmpty);
      expect(sheetClosed, isTrue);
      expect(find.text('Expense updated successfully'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('in personal view is reported as done without a request', (
      tester,
    ) async {
      await openSheet(tester);
      await saveSheet(tester);
      await tester.pumpAndSettle();

      expect(edit.patches, isEmpty);
      expect(sheetClosed, isTrue);
      expect(find.text('Expense updated successfully'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a category edit in portfolio view is still sent', (
      tester,
    ) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      await openSheet(
        tester,
        database: database,
        edited: portfolioExpense.copyWith(category: 'car repairs'),
        useRealEditor: true,
        scope: portfolioScope,
      );
      await selectGroceries(tester);
      await saveSheet(tester);
      await tester.pumpAndSettle();

      final payload =
          jsonDecode((await database.getOutboxMutations()).single.payloadJson)
              as Map;
      expect(payload['updates']['category'], 'groceries');
      expect(payload['extraBody'], {'isPortfolio': true});
      expect(find.text('Expense updated successfully'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a late Done tap in the iOS time picker leaves the editor open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await openSheet(tester);
    final time = find.text('Time');
    await tester.ensureVisible(time);
    await tester.tap(time);
    await tester.pumpAndSettle();
    final done = find.widgetWithText(CupertinoButton, 'Done');
    final onPressed = tester.widget<CupertinoButton>(done).onPressed!;

    await tester.tap(done);
    onPressed();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(sheetClosed, isFalse);
    expect(time, findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('camera confirmation retains receipt until explicit sheet save', (
    tester,
  ) async {
    await openCamera(tester);
    await confirmPhoto(tester);
    await saveSheet(tester);
    expect(save.uploads, [receiptPath]);
    expect(sheetClosed, isFalse);
    const receiptUrl = 'https://example.test/receipt.jpg';
    save.upload.complete(receiptUrl);
    await tester.pumpAndSettle();
    expect(edit.patches.single['receipt_image_url'], receiptUrl);
    expect(sheetClosed, isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a photo that cannot be uploaded saves nothing and keeps the '
      'sheet open', (tester) async {
    await openCamera(tester);
    await confirmPhoto(tester);
    await saveSheet(tester);
    save.upload.complete(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(edit.patches, isEmpty);
    expect(sheetClosed, isFalse);
    expect(find.byType(TransactionReceiptImage), findsOneWidget);
    final l10n = AppLocalizations.of(tester.element(find.text('Open')))!;
    expect(find.text(l10n.receiptPhotoUploadFailed), findsOneWidget);
    expect(find.text(l10n.expenseUpdatedSuccessfully), findsNothing);

    // The photo is still there: the next try saves it.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    const receiptUrl = 'https://example.test/receipt.jpg';
    save.upload = Completer<String?>()..complete(receiptUrl);
    await saveSheet(tester);
    await tester.pumpAndSettle();
    expect(save.uploads, [receiptPath, receiptPath]);
    expect(edit.patches.single['receipt_image_url'], receiptUrl);
    expect(sheetClosed, isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('canceling camera leaves the transaction sheet open', (
    tester,
  ) async {
    await openCamera(tester);
    pickedPhoto.complete(null);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    expect(sheetClosed, isFalse);
    expect(find.byType(TransactionReceiptImage), findsNothing);
    expect(save.uploads, isEmpty);
    expect(edit.patches, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(sheetClosed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('camera confirmation touch cannot dismiss the underlying sheet', (
    tester,
  ) async {
    await openCamera(tester);
    // iOS can forward the native Use Photo tap to the Flutter modal barrier.
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    await confirmPhoto(tester);
    expect(sheetClosed, isFalse);
    expect(edit.patches, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('camera confirmation touch cannot trigger transaction save', (
    tester,
  ) async {
    await openCamera(tester);
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.tapAt(tester.getCenter(confirm));
    await tester.pump();
    expect(sheetClosed, isFalse);
    expect(save.uploads, isEmpty);
    expect(edit.patches, isEmpty);
    await confirmPhoto(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('camera error releases touch shield and retains the sheet', (
    tester,
  ) async {
    await openCamera(tester);
    pickerError = PlatformException(code: 'camera_access_denied');
    pickedPhoto.complete(null);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    expect(sheetClosed, isFalse);
    expect(save.uploads, isEmpty);
    // Let the error toast leave the top edge before testing backdrop input.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(sheetClosed, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpWidget(const SizedBox());
  });
}
