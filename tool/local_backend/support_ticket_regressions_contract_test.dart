import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/expense_activity_transaction_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

// Support tickets of 2026-12-16/17 (Mobile 6.0.0+281), replicated against the
// disposable Local Supabase stack with the request 6.0.0 sent, then run
// through the fixed Mobile code. The Pocket read timeouts are replicated by
// `pockets-performance.local.mjs` in the backend suites.

/// The Pocket tickets use their own currency: other contracts of the same
/// fixture user change its EUR Pockets in parallel.
const _pocketCurrency = 'CHF';

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
}

/// Sends every request to the local stack and records the Edge Function and
/// RPC names it called.
class _RecordingClient extends http.BaseClient {
  _RecordingClient(this.network, this.origin, this.calls);

  final http.Client network;
  final String origin;
  final List<String> calls;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    final path = request.url.path;
    if (path.contains('/functions/v1/') || path.contains('/rest/v1/rpc/')) {
      calls.add(path.split('/').last);
    }
    request.followRedirects = false;
    return network.send(request);
  }
}

/// The production Pocket notifier without its month read: decisions run the
/// real reference check, outbox, optimistic state and dispatch.
class _DecisionPockets extends PocketsNotifier {
  _DecisionPockets(super.ref, super.params, this.envelope);

  final PocketEnvelope envelope;

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  void seed(DateTime month) {
    state = state.copyWith(
      periodMonth: month,
      currency: _pocketCurrency,
      isLoading: false,
      features: const PocketFeatures(
        transactionAssignments: true,
        membersCapable: true,
      ),
      saved: [envelope],
    );
  }
}

void main() {
  final network = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];
  late SupabaseClient client;
  late AppUser user;
  late Directory folder;

  setUpAll(() async {
    final env = Platform.environment;
    final api = Uri.parse(env['MONEKO_LOCAL_API'] ?? '');
    if (api.scheme != 'http' ||
        api.host != '127.0.0.1' ||
        !api.hasPort ||
        api.toString() != api.origin && api.toString() != '${api.origin}/') {
      throw StateError('Run against the disposable Local Supabase fixture');
    }
    // This opt-in Flutter test lives outside test/ because it needs the local stack.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: api.origin,
      anonKey: env['MONEKO_LOCAL_ANON_KEY']!,
      httpClient: _RecordingClient(network, api.origin, calls),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
    client = Supabase.instance.client;
    final signedIn = await client.auth.signInWithPassword(
      email: env['MONEKO_LOCAL_EMAIL']!,
      password: env['MONEKO_LOCAL_PASSWORD']!,
    );
    user = AppUser.fromSession(signedIn.session);
    expect(user.uid, isNotEmpty);
    folder = await Directory.systemTemp.createTemp('moneko-tickets-');
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
    network.close();
    await folder.delete(recursive: true);
  });

  var databaseCount = 0;
  MonekoDatabase openDatabase() =>
      MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${folder.path}/device-${++databaseCount}.sqlite'),
      )..bindTransactionSession(user.uid);

  String today() => DateTime.now().toUtc().toIso8601String().substring(0, 10);

  Future<ExpenseEntry> saveOnline({
    required String category,
    String? idempotencyKey,
    String currency = 'EUR',
  }) async {
    final saved = await client.functions.invoke(
      'save-expense',
      body: {
        'amount': 18.40,
        'category': category,
        'categoryAlreadyResolved': true,
        'currency': currency,
        'date': today(),
        'accountId': null,
        'idempotencyKey': idempotencyKey ?? const Uuid().v4(),
      },
    );
    expect(saved.data['success'], isTrue);
    return ExpenseEntry.fromJson(saved.data['data'] as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>?> serverRow(String id) async =>
      (await client
              .from('expenses')
              .select('id, category, updated_at, deleted_at')
              .eq('id', id))
          .cast<Map<String, dynamic>>()
          .firstOrNull;

  group('"updates object is required and must contain at least one field" '
      '(Portfolio Save with nothing changed)', () {
    test(
      'replicated: the request 6.0.0 sent is refused with that message',
      () async {
        final row = await saveOnline(category: 'groceries');

        final refusal = await client.functions
            .invoke(
              'update-expense',
              body: {
                'userId': user.uid,
                'expenseId': row.id,
                'updates': <String, dynamic>{},
                'isPortfolio': true,
              },
            )
            .then<Object?>((_) => null, onError: (Object error) => error);

        expect(refusal, isA<FunctionException>());
        final exception = refusal! as FunctionException;
        expect(exception.status, 400);
        expect(
          jsonEncode(exception.details),
          contains('updates object is required and must contain at least one'),
        );
      },
    );

    test('fixed: saving no change succeeds without a request', () async {
      final row = await saveOnline(category: 'groceries');
      final before = await serverRow(row.id);
      final database = openDatabase();
      addTearDown(database.close);
      await database.upsertTransactions([row]);
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(() => _FixtureAuth(user)),
        ],
      );
      addTearDown(container.dispose);
      calls.clear();

      final result = await container
          .read(transactionEditProvider.notifier)
          .updateExpense(
            row.id,
            const <String, dynamic>{},
            extraBody: const {'isPortfolio': true},
            originalExpense: row,
          );

      expect(result, TransactionEditResult.saved);
      expect(calls, isNot(contains('update-expense')));
      expect(await database.getOutboxMutations(), isEmpty);
      expect(await serverRow(row.id), before);
    });

    test(
      'fixed: an empty edit already queued by 6.0.0 completes without a '
      'request or an error, and a real Portfolio edit is still sent',
      () async {
        final unchanged = await saveOnline(category: 'groceries');
        final edited = await saveOnline(category: 'groceries');
        final unchangedBefore = await serverRow(unchanged.id);
        final database = openDatabase();
        addTearDown(database.close);
        await database.upsertTransactions([unchanged, edited]);
        // The outbox payload 6.0.0 wrote for each Save from the edit sheet.
        await database.writeOptimisticTransactionUpdate(
          originalEntry: unchanged,
          updatedEntry: unchanged,
          clientMutationId: 'mobile:update_transaction_${unchanged.id}_6.0.0',
          payload: {
            'userId': user.uid,
            'expenseId': unchanged.id,
            'updates': <String, dynamic>{},
            'extraBody': {'isPortfolio': true},
          },
        );
        await database.writeOptimisticTransactionUpdate(
          originalEntry: edited,
          updatedEntry: edited.copyWith(category: 'transport'),
          clientMutationId: 'mobile:update_transaction_${edited.id}_6.0.0',
          payload: {
            'userId': user.uid,
            'expenseId': edited.id,
            'updates': {'category': 'transport'},
            'extraBody': {'isPortfolio': true},
          },
        );
        final container = ProviderContainer(
          overrides: [
            localDatabaseProvider.overrideWith((_) async => database),
            authProvider.overrideWith(() => _FixtureAuth(user)),
          ],
        );
        addTearDown(container.dispose);
        calls.clear();

        final coordinator = await container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        await coordinator.drainOutbox();

        expect(
          calls.where((name) => name == 'update-expense'),
          hasLength(1),
          reason: 'only the real edit is sent',
        );
        expect(container.read(appMutationErrorProvider), isNull);
        expect(
          await database.getActiveManualTransactionMutations(user.uid),
          isEmpty,
        );
        final statuses = {
          for (final mutation in await database.getOutboxMutations())
            mutation.clientMutationId: mutation.status,
        };
        expect(statuses.values, everyElement(localMutationStatusSynced));
        expect(await serverRow(unchanged.id), unchangedBefore);
        expect((await serverRow(edited.id))?['category'], 'transport');
        final local = await database.getTransactionByIdOrClientRecordId(
          unchanged.id,
        );
        expect(local?.category, 'groceries');
      },
    );
  });

  group('"Failed to update budget" (予算の更新に失敗しました): a Pocket choice for a '
      'row the server cannot resolve', () {
    late String pocketId;
    late DateTime month;

    setUpAll(() async {
      final current =
          await client.rpc(
                'pocket_current_anchor_month_v1',
                params: {'p_user_id': user.uid},
              )
              as String;
      month = DateTime.parse(current);
      Future<Map> readMonth() async =>
          await client.rpc(
                'get_pockets_month_v4',
                params: {
                  'p_user_id': user.uid,
                  'p_scope': 'personal',
                  'p_budget_month': current,
                  'p_household_id': null,
                  'p_currency': _pocketCurrency,
                  'p_include_projected_recurring': false,
                  'p_allow_currency_fallback': false,
                },
              )
              as Map;
      final existing = await readMonth();
      final saved = await client.rpc(
        'save_pockets_month_v1',
        params: {
          'p_user_id': user.uid,
          'p_scope': 'personal',
          'p_household_id': null,
          'p_period_month': current,
          'p_currency': _pocketCurrency,
          'p_expected_revision': (existing['budget'] as Map?)?['revision'] ?? 0,
          'p_mutation_id': const Uuid().v4(),
          'p_snapshot': {
            'totalBudgetCents': 40000,
            'pockets': [
              {
                'name': 'Trips',
                'budgetAmountCents': 40000,
                'categories': ['travel'],
              },
            ],
          },
        },
      );
      expect((saved as Map)['success'], isTrue, reason: jsonEncode(saved));
      final read = await readMonth();
      pocketId = ((read['envelopes'] as List).cast<Map>().singleWhere(
        (envelope) => envelope['name'] == 'Trips',
      ))['pocket_id'].toString();
    });

    ({ProviderContainer container, MonekoDatabase database}) mountPockets() {
      final database = openDatabase();
      addTearDown(database.close);
      final scope = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: month,
        currency: _pocketCurrency,
      );
      final envelope = PocketEnvelope(
        id: pocketId,
        name: 'Trips',
        budgetAmountCents: 40000,
        spent: 0,
        currency: _pocketCurrency,
        rolloverGroupId: pocketId,
        lastUpdated: month,
        calculationMode: 'v2',
      );
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(() => _FixtureAuth(user)),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          pocketsProvider(scope).overrideWith(
            (ref) => _DecisionPockets(ref, scope, envelope)..seed(month),
          ),
        ],
      );
      addTearDown(container.dispose);
      return (container: container, database: database);
    }

    Future<bool> include(ProviderContainer container, ExpenseEntry row) =>
        container
            .read(
              pocketsProvider(
                PocketsScopeParams(
                  scope: PocketsScopeType.personal,
                  periodMonth: month,
                  currency: _pocketCurrency,
                ),
              ).notifier,
            )
            .setTransactionPocketMembership(
              expense: row,
              statesByPocketId: {pocketId: PocketAssignmentState.include},
            );

    Future<List<Map<String, dynamic>>> assignments(String expenseId) async =>
        (await client
                .from('pocket_transaction_assignments')
                .select('pocket_id, state')
                .eq('expense_id', expenseId))
            .cast<Map<String, dynamic>>();

    Future<void> settled(MonekoDatabase database, String status) async {
      for (var attempt = 0; attempt < 100; attempt++) {
        final decisions = [
          for (final mutation in await database.getOutboxMutations())
            if (mutation.operation == pocketAssignmentOperation) mutation,
        ];
        if (decisions.isNotEmpty &&
            decisions.every((mutation) => mutation.status == status)) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      fail('the Pocket decision did not reach $status');
    }

    ExpenseEntry projectedRow(String seriesId) => ExpenseEntry(
      id: buildProjectedRecurringExpenseId(seriesId, DateTime.now().toUtc()),
      userId: user.uid,
      date: DateTime.now().toUtc(),
      createdAt: DateTime.now().toUtc(),
      amountCents: 4200,
      currency: _pocketCurrency,
      category: 'travel',
      type: 'expense',
      parentRecurringId: seriesId,
    );

    test('replicated: the decision 6.0.0 queued for an upcoming recurring '
        'row is refused with 22023 "Missing transaction reference"', () async {
      final series = await saveOnline(
        category: 'travel',
        currency: _pocketCurrency,
      );
      final projected = projectedRow(series.id);

      final refusal = await client
          .rpc(
            'set_pocket_transaction_assignments_v1',
            params: {
              'p_user_id': user.uid,
              'p_mutation_id': const Uuid().v4(),
              'p_changes': [
                {
                  'expenseId': projected.id,
                  'pocketId': pocketId,
                  'state': 'include',
                },
              ],
            },
          )
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect(refusal, isA<PostgrestException>());
      final postgrest = refusal! as PostgrestException;
      expect(postgrest.code, '22023');
      expect(postgrest.message, contains('Missing transaction reference'));

      // The 6.0.0 outbox payload through the real dispatcher: a final
      // refusal, which the app shows as "Failed to update budget".
      await expectLater(
        dispatchPocketAssignmentMutation(
          client,
          buildPocketMembershipPayload(
            userId: user.uid,
            expenseId: projected.id,
            changes: [
              pocketDecisionChange(pocketId, PocketAssignmentState.include),
            ],
            localRevision: 1,
          ),
        ),
        throwsA(isA<NonRetryableLocalMutationException>()),
      );
    });

    test('fixed: an upcoming recurring row is not offered or sent', () async {
      final series = await saveOnline(
        category: 'travel',
        currency: _pocketCurrency,
      );
      final mounted = mountPockets();
      calls.clear();

      expect(
        await include(mounted.container, projectedRow(series.id)),
        isFalse,
      );
      await pumpEventQueue();

      expect(calls, isNot(contains('set_pocket_transaction_assignments_v1')));
      expect(await mounted.database.getOutboxMutations(), isEmpty);
      expect(mounted.container.read(appMutationErrorProvider), isNull);
    });

    test('fixed: a stored row is assigned by its id', () async {
      final row = await saveOnline(
        category: 'groceries',
        currency: _pocketCurrency,
      );
      final mounted = mountPockets();

      expect(await include(mounted.container, row), isTrue);
      await settled(mounted.database, localMutationStatusSynced);

      expect(await assignments(row.id), [
        {'pocket_id': pocketId, 'state': 'include'},
      ]);
      expect(mounted.container.read(appMutationErrorProvider), isNull);
    });

    test('fixed: a row saved offline is assigned by its save key once the '
        'save reaches the server', () async {
      final mounted = mountPockets();
      final localId = 'optimistic_${const Uuid().v4()}';
      final saveKey = 'mobile:$localId';
      final requestBody = {
        'userId': user.uid,
        'amount': 9.90,
        'category': 'groceries',
        'categoryAlreadyResolved': true,
        'currency': _pocketCurrency,
        'date': today(),
        'accountId': null,
        'clientRecordId': localId,
        'idempotencyKey': saveKey,
      };
      final offlineRow = ExpenseEntry(
        id: localId,
        userId: user.uid,
        date: DateTime.parse(today()),
        createdAt: DateTime.now().toUtc(),
        amountCents: 990,
        currency: _pocketCurrency,
        category: 'groceries',
        type: 'expense',
        idempotencyKey: saveKey,
        clientRecordId: localId,
      );
      await mounted.database.writeOptimisticTransaction(
        entry: offlineRow,
        clientMutationId: saveKey,
        operation: 'create',
        payload: {'functionName': 'save-expense', 'requestBody': requestBody},
      );

      expect(await include(mounted.container, offlineRow), isTrue);
      // The save has not reached the server: the decision waits, no error.
      await settled(mounted.database, localMutationStatusFailed);
      expect(mounted.container.read(appMutationErrorProvider), isNull);

      final saved = await client.functions.invoke(
        'save-expense',
        body: requestBody,
      );
      final savedId = (saved.data['data'] as Map)['id'].toString();
      final queued = (await mounted.database.getOutboxMutations()).singleWhere(
        (mutation) => mutation.operation == pocketAssignmentOperation,
      );
      await dispatchPocketAssignmentMutation(
        client,
        jsonDecode(queued.payloadJson) as Map<String, dynamic>,
      );

      expect(await assignments(savedId), [
        {'pocket_id': pocketId, 'state': 'include'},
      ]);
    });
  });

  group('"Expense not found or has been deleted" (Expense Activity)', () {
    /// An AI capture whose save the server confirmed and this device
    /// reconciled, after which the row left the device (a feed page that no
    /// longer listed it), as on the reporting device.
    Future<({String captureId, String optimisticId, ExpenseEntry server})>
    confirmedCaptureMissingLocally(MonekoDatabase database) async {
      final captureId = 'ai_input_${const Uuid().v4()}';
      final optimisticId = 'optimistic_${captureId}_0';
      final saveKey = 'mobile:$optimisticId';
      await database.enqueueAiInput(
        clientMutationId: 'mobile:$captureId',
        entityId: captureId,
        payload: {
          'captureVersion': 1,
          'userId': user.uid,
          'body': {'userId': user.uid, 'text': 'Bäckerei 12,90 €'},
        },
      );
      await database.markMutationSynced('mobile:$captureId');
      final optimistic = ExpenseEntry(
        id: optimisticId,
        userId: user.uid,
        date: DateTime.parse(today()),
        createdAt: DateTime.now().toUtc(),
        amountCents: 1290,
        currency: 'EUR',
        category: 'food',
        type: 'expense',
        merchant: 'Bäckerei',
      );
      await database.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: saveKey,
        operation: 'create',
        payload: {
          'aiCaptureId': captureId,
          'requestBody': {'userId': user.uid, 'idempotencyKey': saveKey},
          'transaction': optimistic.toJson(),
        },
      );
      final server = await saveOnline(
        category: 'food',
        idempotencyKey: saveKey,
      );
      await database.replaceOptimisticTransaction(
        optimisticId: optimisticId,
        savedEntry: server,
        clientMutationId: saveKey,
      );
      await database.deleteTransactionsByIds([server.id]);
      return (captureId: captureId, optimisticId: optimisticId, server: server);
    }

    ProviderContainer mount(MonekoDatabase database) {
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(() => _FixtureAuth(user)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('replicated: the device alone has no row although the server keeps '
        'it (6.0.0 reported it as not found or deleted)', () async {
      final database = openDatabase();
      addTearDown(database.close);
      final capture = await confirmedCaptureMissingLocally(database);

      final local = database.readAiCaptureTransaction(
        userId: user.uid,
        captureId: capture.captureId,
        transactionId: capture.optimisticId,
      );
      expect(local.visible, isNull);
      expect(local.pending, isFalse);
      expect((await serverRow(capture.server.id))?['deleted_at'], isNull);
    });

    test('fixed: the tap opens the stored row, read under the owner\'s '
        'session', () async {
      final database = openDatabase();
      addTearDown(database.close);
      final capture = await confirmedCaptureMissingLocally(database);
      final repository = await mount(
        database,
      ).read(expenseActivityTransactionRepositoryProvider.future);

      final result = await repository.resolve(
        userId: user.uid,
        captureId: capture.captureId,
        transactionId: capture.optimisticId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.found);
      expect(result.entry?.id, capture.server.id);
    });

    test(
      'fixed: a row deleted on the server is reported unavailable',
      () async {
        final database = openDatabase();
        addTearDown(database.close);
        final capture = await confirmedCaptureMissingLocally(database);
        final deleted = await client.functions.invoke(
          'delete-expense',
          body: {'expenseId': capture.server.id},
        );
        expect(deleted.data['success'], isTrue);
        final repository = await mount(
          database,
        ).read(expenseActivityTransactionRepositoryProvider.future);

        final result = await repository.resolve(
          userId: user.uid,
          captureId: capture.captureId,
          transactionId: capture.optimisticId,
        );

        expect(result.status, ExpenseActivityTransactionStatus.unavailable);
      },
    );
  });
}
