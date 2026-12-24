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
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');

  void switchTo(String uid) => state = AppUser(uid: uid, email: '');
}

/// The production notifier. Only its automatic month read is skipped; every
/// copy read and write goes through the (mocked) network.
class _EmptyMonth extends PocketsNotifier {
  _EmptyMonth(super.ref, super.params) {
    state = state.copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: params.periodMonth,
      serverRevision: 0,
    );
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}
}

/// One Pocket, with no categories yet.
class _OnePocket extends PocketsNotifier {
  _OnePocket(super.ref, super.params) {
    final pocket = PocketEnvelope(
      id: 'pocket',
      name: 'Groceries',
      budgetAmountCents: 50000,
      spent: 0,
      currency: 'EUR',
      lastUpdated: DateTime(2026, 10),
    );
    state = state.copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: params.periodMonth,
      saved: [pocket],
      editing: [pocket.copyWith()],
      totalBudget: 500,
      savedTotalBudget: 500,
      serverRevision: 0,
    );
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}
}

/// Counts requests to sync the outbox; syncs nothing.
class _CountingDrainer extends MobileOutboxDrainer {
  _CountingDrainer() : super(() async => throw UnimplementedError());

  var drains = 0;

  /// What the drain in progress does before it finishes.
  Future<void> Function()? inFlight;

  @override
  Future<int> drain({int maxMutations = 20}) async {
    drains++;
    await inFlight?.call();
    return 0;
  }
}

/// How each server call behaves in a scenario.
enum _Net {
  ok,
  offline,
  rejected,
  // The server answered without a usable revision acknowledgement.
  revisionUnavailable,
  incompleteAcknowledgement,
  serverError,
  // A server-coded answer whose text mentions a timeout.
  statementTimeout,
  // A gateway's 504 after the server saved it.
  gatewayTimeoutAfterSave,
  // The server saved it, but the answer never arrived.
  savedButLost,
}

const _offline = 'Failed host lookup: offline';
const _copyOffline =
    "Couldn't copy your Pockets while offline. Try again when you're back "
    'online.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Set per test: what the destination lookup, the source reads and the
  // write do.
  var target = _Net.ok;
  var source = _Net.ok;
  var write = _Net.ok;
  // Currencies whose write cannot reach the server.
  var writeOfflineFor = <String>{};
  final writes = <String>[];
  // The month plans those writes carried.
  final sentPlans = <Map<String, dynamic>>[];
  // Currencies the server saved a copy for.
  final saved = <String>{};
  // Runs as a write reaches the server / as the source is read.
  Future<void> Function()? onWrite;
  Future<void> Function()? onSourceRead;
  // After a lost answer, reads fail too.
  var offlineAfterLostWrite = false;
  // Currencies whose write is saved but whose answer is lost.
  var lostAnswerFor = <String>{};
  // Source Pockets without a lineage (no rollover_group_id).
  var sourceWithoutLineage = false;
  // Currencies whose month read cannot reach the server.
  var monthReadOfflineFor = <String>{};
  // Currencies whose write the server refuses.
  var rejectWriteFor = <String>{};
  // Currencies whose write keeps getting an unrecognised server error.
  var failWriteFor = <String>{};
  // Currencies whose write the server cannot confirm (held for review).
  var reviewWriteFor = <String>{};

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        final path = request.url.path;
        final query = request.url.queryParameters;
        http.Response json(Object body, [int status = 200]) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
        if (path.endsWith('/rpc/save_pockets_month_v1')) {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final currency = params['p_currency'] as String;
          writes.add(currency);
          sentPlans.add(params['p_snapshot'] as Map<String, dynamic>);
          await onWrite?.call();
          if (write == _Net.offline || writeOfflineFor.contains(currency)) {
            throw http.ClientException(_offline);
          }
          if (write == _Net.rejected || rejectWriteFor.contains(currency)) {
            return json({
              'code': '22023',
              'message': 'Invalid Pocket snapshot',
            }, 400);
          }
          if (write == _Net.revisionUnavailable ||
              reviewWriteFor.contains(currency)) {
            return json({
              'code': 'PGRST202',
              'message': 'Could not find the function',
            }, 404);
          }
          if (write == _Net.gatewayTimeoutAfterSave) {
            saved.add(currency);
            return http.Response('Gateway Timeout', 504, request: request);
          }
          if (write == _Net.statementTimeout) {
            return json({
              'code': '57014',
              'message': 'canceling statement due to statement timeout',
            }, 500);
          }
          if (write == _Net.serverError || failWriteFor.contains(currency)) {
            // Retryable, but the server did answer.
            return json({
              'code': 'SERVER_ERROR',
              'message': 'Service unavailable',
            }, 500);
          }
          if (write == _Net.incompleteAcknowledgement) {
            return json({'success': true});
          }
          saved.add(currency);
          if (write == _Net.savedButLost || lostAnswerFor.contains(currency)) {
            if (offlineAfterLostWrite) source = _Net.offline;
            throw TimeoutException('No answer');
          }
          final pockets = (params['p_snapshot'] as Map)['pockets'] as List;
          return json({
            'success': true,
            'budgetId': 'b',
            'revision': 1,
            'canonicalPocketIds': {
              for (final pocket in pockets)
                (pocket as Map)['id']: 'copied-$currency',
            },
          });
        }
        if (path.endsWith('/rpc/get_pockets_month_v4')) {
          if (source == _Net.offline) throw http.ClientException(_offline);
          final currency = (jsonDecode(request.body) as Map)['p_currency'];
          if (monthReadOfflineFor.contains(currency)) {
            throw http.ClientException(_offline);
          }
          if (!saved.contains(currency)) return json({'server_revision': 0});
          // What the server holds once a copy was saved.
          return json({
            'selected_currency': currency,
            'budget': {
              'id': 'b',
              'currency': currency,
              'total_budget_cents': 50000,
            },
            'envelopes': [
              {
                'id': 'copied-$currency',
                'name': 'Copied $currency',
                'currency': currency,
                'budget_amount_cents': 50000,
                // Same lineage as the source Pocket it was copied from.
                'rollover_group_id': 'group-$currency',
                'available_budget_cents': 50000,
                'spent_cents': 0,
                'remaining_cents': 50000,
                'calculation_mode': 'v2',
                'currency_tracking': 'base',
              },
            ],
            'allocations': [
              {'envelope_id': 'copied-$currency', 'amount_cents': 50000},
            ],
            'category_links': [],
            'spent_by_envelope': [],
            'total_spend_cents': 0,
            'actual_expenses': [],
            'projected_recurring_expenses': [],
            'uncategorized_totals': [],
            'uncategorized_expenses': [],
            'server_revision': 1,
          });
        }
        final isSource = query['period_month']?.contains('2026-09') ?? false;
        final isBudgets = path.endsWith('/budgets');
        if (isBudgets && !isSource) {
          if (target == _Net.offline) throw http.ClientException(_offline);
          return json(<Object>[]);
        }
        if (source == _Net.offline) throw http.ClientException(_offline);
        await onSourceRead?.call();
        if (isBudgets) {
          // Last month has a plan in EUR and in USD.
          final filter = query['currency'] ?? 'EUR';
          final currency = filter.contains('USD') ? 'USD' : 'EUR';
          return json([
            {
              'id': 'source-$currency',
              'total_budget_cents': 100000,
              'currency': currency,
              'period_month': '2026-09-01',
            },
          ]);
        }
        if (path.endsWith('/budget_envelopes')) {
          final currency = (query['budget_id'] ?? '').contains('USD')
              ? 'USD'
              : 'EUR';
          return json([
            {
              'id': 'source-pocket-$currency',
              'name': 'Groceries',
              'budget_amount_cents': 50000,
              'currency': currency,
              'rollover_group_id': sourceWithoutLineage
                  ? null
                  : 'group-$currency',
              'rollover_enabled': false,
              'rollover_negative': false,
            },
          ]);
        }
        return json(<Object>[]);
      }),
    );
  });

  late MonekoDatabase database;
  late _CountingDrainer drainer;
  // Whether the device is known to be online.
  var online = true;
  setUp(() {
    database = MonekoDatabase.inMemory();
    drainer = _CountingDrainer();
    online = true;
    target = _Net.ok;
    source = _Net.ok;
    write = _Net.ok;
    writeOfflineFor = {};
    writes.clear();
    sentPlans.clear();
    saved.clear();
    onWrite = null;
    onSourceRead = null;
    offlineAfterLostWrite = false;
    lostAnswerFor = {};
    sourceWithoutLineage = false;
    monthReadOfflineFor = {};
    rejectWriteFor = {};
    reviewWriteFor = {};
    failWriteFor = {};
  });
  tearDown(() => database.close());

  Future<({ProviderContainer container, List<AppMutationErrorEvent> events})>
  start(
    PocketsScopeParams scope, {
    List<PocketsScopeParams> alsoEmpty = const [],
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        mobileOutboxDrainerProvider.overrideWithValue(drainer),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(online)),
        pocketsProvider(scope).overrideWith((ref) => _EmptyMonth(ref, scope)),
        for (final other in alsoEmpty)
          pocketsProvider(other).overrideWith((ref) => _EmptyMonth(ref, other)),
      ],
    );
    addTearDown(container.dispose);
    final events = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) events.add(next);
    });
    // Reachability is known, as while the app shell watches it.
    container.listen(networkReachabilityProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    return (container: container, events: events);
  }

  Future<Object> fails(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      return error;
    }
    fail('Expected a failure');
  }

  Future<Object> copyFails(
    ProviderContainer container,
    PocketsScopeParams scope, {
    bool allowQueue = true,
  }) => fails(
    () => container
        .read(pocketsProvider(scope).notifier)
        .copyPocketsFromMonth(DateTime(2026, 9), allowQueue: allowQueue),
  );

  final single = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'EUR',
    periodMonth: DateTime(2026, 10),
  );

  group('single currency', () {
    for (final (name, offlineStep) in [
      ('the destination lookup', 'target'),
      ('the source reads', 'source'),
    ]) {
      test(
        'offline during $name: one offline failure, nothing queued',
        () async {
          if (offlineStep == 'target') target = _Net.offline;
          source = _Net.offline;
          final (:container, :events) = await start(single);

          final error = await copyFails(container, single);

          expect(error, isNot(isA<PocketsChangeQueued>()));
          expect(isReportedPocketsFailure(error), isTrue);
          expect(events, hasLength(1));
          expect(events.single.message, _copyOffline);
          expect(await database.getOutboxMutations(), isEmpty);
          expect(writes, isEmpty);
          expect(container.read(pocketsProvider(single)).saved, isEmpty);
        },
      );
    }

    test('offline after queueing: queued, pending, not reported', () async {
      write = _Net.offline;
      final (:container, :events) = await start(single);

      final error = await copyFails(container, single);

      expect(error, isA<PocketsChangeQueued>());
      expect(isReportedPocketsFailure(error), isFalse);
      expect(events, isEmpty);
      final outbox = await database.getOutboxMutations();
      expect(outbox.single.status, isNot(localMutationStatusCancelled));
      expect(outbox.single.status, isNot(localMutationStatusSynced));
      final state = container.read(pocketsProvider(single));
      expect(state.saved.map((pocket) => pocket.name), ['Groceries']);
      expect(state.error, isNull);
    });

    // The server may hold the copy: its answer was lost. A later change that
    // replaced it in the queue was sent against the month before the copy,
    // came back as a conflict, and a Pocket deleted in it stayed on the server.
    test('a copy whose answer was lost is not replaced by a Pocket deleted '
        'meanwhile: the delete is refused and said once, and the same copy is '
        'sent again', () async {
      write = _Net.savedButLost;
      final (:container, :events) = await start(single);
      expect(await copyFails(container, single), isA<PocketsChangeQueued>());
      final copy = (await database.getOutboxMutations()).single;
      expect(events, isEmpty);

      write = _Net.ok;
      final notifier = container.read(pocketsProvider(single).notifier);
      final shown = container.read(pocketsProvider(single));
      notifier.applyOptimisticPockets(
        pockets: const [],
        totalBudget: shown.totalBudget,
      );
      final error = await fails(
        () => notifier.queueCurrentPocketsSnapshotForSync(
          deletedPocketIds: [shown.saved.single.id],
          rollbackState: shown,
        ),
      );

      expect(error, isA<PocketsEarlierChangeWaiting>());
      expect(events.single.message, contains('still syncing'));
      final waiting = (await database.getOutboxMutations()).single;
      expect(waiting.payloadJson, copy.payloadJson);

      // The production outbox sends the same request again, which the server
      // answers with what it stored.
      final outbox = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await SyncCoordinator(
        database: database,
        now: () => DateTime.now().toUtc().add(const Duration(hours: 1)),
        dispatchMutation: outbox.dispatchMutation,
        onMutationNeedsReview: outbox.onMutationNeedsReview,
      ).drainOutbox();
      expect(sentPlans, hasLength(2));
      expect(sentPlans.last, sentPlans.first);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    });

    group('online-only (allowQueue: false)', () {
      test('offline at the write: its own queued copy is cancelled, the '
          'screen restored, nothing reported', () async {
        write = _Net.offline;
        final (:container, :events) = await start(single);

        final error = await copyFails(container, single, allowQueue: false);

        expect(error, isA<PocketsOfflineUnavailable>());
        expect(isReportedPocketsFailure(error), isFalse);
        expect(events, isEmpty);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusCancelled,
        );
        final state = container.read(pocketsProvider(single));
        expect(state.saved, isEmpty);
        expect(state.error, isNull);
      });

      test(
        'offline before the write: nothing queued, nothing reported',
        () async {
          source = _Net.offline;
          final (:container, :events) = await start(single);

          final error = await copyFails(container, single, allowQueue: false);

          expect(error, isA<PocketsOfflineUnavailable>());
          expect(events, isEmpty);
          expect(await database.getOutboxMutations(), isEmpty);
          expect(writes, isEmpty);
        },
      );
    });

    // The month looks empty here, but a new Pocket and a 900 budget saved
    // offline still wait: replacing them would lose them for good.
    for (final step in ['copy', 'template']) {
      for (final status in [
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
        localMutationStatusNeedsReview,
      ]) {
        test('a $step while an earlier change is $status: refused, said once; '
            'the change is untouched and still sent', () async {
          write = _Net.offline;
          final offline = await start(single);
          final editor = offline.container.read(
            pocketsProvider(single).notifier,
          );
          editor.applyOptimisticPockets(
            pockets: [
              PocketEnvelope(
                id: 'optimistic-pocket-new',
                name: 'Climbing',
                budgetAmountCents: 90000,
                spent: 0,
                currency: 'EUR',
                lastUpdated: DateTime(2026, 10),
              ),
            ],
            totalBudget: 900,
          );
          await editor.queueCurrentPocketsSnapshotForSync();
          var earlier = (await database.getOutboxMutations()).single;
          switch (status) {
            case localMutationStatusFailed:
              await database.markMutationFailed(
                clientMutationId: earlier.clientMutationId,
                error: _offline,
                retryAfter: DateTime.now(),
              );
            case localMutationStatusSyncing:
              await database.markMutationSyncing(earlier.clientMutationId);
            case localMutationStatusNeedsReview:
              await database.markMutationNeedsReviewIfPayloadMatches(
                clientMutationId: earlier.clientMutationId,
                expectedPayloadJson: earlier.payloadJson,
                error: const PocketMonthRevisionConflict(
                  expectedRevision: 0,
                  currentRevision: 1,
                ),
              );
          }
          earlier = (await database.getOutboxMutations()).single;
          expect(earlier.status, status);

          write = _Net.ok;
          final (:container, :events) = await start(single);
          final notifier = container.read(pocketsProvider(single).notifier);
          final error = await fails(
            () => step == 'copy'
                ? notifier.copyPocketsFromMonth(DateTime(2026, 9))
                : notifier.createBudgetFromTemplate(
                    totalBudget: 500,
                    pockets: [
                      PocketTemplate(name: 'Food', weight: 1, iconName: 'food'),
                    ],
                  ),
          );

          final held = status == localMutationStatusNeedsReview;
          expect(
            error,
            isA<PocketsEarlierChangeWaiting>().having(
              (waiting) => waiting.needsReview,
              'needsReview',
              held,
            ),
          );
          expect(isReportedPocketsFailure(error), isTrue);
          expect(
            events.single.message,
            contains(held ? 'needs your review first' : 'still syncing'),
          );
          expect(writes, isEmpty);
          expect(container.read(pocketsProvider(single)).saved, isEmpty);
          final row = (await database.getOutboxMutations()).single;
          expect(row.status, status);
          expect(row.payloadJson, earlier.payloadJson);
          if (held) return;

          // The production outbox sends what the user entered.
          final outbox = await container.read(
            mobileOutboxSyncCoordinatorProvider.future,
          );
          await SyncCoordinator(
            database: database,
            now: () => DateTime.now().toUtc().add(const Duration(hours: 1)),
            dispatchMutation: outbox.dispatchMutation,
            onMutationNeedsReview: outbox.onMutationNeedsReview,
          ).drainOutbox();
          expect(sentPlans.single['totalBudgetCents'], 90000);
          expect(
            [
              for (final pocket in sentPlans.single['pockets'] as List)
                (pocket as Map)['name'],
            ],
            ['Climbing'],
          );
          if (step == 'copy') return;

          // Trying again once it synced must not replace it either.
          events.clear();
          await notifier.reloadFromServer();
          final again = await fails(
            () => notifier.createBudgetFromTemplate(
              totalBudget: 500,
              pockets: [
                PocketTemplate(name: 'Food', weight: 1, iconName: 'food'),
              ],
            ),
          );
          expect(again, isA<PocketsMonthAlreadyPlanned>());
          expect(isReportedPocketsFailure(again), isTrue);
          expect(events.single.message, contains('already has a plan'));
          expect(sentPlans, hasLength(1));
        });
      }
    }

    test('a change queued while the copy reads last month is not replaced '
        'either, and it is said once', () async {
      write = _Net.offline;
      final other = await start(single);
      final (:container, :events) = await start(single);
      String? earlier;
      onSourceRead = () async {
        if (earlier != null) return;
        await other.container
            .read(pocketsProvider(single).notifier)
            .queueCurrentPocketsSnapshotForSync();
        earlier = (await database.getOutboxMutations()).single.payloadJson;
      };

      final error = await copyFails(container, single);

      expect(error, isA<PocketsEarlierChangeWaiting>());
      expect(isReportedPocketsFailure(error), isTrue);
      expect(events.single.message, contains('still syncing'));
      expect(writes, isEmpty);
      expect((await database.getOutboxMutations()).single.payloadJson, earlier);
      expect(container.read(pocketsProvider(single)).saved, isEmpty);
    });

    test('a rejected write is reported once and cancelled', () async {
      write = _Net.rejected;
      final (:container, :events) = await start(single);

      final error = await copyFails(container, single);

      expect(error, isNot(isA<PocketsChangeQueued>()));
      expect(isReportedPocketsFailure(error), isTrue);
      expect(events, hasLength(1));
      // No raw English in the app-level message: the translated generic
      // Pockets failure applies.
      expect(events.single.message, isNull);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(container.read(pocketsProvider(single)).saved, isEmpty);
    });
  });

  // Owner decision 2026-12-22 (OD4): a copy across currencies is all or
  // none. Every currency is checked and read first, then all are queued
  // together and reported once.
  group('multiple currencies: all or none', () {
    final multi = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      selectedCurrencies: const ['EUR', 'USD'],
      periodMonth: DateTime(2026, 10),
    );
    final usdOnly = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'USD',
      periodMonth: DateTime(2026, 10),
    );

    Future<List<String>> statuses() async => [
      for (final row in await database.getOutboxMutations()) row.status,
    ];

    test(
      'every currency is queued together and saved; nothing reported',
      () async {
        final (:container, :events) = await start(multi);

        final copied = await container
            .read(pocketsProvider(multi).notifier)
            .copyPocketsFromMonth(DateTime(2026, 9));

        expect(copied, {
          'source-pocket-EUR': 'copied-EUR',
          'source-pocket-USD': 'copied-USD',
        });
        expect(writes, ['EUR', 'USD']);
        expect(await statuses(), [
          localMutationStatusSynced,
          localMutationStatusSynced,
        ]);
        expect(events, isEmpty);
      },
    );

    for (final allowQueue in [true, false]) {
      final label = allowQueue ? '' : ' (online-only)';
      test('a currency that cannot be read: nothing written or queued, one '
          'failure$label', () async {
        monthReadOfflineFor = {'USD'};
        final (:container, :events) = await start(multi);

        final error = await copyFails(container, multi, allowQueue: allowQueue);

        expect(error, isA<PocketsOfflineUnavailable>());
        expect(writes, isEmpty);
        expect(await database.getOutboxMutations(), isEmpty);
        if (allowQueue) {
          expect(isReportedPocketsFailure(error), isTrue);
          expect(events.single.message, _copyOffline);
        } else {
          // The caller says what could not be done.
          expect(isReportedPocketsFailure(error), isFalse);
          expect(events, isEmpty);
        }
      });
    }

    for (final status in [
      localMutationStatusQueued,
      localMutationStatusNeedsReview,
    ]) {
      test('a change $status in one destination: the copy does not start; '
          'the change is never replaced or cancelled', () async {
        final (:container, :events) = await start(multi, alsoEmpty: [usdOnly]);
        await container
            .read(pocketsProvider(usdOnly).notifier)
            .queueCurrentPocketsSnapshotForSync();
        var earlier = (await database.getOutboxMutations()).single;
        if (status == localMutationStatusNeedsReview) {
          await database.markMutationNeedsReviewIfPayloadMatches(
            clientMutationId: earlier.clientMutationId,
            expectedPayloadJson: earlier.payloadJson,
            error: const PocketMonthRevisionConflict(
              expectedRevision: 0,
              currentRevision: 1,
            ),
          );
          earlier = (await database.getOutboxMutations()).single;
        }

        final error = await copyFails(container, multi);

        expect(error, isA<PocketsEarlierChangeWaiting>());
        expect(
          (error as PocketsEarlierChangeWaiting).needsReview,
          status == localMutationStatusNeedsReview,
        );
        expect(writes, isEmpty);
        final rows = await database.getOutboxMutations();
        expect(rows.single.status, earlier.status);
        expect(rows.single.payloadJson, earlier.payloadJson);
        // Said once, as what it is, not as offline.
        expect(events, hasLength(1));
        expect(events.single.message, isNot(_copyOffline));
      });
    }

    test('offline at the second write: the rest stays queued, shown here '
        'until it syncs; not reported', () async {
      writeOfflineFor = {'USD'};
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi);

      expect(error, isA<PocketsChangeQueued>());
      expect(isReportedPocketsFailure(error), isFalse);
      expect(events, isEmpty);
      expect(writes, ['EUR', 'USD']);
      expect(await statuses(), [
        localMutationStatusSynced,
        localMutationStatusQueued,
      ]);
      // EUR as the server has it; USD as queued on this device.
      final saved = container.read(pocketsProvider(multi)).saved;
      expect(saved.map((pocket) => (pocket.currency, pocket.rolloverGroupId)), [
        ('EUR', 'group-EUR'),
        ('USD', 'group-USD'),
      ]);
    });

    for (final allowQueue in [true, false]) {
      final label = allowQueue ? '' : ' (online-only)';
      test('offline at the first write: none is copied, every currency '
          'cancelled$label', () async {
        write = _Net.offline;
        final (:container, :events) = await start(multi);

        final error = await copyFails(container, multi, allowQueue: allowQueue);

        expect(error, isA<PocketsOfflineUnavailable>());
        expect(writes, ['EUR']);
        expect(await statuses(), [
          localMutationStatusCancelled,
          localMutationStatusCancelled,
        ]);
        expect(container.read(pocketsProvider(multi)).saved, isEmpty);
        if (allowQueue) {
          expect(isReportedPocketsFailure(error), isTrue);
          expect(events.single.message, _copyOffline);
        } else {
          // The caller says what could not be done.
          expect(isReportedPocketsFailure(error), isFalse);
          expect(events, isEmpty);
        }
      });
    }

    group('online-only (allowQueue: false)', () {
      test('offline at the second write: the first is saved, the rest kept '
          'queued, still syncing', () async {
        writeOfflineFor = {'USD'};
        final (:container, :events) = await start(multi);

        final error = await copyFails(container, multi, allowQueue: false);

        expect(error, isA<PocketsChangeStillSyncing>());
        final syncing = error as PocketsChangeStillSyncing;
        expect(syncing.isCopy, isTrue);
        expect(syncing.sourceRolloverGroupIds, {
          'source-pocket-EUR': 'group-EUR',
          'source-pocket-USD': 'group-USD',
        });
        expect(events, isEmpty);
        expect(await statuses(), [
          localMutationStatusSynced,
          localMutationStatusQueued,
        ]);
      });
    });

    for (final allowQueue in [true, false]) {
      test('another account signs in during the copy: the rest is left to '
          'the outbox, never sent under the new session'
          '${allowQueue ? '' : ' (online-only)'}', () async {
        final (:container, :events) = await start(multi);
        onWrite = () async =>
            (container.read(authProvider.notifier) as _SignedIn).switchTo(
              'other',
            );

        final error = await copyFails(container, multi, allowQueue: allowQueue);

        expect(
          error,
          allowQueue
              ? isA<PocketsChangeQueued>()
              : isA<PocketMonthWriteDeferred>(),
        );
        expect(events, isEmpty);
        expect(writes, ['EUR']);
        expect(await statuses(), [
          localMutationStatusSynced,
          localMutationStatusQueued,
        ]);
      });
    }

    test('offline after the first was saved and the reload fails: both are '
        'still shown, the saved one by its server ID', () async {
      writeOfflineFor = {'USD'};
      onWrite = () async {
        if (writes.last == 'USD') source = _Net.offline;
      };
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi);

      expect(error, isA<PocketsChangeQueued>());
      final saved = container.read(pocketsProvider(multi)).saved;
      expect(saved.map((pocket) => pocket.currency), ['EUR', 'USD']);
      expect(saved.first.id, 'copied-EUR');
    });

    test('online-only: a copy held for review and then no connection points '
        'to the review; the rest stays queued', () async {
      reviewWriteFor = {'EUR'};
      writeOfflineFor = {'USD'};
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi, allowQueue: false);

      expect(error, isA<PocketsChangeNeedsReview>());
      expect((error as PocketsChangeNeedsReview).isCopy, isTrue);
      expect(events, isEmpty);
      expect(await statuses(), [
        localMutationStatusNeedsReview,
        localMutationStatusQueued,
      ]);
    });

    for (final held in [false, true]) {
      final label = held ? 'is held for review' : 'waits to sync';
      test('while a copy $label, a change to that month in one currency is '
          'refused, said once, and never replaces the copy', () async {
        if (held) {
          reviewWriteFor = {'USD'};
        } else {
          writeOfflineFor = {'USD'};
        }
        final (:container, :events) = await start(multi, alsoEmpty: [usdOnly]);
        await copyFails(container, multi);
        events.clear();
        final copy = (await database.getOutboxMutations()).last;
        // The USD-only view does not show the copy.
        final usd = container.read(pocketsProvider(usdOnly).notifier);

        for (final change in <Future<void> Function()>[
          usd.queueCurrentPocketsSnapshotForSync,
          () => usd.copyPocketsFromMonth(DateTime(2026, 9)),
          () {
            usd.updateTotalBudget(300);
            return usd.saveChanges();
          },
        ]) {
          final error = await fails(change);

          expect(
            error,
            isA<PocketsEarlierChangeWaiting>().having(
              (waiting) => waiting.needsReview,
              'needsReview',
              held,
            ),
          );
          expect(isReportedPocketsFailure(error), isTrue);
          expect(events, hasLength(1));
          events.clear();
          final row = (await database.getOutboxMutations()).last;
          expect(row.payloadJson, copy.payloadJson);
          expect(row.status, copy.status);
          expect(container.read(pocketsProvider(usdOnly)).saved, isEmpty);
        }

        if (held) {
          // Resolving the review replaces it.
          await usd.queueCurrentPocketsSnapshotForSync(resolvesReview: true);
          final row = (await database.getOutboxMutations()).last;
          expect(row.clientMutationId, copy.clientMutationId);
          expect(row.status, localMutationStatusQueued);
        }
      });
    }

    for (final reapply in [false, true]) {
      test(
        'a copy the server keeps failing is held for review; '
        '${reapply ? 'Reapply sends it again' : 'Discard unlocks the month'}',
        () async {
          failWriteFor = {'USD'};
          final (:container, :events) = await start(
            multi,
            alsoEmpty: [usdOnly],
          );
          await copyFails(container, multi);
          // The production outbox, on a clock that skips its backoff.
          final outbox = await container.read(
            mobileOutboxSyncCoordinatorProvider.future,
          );
          var now = DateTime.now().toUtc();
          final coordinator = SyncCoordinator(
            database: database,
            now: () => now,
            dispatchMutation: outbox.dispatchMutation,
            onMutationNeedsReview: outbox.onMutationNeedsReview,
          );
          for (var i = 0; i < transactionSyncAttentionAttempts; i++) {
            now = now.add(const Duration(minutes: 10));
            await coordinator.drainOutbox();
          }
          expect(await statuses(), [
            localMutationStatusSynced,
            localMutationStatusNeedsReview,
          ]);
          expect(events, hasLength(1));
          final held = (await database.getOutboxMutations()).last;
          final usd = container.read(pocketsProvider(usdOnly).notifier);
          final view = container.read(pocketsProvider(multi).notifier);
          writes.clear();

          if (reapply) {
            // Still failing: it stays held, nothing is lost.
            await fails(() => view.resolvePocketReview(held, reapply: true));
            expect((await statuses()).last, localMutationStatusNeedsReview);

            failWriteFor = {};
            await view.resolvePocketReview(held, reapply: true);

            expect(writes, ['USD', 'USD']);
            expect(saved, {'EUR', 'USD'});
          } else {
            await view.resolvePocketReview(held, reapply: false);

            expect(writes, isEmpty);
          }

          expect((await statuses()).last, localMutationStatusCancelled);
          // The month accepts changes again.
          await usd.queueCurrentPocketsSnapshotForSync();
          expect((await statuses()).last, localMutationStatusQueued);
        },
      );
    }

    test('a refused first write: none is copied, every currency cancelled, '
        'reported once', () async {
      write = _Net.rejected;
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi);

      expect(isReportedPocketsFailure(error), isTrue);
      expect(events, hasLength(1));
      expect(writes, ['EUR']);
      expect(await statuses(), [
        localMutationStatusCancelled,
        localMutationStatusCancelled,
      ]);
    });

    test('a write refused after another currency was saved: only that one is '
        'dropped, reported once', () async {
      rejectWriteFor = {'USD'};
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi);

      expect(isReportedPocketsFailure(error), isTrue);
      expect(events, hasLength(1));
      expect(writes, ['EUR', 'USD']);
      expect(await statuses(), [
        localMutationStatusSynced,
        localMutationStatusCancelled,
      ]);
    });
  });

  group('online-only saves (allowQueue: false)', () {
    Future<
      ({
        ProviderContainer container,
        List<AppMutationErrorEvent> events,
        PocketsNotifier notifier,
      })
    >
    startWithPocket() async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_SignedIn.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          localDatabaseProvider.overrideWith((ref) async => database),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          mobileOutboxDrainerProvider.overrideWithValue(drainer),
          pocketsOwnChangeOutboxWaitProvider.overrideWithValue(
            const Duration(milliseconds: 200),
          ),
          networkReachabilityProvider.overrideWith(
            (ref) => Stream.value(online),
          ),
          pocketsProvider(
            single,
          ).overrideWith((ref) => _OnePocket(ref, single)),
        ],
      );
      addTearDown(container.dispose);
      final events = <AppMutationErrorEvent>[];
      container.listen(appMutationErrorProvider, (_, next) {
        if (next != null) events.add(next);
      });
      container.listen(networkReachabilityProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      return (
        container: container,
        events: events,
        notifier: container.read(pocketsProvider(single).notifier),
      );
    }

    /// The save's own change, as the outbox drain claims it: after it is
    /// queued and before the step sends it (the step bumps the refresh
    /// signal in between). Its ID comes from an earlier, synced change.
    Future<String> drainClaimsTheSave(
      ProviderContainer container,
      PocketsNotifier notifier,
    ) async {
      await notifier.queueCurrentPocketsSnapshotForSync();
      final earlier = (await database.getOutboxMutations()).single;
      await database.markMutationSyncedIfPayloadMatches(
        clientMutationId: earlier.clientMutationId,
        expectedPayloadJson: earlier.payloadJson,
      );
      var claimed = false;
      container.listen(pocketsRefreshSignalProvider, (_, _) {
        if (claimed) return;
        claimed = true;
        // Runs synchronously, as the drain's claim would.
        database.markMutationSyncing(earlier.clientMutationId);
      });
      return earlier.clientMutationId;
    }

    Future<LocalMutationOutboxData> ownRow() async =>
        (await database.getOutboxMutations()).single;

    test('a drain sending the save when the step fails, then committing: the '
        'step does not send or cancel it, and succeeds', () async {
      write = _Net.offline;
      final (:container, :events, :notifier) = await startWithPocket();
      await drainClaimsTheSave(container, notifier);
      drainer.inFlight = () async {
        // The drain's call is answered after the step would have failed.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final row = await ownRow();
        expect(row.status, localMutationStatusSyncing);
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
        );
      };
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      await notifier.saveChanges(allowQueue: false);

      expect(writes, isEmpty); // Only the drain sent it.
      expect(drainer.drains, 1);
      expect(events, isEmpty);
      expect((await ownRow()).status, localMutationStatusSynced);
    });

    test('a drain that rejects the save: the outbox reports it; the step '
        'neither reports it again nor says offline', () async {
      write = _Net.offline;
      final (:container, :events, :notifier) = await startWithPocket();
      await drainClaimsTheSave(container, notifier);
      drainer.inFlight = () async {
        final row = await ownRow();
        await database.markMutationCancelledIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: 'Rejected',
        );
      };
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      final error = await fails(() => notifier.saveChanges(allowQueue: false));

      expect(error, isNot(isA<PocketsOfflineUnavailable>()));
      expect(isReportedPocketsFailure(error), isTrue);
      expect(writes, isEmpty);
      expect(events, isEmpty); // The real drain reports it.
    });

    test('a drain still sending after the wait: left to it, not cancelled, '
        'not offline', () async {
      write = _Net.offline;
      final (:container, :events, :notifier) = await startWithPocket();
      await drainClaimsTheSave(container, notifier);
      final drainStalls = Completer<void>();
      addTearDown(() {
        if (!drainStalls.isCompleted) drainStalls.complete();
      });
      drainer.inFlight = () => drainStalls.future;
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      final error = await fails(() => notifier.saveChanges(allowQueue: false));

      expect(error, isA<PocketsChangeStillSyncing>());
      expect(writes, isEmpty);
      expect(events, isEmpty);
      expect((await ownRow()).status, localMutationStatusSyncing);
      expect(
        container.read(pocketsProvider(single)).saved.single.budgetAmountCents,
        60000,
      );
    });

    test('a drain that gives the save back for a retry: the step claims and '
        'sends it itself', () async {
      final (:container, :events, :notifier) = await startWithPocket();
      await drainClaimsTheSave(container, notifier);
      drainer.inFlight = () async {
        final row = await ownRow();
        await database.markMutationFailedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: 'Offline',
          retryAfter: DateTime.now().add(const Duration(seconds: 30)),
        );
      };
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      await notifier.saveChanges(allowQueue: false);

      expect(writes, hasLength(1));
      expect(events, isEmpty);
      expect((await ownRow()).status, localMutationStatusSynced);
    });

    test('while the step sends its save, the drain cannot claim it; a crash '
        'then leaves it for the outbox after its lease', () async {
      final (:container, :events, :notifier) = await startWithPocket();
      bool? drainClaimed;
      String? afterLease;
      onWrite = () async {
        final row = await ownRow();
        expect(row.status, localMutationStatusSyncing);
        drainClaimed = await database.markMutationSyncingIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
        );
        expect(await database.nextRetryableMutation(DateTime.now()), isNull);
        // Had the app been killed here, the outbox would requeue it later.
        afterLease = (await database.nextRetryableMutation(
          DateTime.now().add(
            localMutationSyncLease + const Duration(minutes: 1),
          ),
        ))?.clientMutationId;
      };
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      await notifier.saveChanges(allowQueue: false);

      expect(drainClaimed, isFalse);
      expect(afterLease, (await ownRow()).clientMutationId);
      expect(events, isEmpty);
    });

    test('no connection while the outbox drain applied the save: the step '
        'succeeded', () async {
      write = _Net.offline;
      final (:container, :events, :notifier) = await startWithPocket();
      onWrite = () async {
        final row = (await database.getOutboxMutations()).single;
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
        );
      };
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      await notifier.saveChanges(allowQueue: false);

      expect(events, isEmpty);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    });

    test('a save that cannot reach the server is cancelled and restored, '
        'unreported', () async {
      write = _Net.offline;
      final (:container, :events, :notifier) = await startWithPocket();
      notifier.applySuggestedPocketAmounts({'pocket': 60000});

      final error = await fails(() => notifier.saveChanges(allowQueue: false));

      expect(error, isA<PocketsOfflineUnavailable>());
      expect(events, isEmpty);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      final state = container.read(pocketsProvider(single));
      expect(state.saved.single.budgetAmountCents, 50000);
      expect(state.error, isNull);
    });

    group('an earlier change that has not synced', () {
      // An earlier save queued offline, as usual; [status] is where it
      // stands now. Returns its row.
      Future<LocalMutationOutboxData> earlierChange(
        PocketsNotifier notifier, {
        String status = localMutationStatusQueued,
      }) async {
        write = _Net.offline;
        notifier.applySuggestedPocketAmounts({'pocket': 55000});
        await notifier.saveChanges();
        var row = (await database.getOutboxMutations()).single;
        expect(row.status, localMutationStatusQueued);
        if (status == localMutationStatusNeedsReview) {
          await database.markMutationNeedsReviewIfPayloadMatches(
            clientMutationId: row.clientMutationId,
            expectedPayloadJson: row.payloadJson,
            error: const PocketMonthRevisionConflict(
              expectedRevision: 0,
              currentRevision: 1,
            ),
          );
          row = (await database.getOutboxMutations()).single;
          expect(row.status, localMutationStatusNeedsReview);
        }
        write = _Net.ok;
        drainer.drains = 0;
        return row;
      }

      Future<void> expectUntouched(LocalMutationOutboxData earlier) async {
        final row = (await database.getOutboxMutations()).single;
        expect(row.status, earlier.status);
        expect(row.payloadJson, earlier.payloadJson);
      }

      test('queued and online: the step does not start, is not called '
          'offline, and the outbox is asked to sync now', () async {
        final (:container, :events, :notifier) = await startWithPocket();
        final earlier = await earlierChange(notifier);

        notifier.applySuggestedPocketAmounts({'pocket': 60000});
        final error = await fails(
          () => notifier.saveChanges(allowQueue: false),
        );

        expect(error, isA<PocketsEarlierChangeWaiting>());
        expect((error as PocketsEarlierChangeWaiting).needsReview, isFalse);
        expect(events, isEmpty);
        expect(drainer.drains, 1);
        await expectUntouched(earlier);
        expect(writes, hasLength(1));
      });

      test('queued and offline: no sync is requested', () async {
        online = false;
        final (:container, :events, :notifier) = await startWithPocket();
        final earlier = await earlierChange(notifier);

        notifier.applySuggestedPocketAmounts({'pocket': 60000});
        final error = await fails(
          () => notifier.saveChanges(allowQueue: false),
        );

        expect(error, isA<PocketsEarlierChangeWaiting>());
        expect(drainer.drains, 0);
        await expectUntouched(earlier);
      });

      test('held for review: never cancelled or replaced; the user is sent '
          'to the review', () async {
        final (:container, :events, :notifier) = await startWithPocket();
        final earlier = await earlierChange(
          notifier,
          status: localMutationStatusNeedsReview,
        );

        notifier.applySuggestedPocketAmounts({'pocket': 60000});
        final error = await fails(
          () => notifier.saveChanges(allowQueue: false),
        );

        expect(error, isA<PocketsEarlierChangeWaiting>());
        expect((error as PocketsEarlierChangeWaiting).needsReview, isTrue);
        expect(events, isEmpty);
        expect(drainer.drains, 0);
        await expectUntouched(earlier);
        expect(writes, hasLength(1));
      });

      for (final status in [
        localMutationStatusQueued,
        localMutationStatusNeedsReview,
      ]) {
        test('$status: the queue itself refuses to replace it, in the same '
            'transaction as the write', () async {
          final (:container, :events, :notifier) = await startWithPocket();
          final earlier = await earlierChange(notifier, status: status);

          notifier.applySuggestedPocketAmounts({'pocket': 60000});
          final error = await fails(
            () => notifier.queueCurrentPocketsSnapshotForSync(
              onlyIfNoWaitingChange: true,
            ),
          );

          expect(error, isA<PocketsEarlierChangeWaiting>());
          await expectUntouched(earlier);
        });
      }

      for (final step in ['copy', 'template plan']) {
        test('an online-only $step does not start either', () async {
          final (:container, :events) = await start(single);
          final notifier = container.read(pocketsProvider(single).notifier);
          await notifier.queueCurrentPocketsSnapshotForSync();
          final earlier = (await database.getOutboxMutations()).single;

          final error = await fails(
            () => step == 'copy'
                ? notifier.copyPocketsFromMonth(
                    DateTime(2026, 9),
                    allowQueue: false,
                  )
                : notifier.createBudgetFromTemplate(
                    totalBudget: 500,
                    pockets: [
                      PocketTemplate(name: 'Food', weight: 1, iconName: 'food'),
                    ],
                    budgetAmountsCents: const [50000],
                    allowQueue: false,
                  ),
          );

          expect(error, isA<PocketsEarlierChangeWaiting>());
          expect(events, isEmpty);
          expect(writes, isEmpty);
          await expectUntouched(earlier);
          expect(container.read(pocketsProvider(single)).saved, isEmpty);
        });
      }
    });

    test('a template plan keeps the amounts typed in its sheet', () async {
      final (:container, events: _) = await start(single);

      // The sheet sends each typed amount as its share of their sum.
      await container
          .read(pocketsProvider(single).notifier)
          .createBudgetFromTemplate(
            totalBudget: 850.11,
            pockets: [
              PocketTemplate(
                name: 'Food',
                weight: 450.07 / 850.11,
                iconName: 'food',
              ),
              PocketTemplate(
                name: 'Coffee',
                weight: 400.04 / 850.11,
                iconName: 'coffee',
              ),
            ],
          );

      expect(sentPlans.single['totalBudgetCents'], 85011);
      expect(
        (sentPlans.single['pockets'] as List).map(
          (pocket) => (pocket as Map)['budgetAmountCents'],
        ),
        [45007, 40004],
      );
    });

    test('a template plan that cannot reach the server is cancelled, '
        'unreported', () async {
      write = _Net.offline;
      final (:container, :events) = await start(single);

      final error = await fails(
        () => container
            .read(pocketsProvider(single).notifier)
            .createBudgetFromTemplate(
              totalBudget: 500,
              pockets: [
                PocketTemplate(name: 'Food', weight: 1, iconName: 'food'),
              ],
              budgetAmountsCents: const [50000],
              allowQueue: false,
            ),
      );

      expect(error, isA<PocketsOfflineUnavailable>());
      expect(events, isEmpty);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(container.read(pocketsProvider(single)).saved, isEmpty);
    });
  });

  group('online-only steps when the server answered', () {
    for (final (name, answer) in [
      ('a missing revision function', _Net.revisionUnavailable),
      ('an incomplete acknowledgement', _Net.incompleteAcknowledgement),
    ]) {
      test('$name: held for review, kept on screen, not offline; a retry '
          'is pointed to the review', () async {
        write = answer;
        final (:container, :events) = await start(single);
        final notifier = container.read(pocketsProvider(single).notifier);

        final error = await copyFails(container, single, allowQueue: false);

        expect(error, isA<PocketsChangeNeedsReview>());
        // The copy is what is held, not a plan's amounts.
        expect((error as PocketsChangeNeedsReview).isCopy, isTrue);
        expect(events, isEmpty);
        final row = (await database.getOutboxMutations()).single;
        expect(row.status, localMutationStatusNeedsReview);
        final state = container.read(pocketsProvider(single));
        expect(state.saved.map((pocket) => pocket.name), ['Groceries']);
        expect(state.reviewMutations, isNotEmpty);

        final retry = await fails(
          () => notifier.copyPocketsFromMonth(
            DateTime(2026, 9),
            allowQueue: false,
          ),
        );
        expect(retry, isA<StateError>()); // The month now shows the plan.
        // Changing the held plan online-only is refused for the review.
        notifier.applySuggestedPocketAmounts({
          container.read(pocketsProvider(single)).saved.single.id: 60000,
        });
        final save = await fails(() => notifier.saveChanges(allowQueue: false));
        expect(save, isA<PocketsEarlierChangeWaiting>());
        expect((save as PocketsEarlierChangeWaiting).needsReview, isTrue);
        expect(events, isEmpty);
      });
    }

    test(
      'a missing revision function on a template plan: held for review',
      () async {
        write = _Net.revisionUnavailable;
        final (:container, :events) = await start(single);

        final error = await fails(
          () => container
              .read(pocketsProvider(single).notifier)
              .createBudgetFromTemplate(
                totalBudget: 500,
                pockets: [
                  PocketTemplate(name: 'Food', weight: 1, iconName: 'food'),
                ],
                budgetAmountsCents: const [50000],
                allowQueue: false,
              ),
        );

        expect(error, isA<PocketsChangeNeedsReview>());
        expect((error as PocketsChangeNeedsReview).isCopy, isFalse);
        expect(events, isEmpty);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusNeedsReview,
        );
      },
    );

    test('an incomplete acknowledgement on a save: held for review; trying '
        'again is refused for the review', () async {
      write = _Net.incompleteAcknowledgement;
      final (:container, :events) = await start(single);
      final notifier = container.read(pocketsProvider(single).notifier);
      await notifier.queueCurrentPocketsSnapshotForSync();
      // Synced earlier change, so the save may start.
      final first = (await database.getOutboxMutations()).single;
      await database.markMutationSyncedIfPayloadMatches(
        clientMutationId: first.clientMutationId,
        expectedPayloadJson: first.payloadJson,
      );
      final pocketsWithOne = (await fails(
        () => notifier.createBudgetFromTemplate(
          totalBudget: 500,
          pockets: [PocketTemplate(name: 'Food', weight: 1, iconName: 'food')],
          budgetAmountsCents: const [50000],
          allowQueue: false,
        ),
      ));
      expect(pocketsWithOne, isA<PocketsChangeNeedsReview>());
      expect((pocketsWithOne as PocketsChangeNeedsReview).isCopy, isFalse);

      final retry = await fails(
        () => notifier.createBudgetFromTemplate(
          totalBudget: 500,
          pockets: [PocketTemplate(name: 'Food', weight: 1, iconName: 'food')],
          budgetAmountsCents: const [50000],
          allowQueue: false,
        ),
      );
      expect(retry, isA<PocketsEarlierChangeWaiting>());
      expect((retry as PocketsEarlierChangeWaiting).needsReview, isTrue);
      expect(events, isEmpty);
    });

    test('a server error (it answered): reported once as a failure, its own '
        'row cancelled, not offline', () async {
      write = _Net.serverError;
      final (:container, :events) = await start(single);

      final error = await copyFails(container, single, allowQueue: false);

      expect(error, isNot(isA<PocketsOfflineUnavailable>()));
      expect(isReportedPocketsFailure(error), isTrue);
      expect(events, hasLength(1));
      expect(events.single.message, isNot(_copyOffline));
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      expect(container.read(pocketsProvider(single)).saved, isEmpty);
    });

    test('deferred to the account that made it: left queued, not cancelled, '
        'not offline', () async {
      write = _Net.offline;
      final (:container, :events) = await start(single);
      // The session changes while the write is on its way.
      onWrite = () async => (container.read(authProvider.notifier) as _SignedIn)
          .switchTo('someone-else');

      final error = await copyFails(container, single, allowQueue: false);

      expect(error, isA<PocketMonthWriteDeferred>());
      expect(events, isEmpty);
      final row = (await database.getOutboxMutations()).single;
      expect(row.status, isNot(localMutationStatusCancelled));
      expect(row.status, isNot(localMutationStatusSynced));
    });

    test('a statement timeout is a server answer: its own row cancelled, '
        'reported once, not offline', () async {
      write = _Net.statementTimeout;
      final (:container, :events) = await start(single);

      final error = await copyFails(container, single, allowQueue: false);

      expect(error, isNot(isA<PocketsOfflineUnavailable>()));
      expect(isReportedPocketsFailure(error), isTrue);
      expect(events, hasLength(1));
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
    });

    // The outbox drain sends the step's own row and the server applies it,
    // while the step's own request fails.
    Future<void> drainApplies() async {
      final row = (await database.getOutboxMutations()).single;
      saved.add('EUR');
      await database.markMutationSyncedIfPayloadMatches(
        clientMutationId: row.clientMutationId,
        expectedPayloadJson: row.payloadJson,
      );
    }

    for (final (path, failure) in [
      ('no connection', _Net.offline),
      ('a server error', _Net.serverError),
      ('an incomplete acknowledgement', _Net.incompleteAcknowledgement),
    ]) {
      test('$path while the drain applied the copy: the step succeeded and '
          'returns the copies by source Pocket', () async {
        write = failure;
        onWrite = drainApplies;
        final (:container, :events) = await start(single);

        final copied = await container
            .read(pocketsProvider(single).notifier)
            .copyPocketsFromMonth(DateTime(2026, 9), allowQueue: false);

        expect(copied, {'source-pocket-EUR': 'copied-EUR'});
        expect(events, isEmpty);
        expect(container.read(pocketsProvider(single)).saved.map((p) => p.id), [
          'copied-EUR',
        ]);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
      });

      test('$path while the drain applied a template plan: the step '
          'succeeded', () async {
        write = failure;
        onWrite = drainApplies;
        final (:container, :events) = await start(single);

        await container
            .read(pocketsProvider(single).notifier)
            .createBudgetFromTemplate(
              totalBudget: 500,
              pockets: [
                PocketTemplate(name: 'Food', weight: 1, iconName: 'food'),
              ],
              budgetAmountsCents: const [50000],
              allowQueue: false,
            );

        expect(events, isEmpty);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
      });
    }

    test('the drain applied a copy whose Pockets cannot all be matched: '
        'asks to apply again, reports nothing', () async {
      sourceWithoutLineage = true;
      write = _Net.offline;
      onWrite = drainApplies;
      final (:container, :events) = await start(single);

      final error = await copyFails(container, single, allowQueue: false);

      expect(error, isA<PocketsCopiedApplyAgain>());
      final applyAgain = error as PocketsCopiedApplyAgain;
      expect(applyAgain.copiedPocketIds, isEmpty);
      expect(applyAgain.sourceRolloverGroupIds, {'source-pocket-EUR': null});
      expect(events, isEmpty);
      // The screen shows the applied copy, not the month before it.
      expect(container.read(pocketsProvider(single)).saved.map((p) => p.id), [
        'copied-EUR',
      ]);
    });

    test('a newer change replaced the step meanwhile: the screen stays the '
        'newer change\'s, nothing reported', () async {
      write = _Net.offline;
      final (:container, :events) = await start(single);
      final notifier = container.read(pocketsProvider(single).notifier);
      onWrite = () async {
        onWrite = null;
        await notifier.queueCurrentPocketsSnapshotForSync();
      };

      final error = await copyFails(container, single, allowQueue: false);

      expect(error, isA<PocketsChangeSuperseded>());
      expect(events, isEmpty);
      expect(container.read(pocketsProvider(single)).saved, hasLength(1));
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusQueued,
      );
    });

    /// The outbox drain claims the step's own change just before the step's
    /// own claim, [times] times.
    void drainGrabsBeforeTheStep(PocketsNotifier notifier, {int times = 1}) {
      var grabs = 0;
      notifier.debugBeforeOwnChangeClaim = () async {
        if (grabs++ >= times) return;
        final row = (await database.getOutboxMutations()).single;
        expect(
          await database.markMutationSyncingIfPayloadMatches(
            clientMutationId: row.clientMutationId,
            expectedPayloadJson: row.payloadJson,
          ),
          isTrue,
        );
      };
    }

    test('a drain grabbing the copy just before the step, then committing: '
        'the step waits, does not send, and returns the copies', () async {
      final (:container, :events) = await start(single);
      final notifier = container.read(pocketsProvider(single).notifier);
      drainGrabsBeforeTheStep(notifier);
      drainer.inFlight = () async {
        final row = (await database.getOutboxMutations()).single;
        saved.add('EUR');
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
        );
      };

      final copied = await notifier.copyPocketsFromMonth(
        DateTime(2026, 9),
        allowQueue: false,
      );

      expect(copied, {'source-pocket-EUR': 'copied-EUR'});
      expect(writes, isEmpty);
      expect(drainer.drains, 1);
      expect(events, isEmpty);
    });

    test('a drain grabbing a template plan just before the step, then giving '
        'it back: the step waits, claims and sends it', () async {
      final (:container, :events) = await start(single);
      final notifier = container.read(pocketsProvider(single).notifier);
      drainGrabsBeforeTheStep(notifier);
      drainer.inFlight = () async {
        final row = (await database.getOutboxMutations()).single;
        await database.markMutationFailedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: 'Offline',
          retryAfter: DateTime.now().add(const Duration(seconds: 30)),
        );
      };

      await notifier.createBudgetFromTemplate(
        totalBudget: 500,
        pockets: [PocketTemplate(name: 'Food', weight: 1, iconName: 'food')],
        budgetAmountsCents: const [50000],
        allowQueue: false,
      );

      expect(writes, ['EUR']);
      expect(drainer.drains, 1);
      expect(events, isEmpty);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    });

    test('a drain that keeps grabbing the change: still syncing, never '
        'superseded, cancelled or sent by the step', () async {
      final (:container, :events) = await start(single);
      final notifier = container.read(pocketsProvider(single).notifier);
      drainGrabsBeforeTheStep(notifier, times: 99);
      drainer.inFlight = () async {
        final row = (await database.getOutboxMutations()).single;
        await database.markMutationFailedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: 'Offline',
          retryAfter: DateTime.now().add(const Duration(seconds: 30)),
        );
      };

      final error = await copyFails(container, single, allowQueue: false);

      expect(error, isA<PocketsChangeStillSyncing>());
      expect(writes, isEmpty);
      expect(events, isEmpty);
      expect(
        (await database.getOutboxMutations()).single.status,
        isNot(localMutationStatusCancelled),
      );
    });

    test('a follow-up failing after the server saved the change is never a '
        'failure: synced, nothing reported, the copy returned', () async {
      final (:container, :events) = await start(single);
      // While it is sent, a malformed newer change replaces it, so the
      // follow-up that retargets that change fails.
      onWrite = () async {
        onWrite = null;
        final row = (await database.getOutboxMutations()).single;
        final payload = Map<String, dynamic>.from(
          jsonDecode(row.payloadJson) as Map,
        );
        expect(
          await database.replacePendingMutationPayloadIfMatches(
            clientMutationId: row.clientMutationId,
            expectedPayloadJson: row.payloadJson,
            payload: {
              ...payload,
              'mutationRevision': 'newer',
              'pockets': 'malformed',
            },
          ),
          isTrue,
        );
      };

      final copied = await container
          .read(pocketsProvider(single).notifier)
          .copyPocketsFromMonth(DateTime(2026, 9));

      expect(copied, {'source-pocket-EUR': 'copied-EUR'});
      expect(events, isEmpty);
      expect(writes, ['EUR']);
    });

    test('a held copy tells when its review is resolved', () async {
      write = _Net.revisionUnavailable;
      final (:container, :events) = await start(single);
      final notifier = container.read(pocketsProvider(single).notifier);

      final held =
          await copyFails(container, single, allowQueue: false)
              as PocketsChangeNeedsReview;

      expect(held.sourceRolloverGroupIds, {'source-pocket-EUR': 'group-EUR'});
      expect(await notifier.isPocketsChangeHeldForReview(held), isTrue);
      final row = (await database.getOutboxMutations()).single;
      // Discarded in the review, as the Pockets page's review does.
      await database.discardMutationReviewIfPayloadMatches(
        clientMutationId: row.clientMutationId,
        expectedPayloadJson: row.payloadJson,
      );
      expect(await notifier.isPocketsChangeHeldForReview(held), isFalse);
    });

    test('a gateway timeout after the server saved: reported once, and the '
        'screen shows what the server has', () async {
      write = _Net.gatewayTimeoutAfterSave;
      final (:container, :events) = await start(single);

      final error = await copyFails(container, single, allowQueue: false);

      expect(isReportedPocketsFailure(error), isTrue);
      expect(events, hasLength(1));
      expect(events.single.message, isNot(_copyOffline));
      expect(container.read(pocketsProvider(single)).saved.map((p) => p.id), [
        'copied-EUR',
      ]);
    });

    test(
      'a refused step does not undo a newer change made meanwhile',
      () async {
        final (:container, :events) = await start(single);
        final notifier = container.read(pocketsProvider(single).notifier);
        // An earlier change appears after the step's first check...
        var queuedEarlier = false;
        onSourceRead = () async {
          if (queuedEarlier) return;
          queuedEarlier = true;
          await notifier.queueCurrentPocketsSnapshotForSync();
        };
        // ...and a newer change is made while the step is being refused.
        var changedMeanwhile = false;
        final removeListener = notifier.addListener((state) {
          if (changedMeanwhile || state.saved.isEmpty) return;
          changedMeanwhile = true;
          scheduleMicrotask(
            () => unawaited(notifier.queueCurrentPocketsSnapshotForSync()),
          );
        }, fireImmediately: false);
        addTearDown(removeListener);

        final error = await copyFails(container, single, allowQueue: false);
        await Future<void>.delayed(Duration.zero);

        expect(error, isA<PocketsEarlierChangeWaiting>());
        expect(changedMeanwhile, isTrue);
        // The newer change queued what is on screen; the screen keeps it.
        final row = (await database.getOutboxMutations()).single;
        final queuedPockets =
            ((jsonDecode(row.payloadJson) as Map)['pockets'] as List).length;
        expect(queuedPockets, 1);
        expect(container.read(pocketsProvider(single)).saved, hasLength(1));
      },
    );
  });

  group('multiple currencies: what the server answered', () {
    final multi = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      selectedCurrencies: const ['EUR', 'USD'],
      periodMonth: DateTime(2026, 10),
    );

    test('a missing revision function holds every currency for review, never '
        'cancelled, not offline', () async {
      write = _Net.revisionUnavailable;
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi, allowQueue: false);

      expect(error, isA<PocketsChangeNeedsReview>());
      expect((error as PocketsChangeNeedsReview).isCopy, isTrue);
      expect(events, isEmpty);
      expect(
        [for (final row in await database.getOutboxMutations()) row.status],
        [localMutationStatusNeedsReview, localMutationStatusNeedsReview],
      );
    });

    test(
      'the first answer lost after the server saved: nothing else is '
      'sent, the screen shows what the server has, one offline failure',
      () async {
        write = _Net.savedButLost;
        final (:container, :events) = await start(multi);

        final error = await copyFails(container, multi);

        expect(error, isA<PocketsOfflineUnavailable>());
        expect(writes, ['EUR']);
        expect(events.single.message, _copyOffline);
        expect(
          (await database.getOutboxMutations()).map((row) => row.status),
          everyElement(localMutationStatusCancelled),
        );
        // Trying again maps it by lineage (tested below), never copies twice.
        expect(
          container
              .read(pocketsProvider(multi))
              .saved
              .map((pocket) => pocket.id),
          ['copied-EUR'],
        );
      },
    );

    test('the last answer lost after the server saved everything: the screen '
        'shows both, nothing reported', () async {
      lostAnswerFor = {'USD'};
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi);

      expect(error, isA<PocketsChangeQueued>());
      expect(events, isEmpty);
      expect(
        container
            .read(pocketsProvider(multi))
            .saved
            .map((pocket) => pocket.id)
            .toSet(),
        {'copied-EUR', 'copied-USD'},
      );
    });

    test('a statement timeout is a server answer: none copied, reported as a '
        'failure, not as offline', () async {
      write = _Net.statementTimeout;
      final (:container, :events) = await start(multi);

      final error = await copyFails(container, multi, allowQueue: false);

      expect(error, isNot(isA<PocketsOfflineUnavailable>()));
      expect(events, hasLength(1));
      expect(events.single.message, isNot(_copyOffline));
      expect(
        (await database.getOutboxMutations()).map((row) => row.status),
        everyElement(localMutationStatusCancelled),
      );
    });

    test('trying again after a lost answer does not copy that currency '
        'twice', () async {
      write = _Net.savedButLost;
      offlineAfterLostWrite = true;
      final (:container, :events) = await start(multi);
      await copyFails(container, multi, allowQueue: false);
      expect(writes, ['EUR']);

      source = _Net.ok;
      write = _Net.ok;
      final copied = await container
          .read(pocketsProvider(multi).notifier)
          .copyPocketsFromMonth(DateTime(2026, 9), allowQueue: false);

      expect(writes, ['EUR', 'USD']);
      expect(copied, {
        'source-pocket-EUR': 'copied-EUR',
        'source-pocket-USD': 'copied-USD',
      });
    });
  });

  test('a category assignment that never reached the queue is rolled back, not '
      'kept as pending', () async {
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        // The device queue cannot be written: nothing will ever sync it.
        localDatabaseProvider.overrideWith(
          (ref) async => throw TimeoutException('database unavailable'),
        ),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        mobileOutboxDrainerProvider.overrideWithValue(drainer),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(online)),
        pocketsProvider(single).overrideWith((ref) => _OnePocket(ref, single)),
      ],
    );
    addTearDown(container.dispose);

    final accepted = container
        .read(pocketsProvider(single).notifier)
        .assignCategoryToPocket('pocket', 'groceries');
    expect(accepted, isTrue);
    for (var turn = 0; turn < 10; turn++) {
      await Future<void>.delayed(Duration.zero);
    }

    final state = container.read(pocketsProvider(single));
    expect(state.envelopeCategories['pocket'] ?? const [], isEmpty);
    expect(state.error, isNotNull);
    expect(writes, isEmpty);
  });
}
