import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/signed_in_session.dart';
import '../../bank_payment_fixtures.dart';

const _owner = '6f1c2a9e-4b7d-4c3a-9e2f-8a1b3c4d5e6f';
const _other = '7a2d3b0f-5c8e-4d4b-8f3a-9b2c4d5e6f70';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _owner, email: 'o@x.test');

  void switchTo(String userId) =>
      state = AppUser(uid: userId, email: '$userId@x.test');
}

class _Consent implements AiProcessingConsentRepository {
  bool isGranted = false;

  @override
  Future<Object?> getConsent(String userId) async => {
    'user_id': userId,
    'granted': isGranted,
    'disclosure_version': isGranted ? aiProcessingDisclosureVersion : null,
    'granted_at': isGranted ? '2026-12-01T00:00:00Z' : null,
    'revoked_at': null,
  };

  @override
  Future<Object?> setConsent(String userId, bool granted) async {
    isGranted = granted;
    return getConsent(userId);
  }
}

/// The open questions about bank payments: what the server asks, less what was
/// answered here, until the server settles the answer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const list = 'get_bank_payment_questions_v1';
  const answerPayee = 'set_transaction_analytics_override_group_v1';
  const join = 'join_bank_payment_v1';
  const separate = 'separate_bank_payment_v1';
  const sort = 'sort-bank-payments';

  final sent = <({String function, Map<String, dynamic> body})>[];
  var online = true;
  // What the server asks, and what it answers to anything else.
  late Map<String, dynamic> asked;
  late Map<String, (int, Object?)> replies;
  late List<(int, int, bool)> sorting;
  Completer<void>? listGate;
  Completer<void>? answerGate;
  void Function()? whileSorting;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        http.Response reply(int status, Object? body) => http.Response(
          jsonEncode(body),
          status,
          request: request,
          headers: {'content-type': 'application/json'},
        );

        final function = request.url.pathSegments.last;
        // A function without parameters is called with the body 'null'.
        final decoded = request.body.isEmpty ? null : jsonDecode(request.body);
        final body = Map<String, dynamic>.from(
          decoded as Map? ?? const <String, dynamic>{},
        );
        sent.add((function: function, body: body));
        if (!online) throw http.ClientException('offline', request.url);
        if (function == answerPayee) await answerGate?.future;
        if (replies[function] case (final status, final body)) {
          return reply(status, body);
        }
        void settle(String part, bool Function(Map<String, dynamic>) isIt) {
          asked = {
            ...asked,
            part: [
              for (final item in asked[part] as List)
                if (!isIt(item as Map<String, dynamic>)) item,
            ],
          };
        }

        switch (function) {
          case list:
            final now = asked;
            await listGate?.future;
            return reply(200, now);
          case answerPayee:
            if (body['p_analytics_class'] != 'provider') {
              for (final part in ['questions', 'transfers']) {
                settle(
                  part,
                  (item) => item['expense_id'] == body['p_expense_id'],
                );
              }
            }
            return reply(200, {
              'success': true,
              'updated_ids': [body['p_expense_id']],
            });
          case join || separate:
            if (body['p_ask_again'] != true) {
              settle(
                'pairs',
                (item) =>
                    (item['entry'] as Map)['expense_id'] ==
                    body['p_expense_id'],
              );
            }
            return reply(200, {
              'expense_id': body['p_expense_id'],
              'bank_expense_id': body['p_bank_expense_id'] ?? 'bank_1',
            });
          case sort:
            whileSorting?.call();
            final (status, sorted, hasMore) = sorting.removeAt(0);
            asked = {...asked, 'has_unsorted': hasMore};
            return reply(status, {'sorted': sorted, 'hasMore': hasMore});
        }
        return reply(503, {'error': 'unavailable'});
      }),
    );
  });

  late MonekoDatabase db;
  late ProviderContainer container;
  late _Consent consent;

  ProviderContainer open() => ProviderContainer(
    overrides: [
      localDatabaseProvider.overrideWith((_) async => db),
      authProvider.overrideWith(_Auth.new),
      networkReachabilityProvider.overrideWith((_) => Stream.value(true)),
      aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
    ],
  );

  Future<void> settle() async {
    for (var turn = 0; turn < 30; turn++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  setUp(() async {
    await signInForTest(_owner);
    sent.clear();
    online = true;
    replies = {};
    sorting = [];
    listGate = null;
    answerGate = null;
    whileSorting = null;
    asked = listJson(
      questions: [
        questionJson('rent'),
        questionJson('gift', merchant: 'Oma', householdId: 'space_1'),
      ],
      pairs: [pairJson('dinner', 'kiro')],
      transfers: [transferJson('sam')],
    );
    db = MonekoDatabase.inMemory();
    consent = _Consent();
    container = open();
    await container.read(networkReachabilityProvider.future);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  BankPaymentQuestionsNotifier notifier() =>
      container.read(bankPaymentQuestionsProvider.notifier);
  List<String>? keys() =>
      switch (container.read(bankPaymentQuestionsProvider).valueOrNull) {
        final open? => [
          ...open.questions.map((item) => item.key),
          ...open.pairs.map((item) => item.key),
          ...open.transfers.map((item) => item.key),
        ],
        null => null,
      };
  int calls(String function) =>
      sent.where((call) => call.function == function).length;
  List<Map<String, dynamic>> bodies(String function) => [
    for (final call in sent)
      if (call.function == function) call.body,
  ];
  AppMutationErrorEvent? notice() => container.read(appMutationErrorProvider);

  Future<void> read() async {
    await notifier().refresh();
    await settle();
  }

  /// A drain as if [later] had passed.
  Future<void> drain({Duration later = const Duration(hours: 1)}) async {
    final live = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await SyncCoordinator(
      database: db,
      dispatchMutation: live.dispatchMutation,
      onMutationSynced: live.onMutationSynced,
      onMutationCancelledWithStack: live.onMutationCancelledWithStack,
      onMutationSyncDelayed: live.onMutationSyncDelayed,
      now: () => DateTime.now().add(later),
    ).drainOutbox();
    await settle();
  }

  Future<void> restart() async {
    container.dispose();
    container = open();
    await container.read(networkReachabilityProvider.future);
    await container.read(bankPaymentQuestionsProvider.future);
    await settle();
  }

  group('the list', () {
    test('is nothing before the first read, and stays offline after', () async {
      expect(await container.read(bankPaymentQuestionsProvider.future), isNull);
      expect(calls(list), 0);

      await read();
      expect(keys(), ['rent', 'gift', 'dinner,kiro', 'sam']);
      final open = container.read(bankPaymentQuestionsProvider).value!;
      expect(open.openCount, 3);
      expect(open.openCountIn(null), 2);
      expect(open.openCountIn('space_1'), 1);

      online = false;
      await restart();
      expect(keys(), ['rent', 'gift', 'dinner,kiro', 'sam']);
      await read();
      expect(keys(), ['rent', 'gift', 'dinner,kiro', 'sam']);
      expect(container.read(bankPaymentQuestionsProvider).hasError, isFalse);
    });

    test('that was never read says so offline and recovers', () async {
      online = false;
      await read();
      expect(container.read(bankPaymentQuestionsProvider).hasError, isTrue);
      online = true;
      await read();
      expect(keys(), hasLength(4));
      expect(container.read(bankPaymentQuestionsProvider).hasError, isFalse);
    });

    test('is read once more for a burst of changes', () async {
      listGate = Completer<void>();
      unawaited(notifier().refresh());
      await settle();
      for (var change = 0; change < 5; change++) {
        unawaited(notifier().refresh());
      }
      final gate = listGate!;
      listGate = null;
      gate.complete();
      await settle();
      expect(calls(list), 2);
    });

    test('is only read by itself where payments of a bank are', () async {
      await notifier().refreshAfterSync();
      expect(calls(list), 0);

      await db.upsertTransactions([
        ExpenseEntry.fromJson(const {
          'id': 'coffee',
          'user_id': _owner,
          'date': '2026-12-20',
          'amount_cents': 450,
          'currency': 'EUR',
          'type': 'expense',
          'created_at': '2026-12-20T09:00:00Z',
          'bank_account_id': 'account_1',
        }),
      ]);
      await notifier().refreshAfterSync();
      expect(calls(list), 1);
    });

    test('belongs to its account', () async {
      await read();
      expect(keys(), hasLength(4));
      final auth = container.read(authProvider.notifier) as _Auth;
      auth.switchTo(_other);
      expect(await container.read(bankPaymentQuestionsProvider.future), isNull);
      auth.switchTo(_owner);
      await container.read(bankPaymentQuestionsProvider.future);
      expect(keys(), hasLength(4));
    });
  });

  group('an answer', () {
    test('for a payee goes at once and is sent for all of them', () async {
      await read();
      await notifier().answer('rent', 'consumer_spend');
      expect(keys(), ['gift', 'dinner,kiro', 'sam']);
      await settle();
      expect(bodies(answerPayee), [
        {
          'p_user_id': _owner,
          'p_expense_id': 'rent',
          'p_analytics_class': 'consumer_spend',
        },
      ]);
      expect(await db.getActiveOutboxMutations(), isEmpty);
      expect(keys(), ['gift', 'dinner,kiro', 'sam']);
    });

    test('for a pair says whether it is one payment or two', () async {
      await read();
      await notifier().answer('dinner,kiro', BankPaymentAnswer.same);
      await settle();
      expect(bodies(join), [
        {'p_expense_id': 'dinner', 'p_bank_expense_id': 'kiro'},
      ]);

      asked = listJson(pairs: [pairJson('lunch', 'bistro')]);
      await read();
      await notifier().answer('lunch,bistro', BankPaymentAnswer.separate);
      await settle();
      expect(bodies(separate), [
        {
          'p_expense_id': 'lunch',
          'p_bank_expense_id': 'bistro',
          'p_ask_again': false,
        },
      ]);
      expect(keys(), isEmpty);
    });

    test('given offline survives a restart and is sent once', () async {
      await read();
      online = false;
      await notifier().answer('rent', 'transfer_out');
      await settle();
      await restart();
      expect(keys(), ['gift', 'dinner,kiro', 'sam']);

      online = true;
      sent.clear();
      await drain();
      await drain(later: const Duration(hours: 2));
      expect(calls(answerPayee), 1);
      expect(keys(), ['gift', 'dinner,kiro', 'sam']);
    });

    test('stays given when an older list arrives after it', () async {
      await read();
      listGate = Completer<void>();
      unawaited(notifier().refresh());
      await settle();
      await notifier().answer('rent', 'consumer_spend');
      await settle();
      expect(calls(answerPayee), 1);
      final stale = listGate!;
      listGate = null;
      stale.complete();
      await settle();
      expect(keys(), ['gift', 'dinner,kiro', 'sam']);
    });

    test('taken back asks again, whether it was sent or not', () async {
      await read();
      online = false;
      await notifier().answer('rent', 'consumer_spend');
      await settle();
      await notifier().answer('rent', null);
      expect(keys(), contains('rent'));
      await settle();
      online = true;
      sent.clear();
      await drain();
      // The first may have arrived without its reply: the reverse always goes.
      expect(bodies(answerPayee).map((body) => body['p_analytics_class']), [
        'provider',
      ]);

      await notifier().answer('dinner,kiro', BankPaymentAnswer.same);
      await settle();
      expect(keys(), isNot(contains('dinner,kiro')));
      asked = {
        ...asked,
        'pairs': [pairJson('dinner', 'kiro')],
      };
      await notifier().answer('dinner,kiro', null);
      await settle();
      expect(bodies(separate).last, {
        'p_expense_id': 'dinner',
        'p_bank_expense_id': 'kiro',
        'p_ask_again': true,
      });
      expect(keys(), contains('dinner,kiro'));
    });

    test('the server refuses is dropped, and the user is told', () async {
      await read();
      replies[answerPayee] = (
        400,
        {'code': 'P0002', 'message': 'Transaction not found'},
      );
      asked = listJson(questions: [questionJson('gift')]);
      final mutationId = await notifier().answer('rent', 'consumer_spend');
      await settle();
      expect(notice()?.feature, bankPaymentAnswerRefusedFeature);
      expect(notice()?.id, mutationId);
      expect(await db.getActiveOutboxMutations(), isEmpty);
      expect(keys(), ['gift']);
    });

    for (final (name, status, code) in [
      ('is busy with the payment', 409, '40001'),
      ('is down', 503, 'PGRST000'),
      ('takes too long', 500, '57014'),
    ]) {
      test('keeps waiting while the server $name', () async {
        await read();
        replies[answerPayee] = (status, {'code': code, 'message': 'later'});
        await notifier().answer('rent', 'consumer_spend');
        await settle();
        await drain();
        expect(notice(), isNull);
        expect(await db.getActiveOutboxMutations(), hasLength(1));
        expect(keys(), isNot(contains('rent')));

        replies.clear();
        sent.clear();
        await drain(later: const Duration(days: 1));
        expect(calls(answerPayee), 1);
        expect(await db.getActiveOutboxMutations(), isEmpty);
      });
    }

    test('waits for the edit of the same payment', () async {
      await read();
      online = false;
      await db.enqueueMutation(
        clientMutationId: 'edit_rent',
        entityType: 'transaction',
        entityId: 'rent',
        operation: 'update_transaction',
        payload: {
          'functionName': 'update-expense',
          'expenseId': 'rent',
          'transactionType': 'expense',
          'updates': {'raw_text': 'Rent of November'},
        },
      );
      await notifier().answer('rent', 'consumer_spend');
      await settle();
      online = true;
      sent.clear();
      await drain();
      // The edit found the server down, so the answer stays behind it.
      expect(calls('update-expense'), 1);
      expect(calls(answerPayee), 0);
    });

    test('is sent by its own account only', () async {
      await read();
      online = false;
      await notifier().answer('rent', 'consumer_spend');
      await settle();
      online = true;
      sent.clear();
      final auth = container.read(authProvider.notifier) as _Auth;
      auth.switchTo(_other);
      await drain();
      expect(calls(answerPayee), 0);
      auth.switchTo(_owner);
      await drain(later: const Duration(days: 1));
      expect(calls(answerPayee), 1);
    });
  });

  group('the payments an answer is about', () {
    const rows = 'mobile_sync_rows_v1';
    const november = '0b6c0c4e-7c1d-4b55-9a53-1a7c1f0e0001';
    const december = '0b6c0c4e-7c1d-4b55-9a53-1a7c1f0e0002';
    const october = '0b6c0c4e-7c1d-4b55-9a53-1a7c1f0e0003';
    const other = '0b6c0c4e-7c1d-4b55-9a53-1a7c1f0e0004';
    const dinner = '0b6c0c4e-7c1d-4b55-9a53-1a7c1f0e0005';
    const kiro = '0b6c0c4e-7c1d-4b55-9a53-1a7c1f0e0006';

    /// A payment as the server lists it.
    Map<String, dynamic> payment(
      String id, {
      String analyticsClass = 'unknown',
      String? source = 'plaid_pfc_v2',
      int multiplier = 1,
      int revision = 1,
      String? bankAccountId = 'account_1',
      String rawText = 'PAYPAL *RENT 4711',
      String? householdId,
      bool? hasBankMatch,
    }) => {
      'id': id,
      'user_id': _owner,
      'household_id': householdId,
      'date': '2026-12-20',
      'amount_cents': 120000,
      'currency': 'CAD',
      'category': 'other',
      'raw_text': rawText,
      'type': 'expense',
      'created_at': '2026-12-20T09:00:00Z',
      'updated_at': '2026-12-20T09:00:00Z',
      'sync_revision': revision,
      'bank_account_id': bankAccountId,
      'provider_pending': false,
      'has_bank_match': hasBankMatch ?? false,
      'analytics_class': analyticsClass,
      'classification_source': source,
      'analytics_is_final': true,
      'analytics_spending_multiplier': multiplier,
      'analytics_counts_toward_income': false,
    };

    Future<void> store(List<Map<String, dynamic>> payments) =>
        db.upsertTransactions(payments.map(ExpenseEntry.fromJson).toList());
    Future<ExpenseEntry?> stored(String id) =>
        db.getTransactionByIdOrClientRecordId(id);

    /// What it is, who said so, and how often it counts as spending.
    Future<(String?, String?, int)?> counted(String id) async =>
        switch (await stored(id)) {
          final row? => (
            row.analyticsClass,
            row.classificationSource,
            row.effectiveSpendingMultiplier,
          ),
          null => null,
        };
    Future<int?> spentInDecember() async => (await db.getMonthlySummary(
      scopeKey: localScopeKey(userId: _owner, householdId: null),
      month: DateTime(2026, 12),
      currency: 'CAD',
    ))?.expenseCents;
    (int, int, int) signals() => (
      container.read(transactionsFeedRefreshSignalProvider),
      container.read(dashboardRefreshSignalProvider),
      container.read(dashboardCurrencySummariesRefreshSignalProvider),
    );

    const unknown = ('unknown', 'plaid_pfc_v2', 1);
    const moved = ('transfer_out', 'payee_answer', 0);
    const spent = ('consumer_spend', 'payee_answer', 1);

    setUp(() async {
      await store([payment(november), payment(december), payment(other)]);
      asked = listJson(
        questions: [
          questionJson(
            december,
            count: 3,
            expenseIds: [december, november, october],
          ),
        ],
        pairs: [pairJson(dinner, kiro)],
      );
      await read();
      online = false;
    });

    test('count as answered at once, offline and after a restart', () async {
      expect(await spentInDecember(), 360000);
      final before = signals();
      await notifier().answer(december, 'transfer_out');
      expect(signals(), (before.$1 + 1, before.$2 + 1, before.$3 + 1));
      expect(await counted(december), moved);
      expect(await counted(november), moved);
      expect(await counted(other), unknown);
      expect(await spentInDecember(), 120000);
      // One that only the server has is not taken for changed here: that
      // would leave it out of a total read from the server.
      expect(await db.getPendingTransactionUpdateIds(), {december, november});
      expect(await db.hasPendingTransactionUpdatesOrDeletes(), isTrue);
      await settle();

      await restart();
      expect(await counted(december), moved);
      final listed = await db.getTransactionsFeedPage(
        const LocalTransactionsFeedQuery(
          userId: _owner,
          householdId: null,
          currency: 'CAD',
        ),
      );
      expect(listed.items.map((item) => item.id), hasLength(3));
    });

    test('are read again once it was sent', () async {
      await notifier().answer(december, 'transfer_out');
      await settle();
      online = true;
      sent.clear();
      final before = signals();
      // Another device filed one of them; one is gone, one was not here.
      replies[rows] = (
        200,
        {
          'rows': [
            payment(december, analyticsClass: 'consumer_spend', revision: 9)
              ..['classification_source'] = 'user_override',
            payment(
              october,
              analyticsClass: 'transfer_out',
              source: 'payee_answer',
              multiplier: 0,
              revision: 8,
            ),
          ],
        },
      );
      await drain();
      expect(bodies(answerPayee).single['p_analytics_class'], 'transfer_out');
      expect(bodies(rows).single['p_ids'], [december, november, october]);
      expect(await db.getActiveOutboxMutations(), isEmpty);
      expect(await db.getPendingTransactionUpdateIds(), isEmpty);
      expect(await counted(december), ('consumer_spend', 'user_override', 1));
      expect(await counted(october), moved);
      expect(await stored(november), isNull);
      expect(signals().$2, greaterThan(before.$2));
      expect(calls('mobile_sync_pull_v1'), 1);
      expect(calls(list), 1);
    });

    test('are as before when it is taken back before it was sent', () async {
      final before = [
        (await stored(december))!.toJson(),
        (await stored(november))!.toJson(),
      ];
      await notifier().answer(december, 'transfer_out');
      await settle();
      await notifier().answer(december, 'consumer_spend');
      expect(await counted(november), spent);
      await settle();
      await notifier().answer(december, null);
      expect(await counted(december), unknown);
      expect(await counted(november), unknown);
      expect(await spentInDecember(), 360000);
      expect([
        for (final id in [december, november])
          {...(await stored(id))!.toJson(), 'client_mutation_id': null},
      ], before);
      await settle();

      online = true;
      sent.clear();
      await drain();
      expect(bodies(answerPayee).map((body) => body['p_analytics_class']), [
        'provider',
      ]);
      expect(await db.getActiveOutboxMutations(), isEmpty);
    });

    test('stay as answered while taking it back waits', () async {
      online = true;
      await notifier().answer(december, 'transfer_out');
      await settle();
      expect(await db.getActiveOutboxMutations(), isEmpty);
      online = false;
      await notifier().answer(december, null);
      // Only the server knows what it was before.
      expect(await counted(december), moved);
      await settle();
      online = true;
      replies[rows] = (
        200,
        {
          'rows': [payment(december, revision: 9), payment(november)],
        },
      );
      await drain();
      expect(await counted(december), unknown);
    });

    test('return to what they were when it is refused', () async {
      await notifier().answer(december, 'consumer_spend');
      await settle();
      await notifier().answer(december, 'transfer_out');
      await settle();
      online = true;
      replies[answerPayee] = (
        400,
        {'code': 'P0002', 'message': 'Transaction not found'},
      );
      sent.clear();
      await drain();
      expect(notice()?.feature, bankPaymentAnswerRefusedFeature);
      expect(await counted(december), unknown);
      expect(await counted(november), unknown);
      expect(await spentInDecember(), 360000);
      expect(await db.getActiveOutboxMutations(), isEmpty);
      // The server may have changed or removed them meanwhile.
      expect(bodies(rows).single['p_ids'], [december, november, october]);
    });

    test('keep a newer answer while an older one is being sent', () async {
      online = true;
      answerGate = Completer<void>();
      await notifier().answer(december, 'transfer_out');
      await settle();
      expect(calls(answerPayee), 1);
      await notifier().answer(december, 'consumer_spend');
      expect(await counted(december), spent);

      replies[rows] = (
        200,
        {
          'rows': [
            for (final id in [december, november])
              payment(
                id,
                analyticsClass: 'transfer_out',
                source: 'payee_answer',
                multiplier: 0,
                revision: 5,
              ),
          ],
        },
      );
      final gate = answerGate!;
      answerGate = Completer<void>();
      gate.complete();
      await settle();
      // The first has arrived, the second is on its way.
      expect(await counted(december), spent);
      expect(await counted(november), spent);

      replies[answerPayee] = (400, {'code': '42501', 'message': 'Not allowed'});
      answerGate!.complete();
      answerGate = null;
      await settle();
      expect(bodies(answerPayee).map((body) => body['p_analytics_class']), [
        'transfer_out',
        'consumer_spend',
      ]);
      // The second was refused: the first holds.
      expect(await counted(december), moved);
      expect(await counted(november), moved);
      expect(notice()?.feature, bankPaymentAnswerRefusedFeature);
    });

    test('that wait with an edit of their own keep showing that', () async {
      final original = (await stored(november))!;
      await db.writeOptimisticTransactionUpdate(
        originalEntry: original,
        updatedEntry: original.copyWith(rawText: 'Flat in Turku'),
        clientMutationId: 'edit_november',
        payload: {
          'functionName': 'update-expense',
          'expenseId': november,
          'userId': _owner,
          'transactionType': 'expense',
          'originalEntry': original.toJson(),
          'updates': {'raw_text': 'Flat in Turku'},
        },
      );
      await notifier().answer(december, 'transfer_out');
      expect(await counted(december), moved);
      expect(await counted(november), unknown);
      expect((await stored(november))?.rawText, 'Flat in Turku');
      await settle();

      online = true;
      sent.clear();
      replies['update-expense'] = (
        200,
        {
          'success': true,
          'data': payment(november, rawText: 'Flat in Turku', revision: 4),
        },
      );
      replies[rows] = (
        200,
        {
          'rows': [
            for (final id in [december, november])
              payment(
                id,
                analyticsClass: 'transfer_out',
                source: 'payee_answer',
                multiplier: 0,
                revision: 5,
                rawText: 'Flat in Turku',
              ),
          ],
        },
      );
      await drain();
      final order = sent.map((call) => call.function).toList();
      expect(
        order.indexOf('update-expense'),
        lessThan(order.indexOf(answerPayee)),
      );
      expect(await counted(november), moved);
      expect(await db.getActiveOutboxMutations(), isEmpty);
    });

    test('the user decided by themselves are left alone', () async {
      await store([
        payment(
          november,
          analyticsClass: 'income',
          source: 'user_override',
          revision: 2,
        ),
      ]);
      await notifier().answer(december, 'transfer_out');
      expect(await counted(december), moved);
      expect((await counted(november))?.$2, 'user_override');
    });

    test('in a Space count there', () async {
      await store([
        payment(november, householdId: 'space_1', revision: 2),
        payment(december, householdId: 'space_1', revision: 2),
      ]);
      container
          .read(householdOptimisticExpensesProvider.notifier)
          .addExpense('space_1', (await stored(december))!);
      await notifier().answer(december, 'transfer_out');
      expect(await counted(december), moved);
      final kept = container.read(householdOptimisticExpensesProvider);
      expect(kept['space_1'] ?? const <ExpenseEntry>[], isEmpty);
      final queued = (await db.getActiveOutboxMutations()).single;
      // A data reset keeps what belongs to a Space with others.
      expect(
        jsonDecode(queued.payloadJson),
        containsPair('householdId', 'space_1'),
      );
    });

    test('that are the same as an entry count once', () async {
      await store([
        payment(dinner, bankAccountId: null, source: 'manual')
          ..['analytics_class'] = 'consumer_spend',
        payment(kiro),
      ]);
      expect(await spentInDecember(), 600000);
      await notifier().answer('$dinner,$kiro', BankPaymentAnswer.same);
      expect(await spentInDecember(), 480000);
      expect((await counted(kiro))?.$3, 0);
      expect((await counted(dinner))?.$3, 1);
      // Taking them apart again needs the server's word first.
      expect((await stored(dinner))?.hasBankMatch, isFalse);

      await notifier().answer('$dinner,$kiro', BankPaymentAnswer.separate);
      expect(await spentInDecember(), 600000);
      await notifier().answer('$dinner,$kiro', BankPaymentAnswer.same);
      await notifier().answer('$dinner,$kiro', null);
      expect(await spentInDecember(), 600000);
      await settle();

      online = true;
      await notifier().answer('$dinner,$kiro', BankPaymentAnswer.same);
      replies[rows] = (
        200,
        {
          'rows': [
            payment(
              dinner,
              bankAccountId: null,
              source: 'manual',
              revision: 6,
              hasBankMatch: true,
            )..['analytics_class'] = 'consumer_spend',
          ],
        },
      );
      await settle();
      await drain();
      expect(await stored(kiro), isNull);
      expect((await stored(dinner))?.hasBankMatch, isTrue);
      expect(await spentInDecember(), 480000);
    });
  });

  group('an edit', () {
    Map<String, dynamic> row({String? bankAccountId = 'account_1'}) => {
      'id': 'rent',
      'user_id': _owner,
      'date': '2026-12-20',
      'amount_cents': 120000,
      'currency': 'CAD',
      'category': 'other',
      'type': 'expense',
      'created_at': '2026-12-20T09:00:00Z',
      'bank_account_id': bankAccountId,
      'analytics_class': 'unknown',
    };

    Future<void> edit(
      Map<String, dynamic> updates, {
      String? bankAccountId = 'account_1',
    }) async {
      final stored = row(bankAccountId: bankAccountId);
      replies['update-expense'] = (
        200,
        {
          'success': true,
          'data': {...stored, ...updates},
        },
      );
      await db.upsertTransactions([ExpenseEntry.fromJson(stored)]);
      sent.clear();
      await db.enqueueMutation(
        clientMutationId: 'edit_rent',
        entityType: 'transaction',
        entityId: 'rent',
        operation: 'update_transaction',
        payload: {
          'functionName': 'update-expense',
          'expenseId': 'rent',
          'userId': _owner,
          'transactionType': 'expense',
          'originalEntry': stored,
          'updates': updates,
        },
      );
      await drain();
      expect(calls('update-expense'), 1);
      expect(await db.getActiveOutboxMutations(), isEmpty);
    }

    for (final updates in [
      {'category': 'housing'},
      {'analytics_class': 'consumer_spend'},
      {'analytics_class': null},
    ]) {
      test('that says $updates of a payment reads what it settled', () async {
        await read();
        await edit(updates);
        expect(calls(list), 1);
        // The other half of a transfer may have followed it.
        expect(calls('mobile_sync_pull_v1'), 1);
      });
    }

    test('of several payments does so once', () async {
      await read();
      final stored = [
        for (final id in ['rent', 'gift']) {...row(), 'id': id},
      ];
      await db.upsertTransactions(stored.map(ExpenseEntry.fromJson).toList());
      replies['update-transactions-batch'] = (
        200,
        {
          'success': true,
          'data': [
            for (final entry in stored) {...entry, 'category': 'housing'},
          ],
        },
      );
      sent.clear();
      await db.enqueueMutation(
        clientMutationId: 'edit_both',
        entityType: 'transaction',
        entityId: 'rent',
        operation: 'batch_update_transaction',
        payload: {
          'functionName': 'update-transactions-batch',
          'transactionIds': ['rent', 'gift'],
          'userId': _owner,
          'originalEntries': stored,
          'updates': {'category': 'housing'},
        },
      );
      await drain();
      expect(calls('update-transactions-batch'), 1);
      expect(await db.getActiveOutboxMutations(), isEmpty);
      expect(calls(list), 1);
      expect(calls('mobile_sync_pull_v1'), 1);
    });

    test('of anything else asks for nothing', () async {
      await read();
      await edit({'raw_text': 'Rent of November'});
      expect(calls(list), 0);
      await edit({'category': 'housing'}, bankAccountId: null);
      expect(calls(list), 0);
    });
  });

  group('taking a match apart', () {
    test('names the pair that joins it again', () async {
      expect(await notifier().separate('dinner'), 'dinner,bank_1');
      await settle();
      expect(bodies(separate), [
        {'p_expense_id': 'dinner'},
      ]);
      expect(
        sent.map((call) => call.function),
        contains('mobile_sync_pull_v1'),
      );
      expect(calls(list), 1);
    });

    test('says when they were two already, or that it failed', () async {
      replies[separate] = (
        200,
        {'expense_id': 'dinner', 'bank_expense_id': null},
      );
      expect(await notifier().separate('dinner'), isNull);
      online = false;
      await expectLater(notifier().separate('dinner'), throwsA(anything));
    });
  });

  group('AI', () {
    setUp(() => asked = listJson(hasUnsorted: true));

    test('is never asked without the consent of the user', () async {
      await read();
      expect(calls(sort), 0);
      expect(
        container.read(bankPaymentQuestionsProvider).value!.hasUnsorted,
        isTrue,
      );
    });

    test('sorts until nothing is left, then the rows are read', () async {
      consent.isGranted = true;
      sorting = [(200, 90, true), (200, 12, false)];
      await read();
      expect(calls(sort), 2);
      expect(
        sent.map((call) => call.function),
        contains('mobile_sync_pull_v1'),
      );
      expect(
        container.read(bankPaymentQuestionsProvider).value!.hasUnsorted,
        isFalse,
      );
    });

    test('that finds nothing is left alone for a while', () async {
      consent.isGranted = true;
      sorting = [(200, 0, false)];
      await read();
      asked = listJson(hasUnsorted: true);
      sorting = [(200, 0, false)];
      await read();
      await read();
      expect(calls(sort), 2);
    });

    test('stops when somebody else signs in', () async {
      consent.isGranted = true;
      sorting = [(200, 90, true), (200, 12, false)];
      whileSorting = () =>
          (container.read(authProvider.notifier) as _Auth).switchTo(_other);
      await read();
      expect(calls(sort), 1);
    });

    test('that fails changes nothing and says nothing', () async {
      consent.isGranted = true;
      sorting = [(500, 0, true)];
      await read();
      expect(calls(sort), 1);
      expect(container.read(bankPaymentQuestionsProvider).hasError, isFalse);
      expect(notice(), isNull);
      await read();
      expect(calls(sort), 1);
    });
  });

  group('during a visit', () {
    BankPaymentReview review() => container.read(bankPaymentReviewProvider)!;
    List<String> shown() => [
      ...review().items.questions.map((item) => item.key),
      ...review().items.pairs.map((item) => item.key),
      ...review().items.transfers.map((item) => item.key),
    ];

    setUp(() async {
      container.listen(bankPaymentReviewProvider, (_, _) {});
      await read();
    });

    test('what is answered keeps its place and can be taken back', () async {
      expect(shown(), ['rent', 'gift', 'dinner,kiro', 'sam']);
      final visit = container.read(bankPaymentReviewProvider.notifier);
      await visit.answer('rent', 'consumer_spend');
      await settle();
      expect(keys(), isNot(contains('rent')));
      expect(shown(), ['rent', 'gift', 'dinner,kiro', 'sam']);
      expect(review().answers, {'rent': 'consumer_spend'});

      await visit.answer('rent', null);
      await settle();
      expect(shown(), ['rent', 'gift', 'dinner,kiro', 'sam']);
      expect(review().answers, isEmpty);
    });

    test('new questions follow, settled ones go', () async {
      asked = listJson(
        questions: [questionJson('taxi'), questionJson('gift', count: 3)],
      );
      await read();
      expect(shown(), ['gift', 'taxi']);
      expect(review().items.questions.first.paymentCount, 3);
    });

    test('a refused answer opens its question again, if it is one', () async {
      replies[answerPayee] = (400, {'code': '42501', 'message': 'Not allowed'});
      await container
          .read(bankPaymentReviewProvider.notifier)
          .answer('rent', 'consumer_spend');
      await settle();
      expect(review().answers, isEmpty);
      expect(shown(), unorderedEquals(['rent', 'gift', 'dinner,kiro', 'sam']));

      // Gone for good: neither open nor answered.
      asked = listJson(questions: [questionJson('rent')]);
      replies[join] = (
        400,
        {'code': 'P0002', 'message': 'These are not the same payment'},
      );
      await container
          .read(bankPaymentReviewProvider.notifier)
          .answer('dinner,kiro', BankPaymentAnswer.same);
      await settle();
      expect(review().answers, isEmpty);
      expect(shown(), ['rent']);
    });
  });
}
