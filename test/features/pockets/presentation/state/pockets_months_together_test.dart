import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:moneko/features/pockets/data/pockets_months_reader.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The app keeps every month it has shown and reads all of them again after a
// change. These tests count what that costs on the network, with the real
// notifiers and a backend that answers like `read_pocket_months_v1`.

class _TestAuth extends Auth {
  _TestAuth(this.uid);
  final String uid;
  @override
  AppUser build() => AppUser(uid: uid, email: '$uid@example.com');

  void become(String next) =>
      state = AppUser(uid: next, email: '$next@example.com');
}

class _IdleAnalytics extends AnalyticsNotifier {
  _IdleAnalytics(super.ref);
  @override
  void refresh(String userId) {}
}

/// What the server has: the budget of a month (in cents), one Pocket each.
class _Server {
  /// Months of each request, as `account scope month currency`.
  final requests = <List<String>>[];

  /// Months that travelled in full.
  final sent = <String>[];

  /// Requests of the old way: one month, or the pictures of its Pockets.
  final single = <String>[];
  final pictures = <String>[];
  final tagsSeen = <String?>[];

  final budgets = <String, int>{};
  final refused = <String>{};
  bool hasFunction = true;
  bool isDown = false;
  int monthsPerCall = 24;

  Map<String, dynamic> month(String key, String currency) => {
    'selected_currency': currency,
    'budget': {
      'id': 'budget $key',
      'currency': currency,
      'total_budget_cents': budgets[key] ?? 100000,
    },
    'envelopes': [
      {
        'id': 'pocket $key',
        'name': 'Food',
        'currency': currency,
        'budget_amount_cents': 5000,
        'logo_url': 'https://example.test/food.png',
      },
    ],
    'allocations': <Object>[],
    'category_links': <Object>[],
    'total_spend_cents': 0,
    'server_revision': 1,
  };

  http.Response answer(http.Request request) {
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json'},
      request: request,
    );
    Object error(String code, String message) => {
      'code': code,
      'message': message,
      'details': null,
      'hint': null,
    };
    final path = request.url.path;
    if (path.endsWith('/budget_envelopes')) {
      pictures.add(request.url.query);
      return json(const <Object>[]);
    }
    if (path.endsWith('/rpc/read_pocket_months_v1')) {
      if (!hasFunction) {
        return json(
          error('PGRST202', 'Could not find the function in the schema cache'),
          404,
        );
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final asked = (body['p_months'] as List).cast<Map<String, dynamic>>();
      String keyOf(Map<String, dynamic> ask) =>
          '${body['p_user_id']} ${ask['household_id'] ?? ask['scope']} '
          '${(ask['budget_month'] as String).substring(0, 7)} '
          '${ask['currency']}';
      requests.add(asked.map(keyOf).toList());
      tagsSeen.addAll(asked.map((ask) => ask['known'] as String?));
      if (isDown) return json(error('57014', 'statement timeout'), 500);
      return json([
        for (final (index, ask) in asked.indexed)
          if (index >= monthsPerCall)
            {'later': true}
          else if (refused.contains(keyOf(ask)))
            {'error': error('42501', 'not a member')}
          else
            () {
              final answer = month(keyOf(ask), ask['currency'] as String);
              final tag = 'tag of ${jsonEncode(answer)}';
              if (ask['known'] == tag) return {'tag': tag};
              sent.add(keyOf(ask));
              return {'tag': tag, 'month': answer};
            }(),
      ]);
    }
    if (path.endsWith('/rpc/get_pockets_month_v4')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final key =
          '${body['p_user_id']} ${body['p_household_id'] ?? body['p_scope']} '
          '${(body['p_budget_month'] as String).substring(0, 7)} '
          '${body['p_currency']}';
      single.add(key);
      return json(month(key, body['p_currency'] as String));
    }
    return json(const <Object>[]);
  }
}

void main() {
  late _Server server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return server.answer(request);
      }),
    );
  });

  PocketsScopeParams month(
    int number, {
    String? space,
    String currency = 'EUR',
  }) => PocketsScopeParams(
    scope: space == null
        ? PocketsScopeType.personal
        : PocketsScopeType.household,
    householdId: space,
    periodMonth: DateTime(2026, number),
    currency: currency,
    includeUpcomingRecurring: false,
  );

  /// Home's rings, the home-screen widget of each Space, the Pockets page with
  /// the months it loads in advance.
  final afterAStart = [
    for (final number in [12, 11, 10, 9]) month(number),
    month(12, space: 'home'),
    month(12, space: 'trip'),
    month(1),
    month(12, currency: 'USD'),
  ];

  void withPockets(
    String actor,
    void Function(FakeAsync async, ProviderContainer container) body, {
    bool isOnline = true,
    bool followsFakeTime = false,
    String? shownSpace,
    MobileSyncService Function(MonekoDatabase database)? sync,
  }) {
    fakeAsync((async) {
      server = _Server();
      final start = DateTime(2026, 12, 17, 9);
      final database = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _TestAuth(actor)),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith(
            (ref) => isOnline ? const Stream.empty() : Stream.value(false),
          ),
          if (shownSpace != null)
            householdScopeProvider.overrideWithValue(
              HouseholdScope(
                viewMode: ViewMode.household,
                selected: SelectedHouseholdState(householdId: shownSpace),
                portfolioHouseholdIds: const {},
              ),
            ),
          if (sync == null)
            localTransactionRevisionProvider.overrideWith(
              (ref) => const Stream.empty(),
            )
          else
            mobileSyncServiceProvider.overrideWith(
              (ref) async => sync(database),
            ),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
          if (followsFakeTime)
            pocketsMonthRequestGateProvider.overrideWithValue(
              PocketsMonthRequestGate(
                clock: () => start.add(async.elapsed),
                monthsReader: PocketsMonthsReader(
                  (userId, months) => Supabase.instance.client.rpc(
                    'read_pocket_months_v1',
                    params: {'p_user_id': userId, 'p_months': months},
                  ),
                ),
              ),
            ),
        ],
      );
      body(async, container);
      container.dispose();
      database.close();
      async.flushMicrotasks();
    });
  }

  void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

  void show(ProviderContainer container, List<PocketsScopeParams> months) {
    for (final params in months) {
      container.listen(pocketsProvider(params), (_, _) {});
    }
  }

  void signalChange(ProviderContainer container) =>
      container.read(dashboardRefreshSignalProvider.notifier).state++;

  test('eight months on show after a start come with one request', () {
    withPockets('start', (async, container) {
      show(container, afterAStart);
      settle(async);

      expect(server.requests.map((months) => months.length), [8]);
      expect(server.sent, hasLength(8));
      expect(server.single, isEmpty);
      expect(server.pictures, isEmpty, reason: 'they come with the month');
      for (final params in afterAStart) {
        final state = container.read(pocketsProvider(params));
        expect(state.totalBudget, 1000);
        expect(state.editing.single.logoUrl, 'https://example.test/food.png');
      }
    });
  });

  test('after a change only the changed month travels, and every month is '
      'asked for', () {
    withPockets('change', (async, container) {
      show(container, afterAStart);
      settle(async);
      server
        ..requests.clear()
        ..sent.clear()
        ..budgets['change trip 2026-12 EUR'] = 70000;

      signalChange(container);
      settle(async);

      expect(server.requests.map((months) => months.length), [8]);
      expect(server.sent, ['change trip 2026-12 EUR']);
      double budget(PocketsScopeParams params) =>
          container.read(pocketsProvider(params)).totalBudget;
      expect(budget(month(12, space: 'trip')), 700);
      expect(budget(month(12, space: 'home')), 1000);
      expect(budget(month(12)), 1000);

      // And back again: a kept answer that was replaced is not used.
      server.budgets.remove('change trip 2026-12 EUR');
      signalChange(container);
      settle(async);
      expect(budget(month(12, space: 'trip')), 1000);
    });
  });

  test('a month made again after a change does not trust what was saved '
      'before it', () {
    withPockets('again', (async, container) {
      show(container, afterAStart);
      settle(async);
      server
        ..requests.clear()
        ..budgets['again personal 2026-11 EUR'] = 70000;

      signalChange(container);
      container.invalidate(pocketsProvider);
      settle(async);
      expect(server.requests.expand((months) => months), hasLength(8));
      expect(container.read(pocketsProvider(month(11))).totalBudget, 700);

      // Nothing has changed since: the saved months are enough.
      server.requests.clear();
      container.invalidate(pocketsProvider);
      settle(async);
      expect(server.requests, isEmpty);
      expect(container.read(pocketsProvider(month(11))).totalBudget, 700);
    });
  });

  test('a month saved before a change counts as old until the server has '
      'answered', () {
    withPockets('kept', followsFakeTime: true, (async, container) {
      show(container, afterAStart);
      settle(async);
      server
        ..budgets['kept personal 2026-11 EUR'] = 70000
        ..isDown = true;
      signalChange(container);
      container.invalidate(pocketsProvider);
      settle(async);
      expect(container.read(pocketsProvider(month(11))).totalBudget, 1000);

      // Made again later without another change, for example by a page.
      server.isDown = false;
      async.elapse(const Duration(seconds: 5));
      container.invalidate(pocketsProvider);
      settle(async);
      expect(container.read(pocketsProvider(month(11))).totalBudget, 700);
    });
  });

  test('the month on screen does not wait for the ones that are not', () {
    withPockets('screen', (async, container) {
      container.read(pocketsForegroundMonthProvider.notifier).state = DateTime(
        2026,
        12,
      );
      show(container, [
        for (final number in [5, 6, 7, 8, 9, 10, 11]) month(number),
        month(12),
        month(12, currency: 'USD'),
      ]);
      settle(async);
      expect(server.requests.take(2), [
        ['screen personal 2026-12 EUR'],
        ['screen personal 2026-12 USD'],
      ]);
      expect(server.requests.last, hasLength(7));
      expect(server.requests, hasLength(3));
    });
  });

  test('nor do the same months of other Spaces go before the rest', () {
    withPockets('spaces', shownSpace: 'home', (async, container) {
      container
        ..read(householdScopeProvider)
        ..read(pocketsForegroundMonthProvider.notifier).state = DateTime(
          2026,
          12,
        );
      show(container, [
        month(11, space: 'home'),
        month(12),
        month(12, space: 'trip'),
        month(12, space: 'home'),
      ]);
      settle(async);
      expect(server.requests, [
        ['spaces home 2026-12 EUR'],
        unorderedEquals([
          'spaces home 2026-11 EUR',
          'spaces personal 2026-12 EUR',
          'spaces trip 2026-12 EUR',
        ]),
      ]);
    });
  });

  test('the answer for the account before is not shown', () {
    withPockets('before', (async, container) {
      server.budgets['before personal 2026-12 EUR'] = 77700;
      show(container, [month(12)]);
      async.elapse(const Duration(milliseconds: 60));
      (container.read(authProvider.notifier) as _TestAuth).become('after');
      settle(async);
      expect(server.sent, ['before personal 2026-12 EUR']);
      final shown = container.read(pocketsProvider(month(12)));
      expect(shown.hasDisplayData, isFalse);
    });
  });

  test('another account never gets, or asks with, what the last one had', () {
    withPockets('first', (async, container) {
      show(container, [month(12), month(11), month(10)]);
      settle(async);
      server
        ..requests.clear()
        ..tagsSeen.clear()
        ..budgets['second personal 2026-12 EUR'] = 30000;

      (container.read(authProvider.notifier) as _TestAuth).become('second');
      signalChange(container);
      settle(async);
      expect(server.requests.expand((months) => months), isNotEmpty);
      expect(
        server.requests.expand((months) => months),
        everyElement(startsWith('second ')),
      );
      expect(server.tagsSeen, everyElement(isNull));
      expect(container.read(pocketsProvider(month(12))).totalBudget, 300);

      // Back in the first account: nothing was kept.
      server.tagsSeen.clear();
      (container.read(authProvider.notifier) as _TestAuth).become('first');
      signalChange(container);
      settle(async);
      expect(server.tagsSeen, everyElement(isNull));
      expect(container.read(pocketsProvider(month(12))).totalBudget, 1000);
    });
  });

  test('a month the server refuses fails alone', () {
    withPockets('refused', (async, container) {
      server.refused.add('refused trip 2026-12 EUR');
      show(container, afterAStart);
      settle(async);

      final trip = container.read(pocketsProvider(month(12, space: 'trip')));
      expect(trip.error, isNotNull);
      expect(trip.hasDisplayData, isFalse);
      for (final params in afterAStart) {
        if (params.householdId == 'trip') continue;
        expect(container.read(pocketsProvider(params)).error, isNull);
      }
      server.requests.clear();
      signalChange(container);
      settle(async);
      expect(
        server.requests.expand((months) => months),
        isNot(contains('refused trip 2026-12 EUR')),
        reason: 'a refusal is not asked again by itself',
      );
    });
  });

  test('a request that fails keeps what is on show, and its months are asked '
      'one by one next time', () {
    withPockets('down', followsFakeTime: true, (async, container) {
      show(container, afterAStart);
      settle(async);
      server
        ..isDown = true
        ..requests.clear();
      signalChange(container);
      settle(async);
      for (final params in afterAStart) {
        final state = container.read(pocketsProvider(params));
        expect(state.totalBudget, 1000);
        expect(state.error, isNotNull);
      }

      server
        ..isDown = false
        ..requests.clear();
      signalChange(container);
      settle(async);
      expect(server.requests, isEmpty, reason: 'backing off');
      async.elapse(const Duration(seconds: 5));
      signalChange(container);
      settle(async);
      expect(server.requests, hasLength(8));
      expect(server.requests, everyElement(hasLength(1)));
      for (final params in afterAStart) {
        expect(container.read(pocketsProvider(params)).error, isNull);
      }

      // Everything answers again: back to one request for all that waits.
      server.requests.clear();
      signalChange(container);
      settle(async);
      expect(server.requests.length, lessThanOrEqualTo(3));
    });
  });

  test('months the server had no time for are asked again at once', () {
    withPockets('later', (async, container) {
      server.monthsPerCall = 2;
      show(container, afterAStart);
      settle(async);
      expect(server.sent.toSet(), hasLength(8));
      expect(server.sent, hasLength(8));
      for (final params in afterAStart) {
        expect(container.read(pocketsProvider(params)).totalBudget, 1000);
      }
    });
  });

  test('a server without the function is read month by month', () {
    withPockets('old-server', (async, container) {
      server.hasFunction = false;
      show(container, afterAStart);
      settle(async);
      expect(server.single.toSet(), hasLength(8));
      expect(server.single, hasLength(8));
      for (final params in afterAStart) {
        expect(container.read(pocketsProvider(params)).totalBudget, 1000);
      }
    });
  });

  test('offline nothing is asked and a month never loaded says so', () {
    withPockets('offline', isOnline: false, (async, container) {
      container.listen(networkReachabilityProvider, (_, _) {});
      async.flushMicrotasks();
      show(container, [month(12)]);
      settle(async);
      expect(server.requests, isEmpty);
      expect(
        container.read(pocketsProvider(month(12))).error,
        pocketsOfflineUnavailableError,
      );
    });
  });

  group('while a sync stores its changes', () {
    const page = Duration(milliseconds: 300);

    ExpenseEntry entry(String actor, int number) => ExpenseEntry.fromJson({
      'id': '${number.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-0000',
      'user_id': actor,
      'date': '2026-12-0${number % 9 + 1}',
      'amount_cents': 100,
      'currency': 'EUR',
      'category': 'food',
      'type': 'expense',
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
      'sync_revision': number,
    });

    /// A pull of [pages] pages with one entry each. With [comparisonTakes] the
    /// device compares its copy with the server afterwards.
    MobileSyncService Function(MonekoDatabase) pullOf(
      String actor,
      int pages, {
      int? failsAtPage,
      Duration? comparisonTakes,
    }) => (database) {
      return MobileSyncService(
        database: database,
        dropStoredViews: (_) async {},
        fetchPage:
            ({
              required userId,
              required cursor,
              required afterRevision,
              required afterId,
              required limit,
              required verify,
            }) async {
              await Future<void>.delayed(page);
              final number = (afterRevision ?? 0) + 1;
              if (number == failsAtPage) throw Exception('connection lost');
              return MobileSyncPage(
                horizon: 100,
                epoch: 1,
                access: 'access',
                transactions: [entry(actor, number)],
                hasMore: number < pages,
                nextRevision: number,
                nextId: entry(actor, number).id,
                manifest: comparisonTakes == null || number < pages
                    ? null
                    : MobileSyncManifest(
                        transactions: {
                          null: LocalSyncScopeDigest(
                            count: 1,
                            idChecksum: number,
                            revisionChecksum: number,
                          ),
                        },
                      ),
              );
            },
        fetchIndex:
            ({
              required userId,
              required kind,
              required householdId,
              required afterId,
              required limit,
            }) async {
              await Future<void>.delayed(comparisonTakes ?? Duration.zero);
              return const MobileSyncIndexPage(revisions: {}, hasMore: false);
            },
        fetchRows: ({required userId, required kind, required ids}) async =>
            const [],
      );
    };

    /// Runs the pull and tells the app about it, as the main screen does.
    void start(ProviderContainer container, String actor) {
      unawaited(
        container
            .read(mobileSyncServiceProvider.future)
            .then((service) => service.sync(userId: actor))
            .then((result) {
              if (!result.changedLocally) return;
              container
                  .read(transactionsFeedRefreshSignalProvider.notifier)
                  .state++;
              container.read(dashboardRefreshSignalProvider.notifier).state++;
            })
            .catchError((Object _) {}),
      );
    }

    /// The app follows local changes from the second one on.
    void followLocalChanges(
      FakeAsync async,
      ProviderContainer container,
      String actor,
    ) {
      settle(async);
      unawaited(
        container.read(localDatabaseProvider).requireValue.upsertTransactions([
          entry(actor, 99),
        ]),
      );
      settle(async);
      server.requests.clear();
    }

    Map<String, int> readsPerMonth() {
      final reads = <String, int>{};
      for (final month in server.requests.expand((months) => months)) {
        reads[month] = (reads[month] ?? 0) + 1;
      }
      return reads;
    }

    test('the first sync of a device asks for every month at its start and at '
        'its end, not after every page', () {
      withPockets('new', sync: pullOf('new', 20), (async, container) {
        show(container, afterAStart);
        start(container, 'new');
        async.elapse(page * 10);
        expect(readsPerMonth().values, everyElement(1));
        for (final params in afterAStart) {
          expect(container.read(pocketsProvider(params)).totalBudget, 1000);
        }

        async.elapse(page * 10 + const Duration(seconds: 2));
        expect(readsPerMonth(), hasLength(8));
        expect(readsPerMonth().values, everyElement(2));
      });
    });

    /// A list some page reads from the server, stored next to the sync.
    void storeAList(ProviderContainer container, String actor, int number) =>
        unawaited(
          container.read(localDatabaseProvider).requireValue.upsertTransactions(
            [entry(actor, number)],
          ),
        );

    test('a month that is not on show yet appears with its first answer, also '
        'while lists are stored', () {
      withPockets('lists', sync: pullOf('lists', 20), (async, container) {
        show(container, afterAStart);
        start(container, 'lists');
        for (var number = 90; number < 94; number++) {
          async.elapse(const Duration(milliseconds: 15));
          storeAList(container, 'lists', number);
        }
        async.elapse(const Duration(milliseconds: 100));
        for (final params in afterAStart) {
          expect(container.read(pocketsProvider(params)).totalBudget, 1000);
        }

        // More lists: nobody asks before the sync is through, then all do.
        for (var number = 94; number < 99; number++) {
          storeAList(container, 'lists', number);
          async.elapse(page);
        }
        expect(readsPerMonth().values, everyElement(1));
        server.budgets['lists home 2026-12 EUR'] = 90000;
        async.elapse(page * 20);
        expect(readsPerMonth(), hasLength(8));
        expect(readsPerMonth().values, everyElement(2));
        expect(
          container.read(pocketsProvider(month(12, space: 'home'))).totalBudget,
          900,
        );
      });
    });

    /// A pull that takes 0.9 s and brings nothing; [answer] can make it fail
    /// or hang.
    MobileSyncService Function(MonekoDatabase) emptyPull([
      Future<void> Function()? answer,
    ]) =>
        (database) => MobileSyncService(
          database: database,
          dropStoredViews: (_) async {},
          fetchPage:
              ({
                required userId,
                required cursor,
                required afterRevision,
                required afterId,
                required limit,
                required verify,
              }) async {
                await Future<void>.delayed(page * 3);
                await answer?.call();
                return const MobileSyncPage(
                  horizon: 100,
                  epoch: 1,
                  access: 'access',
                  hasMore: false,
                );
              },
          fetchIndex:
              ({
                required userId,
                required kind,
                required householdId,
                required afterId,
                required limit,
              }) => throw UnimplementedError(),
          fetchRows: ({required userId, required kind, required ids}) =>
              throw UnimplementedError(),
        );

    for (final (outcome, pull) in [
      ('that brings nothing', emptyPull()),
      ('that fails', emptyPull(() => throw Exception('connection lost'))),
    ]) {
      test(
        'a list stored next to a sync $outcome is followed when it ends',
        () {
          withPockets('quiet', sync: pull, (async, container) {
            show(container, [month(12)]);
            followLocalChanges(async, container, 'quiet');
            start(container, 'quiet');
            async.elapse(const Duration(milliseconds: 10));
            storeAList(container, 'quiet', 50);
            async.elapse(page * 2);
            expect(server.requests, isEmpty);
            async.elapse(page * 2);
            expect(readsPerMonth(), {'quiet personal 2026-12 EUR': 1});
          });
        },
      );
    }

    test('a sync on a dead connection holds nobody up for good', () {
      withPockets('dead', sync: emptyPull(() => Completer<void>().future), (
        async,
        container,
      ) {
        show(container, [month(12)]);
        followLocalChanges(async, container, 'dead');
        start(container, 'dead');
        async.elapse(const Duration(milliseconds: 10));
        storeAList(container, 'dead', 50);
        async.elapse(const Duration(seconds: 19));
        expect(server.requests, isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect(readsPerMonth(), {'dead personal 2026-12 EUR': 1});
      });
    });

    test('a change of this device does not wait for its end', () {
      withPockets('busy', sync: pullOf('busy', 20), (async, container) {
        show(container, afterAStart);
        start(container, 'busy');
        async.elapse(page * 5);
        server.requests.clear();
        server.budgets['busy personal 2026-12 EUR'] = 250000;
        signalChange(container);
        async.elapse(const Duration(seconds: 1));

        expect(readsPerMonth().values, everyElement(1));
        expect(readsPerMonth(), hasLength(8));
        expect(container.read(pocketsProvider(month(12))).totalBudget, 2500);
      });
    });

    test('a single page is followed at once, also when a comparison comes '
        'after it', () {
      withPockets(
        'small',
        sync: pullOf('small', 1, comparisonTakes: const Duration(seconds: 30)),
        (async, container) {
          show(container, [month(12)]);
          followLocalChanges(async, container, 'small');
          start(container, 'small');
          async.elapse(page + const Duration(milliseconds: 500));
          expect(readsPerMonth(), {'small personal 2026-12 EUR': 1});
        },
      );
    });

    test('the months are asked for also when it breaks off', () {
      withPockets('broken', sync: pullOf('broken', 20, failsAtPage: 6), (
        async,
        container,
      ) {
        show(container, [month(12)]);
        followLocalChanges(async, container, 'broken');
        start(container, 'broken');
        async.elapse(page * 5);
        expect(readsPerMonth(), isEmpty);
        async.elapse(page + const Duration(seconds: 1));
        expect(readsPerMonth(), {'broken personal 2026-12 EUR': 1});
      });
    });
  });
}
