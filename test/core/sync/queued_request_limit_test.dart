import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/function_region.dart';
import 'package:moneko/core/network/queued_request_limit.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/signed_in_session.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

const _scenario = '00000000-0000-4000-8000-0000000000c1';
const _series = '00000000-0000-4000-8000-0000000000a1';

/// A connection that hangs (the request leaves, no answer comes back) must
/// neither hold the queue for good nor cost a queued change: its request is
/// given up after a time limit, the change stays queued and is sent again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Every request that reached the server: 'scenario' (a table request) or
  // 'series' (an Edge Function request).
  final requests = <String>[];
  // Whether requests arrive but are not answered, until the test answers.
  var stalls = false;
  final stalled = <Completer<void>>[];
  // Whether the region of the functions is down: Supabase answers for them,
  // and a call that names no region runs elsewhere.
  var regionIsDown = false;
  // The function calls: the region they named and what they said.
  final functionCalls = <(String?, String)>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      // As the app: requests of queued changes get their time limit, and
      // functions run next to the database.
      httpClient: QueuedRequestLimitClient(
        FunctionRegionClient(
          MockClient((request) async {
            final isScenario = request.url.path.endsWith(
              '/ai_scenario_history',
            );
            if (!isScenario &&
                !request.url.path.endsWith('/delete-recurring-template')) {
              return http.Response('{}', 404, request: request);
            }
            requests.add(isScenario ? 'scenario' : 'series');
            final region = request.headers['x-region'];
            if (!isScenario) functionCalls.add((region, request.body));
            if (stalls) {
              final answered = Completer<void>();
              stalled.add(answered);
              await answered.future;
            }
            if (regionIsDown && region != null) {
              return http.Response('', 503, request: request);
            }
            return isScenario
                ? http.Response('', 204, request: request)
                : http.Response(
                    jsonEncode({'success': true}),
                    200,
                    request: request,
                    headers: {'content-type': 'application/json'},
                  );
          }),
        ),
      ),
    );
  });

  late MonekoDatabase db;
  late ProviderContainer container;
  late SyncCoordinator live;
  var clock = DateTime.utc(2026, 12, 1);

  Future<void> start({Duration? signOutWait}) async {
    // Its user is signed in: an answer counts as an answer to them.
    await signInForTest('owner');
    requests.clear();
    functionCalls.clear();
    stalled.clear();
    stalls = false;
    regionIsDown = false;
    db = MonekoDatabase.inMemory();
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        if (signOutWait != null)
          outboxIdleWaitLimitProvider.overrideWithValue(signOutWait),
      ],
    );
    addTearDown(() async {
      for (final answered in stalled) {
        if (!answered.isCompleted) answered.complete();
      }
      container.dispose();
      await db.close();
    });
    live = await container.read(mobileOutboxSyncCoordinatorProvider.future);
  }

  /// A saved scenario whose delete waits in the queue: a table request, of a
  /// kind that is given up after its attempts.
  Future<void> queueScenarioDelete() => db.enqueueMutation(
    clientMutationId: 'delete-scenario',
    entityType: 'scenario_history',
    entityId: _scenario,
    operation: 'delete_scenario_history',
    payload: {'userId': 'owner', 'scenarioId': _scenario},
  );

  /// A stored recurring series whose delete waits in the queue: an Edge
  /// Function request.
  Future<void> queueSeriesDelete() async {
    final series = ExpenseEntry(
      id: _series,
      userId: 'owner',
      amountCents: 900,
      currency: 'USD',
      category: 'subscriptions',
      date: DateTime(2026, 11, 22),
      createdAt: DateTime.utc(2026, 11, 22, 8),
      type: 'expense',
      isRecurring: true,
    );
    await db.upsertTransactions([series]);
    await db.writeOptimisticTransactionDelete(
      entries: [series],
      actingUserId: 'owner',
      clientMutationId: 'delete-series',
      operation: 'delete_recurring_template',
      payload: {'userId': 'owner', 'recurringId': _series},
    );
  }

  /// A drain as the app runs it, past every retry delay, with [limit] on
  /// each request.
  Future<int> drain(Duration limit) {
    clock = clock.add(const Duration(minutes: 10));
    return SyncCoordinator(
      database: db,
      now: () => clock,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelled: live.onMutationCancelled,
      isPaused: live.isPaused,
      requestTimeLimit: limit,
    ).drainOutbox();
  }

  Future<LocalMutationOutboxData?> queued(String id) =>
      db.getOutboxMutation(id);

  test('queued changes whose requests get no answer stay queued, do not hold '
      'up the ones behind them, and are sent again', () async {
    await start();
    await queueScenarioDelete();
    await queueSeriesDelete();
    stalls = true;

    await drain(
      const Duration(milliseconds: 100),
    ).timeout(const Duration(seconds: 5));

    expect(requests, ['scenario', 'series']);
    for (final id in ['delete-scenario', 'delete-series']) {
      final waiting = (await queued(id))!;
      expect(waiting.status, localMutationStatusFailed, reason: id);
      expect(waiting.lastError, startsWith('TimeoutException'), reason: id);
    }
    expect(container.read(appMutationErrorProvider), isNull);

    // The connection works again.
    stalls = false;
    await drain(const Duration(milliseconds: 100));

    expect(requests, ['scenario', 'series', 'scenario', 'series']);
    expect(
      (await queued('delete-scenario'))!.status,
      localMutationStatusSynced,
    );
    expect((await queued('delete-series'))!.status, localMutationStatusSynced);

    // The first requests' answers arrive after all: nothing changes.
    for (final answered in stalled) {
      answered.complete();
    }
    await pumpEventQueue();
    expect(
      (await db.getOutboxMutations()).map((mutation) => mutation.status),
      everyElement(localMutationStatusSynced),
    );
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test('a queued change whose function region is down stays queued, and is '
      'sent again, the same, without naming the region', () async {
    await start();
    await queueSeriesDelete();
    regionIsDown = true;

    await drain(const Duration(minutes: 5));
    expect((await queued('delete-series'))!.status, localMutationStatusFailed);
    expect(container.read(appMutationErrorProvider), isNull);

    await drain(const Duration(minutes: 5));
    expect((await queued('delete-series'))!.status, localMutationStatusSynced);

    expect(functionCalls.map((call) => call.$1), [functionRegion, null]);
    expect(functionCalls.last.$2, functionCalls.first.$2);
    expect(functionCalls.last.$2, contains(_series));
  });

  test('sign-out does not wait for a request that gets no answer, and the '
      'change it was sending comes back with its owner', () async {
    await start(signOutWait: const Duration(milliseconds: 100));
    await queueScenarioDelete();
    stalls = true;
    // The limit of a request is far away: only sign-out ends this wait.
    final sending = drain(const Duration(minutes: 5));
    await pumpEventQueue();
    expect(requests, ['scenario']);

    await container
        .read(userFinancialCacheCleanupProvider)
        .clearForLogout(userId: 'owner')
        .timeout(const Duration(seconds: 5));

    expect(await sending, 0);
    // Signed out: nothing of the owner is left in line.
    expect(await db.getOutboxMutations(), isEmpty);

    // The owner signs in again: the change is back, and is sent.
    db.restorePendingTransactionsAfterLogin('owner');
    expect(
      (await queued('delete-scenario'))!.status,
      localMutationStatusFailed,
    );
    stalls = false;
    await drain(const Duration(minutes: 5));
    expect(requests, ['scenario', 'scenario']);
    expect(
      (await queued('delete-scenario'))!.status,
      localMutationStatusSynced,
    );
  });

  group('the client', () {
    late _Unanswered server;
    late QueuedRequestLimitClient client;
    final uri = Uri.parse('http://localhost/x');
    http.StreamedResponse ok() =>
        http.StreamedResponse(Stream.value(utf8.encode('ok')), 200);

    setUp(() {
      server = _Unanswered();
      client = QueuedRequestLimitClient(server);
    });

    test('limits a request of a queued change, and no other request', () async {
      final limit = QueuedRequestLimit(const Duration(milliseconds: 50));
      await expectLater(
        limit.run(() => client.get(uri)),
        throwsA(isA<TimeoutException>()),
      );
      expect(limit.unanswered, isNotNull);

      final unlimited = client.get(uri);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      server.answers.last.complete(ok());
      expect((await unlimited).body, 'ok');
    });

    test('limits an answer that stops arriving', () async {
      final limit = QueuedRequestLimit(const Duration(milliseconds: 50));
      final waiting = limit.run(() => client.get(uri));
      final rest = StreamController<List<int>>();
      addTearDown(rest.close);
      server.answers.single.complete(http.StreamedResponse(rest.stream, 200));
      rest.add(utf8.encode('o'));

      await expectLater(waiting, throwsA(isA<TimeoutException>()));
      expect(limit.unanswered, isNotNull);
    });

    test('a limit set inside another one replaces it, and tells it of a '
        'request without an answer', () async {
      final outer = QueuedRequestLimit(const Duration(milliseconds: 20));
      final waiting = outer.run(
        () => QueuedRequestLimit(
          const Duration(milliseconds: 200),
        ).run(() => client.get(uri)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(outer.unanswered, isNull);

      await expectLater(waiting, throwsA(isA<TimeoutException>()));
      expect(outer.unanswered, isNotNull);
    });

    test('says so when the failure reaches the change as something '
        'else', () async {
      final limit = QueuedRequestLimit(const Duration(milliseconds: 20));
      await expectLater(
        limit.run(() async {
          try {
            await client.get(uri);
          } on TimeoutException {
            throw StateError('as a library reports it');
          }
        }),
        throwsStateError,
      );
      expect(limit.unanswered, isNotNull);
    });

    test('a request that outlives the change it was started under goes on '
        'without a limit', () async {
      late Future<http.Response> other;
      final limit = QueuedRequestLimit(const Duration(milliseconds: 50));
      await limit.run(() async {
        // Started while the change is sent, but not part of it.
        other = client.get(uri);
      });
      await Future<void>.delayed(const Duration(milliseconds: 150));
      server.answers.single.complete(ok());

      expect((await other).body, 'ok');
      expect(limit.unanswered, isNull);
    });

    test('stopping ends the wait of a queued change, and of nothing '
        'else', () async {
      final other = client.get(uri);
      final queued = QueuedRequestLimit(
        const Duration(minutes: 5),
      ).run(() => client.get(uri));

      QueuedRequestLimit.stopWaiting();

      await expectLater(queued, throwsA(isA<TimeoutException>()));
      server.answers.first.complete(ok());
      expect((await other).body, 'ok');
    });

    test('an answer after the limit is not read', () async {
      await expectLater(
        QueuedRequestLimit(
          const Duration(milliseconds: 20),
        ).run(() => client.get(uri)),
        throwsA(isA<TimeoutException>()),
      );
      var listened = false;
      final late = StreamController<List<int>>(onListen: () => listened = true);
      server.answers.single.complete(http.StreamedResponse(late.stream, 200));
      await pumpEventQueue();
      // Listened to and cancelled, which frees its connection.
      expect(listened, isTrue);
      expect(late.hasListener, isFalse);
    });
  });
}

/// Answers each request only when the test does.
class _Unanswered extends http.BaseClient {
  final answers = <Completer<http.StreamedResponse>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final answer = Completer<http.StreamedResponse>();
    answers.add(answer);
    return answer.future;
  }
}
