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

const _space = 'space-left';

/// A keyed save whose reply was lost was stored in a Shared Space the user has
/// since left. The replay answers 403 SAVED_NOT_ACCESSIBLE: nothing is left to
/// send or review, and Save to Personal would record it twice. UNAUTHORIZED
/// still means nothing was stored, and holds the draft.
void main() {
  final received = <Map<String, dynamic>>[];
  late (int, String) Function(Map<String, dynamic> body) answer;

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
        if (!request.url.path.contains('/functions/v1/save-')) {
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        received.add(body);
        final (status, code) = answer(body);
        return http.Response(
          jsonEncode({'success': false, 'code': code, 'error': 'refused'}),
          status,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(received.clear);

  Future<void> queue(
    MonekoDatabase db,
    String id, {
    String function = 'save-expense',
    bool recurring = false,
    String? aiCaptureId,
  }) => db.writeOptimisticTransaction(
    entry: ExpenseEntry(
      id: id,
      userId: 'member',
      householdId: _space,
      amountCents: 1200,
      currency: 'EUR',
      date: DateTime(2026, 12, 7),
      createdAt: DateTime.utc(2026, 12, 7, 3, 15),
      category: 'food',
      merchant: '午饭',
      type: function == 'save-income' ? 'income' : 'expense',
    ),
    clientMutationId: 'mobile:$id',
    operation: 'create',
    payload: {
      'functionName': function,
      'aiCaptureId': ?aiCaptureId,
      'requestBody': {
        'idempotencyKey': 'mobile:$id',
        'userId': 'member',
        'amount': 12,
        'currency': 'EUR',
        'category': 'food',
        'merchant': '午饭',
        'date': '2026-12-07',
        'householdId': _space,
        'isPortfolio': false,
        'accountId': null,
        if (recurring) ...{
          'isRecurring': true,
          'recurrence_rule': {
            'frequency': 'monthly',
            'anchor_date': '2026-12-07',
          },
        },
      },
    },
  );

  Future<(MonekoDatabase, ProviderContainer)> open() async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    db.bindTransactionSession('member');
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async => db),
        authProvider.overrideWith(_FixtureAuth.new),
      ],
    );
    addTearDown(container.dispose);
    return (db, container);
  }

  Future<void> drain(ProviderContainer container) async =>
      (await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      )).drainOutbox();

  Future<LocalMutationOutboxData> row(MonekoDatabase db, String id) async =>
      (await db.getOutboxMutations()).singleWhere(
        (mutation) => mutation.entityId == id,
      );

  Future<ExpenseEntry?> shown(MonekoDatabase db, String id) =>
      db.getTransactionByIdOrClientRecordId(id, visibleOnly: true);

  for (final (kind, function, recurring, capture) in [
    ('expense', 'save-expense', false, null),
    ('income', 'save-income', false, null),
    ('recurring expense', 'save-expense', true, null),
    ('recurring income', 'save-income', true, null),
    ('AI capture', 'save-expense', false, 'capture-1'),
  ]) {
    test(
      '$kind already saved in a Space the user left is settled, not held',
      () async {
        final (db, container) = await open();
        if (capture != null) {
          await db.enqueueMutation(
            clientMutationId: 'mobile:$capture',
            entityType: 'ai_input',
            entityId: capture,
            operation: 'analyze_ai_input',
            payload: {'userId': 'member'},
          );
          await db.markMutationSynced('mobile:$capture');
        }
        await queue(
          db,
          'optimistic_a',
          function: function,
          recurring: recurring,
          aiCaptureId: capture,
        );
        answer = (_) => (403, savedNotAccessibleCode);
        await drain(container);
        await drain(container);

        expect(received, hasLength(1), reason: 'never sent again');
        expect(
          (await row(db, 'optimistic_a')).status,
          localMutationStatusCancelled,
        );
        expect(await shown(db, 'optimistic_a'), isNull);
        expect(await db.getReviewedTransactionCreates('member'), isEmpty);
        final notice = container.read(appMutationErrorProvider);
        expect(notice?.id, 'mobile:optimistic_a');
        expect(notice?.code, savedNotAccessibleCode);
        if (capture != null) {
          for (final activity in db.readAiExpenseActivity(
            'member',
            DateTime(2000),
          )) {
            expect(activity.failed, 0, reason: 'it was saved');
            expect(activity.held, 0);
          }
        }
      },
    );

    test('$kind the Space never stored is still held for review', () async {
      final (db, container) = await open();
      await queue(
        db,
        'optimistic_a',
        function: function,
        recurring: recurring,
        aiCaptureId: capture,
      );
      answer = (_) => (403, 'UNAUTHORIZED');
      await drain(container);
      final held = await row(db, 'optimistic_a');
      expect(held.status, localMutationStatusNeedsReview);
      expect(held.lastError, spaceAccessRevokedCode);
      expect(await shown(db, 'optimistic_a'), isNotNull);
    });

    for (final (status, code) in [
      (409, 'VALIDATION_ERROR'),
      (400, 'VALIDATION_ERROR'),
      (403, 'UNAUTHORIZED'),
    ]) {
      test(
        '$kind keeps its draft when Personal refuses it ($status $code)',
        () async {
          final (db, container) = await open();
          await queue(
            db,
            'optimistic_a',
            function: function,
            recurring: recurring,
            aiCaptureId: capture,
          );
          answer = (body) => body['householdId'] != null
              ? (403, 'UNAUTHORIZED')
              : (status, code);
          await drain(container);
          final review = container.read(pocketSaveReviewProvider);
          expect(
            await review.retry(
              (await review.find(transactionId: 'optimistic_a'))!,
              date: DateTime(2026, 12, 7),
              pocket: null,
              toPersonal: true,
            ),
            isTrue,
          );
          container.read(appMutationErrorProvider.notifier).state = null;
          await drain(container);

          expect(received, hasLength(2));
          expect(received.last['idempotencyKey'], 'mobile:optimistic_a');
          final held = (await review.find(transactionId: 'optimistic_a'))!;
          expect(held.lastError, spaceAccessRevokedCode);
          expect((await shown(db, 'optimistic_a'))?.amountCents, 1200);
          expect(
            container.read(appMutationErrorProvider)?.feature,
            pocketSaveRejectedFeature,
          );
          expect(await review.discard(held), isTrue);
          expect(await shown(db, 'optimistic_a'), isNull);
        },
      );
    }
  }

  test(
    'a series moved to Personal with another date starts on that date',
    () async {
      final (db, container) = await open();
      await queue(db, 'optimistic_a', recurring: true);
      answer = (_) => (403, 'UNAUTHORIZED');
      await drain(container);
      await container
          .read(pocketSaveReviewProvider)
          .retry(
            (await db.getReviewedTransactionCreates('member')).single,
            date: DateTime(2026, 12, 9),
            pocket: null,
            toPersonal: true,
          );
      await drain(container);
      expect(received.last['date'], '2026-12-09');
      expect(
        (received.last['recurrence_rule'] as Map)['anchor_date'],
        '2026-12-09',
      );
    },
  );

  test('of several saves only the unstored one is held, and it goes to '
      'Personal with its own key', () async {
    final (db, container) = await open();
    await queue(db, 'optimistic_stored');
    await queue(db, 'optimistic_unstored');
    answer = (body) => body['idempotencyKey'] == 'mobile:optimistic_stored'
        ? (403, savedNotAccessibleCode)
        : (403, 'UNAUTHORIZED');
    await drain(container);
    final held = (await db.getReviewedTransactionCreates('member')).single;
    expect(held.entityId, 'optimistic_unstored');
    await container
        .read(pocketSaveReviewProvider)
        .retry(
          held,
          date: DateTime(2026, 12, 7),
          pocket: null,
          toPersonal: true,
        );
    await drain(container);
    expect(received, hasLength(3));
    expect(received.last['idempotencyKey'], 'mobile:optimistic_unstored');
    expect(received.last.containsKey('householdId'), isFalse);
  });

  test('a draft held by an earlier build that was in fact stored is settled '
      'when sent to Personal', () async {
    final (db, container) = await open();
    await queue(db, 'optimistic_a');
    answer = (_) => (403, 'UNAUTHORIZED');
    await drain(container);
    answer = (_) => (403, savedNotAccessibleCode);
    await container
        .read(pocketSaveReviewProvider)
        .retry(
          (await db.getReviewedTransactionCreates('member')).single,
          date: DateTime(2026, 12, 7),
          pocket: null,
          toPersonal: true,
        );
    await drain(container);
    expect(await db.getReviewedTransactionCreates('member'), isEmpty);
    expect(await shown(db, 'optimistic_a'), isNull);
    expect(
      container.read(appMutationErrorProvider)?.code,
      savedNotAccessibleCode,
    );
  });
}
