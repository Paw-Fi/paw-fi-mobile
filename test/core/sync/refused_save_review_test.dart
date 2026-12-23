import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'member', email: 'member@example.com');
}

const _key = 'mobile:optimistic_refused';
const _id = 'optimistic_refused';

/// A queued new entry the server finally refuses is held for the user to edit
/// or discard (owner decision 2026-12-23). Nothing they entered is removed.
void main() {
  var status = 400;
  String? code = 'VALIDATION_ERROR';
  var requests = 0;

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
        final saves = request.url.pathSegments.last.startsWith('save-');
        if (saves) requests++;
        return http.Response(
          saves
              ? jsonEncode({
                  'success': false,
                  'code': ?code,
                  'error': 'Server text the user never sees',
                })
              : '[]',
          saves ? status : 200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    status = 400;
    code = 'VALIDATION_ERROR';
    requests = 0;
  });

  Future<ProviderContainer> drain(MonekoDatabase db) async {
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async => db),
        authProvider.overrideWith(_FixtureAuth.new),
      ],
    );
    addTearDown(container.dispose);
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    return container;
  }

  Future<void> queue(
    MonekoDatabase db, {
    bool isIncome = false,
    Map<String, dynamic> extraBody = const {},
  }) async {
    final entry = ExpenseEntry(
      id: _id,
      userId: 'member',
      amountCents: 2550,
      currency: 'EUR',
      date: DateTime(2026, 12, 7),
      createdAt: DateTime.utc(2026, 12, 7, 9),
      category: 'food',
      merchant: '午饭',
      type: isIncome ? 'income' : 'expense',
    );
    await db.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: _key,
      operation: 'create',
      payload: {
        'functionName': isIncome ? 'save-income' : 'save-expense',
        'requestBody': {
          'userId': 'member',
          'idempotencyKey': _key,
          'amount': 25.5,
          'currency': 'EUR',
          'category': 'food',
          'merchant': '午饭',
          'date': '2026-12-07',
          'clientCreatedAt': '2026-12-07T09:00:00.000Z',
          ...extraBody,
        },
        'transaction': entry.toJson(),
      },
    );
  }

  Future<ExpenseEntry?> shown(MonekoDatabase db) =>
      db.getTransactionByIdOrClientRecordId(_id, visibleOnly: true);

  for (final (kind, isIncome, answer, answerCode) in [
    ('expense', false, 400, 'VALIDATION_ERROR'),
    ('income', true, 400, 'VALIDATION_ERROR'),
    ('expense no longer allowed', false, 403, 'UNAUTHORIZED'),
  ]) {
    test('a refused $kind is held, kept and not sent again', () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      db.bindTransactionSession('member');
      status = answer;
      code = answerCode;
      await queue(db, isIncome: isIncome);
      final container = await drain(db);

      final held = (await db.getOutboxMutations()).single;
      expect(held.status, localMutationStatusNeedsReview);
      expect(held.lastError, saveRefusedCode);
      expect((await shown(db))?.merchant, '午饭');
      expect(
        (await container.read(transactionSyncStatesProvider.future))[_id],
        TransactionSyncState.notSynced,
      );
      final notice = container.read(appMutationErrorProvider);
      expect(notice?.feature, pocketSaveRejectedFeature);
      expect(notice?.code, saveRefusedCode);
      expect(notice?.id, _key);
      expect(notice?.ownerId, 'member');

      await drain(db);
      expect(requests, 1);
    });
  }

  test('a held entry is still there after a restart', () async {
    final directory = Directory.systemTemp.createTempSync('refused-save');
    addTearDown(() => directory.deleteSync(recursive: true));
    MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
      sqlite3.open('${directory.path}/moneko.db'),
    );
    var db = open();
    db.bindTransactionSession('member');
    await queue(db);
    await drain(db);
    await db.close();

    db = open();
    addTearDown(db.close);
    db.bindTransactionSession('member');
    final container = await drain(db);
    final held = await container
        .read(pocketSaveReviewProvider)
        .find(transactionId: _id);
    expect(held?.lastError, saveRefusedCode);
    expect((await shown(db))?.amountCents, 2550);
    expect(requests, 1);
  });

  test('discarding a held entry removes it without an error', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    db.bindTransactionSession('member');
    await queue(db);
    final container = await drain(db);
    container.read(appMutationErrorProvider.notifier).state = null;
    final review = container.read(pocketSaveReviewProvider);

    expect(
      await review.discard((await review.find(transactionId: _id))!),
      isTrue,
    );
    expect(await shown(db), isNull);
    expect(await db.getReviewedTransactionCreates('member'), isEmpty);
    expect(container.read(appMutationErrorProvider), isNull);
  });

  for (final (answer, answerCode) in [
    (400, null),
    (404, 'NOT_FOUND'),
    (413, null),
  ]) {
    test('an unrecognised $answer stays queued and is retried', () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      db.bindTransactionSession('member');
      status = answer;
      code = answerCode;
      await queue(db);
      final container = await drain(db);

      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusFailed,
      );
      expect(await shown(db), isNotNull);
      expect(container.read(appMutationErrorProvider), isNull);
    });
  }

  // Saved once and deleted since: holding it would save it again. A series
  // cannot be corrected in the entry form.
  for (final (kind, answer, answerCode, body) in [
    ('entry deleted since', 410, 'TRANSACTION_DELETED', <String, dynamic>{}),
    (
      'recurring series',
      400,
      'VALIDATION_ERROR',
      <String, dynamic>{'isRecurring': true},
    ),
  ]) {
    test('a refused $kind is not held', () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      db.bindTransactionSession('member');
      status = answer;
      code = answerCode;
      await queue(db, extraBody: body);
      await drain(db);
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
    });
  }
}
