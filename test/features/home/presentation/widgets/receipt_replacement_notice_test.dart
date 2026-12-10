import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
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

String _uid = 'owner';

class _Auth extends Auth {
  @override
  AppUser build() => AppUser(uid: _uid, email: '$_uid@example.com');
}

class _SupportPath extends PathProviderPlatform {
  _SupportPath(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Codec extends FlutterImageCompressPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<Uint8List?> compressWithFile(
    String path, {
    int minWidth = 1920,
    int minHeight = 1080,
    int inSampleSize = 1,
    int quality = 95,
    int rotate = 0,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
    int numberOfRetries = 5,
  }) => File(path).readAsBytes();
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('drained manually'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pickerChannel = MethodChannel('plugins.flutter.io/image_picker');
  final replacement = File(
    'lib/assets/images/category/coffee.png',
  ).absolute.path;
  final ledger = <String, Map<String, dynamic>>{};
  final storage = <String>[];

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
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
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.startsWith('/storage/v1/object/expense-receipts/')) {
          storage.add(path);
          return json({'Key': path.replaceFirst('/storage/v1/object/', '')});
        }
        if (path.endsWith('/save-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final row = ledger.putIfAbsent(
            'canonical-receipt',
            () => {
              'id': 'canonical-receipt',
              'user_id': body['userId'],
              'type': 'expense',
              'amount_cents': 14600,
              'currency': 'INR',
              'category': 'shopping',
              'merchant': 'Lenskart',
              'date': '2026-11-21',
              'created_at': body['clientCreatedAt'],
              'receipt_image_url': body['receiptImageUrl'],
            },
          );
          return json({'success': true, 'data': row});
        }
        if (path.endsWith('/update-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final row = ledger[body['expenseId']]!;
          row.addAll(Map<String, dynamic>.from(body['updates'] as Map));
          return json({'success': true, 'data': row});
        }
        return json([]);
      }),
    );
  });

  testWidgets('a lost receipt notice is resolved through the sheet and stays '
      'resolved after the replacement is later removed', (tester) async {
    _uid = 'owner';
    ledger.clear();
    storage.clear();
    final root = Directory.systemTemp.createTempSync('receipt-notice-');
    final previousPath = PathProviderPlatform.instance;
    final previousCodec = FlutterImageCompressPlatform.instance;
    PathProviderPlatform.instance = _SupportPath(root.path);
    FlutterImageCompressPlatform.instance = _Codec();
    String? picked;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pickerChannel, (_) async => picked);
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer launch() => ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        appUserContactProvider.overrideWithValue(null),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        preloadedUserHouseholdsProvider(_uid).overrideWith((_) => []),
        walletsByCurrencyProvider.overrideWith((_, _) async => []),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
      ],
    );
    var container = launch();
    addTearDown(() {
      container.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pickerChannel, null);
      PathProviderPlatform.instance = previousPath;
      FlutterImageCompressPlatform.instance = previousCodec;
      root.deleteSync(recursive: true);
    });
    Future<MonekoDatabase> database() async => (await tester.runAsync(
      () => container.read(localDatabaseProvider.future),
    ))!;
    Future<void> drain() async {
      final coordinator = (await tester.runAsync(
        () => container.read(mobileOutboxSyncCoordinatorProvider.future),
      ))!;
      await tester.runAsync(() => coordinator.drainOutbox());
    }

    Future<void> relaunch(String uid) async {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      _uid = uid;
      container = launch();
      await database();
    }

    // A queued expense whose app-owned receipt copy no longer exists.
    var db = (await database());
    final missing =
        '${root.path}/queued_receipts/'
        '${MonekoDatabase.queuedReceiptOwnerFolder('owner')}/gone.image';
    final optimistic = ExpenseEntry(
      id: 'optimistic-receipt',
      userId: 'owner',
      amountCents: 14600,
      currency: 'INR',
      category: 'shopping',
      merchant: 'Lenskart',
      date: DateTime(2026, 11, 21),
      createdAt: DateTime.utc(2026, 11, 21, 9),
      type: 'expense',
      localReceiptImagePath: missing,
    );
    const key = 'mobile:receipt-notice';
    await tester.runAsync(
      () => db.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: key,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'transaction': optimistic.toJson(),
          'localReceiptImagePath': missing,
          'requestBody': {
            'userId': 'owner',
            'idempotencyKey': key,
            'amount': 146,
            'currency': 'INR',
            'category': 'shopping',
            'merchant': 'Lenskart',
            'date': '2026-11-21',
            'clientCreatedAt': optimistic.createdAt.toIso8601String(),
          },
        },
      ),
    );
    final events = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, event) {
      if (event != null) events.add(event);
    });
    await drain();
    expect(events.map((event) => event.feature), ['receipt']);

    Future<ExpenseEntry?> canonical() async => (await tester.runAsync(
      () => db.getRecentTransactions(userId: 'owner', householdId: null),
    ))!.where((row) => row.id == 'canonical-receipt').firstOrNull;

    late AppLocalizations l10n;
    Future<void> openExpense() async {
      final expense = (await canonical())!;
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
      // A remote receipt keeps a loading indicator alive; pump, don't settle.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      l10n = AppLocalizations.of(tester.element(find.text('Open')))!;
    }

    Finder notice() =>
        find.text('${l10n.failedToLoadImage}\n${l10n.addReceiptPhoto}');

    // Another account on this device never sees the owner's notice.
    await relaunch('other');
    db = await database();
    expect(db.needsReplacementReceipt('other', 'canonical-receipt'), isFalse);
    expect(await canonical(), isNull);

    // Relaunch as the owner. The account switch cleared the owner's cached
    // rows, so the feed refetches the canonical row before it can be opened.
    await relaunch('owner');
    db = await database();
    expect(await canonical(), isNull);
    expect(db.needsReplacementReceipt('owner', 'canonical-receipt'), isTrue);
    await tester.runAsync(
      () => db.upsertTransactions([
        ExpenseEntry.fromJson(ledger['canonical-receipt']!),
      ]),
    );
    await openExpense();
    await tester.ensureVisible(notice());
    await tester.pumpAndSettle();
    expect(notice(), findsOneWidget);

    // Replace the receipt through the sheet and let the edit sync.
    await tester.tap(notice());
    await tester.pumpAndSettle();
    picked = replacement;
    await tester.tap(find.text(l10n.takePhotoWithCamera));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TransactionReceiptImage), findsOneWidget);
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    Future<bool> editQueued() async => (await tester.runAsync(
      () => db.getOutboxMutations(),
    ))!.any((row) => row.operation == 'update_transaction');
    for (var i = 0; i < 200 && !await editQueued(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(await editQueued(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MonekoSheetConfirmButton), findsNothing);
    expect(storage, hasLength(1));
    await drain();
    expect(ledger['canonical-receipt']!['receipt_image_url'], isNotNull);
    expect((await canonical())!.receiptImageUrl, isNotNull);

    // Restart: the confirmed replacement resolves the owner's notice. (The
    // remote image itself needs a platform image cache, so it is not drawn.)
    await relaunch('owner');
    db = await database();
    expect(
      (await canonical())!.receiptImageUrl,
      contains('/expense-receipts/'),
    );
    expect(db.needsReplacementReceipt('owner', 'canonical-receipt'), isFalse);

    // Another client removes the replacement; sync brings the canonical row.
    final removed = Map<String, dynamic>.of(ledger['canonical-receipt']!)
      ..['receipt_image_url'] = null;
    await tester.runAsync(
      () => db.upsertTransactions([ExpenseEntry.fromJson(removed)]),
    );
    await relaunch('owner');
    db = await database();
    await openExpense();
    expect(notice(), findsNothing, reason: 'a resolved notice must not return');
    await tester.ensureVisible(find.text(l10n.addReceiptPhoto));
    await tester.pumpAndSettle();
    expect(find.text(l10n.addReceiptPhoto), findsOneWidget);
    expect(db.needsReplacementReceipt('owner', 'canonical-receipt'), isFalse);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpWidget(const SizedBox());
  });
}
