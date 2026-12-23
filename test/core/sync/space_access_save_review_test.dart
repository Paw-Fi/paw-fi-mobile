import 'dart:convert';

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
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'member', email: 'member@example.com');
}

/// An expense queued offline for a Shared Space the user was removed from
/// before it was sent. save-expense refuses it (403 UNAUTHORIZED, "Forbidden
/// household scope") and stores nothing. The draft is held for the user to
/// choose: save it to Personal or discard it. It is never deleted silently
/// and never filed as Personal on its own.
void main() {
  final received = <Map<String, dynamic>>[];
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
        if (!request.url.path.endsWith('/functions/v1/save-expense')) {
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        received.add(body);
        final refused =
            body['householdId'] != null || body['merchant'] == 'refused';
        final response = refused
            ? {
                'success': false,
                'code': 'UNAUTHORIZED',
                'error': 'Forbidden household scope',
              }
            : {
                'success': true,
                'data': {
                  'id': 'canonical',
                  'user_id': 'member',
                  'household_id': null,
                  'amount_cents': 1200000,
                  'currency': 'KRW',
                  'category': 'food',
                  'merchant': body['merchant'],
                  'date': body['date'],
                  'created_at': body['clientCreatedAt'],
                  'type': 'expense',
                },
              };
        return http.Response(
          jsonEncode(response),
          refused ? 403 : 200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  const mutationId = 'mobile:optimistic_space_review';
  const optimisticId = 'optimistic_space_review';
  const space = 'space-left';

  Future<(MonekoDatabase, ProviderContainer)> queued({
    String? household = space,
    String merchant = '김밥천국',
    bool withSnapshot = true,
  }) async {
    received.clear();
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    db.bindTransactionSession('member');
    final entry = ExpenseEntry(
      id: optimisticId,
      userId: 'member',
      householdId: household,
      amountCents: 1200000,
      currency: 'KRW',
      date: DateTime(2026, 12, 7),
      createdAt: DateTime.utc(2026, 12, 7, 3, 15),
      category: 'food',
      merchant: merchant,
      walletId: household == null ? null : 'space-wallet',
      type: 'expense',
    );
    await db.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: mutationId,
      operation: 'create',
      payload: {
        'clientRecordId': optimisticId,
        'clientMutationId': mutationId,
        'idempotencyKey': mutationId,
        'functionName': 'save-expense',
        'requestBody': {
          'clientRecordId': optimisticId,
          'clientMutationId': mutationId,
          'idempotencyKey': mutationId,
          'userId': 'member',
          'amount': 12000,
          'currency': 'KRW',
          'category': 'food',
          'categoryAlreadyResolved': true,
          'merchant': merchant,
          'date': '2026-12-07',
          'clientCreatedAt': '2026-12-07T03:15:00.000Z',
          if (household != null) ...{
            'householdId': household,
            'isPortfolio': false,
            'accountId': 'space-wallet',
            'payerUserId': 'member',
            'customSplits': {
              'type': 'equal',
              'splits': [
                {'userId': 'member'},
                {'userId': 'owner'},
              ],
            },
          } else
            'accountId': null,
        },
        // Some save paths queue only the request (no row snapshot).
        if (withSnapshot) 'transaction': entry.toJson(),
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
    return (db, container);
  }

  Future<List<String>> shownIn(MonekoDatabase db, String? household) async => [
    for (final row in await db.getTransactionsFeedItems(
      LocalTransactionsFeedQuery(userId: 'member', householdId: household),
    ))
      row.id,
  ];

  test('a Space create refused because the user left the Space is held for '
      'review, intact and not retried', () async {
    final (db, container) = await queued();

    final create = (await db.getOutboxMutations()).single;
    expect(create.status, localMutationStatusNeedsReview);
    expect(create.lastError, spaceAccessRevokedCode);
    final kept = await db.getTransactionByIdOrClientRecordId(
      optimisticId,
      visibleOnly: true,
    );
    expect(kept, isNotNull, reason: 'nothing the user entered is deleted');
    expect(kept!.amountCents, 1200000);
    expect(kept.merchant, '김밥천국');
    expect(kept.householdId, space, reason: 'never moved to Personal alone');
    expect(await shownIn(db, null), isEmpty);
    expect(await db.getReviewedTransactionCreates('member'), hasLength(1));
    expect(
      (await container.read(
        transactionSyncStatesProvider.future,
      ))[optimisticId],
      TransactionSyncState.notSynced,
    );
    final notice = container.read(appMutationErrorProvider);
    expect(notice?.feature, pocketSaveRejectedFeature);
    expect(notice?.id, mutationId);
    expect(notice?.code, spaceAccessRevokedCode);

    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    expect(received, hasLength(1), reason: 'held, not retried');
  });

  test('choosing Personal saves the draft once with the same key, without '
      'the Space, its wallet or its split', () async {
    final (db, container) = await queued();
    final review = container.read(pocketSaveReviewProvider);
    final held = (await review.find(transactionId: optimisticId))!;

    expect(
      await review.retry(
        held,
        date: DateTime(2026, 12, 7),
        pocket: null,
        toPersonal: true,
      ),
      isTrue,
    );
    expect(await shownIn(db, null), [optimisticId]);
    expect(await shownIn(db, space), isEmpty);

    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    expect(received, hasLength(2));
    final sent = received.last;
    expect(sent['idempotencyKey'], mutationId);
    expect(sent['amount'], 12000);
    expect(sent['currency'], 'KRW');
    expect(sent['merchant'], '김밥천국');
    for (final field in [
      'householdId',
      'isPortfolio',
      'payerUserId',
      'customSplits',
      'pocketId',
    ]) {
      expect(sent.containsKey(field), isFalse, reason: field);
    }
    expect(sent.containsKey('accountId'), isTrue);
    expect(sent['accountId'], isNull, reason: 'explicitly unassigned');
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
    expect(await shownIn(db, null), ['canonical']);
  });

  test('a held draft queued without a row snapshot (the save provider and '
      'income paths) can still be saved to Personal', () async {
    final (db, container) = await queued(withSnapshot: false);
    final review = container.read(pocketSaveReviewProvider);
    final held = (await review.find(transactionId: optimisticId))!;
    expect(held.lastError, spaceAccessRevokedCode);

    expect(
      await review.retry(
        held,
        date: DateTime(2026, 12, 7),
        pocket: null,
        toPersonal: true,
      ),
      isTrue,
    );
    expect(await shownIn(db, null), [optimisticId]);
    expect(await shownIn(db, space), isEmpty);
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    expect(received.last.containsKey('householdId'), isFalse);
    expect(received.last['idempotencyKey'], mutationId);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  test('discarding the held draft removes it without an error', () async {
    final (db, container) = await queued();
    final review = container.read(pocketSaveReviewProvider);
    final held = (await review.find(transactionId: optimisticId))!;
    container.read(appMutationErrorProvider.notifier).state = null;

    expect(await review.discard(held), isTrue);
    expect(
      await db.getTransactionByIdOrClientRecordId(
        optimisticId,
        visibleOnly: true,
      ),
      isNull,
    );
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test(
    'a refused Personal create (no Space) is held as a refused entry, not as '
    'one whose Space was left',
    () async {
      final (db, container) = await queued(
        household: null,
        merchant: 'refused',
      );
      final held = (await db.getOutboxMutations()).single;
      expect(held.status, localMutationStatusNeedsReview);
      expect(held.lastError, saveRefusedCode);
      expect(
        await db.getTransactionByIdOrClientRecordId(
          optimisticId,
          visibleOnly: true,
        ),
        isNotNull,
      );
      expect(container.read(appMutationErrorProvider)?.code, saveRefusedCode);
    },
  );
}
