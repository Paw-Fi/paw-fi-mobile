import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:typed_data';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/config/storage_config.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
  void switchActor(String uid) =>
      state = AppUser(uid: uid, email: '$uid@example.com');
}

class _TestSupportPath extends PathProviderPlatform {
  _TestSupportPath(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _ReceiptCompression extends FlutterImageCompressPlatform {
  _ReceiptCompression([this.scenario]);
  final String? scenario;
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
  }) async => switch (scenario) {
    'undecodable' => null,
    'oversized' => Uint8List(5 * 1024 * 1024 + 1),
    _ => Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <Map<String, dynamic>>[];
  final ledger = <String, Map<String, dynamic>>{};
  final uploads = <http.Request>[];
  // Storage keeps uploaded objects. expense-receipts has INSERT, SELECT and
  // DELETE policies but no UPDATE policy, so replacing an object is refused.
  final storedReceipts = <String>{};
  var failedSaves = 0;
  var storageUnavailable = false;
  var lostReply = false;
  Completer<void>? uploadRelease;
  Completer<void>? uploadStarted;
  String? invalidAck;
  http.Response reply(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/storage/v1/')) {
          uploads.add(request);
          uploadStarted?.complete();
          await uploadRelease?.future;
          if (storageUnavailable) {
            return reply(503, {'message': 'temporarily unavailable'});
          }
          if (!storedReceipts.add(request.url.path)) {
            return request.headers['x-upsert'] == 'true'
                ? reply(400, {
                    'statusCode': '403',
                    'error': 'Unauthorized',
                    'message': 'new row violates row-level security policy',
                  })
                : reply(409, {
                    'statusCode': '409',
                    'error': 'Duplicate',
                    'message': 'The resource already exists',
                  });
          }
          return reply(200, {
            'Key': 'expense-receipts/receipts/owner/receipt.jpg',
          });
        }
        if (request.url.path.endsWith('/update-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final row = ledger.values.single;
          expect(body['expenseId'], row['id']);
          row['amount_cents'] = 17500;
          return reply(200, {'success': true, 'data': row});
        }
        if (request.url.path.endsWith('/delete-expense')) {
          final ids = (jsonDecode(request.body) as Map)['expenseIds']
              .toString()
              .split(',');
          ledger.removeWhere((_, row) => ids.contains(row['id']));
          return reply(200, {'success': true});
        }
        final income = request.url.path.endsWith('/save-income');
        if (!income && !request.url.path.endsWith('/save-expense'))
          return reply(200, []);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        if (failedSaves > 0) {
          failedSaves--;
          return reply(503, {'success': false, 'code': 'SERVER_ERROR'});
        }
        final row = ledger.putIfAbsent(
          body['idempotencyKey'] as String,
          () => {
            'id': body['idempotencyKey'] == 'mobile:test-receipt'
                ? 'canonical'
                : 'canonical-${body['idempotencyKey']}',
            'user_id': 'owner',
            'type': income ? 'income' : 'expense',
            'amount_cents': 14600,
            'currency': 'INR',
            'date': body['date'],
            'created_at': body['clientCreatedAt'],
            'receipt_image_url': body['receiptImageUrl'],
          },
        );
        final responseRow = Map<String, dynamic>.of(row);
        if (invalidAck == 'wrong key')
          responseRow['idempotency_key'] = 'another-key';
        if (invalidAck == 'missing income type') responseRow.remove('type');
        if (invalidAck == 'deleted')
          return reply(410, {'success': false, 'code': 'TRANSACTION_DELETED'});
        return reply(200, {
          'success': true,
          if (!lostReply) 'data': responseRow,
          if (invalidAck == 'edited replay') 'duplicate': true,
        });
      }),
    );
  });

  setUp(() {
    storedReceipts.clear();
    failedSaves = 0;
  });

  for (final income in [false, true]) {
    final kind = income ? 'income' : 'AI capture';
    test('$kind receipt uploaded before a failed save is reused', () async {
      requests.clear();
      ledger.clear();
      uploads.clear();
      failedSaves = 1;
      final previousPlatform = FlutterImageCompressPlatform.instance;
      FlutterImageCompressPlatform.instance = _ReceiptCompression();
      addTearDown(
        () => FlutterImageCompressPlatform.instance = previousPlatform,
      );
      final directory = await Directory.systemTemp.createTemp('ai-receipt-');
      final file = File('${directory.path}/receipt.jpg');
      await file.writeAsBytes([1, 2, 3]);
      final db = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
        await directory.delete(recursive: true);
      });
      final entry = ExpenseEntry(
        id: 'optimistic_ai_receipt',
        userId: 'owner',
        amountCents: 14600,
        currency: 'INR',
        date: DateTime(2026, 11, 21),
        createdAt: DateTime.utc(2026, 11, 21),
        type: income ? 'income' : 'expense',
        localReceiptImagePath: file.path,
      );
      final key = income ? 'mobile:income-receipt' : 'mobile:ai-receipt';
      await db.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: key,
        operation: 'create',
        payload: {
          'functionName': income ? 'save-income' : 'save-expense',
          'transaction': entry.toJson(),
          'localReceiptImagePath': file.path,
          if (!income) 'aiCaptureId': 'ai_input_receipt',
          'requestBody': {
            'userId': 'owner',
            'idempotencyKey': key,
            'amount': 146,
            'currency': 'INR',
            'date': '2026-11-21',
            'clientCreatedAt': entry.createdAt.toIso8601String(),
          },
        },
      );
      var now = DateTime.now().toUtc();
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final coordinator = SyncCoordinator(
        database: db,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
        now: () => now,
      );

      // The upload succeeds, then the save fails and is retried later.
      await coordinator.drainOutbox(maxMutations: 1);
      final pending = (await db.getOutboxMutations()).single;
      expect(pending.status, localMutationStatusFailed);
      expect(uploads, hasLength(1), reason: pending.lastError);
      now = pending.retryAfter!.add(const Duration(seconds: 1));

      await coordinator.drainOutbox(maxMutations: 1);
      final mutation = (await db.getOutboxMutations()).single;
      expect(
        mutation.status,
        localMutationStatusSynced,
        reason: mutation.lastError,
      );
      expect(uploads, hasLength(2));
      expect(uploads.map((request) => request.headers['x-upsert']), [
        'false',
        'false',
      ]);
      expect(
        requests.map((request) => request['receiptImageUrl']).toSet().single,
        contains('/expense-receipts/receipts/owner/'),
      );
      expect(ledger, hasLength(1));
      // Nobody can work out the public link from the mutation or the time.
      final name = Uri.parse(
        requests.last['receiptImageUrl'] as String,
      ).pathSegments.last;
      expect(name, isNot(contains(key.split(':').last)));
      expect(
        name,
        StorageConfig.queuedReceiptFileName(key, [0xff, 0xd8, 0xff, 0xd9]),
      );
    });
  }

  for (final scenario in [
    'permanently missing',
    'undecodable',
    'oversized',
    'storage outage',
    'committed before loss',
  ]) {
    test('queued receipt: $scenario', () async {
      requests.clear();
      ledger.clear();
      uploads.clear();
      storageUnavailable = scenario == 'storage outage';
      lostReply = scenario == 'committed before loss';
      final previousPlatform = FlutterImageCompressPlatform.instance;
      FlutterImageCompressPlatform.instance = _ReceiptCompression(scenario);
      addTearDown(
        () => FlutterImageCompressPlatform.instance = previousPlatform,
      );

      final directory = await Directory.systemTemp.createTemp(
        'queued-receipt-',
      );
      final file = File('${directory.path}/receipt.jpg');
      if (scenario != 'permanently missing') await file.writeAsBytes([1, 2, 3]);
      final db = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
        await directory.delete(recursive: true);
      });

      final entry = ExpenseEntry(
        id: 'optimistic_receipt',
        userId: 'owner',
        amountCents: 14600,
        currency: 'INR',
        date: DateTime(2026, 11, 21),
        createdAt: DateTime.utc(2026, 11, 21),
        type: 'expense',
        localReceiptImagePath: file.path,
      );
      const key = 'mobile:test-receipt';
      await db.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: key,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'transaction': entry.toJson(),
          'localReceiptImagePath': file.path,
          'requestBody': {
            'userId': 'owner',
            'idempotencyKey': key,
            'amount': 146,
            'currency': 'INR',
            'date': '2026-11-21',
            'clientCreatedAt': entry.createdAt.toIso8601String(),
          },
        },
      );
      var now = DateTime.now().toUtc();
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final coordinator = SyncCoordinator(
        database: db,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
        now: () => now,
      );
      final events = <String>[];
      container.listen(appMutationErrorProvider, (_, event) {
        if (event != null) {
          expect(event.transactionLabel, contains('INR 146'));
          events.add(event.feature);
        }
      });

      final unusable = !storageUnavailable && !lostReply;
      if (!unusable) {
        await coordinator.drainOutbox(maxMutations: 1);
        final pending = (await db.getOutboxMutations()).single;
        expect(pending.status, localMutationStatusFailed);
        expect(await file.exists(), isTrue);
        expect(events, isEmpty);
        expect(
          requests,
          hasLength(storageUnavailable ? 0 : 1),
          reason: pending.lastError,
        );
        expect(uploads, hasLength(1), reason: pending.lastError);
        expect(uploads.single.headers['x-upsert'], 'false');
        if (lostReply) await file.delete();
        now = pending.retryAfter!.add(const Duration(seconds: 1));
        storageUnavailable = false;
        lostReply = false;
      }

      await coordinator.drainOutbox(maxMutations: 1);
      await coordinator.drainOutbox(maxMutations: 1);
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(
        requests.map((request) => request['idempotencyKey']),
        List.filled(scenario == 'committed before loss' ? 2 : 1, key),
      );
      expect(ledger, hasLength(1));
      final visible = await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      );
      expect(visible.single.id, 'canonical');
      expect(visible.single.amountCents, 14600);
      expect(
        visible.single.receiptImageUrl,
        unusable ? isNull : contains('/expense-receipts/'),
      );
      expect(events, unusable ? ['receipt'] : isEmpty);
      expect(await file.exists(), isFalse);
      expect(
        uploads.map((request) => request.method),
        List.filled(
          scenario == 'storage outage'
              ? 2
              : scenario == 'committed before loss'
              ? 1
              : 0,
          'POST',
        ),
      );
    });
  }

  Future<void> queue(
    MonekoDatabase db,
    String key, {
    String? path,
    bool income = false,
  }) async {
    final entry = ExpenseEntry(
      id: 'optimistic-$key',
      userId: 'owner',
      amountCents: 14600,
      currency: 'INR',
      date: DateTime(2026, 11, 21),
      createdAt: DateTime.utc(2026, 11, 21),
      type: income ? 'income' : 'expense',
      localReceiptImagePath: path,
    );
    await db.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: key,
      operation: 'create',
      payload: {
        'functionName': income ? 'save-income' : 'save-expense',
        'transaction': entry.toJson(),
        if (path != null) 'localReceiptImagePath': path,
        'requestBody': {
          'userId': 'owner',
          'idempotencyKey': key,
          'amount': 146,
          'currency': 'INR',
          'date': '2026-11-21',
          'clientCreatedAt': entry.createdAt.toIso8601String(),
        },
      },
    );
  }

  test(
    'production logout parks a create, its dependent edit and receipt through reopen',
    () async {
      requests.clear();
      ledger.clear();
      uploads.clear();
      final previous = FlutterImageCompressPlatform.instance;
      FlutterImageCompressPlatform.instance = _ReceiptCompression();
      final directory = await Directory.systemTemp.createTemp('logout-ledger-');
      MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open('${directory.path}/ledger.sqlite'),
      );
      var db = open();
      final receipt = await File(
        '${directory.path}/receipt.jpg',
      ).writeAsBytes([1]);
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
      );
      addTearDown(() async {
        FlutterImageCompressPlatform.instance = previous;
        container.dispose();
        await db.close();
        await directory.delete(recursive: true);
      });
      const key = 'logout-original';
      await queue(db, key, path: receipt.path);
      final original = (await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      )).single;
      await db.writeOptimisticTransactionUpdate(
        originalEntry: original,
        updatedEntry: original.copyWith(amountCents: 17500),
        clientMutationId: 'dependent-edit',
        payload: {
          'expenseId': original.id,
          'updates': {'amount_cents': 17500},
        },
      );
      final auth = container.read(authProvider.notifier) as _FixtureAuth;
      await container
          .read(userFinancialCacheCleanupProvider)
          .clearForLogout(
            userId: 'owner',
            signOut: () async => auth.switchActor(''),
          );
      expect(await receipt.exists(), isTrue);
      await db.close();
      db = open();
      container.invalidate(localDatabaseProvider);
      auth.switchActor('other');
      db.restorePendingTransactionsAfterLogin('other');
      expect(
        await db.getRecentTransactions(userId: 'other', householdId: null),
        isEmpty,
      );
      expect(await db.getOutboxMutations(), isEmpty);
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(requests, isEmpty);
      auth.switchActor('owner');
      db.restorePendingTransactionsAfterLogin('owner');
      expect(
        (await db.getOutboxMutations()).map((row) => row.clientMutationId),
        containsAll([key, 'dependent-edit']),
      );
      expect(
        (await db.getRecentTransactions(
          userId: 'owner',
          householdId: null,
        )).single.amountCents,
        17500,
      );
      await live.drainOutbox();
      expect(requests.map((body) => body['idempotencyKey']), [key]);
      expect(ledger.values.map((row) => row['amount_cents']), [17500]);
      expect(
        (await db.getRecentTransactions(
          userId: 'owner',
          householdId: null,
        )).single.id,
        'canonical-$key',
      );
      expect(await receipt.exists(), isFalse);
    },
  );

  for (final scenario in [
    'expiry',
    'replacement',
    'throw-before',
    'throw-after',
    'edit',
    'delete',
    'erase-account',
    'reset',
    'notice',
  ]) {
    test('production database lifecycle: $scenario', () async {
      requests.clear();
      ledger.clear();
      uploads.clear();
      final directory = await Directory.systemTemp.createTemp(
        'owner-lifecycle-',
      );
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestSupportPath(directory.path);
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer open() => ProviderContainer(
        overrides: [
          authProvider.overrideWith(_FixtureAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
      );
      var c = open();
      addTearDown(() async {
        c.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      var db = await c.read(localDatabaseProvider.future);
      final auth = c.read(authProvider.notifier) as _FixtureAuth;
      final cleanup = c.read(userFinancialCacheCleanupProvider);
      Future<List<ExpenseEntry>> visible() =>
          db.getRecentTransactions(userId: 'owner', householdId: null);
      final erase = scenario == 'reset' || scenario == 'erase-account';
      final root = await Directory(
        '${directory.path}/queued_receipts',
      ).create();
      final file = File('${root.path}/optimistic-original.image');
      final picker = File('${directory.path}/picker.image');
      final otherFolder = await Directory(
        '${root.path}/${MonekoDatabase.queuedReceiptOwnerFolder('other')}',
      ).create();
      final other = File('${otherFolder.path}/other.image');
      if (erase) {
        for (final file in [file, picker, other]) {
          await file.writeAsBytes([1]);
        }
      }
      await queue(
        db,
        'original',
        path: erase || scenario == 'notice' ? file.path : null,
      );
      if (erase) {
        if (scenario == 'reset') {
          await cleanup.clearForFinancialDataReset(userId: 'owner');
        } else {
          await cleanup.clearForLogout(userId: 'owner', accountDeleted: true);
        }
        expect(await db.getOutboxMutations(), isEmpty);
        expect(await file.exists(), isFalse);
        expect(await picker.exists(), isTrue);
        expect(await other.exists(), isTrue);
        return;
      }
      final live = await c.read(mobileOutboxSyncCoordinatorProvider.future);
      List<ExpenseEntry>? stale;
      if (scenario == 'edit' || scenario == 'delete' || scenario == 'notice') {
        if (scenario == 'delete') await queue(db, 'second');
        await live.drainOutbox();
        stale = await visible();
        if (scenario == 'edit') {
          final original = stale.single;
          await db.writeOptimisticTransactionUpdate(
            originalEntry: original,
            updatedEntry: original.copyWith(amountCents: 17500),
            clientMutationId: 'edit',
            payload: {
              'userId': 'owner',
              'expenseId': original.id,
              'updates': {'amount_cents': 17500},
            },
          );
        } else if (scenario == 'delete') {
          await db.writeOptimisticTransactionDelete(
            entries: stale,
            actingUserId: 'owner',
            clientMutationId: 'delete',
            payload: {
              'userId': 'owner',
              'expenseIds': stale.map((row) => row.id).join(','),
            },
          );
        }
        if (scenario != 'notice')
          await cleanup.clearForLogout(
            userId: 'owner',
            signOut: () async => auth.switchActor(''),
          );
      } else {
        if (scenario.startsWith('throw-')) {
          await expectLater(
            cleanup.clearForLogout(
              userId: 'owner',
              signOut: () async {
                if (scenario == 'throw-after') auth.switchActor('');
                throw const SocketException('sign-out interrupted');
              },
            ),
            throwsA(isA<SocketException>()),
          );
          expect((await visible()).length, scenario == 'throw-before' ? 1 : 0);
        } else if (scenario == 'expiry') {
          auth.switchActor('');
          // Expiry keeps the owner's queued work in place but sends nothing.
          expect((await visible()).single.amountCents, 14600);
          await live.drainOutbox();
          expect(requests, isEmpty);
        }
        auth.switchActor('other');
        expect(await visible(), isEmpty);
        expect(await db.getOutboxMutations(), isEmpty);
        await live.drainOutbox();
        expect(requests, isEmpty);
        await cleanup.clearForLogout(
          userId: 'other',
          signOut: () async => auth.switchActor(''),
        );
      }
      c.dispose();
      c = open();
      db = await c.read(localDatabaseProvider.future);
      if (scenario == 'notice') {
        final id = (await visible()).single.id;
        expect(db.needsReplacementReceipt('owner', id), isTrue);
        expect(db.needsReplacementReceipt('other', id), isFalse);
        return;
      }
      if (scenario == 'delete') {
        expect(await visible(), isEmpty);
        await db.upsertTransactions(stale!);
        expect(await visible(), isEmpty);
      } else {
        expect(
          (await visible()).single.amountCents,
          scenario == 'edit' ? 17500 : 14600,
        );
      }
      final replayer = await c.read(mobileOutboxSyncCoordinatorProvider.future);
      await replayer.drainOutbox();
      await replayer.drainOutbox();
      if (scenario == 'delete') {
        expect(ledger, isEmpty);
        expect(await visible(), isEmpty);
      } else {
        expect(requests.map((row) => row['idempotencyKey']), ['original']);
        expect(
          ledger.values.single['amount_cents'],
          scenario == 'edit' ? 17500 : 14600,
        );
        expect((await visible()).single.id, 'canonical-original');
      }
    });
  }

  test(
    'timed-out upload does not block a later expense or dispatch on late completion',
    () async {
      requests.clear();
      ledger.clear();
      uploads.clear();
      final previous = FlutterImageCompressPlatform.instance;
      FlutterImageCompressPlatform.instance = _ReceiptCompression();
      final db = MonekoDatabase.inMemory();
      final directory = await Directory.systemTemp.createTemp('held-upload-');
      final receipt = await File(
        '${directory.path}/receipt.jpg',
      ).writeAsBytes([1]);
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
          queuedReceiptTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 150),
          ),
        ],
      );
      final release = Completer<void>();
      final started = Completer<void>();
      uploadRelease = release;
      uploadStarted = started;
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        uploadRelease = null;
        uploadStarted = null;
        FlutterImageCompressPlatform.instance = previous;
        container.dispose();
        await db.close();
        await directory.delete(recursive: true);
      });
      await queue(db, 'photo', path: receipt.path);
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final drain = coordinator.drainOutbox();
      await started.future;
      await queue(db, 'independent');
      await drain;
      expect(release.isCompleted, isFalse);
      expect(requests.map((body) => body['idempotencyKey']), ['independent']);
      expect(await receipt.exists(), isTrue);
      expect(uploads.single.headers['x-upsert'], 'false');
      (container.read(authProvider.notifier) as _FixtureAuth).switchActor(
        'other',
      );
      release.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(requests, hasLength(1));
      expect(ledger, hasLength(1));
      expect(
        (await db.getOutboxMutations())
            .firstWhere((row) => row.clientMutationId == 'photo')
            .status,
        localMutationStatusFailed,
      );
    },
  );

  for (final (scenario, recovery) in [
    ('wrong key', 'edited replay'),
    ('missing income type', 'legacy'),
    ('wrong key', 'deleted'),
  ]) {
    test('$scenario remains pending until $recovery', () async {
      requests.clear();
      ledger.clear();
      invalidAck = scenario;
      final db = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
        ],
      );
      addTearDown(() async {
        invalidAck = null;
        container.dispose();
        await db.close();
      });
      final income = scenario == 'missing income type';
      await queue(db, 'original', income: income);
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      var now = DateTime.now().toUtc();
      final coordinator = SyncCoordinator(
        database: db,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
        now: () => now,
      );
      await coordinator.drainOutbox();
      final failed = (await db.getOutboxMutations()).single;
      expect(failed.status, localMutationStatusFailed);
      final local = (await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      )).single;
      expect(local.id, 'optimistic-original');
      expect(local.type, income ? 'income' : 'expense');
      expect(local.spendingEffect, income ? 0 : 146);
      now = failed.retryAfter!.add(const Duration(seconds: 1));
      invalidAck = recovery;
      if (recovery == 'edited replay')
        ledger['original']!['amount_cents'] = 12300;
      if (recovery == 'deleted') ledger.clear();
      await coordinator.drainOutbox();
      await coordinator.drainOutbox();
      final rows = await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      );
      expect(requests.map((body) => body['idempotencyKey']), [
        'original',
        'original',
      ]);
      if (recovery == 'deleted') {
        expect(rows, isEmpty);
      } else {
        expect(rows.single.id, 'canonical-original');
        expect(
          rows.single.amountCents,
          recovery == 'edited replay' ? 12300 : 14600,
        );
        expect(rows.single.type, income ? 'income' : 'expense');
        expect(ledger, hasLength(1));
      }
    });
  }
}
