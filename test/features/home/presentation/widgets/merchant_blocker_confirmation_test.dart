import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_image_compress/flutter_image_compress.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/income/presentation/providers/income_providers.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/pages/merchant_selection_page.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');

  void switchActor(String uid) =>
      state = AppUser(uid: uid, email: '$uid@example.com');
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('offline fixture'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

class _PhotoPath extends PathProviderPlatform {
  _PhotoPath(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class _PhotoCodec extends FlutterImageCompressPlatform {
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

void main() {
  Completer<void>? uploadStarted;
  Completer<void>? uploadRelease;
  late final Future<void> Function(
    WidgetTester,
    ProviderContainer,
    ParsedExpense,
  )
  openExpenseSheet;
  var createRequests = 0;
  FutureOr<http.Response> Function(http.Request)? saveResponse;
  Completer<http.Response>? categoryHistoryReply;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/storage/v1/') &&
            uploadRelease != null) {
          uploadStarted!.complete();
          await uploadRelease!.future;
          return http.Response(
            '{"Key":"expense-receipts/receipts/owner/test.jpg"}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.contains('/rpc/get_user_transactions_page_v6') &&
            categoryHistoryReply != null) {
          return categoryHistoryReply!.future;
        }
        if (request.url.path.startsWith('/rest/v1/')) {
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('save-expense') ||
            request.url.path.endsWith('save-income')) {
          createRequests++;
        }
        if (saveResponse != null &&
            (request.url.path.endsWith('save-expense') ||
                request.url.path.endsWith('save-income'))) {
          return saveResponse!(request);
        }
        if (request.url.path.endsWith('merchant-user-search')) {
          final body = jsonDecode(request.body) as Map;
          return http.Response(
            jsonEncode(
              body['action'] == 'search'
                  ? {
                      'success': true,
                      'candidates': [
                        {
                          'name': 'Confirmed',
                          'domain': 'example.com',
                          'source': 'logo_dev',
                        },
                      ],
                    }
                  : {
                      'success': true,
                      'merchant': {
                        'id': 'merchant-1',
                        'canonical_name': 'Confirmed',
                        'domain': 'example.com',
                      },
                    },
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'success': false}),
          503,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  void registerMountedReceiptTest() => testWidgets(
    'manual sheet closes and shows one row while photo upload is held',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final root = Directory.systemTemp.createTempSync('mounted-photo-');
      final original = File('${root.path}/original.png');
      original.writeAsBytesSync(
        File('lib/assets/images/flags/iraq.png').readAsBytesSync(),
      );
      final previousPath = PathProviderPlatform.instance;
      final previousCodec = FlutterImageCompressPlatform.instance;
      PathProviderPlatform.instance = _PhotoPath(root.path);
      FlutterImageCompressPlatform.instance = _PhotoCodec();
      final db = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open('${root.path}/app.db'),
      );
      final c = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          appUserContactProvider.overrideWithValue(null),
          localDatabaseProvider.overrideWith((_) async => db),
          preloadedUserHouseholdsProvider('owner').overrideWith((_) => []),
          walletsByCurrencyProvider.overrideWith((_, _) async => []),
        ],
      );
      final started = Completer<void>();
      final release = Completer<void>();
      uploadStarted = started;
      uploadRelease = release;
      createRequests = 0;
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        uploadStarted = null;
        uploadRelease = null;
        saveResponse = null;
        c.dispose();
        await db.close();
        PathProviderPlatform.instance = previousPath;
        FlutterImageCompressPlatform.instance = previousCodec;
        root.deleteSync(recursive: true);
      });
      saveResponse = (request) {
        final body = jsonDecode(request.body) as Map;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'id': 'canonical-photo',
              'type': 'expense',
              'user_id': 'owner',
              'amount_cents': 14600,
              'currency': 'INR',
              'date': body['date'],
              'created_at': body['clientCreatedAt'],
              'receipt_image_url': body['receiptImageUrl'],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      };
      await openExpenseSheet(
        tester,
        c,
        ParsedExpense(
          amount: 146,
          category: 'uncategorized',
          currency: 'INR',
          currencySymbol: 'INR',
          date: DateTime(2026, 11, 21),
          localImagePath: original.path,
        ),
      );
      await tester.tap(find.byIcon(Icons.check_rounded).last);
      for (var i = 0; i < 100 && !started.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(started.isCompleted, isTrue);
      expect(release.isCompleted, isFalse);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(find.text('expense INR 146.0'), findsOneWidget);
      expect(createRequests, 0);
      release.complete();
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if ((await db.getOutboxMutations()).single.status ==
            localMutationStatusSynced)
          break;
      }
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(find.text('expense INR 146.0'), findsOneWidget);
      expect(createRequests, 1);
      expect(original.existsSync(), isTrue);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpWidget(const SizedBox());
    },
  );

  openExpenseSheet =
      (
        WidgetTester tester,
        ProviderContainer container,
        ParsedExpense parsed,
      ) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      TextButton(
                        onPressed: () => showUnifiedTransactionSheet(
                          context,
                          newExpense: parsed,
                        ),
                        child: const Text('Open'),
                      ),
                      Consumer(
                        builder: (context, ref, _) {
                          listenForAppMutationErrors(context, ref);
                          final rows = ref
                              .watch(analyticsProvider)
                              .pendingExpenses;
                          return Column(
                            children: [
                              for (final row in rows)
                                Text(
                                  '${row.type} ${row.currency} ${row.amountCents / 100}',
                                  key: ValueKey(row.id),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
      };

  testWidgets(
    'failed local commit retains the draft and retry taps send one create',
    (tester) async {
      final preferences = await SharedPreferences.getInstance();
      final handle = sqlite.sqlite3.openInMemory();
      final database = MonekoDatabase.fromExistingDatabaseForTesting(handle);
      var gate = Completer<MonekoDatabase>();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUserContactProvider.overrideWithValue(null),
          localDatabaseProvider.overrideWith((ref) => gate.future),
          mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
          preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
          walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      await openExpenseSheet(
        tester,
        container,
        ParsedExpense(
          amount: 146,
          category: 'shopping',
          currency: 'INR',
          currencySymbol: '₹',
          merchant: 'Lenskart',
          date: DateTime(2026, 11, 21),
        ),
      );
      createRequests = 0;
      handle.execute('''
      CREATE TRIGGER reject_create BEFORE INSERT ON local_mutation_outbox
      BEGIN SELECT RAISE(ABORT, 'simulated storage failure'); END
    ''');
      final confirm = find.byIcon(Icons.check_rounded).last;
      await tester.tap(confirm);
      gate.complete(database);
      await tester.pumpAndSettle();
      expect(container.read(pendingExpenseProvider)?.merchant, 'Lenskart');
      expect(confirm, findsOneWidget);
      expect(await database.getOutboxMutations(), isEmpty);
      expect(
        await database.getRecentTransactions(
          userId: 'owner',
          householdId: null,
        ),
        isEmpty,
      );
      expect(createRequests, 0);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      handle.execute('DROP TRIGGER reject_create');
      gate = Completer<MonekoDatabase>();
      container.invalidate(localDatabaseProvider);
      // Both callbacks arrive before the button redraws in its loading state.
      await tester.tap(confirm);
      await tester.tap(confirm);
      gate.complete(database);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      expect(await database.getOutboxMutations(), hasLength(1));
      expect(createRequests, 0);
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await tester.runAsync(() => coordinator.drainOutbox());
      expect(createRequests, 1);
      final rows = await database.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      );
      expect(rows.single.amountCents, 14600);
      expect(container.read(pendingExpenseProvider), isNull);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (income, rejected) in [(false, true), (true, false)]) {
    testWidgets(
      'sheet closes before background reply (income=$income, rejected=$rejected)',
      (tester) async {
        final database = MonekoDatabase.inMemory();
        final preferences = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            sharedPreferencesProvider.overrideWithValue(preferences),
            appUserContactProvider.overrideWithValue(null),
            localDatabaseProvider.overrideWith((ref) async => database),
            preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
            walletsByCurrencyProvider.overrideWith((ref, query) async => []),
          ],
        );
        addTearDown(() async {
          saveResponse = null;
          categoryHistoryReply = null;
          container.dispose();
          await database.close();
        });
        final received = Completer<void>();
        final reply = Completer<http.Response>();
        final errors = <AppMutationErrorEvent>[];
        container.listen(appMutationErrorProvider, (_, event) {
          if (event != null) errors.add(event);
        });
        final history = Completer<http.Response>();
        if (!income) categoryHistoryReply = history;
        saveResponse = (request) {
          received.complete();
          return reply.future;
        };
        await openExpenseSheet(
          tester,
          container,
          ParsedExpense(
            isIncome: income,
            amount: 146,
            category: income ? 'salary' : 'uncategorized',
            currency: 'INR',
            currencySymbol: '₹',
            date: DateTime(2026, 11, 21),
          ),
        );
        await tester.tap(find.byIcon(Icons.check_rounded).last);
        await tester.pumpAndSettle();
        for (
          var attempt = 0;
          attempt < 100 && !received.isCompleted;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(received.isCompleted, isTrue);
        expect(find.byIcon(Icons.check_rounded), findsNothing);
        expect(reply.isCompleted, isFalse);
        expect(
          find.text('${income ? 'income' : 'expense'} INR 146.0'),
          findsOneWidget,
        );
        final local = (await database.getOutboxMutations()).single;
        expect(local.status, localMutationStatusSyncing);
        expect(
          container.read(analyticsProvider).pendingExpenses.single.id,
          local.entityId,
        );
        if (income) {
          expect(
            container.read(incomeListProvider).requireValue.single.id,
            local.entityId,
          );
        }
        reply.complete(
          http.Response(
            jsonEncode(
              rejected
                  ? {'success': false, 'code': 'VALIDATION_ERROR'}
                  : {
                      'success': true,
                      'data': {
                        'id': 'canonical',
                        'user_id': 'owner',
                        'type': 'income',
                        'amount_cents': 14600,
                        'currency': 'INR',
                        'category': 'salary',
                        'date': '2026-11-21',
                        'created_at': '2026-11-21T12:00:00Z',
                      },
                    },
            ),
            rejected ? 400 : 200,
            headers: {'content-type': 'application/json'},
          ),
        );
        for (var attempt = 0; attempt < 100; attempt++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          if ((await database.getOutboxMutations()).single.status !=
              localMutationStatusSyncing) {
            break;
          }
        }
        expect(
          (await database.getOutboxMutations()).single.status,
          rejected ? localMutationStatusNeedsReview : localMutationStatusSynced,
        );
        final rows = await database.getRecentTransactions(
          userId: 'owner',
          householdId: null,
        );
        expect(
          rows.map((entry) => entry.id),
          rejected ? isEmpty : ['canonical'],
        );
        expect(errors, hasLength(rejected ? 1 : 0));
        final l10n = AppLocalizations.of(tester.element(find.text('Open')))!;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          find.text(l10n.importReviewItemNotSaved),
          rejected ? findsOneWidget : findsNothing,
        );
        history.complete(
          http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          ),
        );
        if (income) {
          expect(
            container.read(incomeListProvider).requireValue.single.id,
            'canonical',
          );
        }
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final scenario in [
    'expired session',
    'incomplete after commit',
    'incomplete before commit',
    'income',
  ]) {
    testWidgets(
      'manual $scenario stays visible through restart until confirmed',
      (tester) async {
        final income = scenario == 'income';
        final directory = Directory.systemTemp.createTempSync(
          'moneko-sheet-restart-',
        );
        MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open('${directory.path}/transactions.sqlite'),
        );
        var database = open();
        final preferences = await SharedPreferences.getInstance();
        ProviderContainer newSession() => ProviderContainer(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            sharedPreferencesProvider.overrideWithValue(preferences),
            appUserContactProvider.overrideWithValue(null),
            localDatabaseProvider.overrideWith((ref) async => database),
            mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
            preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
            walletsByCurrencyProvider.overrideWith((ref, query) async => []),
          ],
        );
        var container = newSession();
        addTearDown(() async {
          saveResponse = null;
          container.dispose();
          await database.close();
          directory.deleteSync(recursive: true);
        });
        var recovered = false;
        var balanceCents = 0;
        final keys = <String>[];
        final ledger = <String, Map<String, dynamic>>{};
        http.Response reply(int status, Map<String, dynamic> body) =>
            http.Response(
              jsonEncode(body),
              status,
              headers: {'content-type': 'application/json'},
            );
        saveResponse = (request) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final key = body['idempotencyKey'] as String;
          keys.add(key);
          if (!recovered && scenario == 'expired session') {
            return reply(401, {'success': false, 'code': 'UNAUTHORIZED'});
          }
          if (!recovered && scenario == 'incomplete before commit') {
            return reply(200, {'success': true});
          }
          final row = ledger.putIfAbsent(key, () {
            balanceCents += income ? 14600 : -14600;
            return {
              'id': 'canonical',
              'user_id': 'owner',
              'amount_cents': 14600,
              'currency': 'INR',
              'category': body['category'],
              'date': body['date'],
              'created_at': body['clientCreatedAt'],
              'type': income ? 'income' : 'expense',
            };
          });
          if (!recovered) {
            return reply(200, {
              'success': true,
              if (keys.length.isEven) 'data': {'id': 'canonical'},
            });
          }
          return reply(200, {'success': true, 'data': row});
        };
        await openExpenseSheet(
          tester,
          container,
          ParsedExpense(
            isIncome: income,
            amount: 146,
            category: income ? 'salary' : 'shopping',
            currency: 'INR',
            currencySymbol: '₹',
            date: DateTime(2026, 11, 21),
          ),
        );
        await tester.tap(find.byIcon(Icons.check_rounded).last);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check_rounded), findsNothing);
        expect(
          find.text('${income ? 'income' : 'expense'} INR 146.0'),
          findsOneWidget,
        );
        expect(container.read(pendingExpenseProvider), isNull);
        final local = (await database.getOutboxMutations()).single;
        expect(local.status, localMutationStatusQueued);
        expect(
          container.read(analyticsProvider).pendingExpenses.single.id,
          local.entityId,
        );
        if (income) {
          expect(
            container.read(incomeListProvider).requireValue.single.id,
            local.entityId,
          );
        }
        expect(keys, isEmpty);
        final body =
            (jsonDecode(local.payloadJson) as Map)['requestBody'] as Map;
        final key = body['idempotencyKey'];
        expect(key, isNotEmpty);

        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox());
        var clock = DateTime.now().toUtc();
        Future<void> dispatch() async {
          final production = await container.read(
            mobileOutboxSyncCoordinatorProvider.future,
          );
          await tester.runAsync(
            () => SyncCoordinator(
              database: database,
              dispatchMutation: production.dispatchMutation,
              onMutationCancelled: production.onMutationCancelled,
              now: () => clock,
            ).drainOutbox(maxMutations: 1),
          );
        }

        Future<void> restart() async {
          container.dispose();
          await database.close();
          database = open();
          container = newSession();
        }

        Future<void> expectVisible(String id) async {
          final rows = await database.getRecentTransactions(
            userId: 'owner',
            householdId: null,
          );
          expect(rows.map((row) => row.id), [id]);
          expect(rows.single.amountCents, 14600);
          expect(rows.single.currency, 'INR');
        }

        if (!income) {
          for (var attempt = 1; attempt <= 9; attempt++) {
            await dispatch();
            final pending = (await database.getOutboxMutations()).single;
            expect(container.read(appMutationErrorProvider), isNull);
            if (scenario == 'expired session') {
              // A session that cannot be refreshed holds the save without
              // consuming attempts until a usable session exists.
              expect(pending.status, localMutationStatusQueued);
              expect(pending.attemptCount, 0);
              expect(pending.retryAfter, isNull);
              continue;
            }
            expect(pending.status, localMutationStatusFailed);
            expect(pending.attemptCount, attempt);
            clock = pending.retryAfter!.add(const Duration(seconds: 1));
          }
        }
        await restart();
        await expectVisible(local.entityId);
        expect(
          (await database.getOutboxMutations()).single.status,
          income || scenario == 'expired session'
              ? localMutationStatusQueued
              : localMutationStatusFailed,
        );
        expect(ledger.length, scenario == 'incomplete after commit' ? 1 : 0);
        recovered = true;
        if (scenario == 'expired session') {
          final auth = container.read(authProvider.notifier) as _Auth;
          auth.switchActor('other');
          await dispatch();
          expect(keys, hasLength(9));
          final queued = (await database.getOutboxMutations()).single;
          expect(queued.status, localMutationStatusFailed);
          clock = queued.retryAfter!.add(const Duration(seconds: 1));
          auth.switchActor('owner');
        }
        await dispatch();
        await dispatch();
        await restart();
        await expectVisible('canonical');
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
        expect(keys, List.filled(income ? 1 : 10, key));
        expect(ledger, hasLength(1));
        expect(balanceCents, income ? 14600 : -14600);
      },
    );
  }

  for (final income in [false, true]) {
    testWidgets(
      'queued portfolio save preserves private scope (income=$income)',
      (tester) async {
        const portfolio = '20000000-0000-4000-8000-000000000002';
        final database = MonekoDatabase.inMemory();
        final preferences = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            sharedPreferencesProvider.overrideWithValue(preferences),
            appUserContactProvider.overrideWithValue(null),
            localDatabaseProvider.overrideWith((ref) async => database),
            mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
            preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
            walletsByCurrencyProvider.overrideWith((ref, query) async => []),
            householdScopeProvider.overrideWithValue(
              const HouseholdScope(
                viewMode: ViewMode.household,
                selected: SelectedHouseholdState(householdId: portfolio),
                portfolioHouseholdIds: {portfolio},
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        await openExpenseSheet(
          tester,
          container,
          ParsedExpense(
            isIncome: income,
            amount: 146,
            category: income ? 'salary' : 'shopping',
            currency: 'INR',
            currencySymbol: '₹',
            date: DateTime(2026, 11, 21),
          ),
        );
        createRequests = 0;
        await tester.tap(find.byIcon(Icons.check_rounded).last);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pumpAndSettle();
        final queued = (await database.getOutboxMutations()).single;
        // Paused dispatch: the local entry is pending, never acknowledged.
        expect(queued.status, localMutationStatusQueued);
        expect(createRequests, 0);
        final payload = jsonDecode(queued.payloadJson) as Map;
        final request = payload['requestBody'] as Map;
        expect(request['householdId'], portfolio);
        expect(request['isPortfolio'], true);
        final rows = await database.getRecentTransactions(
          userId: 'owner',
          householdId: portfolio,
        );
        expect(rows.single.id, queued.entityId);
        expect(rows.single.type, income ? 'income' : 'expense');
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final income in [false, true]) {
    for (final edit in ['none', 'custom', 'identity', 'dismiss']) {
      testWidgets(
        'confirmation income=$income merchant edit=$edit clears only explicit correction',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final preferences = await SharedPreferences.getInstance();
          final database = MonekoDatabase.inMemory();
          final container = ProviderContainer(
            overrides: [
              authProvider.overrideWith(_Auth.new),
              sharedPreferencesProvider.overrideWithValue(preferences),
              appUserContactProvider.overrideWithValue(null),
              localDatabaseProvider.overrideWith((ref) async => database),
              mobileOutboxDrainerProvider.overrideWith(
                (ref) => _PausedDrainer(),
              ),
              preloadedUserHouseholdsProvider(
                'owner',
              ).overrideWith((ref) => []),
              walletsByCurrencyProvider.overrideWith((ref, query) async => []),
            ],
          );
          addTearDown(() async {
            container.dispose();
            await database.close();
          });
          final parsed = ParsedExpense(
            isIncome: income,
            amount: 12.34,
            category: income ? 'salary' : 'groceries',
            currency: 'JPY',
            currencySymbol: 'JPY',
            date: DateTime(2026, 10, 3),
            merchant: '原文の相手',
            description: '記録',
            merchantAutoResolutionBlocked: true,
            merchantCandidates: const [
              ParsedMerchantCandidate(name: 'Confirmed', domain: 'example.com'),
            ],
          );
          await openExpenseSheet(tester, container, parsed);
          if (edit != 'none') {
            await tester.ensureVisible(find.text('原文の相手'));
            await tester.tap(find.text('原文の相手'));
            await tester.pump(const Duration(milliseconds: 350));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pumpAndSettle();
            final l10n = AppLocalizations.of(
              tester.element(find.byType(MerchantSelectionPage)),
            )!;
            if (edit == 'dismiss') {
              await tester.tap(find.byIcon(Icons.close_rounded));
            } else {
              await tester.tap(
                find.text(edit == 'custom' ? '原文の相手' : 'Confirmed').last,
              );
              await tester.pumpAndSettle();
              await tester.runAsync(() async {
                await tester.tap(find.text(l10n.done));
              });
              for (
                var attempt = 0;
                attempt < 100 && find.text(l10n.cancel).evaluate().isEmpty;
                attempt++
              ) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 20)),
                );
                await tester.pump(const Duration(milliseconds: 100));
              }
              expect(find.text(l10n.cancel), findsOneWidget);
              await tester.pumpAndSettle();
              await tester.tap(find.text(l10n.cancel));
            }
            await tester.pumpAndSettle();
          }
          final blocked = edit == 'none' || edit == 'dismiss';
          expect(
            container
                .read(pendingExpenseProvider)!
                .merchantAutoResolutionBlocked,
            blocked,
          );
          await tester.tap(find.byIcon(Icons.check_rounded).last);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await tester.pumpAndSettle();
          final payload =
              jsonDecode(
                    (await database.getOutboxMutations()).single.payloadJson,
                  )
                  as Map;
          final request = payload['requestBody'] as Map;
          expect(
            payload['functionName'],
            income ? 'save-income' : 'save-expense',
          );
          expect(request.containsKey('merchantAutoResolutionBlocked'), blocked);
          if (blocked) expect(request['merchantAutoResolutionBlocked'], true);
          final savedRows = await database.getRecentTransactions(
            userId: 'owner',
            householdId: null,
          );
          expect(
            request['clientCreatedAt'],
            savedRows.single.createdAt.toUtc().toIso8601String(),
          );
          expect(request['amount'], 12.34);
          expect(request['currency'], 'JPY');
          expect(request['description'], '記録');
          expect(request['merchant'], edit == 'identity' ? null : '原文の相手');
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(seconds: 6));
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  registerMountedReceiptTest();
}
