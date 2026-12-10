import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

void main() {
  final received = <Map<String, dynamic>>[];
  final updateCalls = <String, int>{};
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
        if (request.url.path.endsWith('/update-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final updates = body['updates'] as Map<String, dynamic>;
          final category = updates['category'];
          updateCalls.update('$category', (count) => count + 1,
              ifAbsent: () => 1);
          final (status, response) = switch (category) {
            'server' => (
                500,
                {
                  'success': false,
                  'code': 'SERVER_ERROR',
                  'error': 'Failed to finalize expense splits',
                },
              ),
            'unauthenticated' => (
                401,
                {
                  'success': false,
                  'code': 'UNAUTHORIZED',
                  'error': 'Authentication required',
                },
              ),
            'rejected' => (
                400,
                {
                  'success': false,
                  'code': 'VALIDATION_ERROR',
                  'error': 'Invalid edit',
                },
              ),
            'retry' => (503, {'success': false, 'code': 'SERVER_ERROR'}),
            _ => (
                200,
                {
                  'success': true,
                  'data': {
                    'id': category == 'mismatched'
                        ? 'other-expense'
                        : body['expenseId'],
                    'user_id': 'owner',
                    'currency': 'PHP',
                    'amount_cents': 800000,
                    'category': category,
                    'date': '2026-12-09',
                    'created_at': '2026-12-09T04:06:51Z',
                    'updated_at': '2026-12-09T04:08:00Z',
                    'type': 'expense',
                  },
                },
              ),
          };
          return http.Response(
            jsonEncode(response),
            status,
            headers: {'content-type': 'application/json'},
          );
        }
        if (!request.url.path.contains('/functions/v1/save-')) {
          return http.Response('[]', 200,
              headers: {'content-type': 'application/json'});
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        received.add(body);
        final accepted =
            DateTime.parse(body['clientCreatedAt'] as String).isUtc;
        final response = accepted
            ? {
                'success': true,
                'data': {
                  'id': 'canonical',
                  'user_id': 'owner',
                  'amount_cents': 14600,
                  'date': body['date'],
                  'currency': 'INR',
                  'merchant_id': body['merchantId'],
                  'created_at': body['clientCreatedAt'],
                  'type': request.url.path.endsWith('save-income')
                      ? 'income'
                      : 'expense',
                },
              }
            : {'success': false, 'code': 'VALIDATION_ERROR'};
        return http.Response(jsonEncode(response), accepted ? 200 : 400,
            headers: {'content-type': 'application/json'});
      }),
    );
  });

  for (final (category, expectedStatus, visibleCategory) in [
    ('taxes', localMutationStatusSynced, 'taxes'),
    ('rejected', localMutationStatusCancelled, 'savings'),
    ('retry', localMutationStatusFailed, 'retry'),
    ('mismatched', localMutationStatusFailed, 'mismatched'),
    // A server failure may follow a committed write, so the edit stays.
    ('server', localMutationStatusFailed, 'server'),
  ]) {
    test('reconciles an ordinary category edit ($category): $expectedStatus', () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      final original = ExpenseEntry(
        id: 'existing-expense',
        userId: 'owner',
        amountCents: 800000,
        currency: 'PHP',
        date: DateTime(2026, 12, 9),
        createdAt: DateTime.utc(2026, 12, 9, 4, 6, 51),
        category: 'savings',
        type: 'expense',
      );
      await db.upsertTransactions([original]);
      await db.writeOptimisticTransactionUpdate(
        originalEntry: original,
        updatedEntry: original.copyWith(category: category),
        clientMutationId: 'mobile:update',
        payload: {
          'userId': 'owner',
          'expenseId': original.id,
          'updates': {'category': category},
        },
      );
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

      expect((await db.getOutboxMutations()).single.status, expectedStatus);
      expect(
        (await db.getTransactionByIdOrClientRecordId(original.id))?.category,
        visibleCategory,
      );
      final error = container.read(appMutationErrorProvider);
      if (expectedStatus == localMutationStatusCancelled) {
        expect(error?.feature, 'transaction_edit');
      } else {
        expect(error, isNull);
      }
    });
  }

  test('an edit rejected for authentication waits for a session instead of looping', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final original = ExpenseEntry(
      id: 'existing-expense',
      userId: 'owner',
      amountCents: 800000,
      currency: 'PHP',
      date: DateTime(2026, 12, 9),
      createdAt: DateTime.utc(2026, 12, 9, 4, 6, 51),
      category: 'savings',
      type: 'expense',
    );
    await db.upsertTransactions([original]);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: original,
      updatedEntry: original.copyWith(category: 'unauthenticated'),
      clientMutationId: 'mobile:update',
      payload: {
        'userId': 'owner',
        'expenseId': original.id,
        'updates': {'category': 'unauthenticated'},
      },
    );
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
    updateCalls.remove('unauthenticated');

    await coordinator.drainOutbox();
    await coordinator.drainOutbox();
    await container.read(mobileOutboxDrainerProvider).drain();

    // No session can be refreshed here, so the request is sent once.
    expect(updateCalls['unauthenticated'], 1);
    final edit = (await db.getOutboxMutations()).single;
    expect(edit.status, localMutationStatusQueued);
    expect(edit.attemptCount, 0);
    expect(coordinator.isAwaitingSession?.call(), isTrue);
    expect(
      (await db.getTransactionByIdOrClientRecordId(original.id))?.category,
      'unauthenticated',
    );
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test('a delayed change is announced once per mutation', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    await db.enqueueMutation(
      clientMutationId: 'mobile:update',
      entityType: 'transaction',
      entityId: 'existing-expense',
      operation: 'update_transaction',
      payload: {'userId': 'owner', 'expenseId': 'existing-expense'},
    );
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
    final edit = (await db.getOutboxMutations()).single;
    const error = FunctionException(status: 500);

    await coordinator.onMutationSyncDelayed!(edit, error);
    final notice = container.read(appMutationErrorProvider);
    expect(notice?.feature, transactionSyncDelayedFeature);
    expect(notice?.ownerId, 'owner');

    container.read(appMutationErrorProvider.notifier).state = null;
    await coordinator.onMutationSyncDelayed!(edit, error);
    expect(container.read(appMutationErrorProvider), isNull);
  });

  for (final (type, editBeforeReplay, aiCapture) in [
    ('expense', false, false),
    ('income', false, false),
    ('expense', true, false),
    ('expense', false, true),
  ]) {
    test(
        'replays an older $type after reopen (edited: $editBeforeReplay, AI: $aiCapture)',
        () async {
      received.clear();
      final directory = await Directory.systemTemp.createTemp('legacy-save-');
      final path = '${directory.path}/ledger.sqlite';
      MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open(path));
      var db = open();
      addTearDown(() async {
        await db.close();
        await directory.delete(recursive: true);
      });

      final originalInstant = DateTime.utc(2026, 11, 25, 17, 15, 9, 456, 123);
      const localClock = '2026-11-25T22:45:09.456123';
      const mutationId = 'mobile:optimistic_legacy';
      final entry = ExpenseEntry(
        id: 'optimistic_legacy',
        userId: 'owner',
        amountCents: 14600,
        currency: 'INR',
        date: DateTime(2026, 11, 21),
        createdAt: originalInstant,
        merchantId: 'merchant',
        type: type,
      );
      final request = {
        'userId': 'owner',
        'amount': 146,
        'currency': 'INR',
        'date': '2026-11-21',
        'clientCreatedAt': localClock,
        'merchantId': 'merchant',
        'idempotencyKey': mutationId,
      };
      await db.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: mutationId,
        operation: 'create',
        payload: {
          'functionName': 'save-$type',
          'requestBody': request,
          'transaction': {...entry.toJson(), 'created_at': localClock},
          if (aiCapture) 'aiCaptureId': 'ai_input_fixture',
        },
      );
      final create = (await db.getOutboxMutations()).single;
      if (aiCapture) {
        await db.markMutationFailed(
          clientMutationId: mutationId,
          error: 'Prior dispatch failed',
          retryAfter: DateTime.utc(2026, 1, 1),
        );
      }
      final editedInstant = DateTime.utc(2026, 11, 21, 11);
      if (editBeforeReplay) {
        await db.writeOptimisticTransactionUpdate(
          originalEntry: entry,
          updatedEntry: entry.copyWith(createdAt: editedInstant),
          clientMutationId: 'mobile:edit',
          payload: {
            'userId': 'owner',
            'expenseId': entry.id,
            'updates': {'created_at': editedInstant.toIso8601String()},
          },
        );
      }
      await db.close();
      db = open();
      final container = ProviderContainer(overrides: [
        localDatabaseProvider.overrideWith((ref) async => db),
        authProvider.overrideWith(_FixtureAuth.new),
      ]);
      addTearDown(container.dispose);
      final coordinator =
          await container.read(mobileOutboxSyncCoordinatorProvider.future);
      await coordinator.drainOutbox(maxMutations: 1);
      if (!editBeforeReplay) await coordinator.drainOutbox();

      expect(received, [
        {
          ...request,
          'clientCreatedAt':
              (editBeforeReplay ? create.createdAt : originalInstant)
                  .toUtc()
                  .toIso8601String(),
        }
      ]);
      final outbox = await db.getOutboxMutations();
      expect(outbox.singleWhere((m) => m.operation == 'create').status,
          localMutationStatusSynced);
      if (editBeforeReplay) {
        final edit =
            outbox.singleWhere((m) => m.operation == 'update_transaction');
        expect(edit.entityId, 'canonical');
        expect(edit.status, localMutationStatusQueued);
      }
      await db.close();
      db = open();
      final row =
          (await db.getRecentTransactions(userId: 'owner', householdId: null))
              .single;
      expect(row.id, 'canonical');
      expect(row.createdAt, editBeforeReplay ? editedInstant : originalInstant);
      expect(row.amountCents, 14600);
      expect(row.merchantId, 'merchant');
    });
  }
}
