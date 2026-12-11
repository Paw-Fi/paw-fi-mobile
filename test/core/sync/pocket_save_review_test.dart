import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

/// A save whose explicitly selected Pocket cannot accept it is held for
/// review with everything that was entered, then corrected and saved with the
/// same key, or discarded.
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
        // The selected Pocket has no instance in March 2027.
        final rejected =
            body['pocketId'] != null && body['date'] == '2027-03-20';
        final response = rejected
            ? {
                'success': false,
                'code': 'POCKET_NOT_FOUND',
                'error': 'The selected Pocket could not accept this expense.',
              }
            : {
                'success': true,
                'data': {
                  'id': 'canonical',
                  'user_id': 'owner',
                  'amount_cents': 4250,
                  'currency': 'EUR',
                  'category': 'food',
                  'merchant': body['merchant'],
                  'date': body['date'],
                  'created_at': body['clientCreatedAt'],
                  'type': 'expense',
                },
              };
        return http.Response(
          jsonEncode(response),
          rejected ? 409 : 200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  const mutationId = 'mobile:optimistic_pocket_review';
  const optimisticId = 'optimistic_pocket_review';
  const holiday = AiInputPocket(id: 'lineage-h', name: 'Holiday');

  Future<(MonekoDatabase, ProviderContainer)> heldDraft() async {
    received.clear();
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final entry = ExpenseEntry(
      id: optimisticId,
      userId: 'owner',
      amountCents: 4250,
      currency: 'EUR',
      date: DateTime(2027, 3, 20),
      createdAt: DateTime.utc(2027, 3, 20, 12, 30),
      category: 'food',
      merchant: 'Café Ünal',
      type: 'expense',
    );
    await db.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: mutationId,
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'requestBody': {
          'userId': 'owner',
          'amount': 42.5,
          'currency': 'EUR',
          'category': 'food',
          'merchant': 'Café Ünal',
          'date': '2027-03-20',
          'clientCreatedAt': '2027-03-20T12:30:00.000Z',
          'idempotencyKey': mutationId,
          'pocketId': holiday.id,
        },
        'transaction': entry.toJson(),
        'pocketSelection': holiday.toJson(),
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

  test(
    'a rejected explicit Pocket holds the draft for review, intact',
    () async {
      final (db, container) = await heldDraft();

      final create = (await db.getOutboxMutations()).single;
      expect(create.status, localMutationStatusNeedsReview);
      expect(create.lastError, 'POCKET_NOT_FOUND');
      // Nothing the user entered is lost.
      final kept = await db.getTransactionByIdOrClientRecordId(optimisticId);
      expect(kept, isNotNull);
      expect(kept!.amountCents, 4250);
      expect(kept.merchant, 'Café Ünal');
      expect(kept.category, 'food');
      expect(kept.date, DateTime(2027, 3, 20));
      final payload = jsonDecode(create.payloadJson) as Map<String, dynamic>;
      expect(payload['pocketSelection'], holiday.toJson());
      expect(await db.getReviewedTransactionCreates('owner'), hasLength(1));
      expect(
        (await container.read(
          transactionSyncStatesProvider.future,
        ))[optimisticId],
        TransactionSyncState.notSynced,
      );

      final notice = container.read(appMutationErrorProvider);
      expect(notice?.feature, pocketSaveRejectedFeature);
      expect(notice?.id, mutationId);
      expect(notice?.code, 'POCKET_NOT_FOUND');

      // Held: still exclusive, so it never matches a Pocket by category, and
      // it is not counted in the Pocket that refused it.
      final outbox = await db.getOutboxMutations();
      final policies = pendingPocketPoliciesFromOutbox(outbox, userId: 'owner');
      expect(policies.single.isExplicitOnly, isTrue);
      expect(
        pendingPocketAssignmentsFromOutbox(outbox, userId: 'owner'),
        isEmpty,
      );

      // Not retried by later drains.
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await coordinator.drainOutbox();
      expect(received, hasLength(1));
    },
  );

  test(
    'a corrected date saves with the same key and the same Pocket',
    () async {
      final (db, container) = await heldDraft();
      final review = container.read(pocketSaveReviewProvider);
      final held = (await review.find(transactionId: optimisticId))!;

      expect(
        await review.retry(held, date: DateTime(2027, 2, 14), pocket: holiday),
        isTrue,
      );
      final requeued = (await db.getOutboxMutations()).single;
      expect(requeued.status, localMutationStatusQueued);
      final shown = await db.getTransactionByIdOrClientRecordId(optimisticId);
      expect(shown?.date, DateTime(2027, 2, 14));
      expect(shown?.merchant, 'Café Ünal');

      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await coordinator.drainOutbox();
      expect(received, hasLength(2));
      final sent = received.last;
      expect(sent['date'], '2027-02-14');
      expect(sent['pocketId'], holiday.id);
      expect(sent['idempotencyKey'], mutationId);
      expect(sent['merchant'], 'Café Ünal');
      expect(sent['amount'], 42.5);
      expect(
        DateTime.parse(sent['clientCreatedAt'] as String),
        DateTime.utc(2027, 2, 14, 12, 30),
        reason: 'the time of day is kept',
      );
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(await db.getReviewedTransactionCreates('owner'), isEmpty);
    },
  );

  test('clearing the Pocket saves the draft with automatic tracking', () async {
    final (db, container) = await heldDraft();
    final review = container.read(pocketSaveReviewProvider);
    final held = (await review.find(clientMutationId: mutationId))!;

    expect(
      await review.retry(held, date: DateTime(2027, 3, 20), pocket: null),
      isTrue,
    );
    final payload =
        jsonDecode((await db.getOutboxMutations()).single.payloadJson)
            as Map<String, dynamic>;
    expect(payload.containsKey('pocketSelection'), isFalse);
    expect(
      pendingPocketPoliciesFromOutbox(
        await db.getOutboxMutations(),
        userId: 'owner',
      ),
      isEmpty,
      reason: 'without a Pocket the expense is automatic',
    );

    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    expect(received.last.containsKey('pocketId'), isFalse);
    expect(received.last['date'], '2027-03-20');
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  test('discarding removes the draft without reporting an error', () async {
    final (db, container) = await heldDraft();
    final review = container.read(pocketSaveReviewProvider);
    final held = (await review.find(transactionId: optimisticId))!;
    container.read(appMutationErrorProvider.notifier).state = null;

    expect(await review.discard(held), isTrue);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
    expect(await db.getTransactionByIdOrClientRecordId(optimisticId), isNull);
    expect(container.read(appMutationErrorProvider), isNull);
    expect(await review.find(transactionId: optimisticId), isNull);
  });

  test('a stale review never overwrites a newer correction', () async {
    final (db, container) = await heldDraft();
    final review = container.read(pocketSaveReviewProvider);
    final held = (await review.find(transactionId: optimisticId))!;
    expect(
      await review.retry(held, date: DateTime(2027, 2, 14), pocket: holiday),
      isTrue,
    );

    // The same, now outdated, review is submitted again.
    expect(
      await review.retry(held, date: DateTime(2027, 1, 5), pocket: null),
      isFalse,
    );
    expect(await review.discard(held), isFalse);
    final payload =
        jsonDecode((await db.getOutboxMutations()).single.payloadJson)
            as Map<String, dynamic>;
    expect((payload['requestBody'] as Map)['date'], '2027-02-14');
    expect(
      await db.getTransactionByIdOrClientRecordId(optimisticId),
      isNotNull,
    );
  });
}
