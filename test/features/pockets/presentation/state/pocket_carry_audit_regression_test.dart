import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_cache_store.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/pages/pocket_details_page.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/signed_in_session.dart';

class _AuditAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'audit-actor', email: 'actor@example.test');
}

class _AuditAnalytics extends AnalyticsNotifier {
  _AuditAnalytics(super.ref);
  @override
  void refresh(String userId) {}
}

class _AuditWallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => [];
}

class _AuditPockets extends PocketsNotifier {
  _AuditPockets(super.ref, super.params,
      {int siblingBase = 40000, bool canWrite = true}) {
    final rows = [
      PocketEnvelope(
        id: 'target',
        name: 'Free-to-spend money',
        budgetAmountCents: 45000,
        currency: 'USD',
        spent: 70,
        lastUpdated: DateTime(2026, 12),
        rolloverEnabled: true,
        automaticIncomingCents: 55000,
        rolloverFromPreviousCents: 55000,
        openingRolloverCents: 5000,
        hasCarryOverrideFields: true,
      ),
      PocketEnvelope(
        id: 'sibling',
        name: 'Sibling',
        budgetAmountCents: siblingBase,
        currency: 'USD',
        spent: 0,
        lastUpdated: DateTime(2026, 12),
        hasCarryOverrideFields: true,
      ),
    ];
    state = state.copyWith(
        isLoading: false,
        currency: 'USD',
        periodMonth: params.periodMonth,
        totalBudget: (45000 + siblingBase) / 100,
        savedTotalBudget: (45000 + siblingBase) / 100,
        budgetId: 'budget',
        serverRevision: canWrite ? 1 : null,
        saved: rows,
        editing: rows,
        envelopeCategories: {
          'target': ['groceries'],
          'sibling': ['coffee']
        },
        savedEnvelopeCategories: {
          'target': ['groceries'],
          'sibling': ['coffee']
        });
  }
  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}
}

class _Write {
  _Write(this.request);
  final http.Request request;
  final response = Completer<http.Response>();
  Map<String, dynamic> get body =>
      jsonDecode(request.body) as Map<String, dynamic>;

  void confirm() {
    response.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'budgetId': 'budget',
          'revision': 2,
          'carryOverridesOnly': true,
          'canonicalPocketIds': <String, String>{},
        }),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      ),
    );
  }

  void reject({
    int status = 400,
    String code = '22023',
    String message =
        'This carry-over edit belongs to a previous financial cycle',
  }) {
    response.complete(
      http.Response(
        jsonEncode({'code': code, 'message': message}),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      ),
    );
  }
}

void main() {
  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: financialCycleStartForDate(
        effectiveNow(preferredTimezone: 'UTC'),
        startDay: 15),
    financialMonthStartDay: 15,
    currency: 'USD',
    includeUpcomingRecurring: false,
  );
  late List<_Write> writes;
  late Directory directory;
  late MonekoDatabase database;
  late ProviderContainer container;
  String getDate() => scope.periodMonth!.toIso8601String().substring(0, 10);

  ProviderContainer buildContainer({
    int siblingBase = 40000,
    String timezone = 'UTC',
    List<Override> extra = const [],
  }) =>
      ProviderContainer(
        overrides: [
          authProvider.overrideWith(_AuditAuth.new),
          appPreferredTimezoneProvider.overrideWithValue(timezone),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider
              .overrideWith((ref) => const Stream.empty()),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          analyticsProvider.overrideWith(_AuditAnalytics.new),
          pocketsProvider(scope).overrideWith(
            (ref) => _AuditPockets(ref, scope, siblingBase: siblingBase),
          ),
          ...extra,
        ],
      );
  PocketsNotifier notifier() => container.read(pocketsProvider(scope).notifier);
  PocketEnvelope current() =>
      container.read(pocketsProvider(scope)).saved.first;
  Future<_Write> waitWrite(int i) async {
    while (writes.length <= i) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    return writes[i];
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'test-key',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/save_pockets_month_v1')) {
            final write = _Write(request);
            writes.add(write);
            return write.response.future;
          }
          return http.Response('[]', 200,
              headers: {'content-type': 'application/json'}, request: request);
        }));
  });
  setUp(() async {
    writes = [];
    directory = await Directory.systemTemp.createTemp('carry-audit-sqlite-');
    database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${directory.path}/local.sqlite'));
    container = buildContainer();
  });
  tearDown(() async {
    container.dispose();
    database.close();
    await directory.delete(recursive: true);
  });

  test(
      'offline carry survives reopening SQLite, replays its exact financial anchor, and rolls back on cycle rejection',
      () async {
    await signInForTest('audit-actor');
    final save =
        notifier().saveCurrentCarryOverride(pocketId: 'target', cents: 10000);
    final request = await waitWrite(0);
    expect(current().effectiveCarryCents, 10000);
    expect(current().availableBudgetCents, 55000);
    expect(current().remainingCents, 48000);
    request.response
        .completeError(const SocketException('Network is unreachable'));
    await save;
    final queued = (await database.getOutboxMutations()).single;
    expect(queued.status, localMutationStatusQueued);
    database.close();
    database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${directory.path}/local.sqlite'));
    final reopened = (await database.getOutboxMutations()).single;
    expect(reopened.payloadJson, queued.payloadJson);
    final wire = jsonDecode(reopened.payloadJson) as Map;
    expect(wire['periodMonth'], '${getDate().substring(0, 7)}-01');
    expect((wire['pockets'] as List).first['carryOverrideCents'], 10000);
    final key = pocketsPersistedCacheKey(
        userId: 'audit-actor',
        scope: 'personal',
        householdId: null,
        periodMonth: getDate(),
        currency: 'USD',
        financialMonthStartDay: 15,
        includeUpcomingRecurring: false,
        allowCurrencyFallback: false);
    final cache =
        await database.getJsonCache(namespace: 'pockets_month', cacheKey: key);
    expect(
        PocketsState.fromCacheJson(
                Map<String, dynamic>.from(cache!.payload['state'] as Map))
            .saved
            .first
            .effectiveCarryCents,
        10000);
    container.dispose();
    container = buildContainer();
    final drained = container.read(mobileOutboxDrainerProvider).drain();
    final replay = await waitWrite(1);
    expect(replay.body, request.body);
    replay.reject();
    await drained;
    expect((await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled);
    final restored =
        await database.getJsonCache(namespace: 'pockets_month', cacheKey: key);
    expect(
        PocketsState.fromCacheJson(
                Map<String, dynamic>.from(restored!.payload['state'] as Map))
            .saved
            .first
            .effectiveCarryCents,
        60000);
    expect(container.read(appMutationErrorProvider)?.feature, 'pockets');
  }, timeout: const Timeout(Duration(seconds: 15)));

  test('a structured HTTP 503 keeps the carry queued', () async {
    final save =
        notifier().saveCurrentCarryOverride(pocketId: 'target', cents: 10000);
    final request = await waitWrite(0);
    request.reject(
        status: 503, code: 'PGRST000', message: 'Connection unavailable');
    await save;
    final row = (await database.getOutboxMutations()).single;
    expect(row.status, localMutationStatusQueued);
    expect(current().effectiveCarryCents, 10000);
    expect(container.read(pocketsProvider(scope)).pendingCarryPocketIds,
        {'target'});
  });

  test('a terminal cycle rejection restores the confirmed carry', () async {
    final save =
        notifier().saveCurrentCarryOverride(pocketId: 'target', cents: 10000);
    final failed = expectLater(save, throwsA(anything));
    final request = await waitWrite(0);
    request.reject();
    await failed;
    expect(current().effectiveCarryCents, 60000);
    expect((await database.getOutboxMutations()).single.status,
        localMutationStatusCancelled);
  });

  test('two terminal rejections restore the last confirmed carry', () async {
    final first =
        notifier().saveCurrentCarryOverride(pocketId: 'target', cents: 10000);
    final firstFailed = expectLater(first, throwsA(anything));
    final request1 = await waitWrite(0);
    final second =
        notifier().saveCurrentCarryOverride(pocketId: 'target', cents: 20000);
    final secondFailed = expectLater(second, throwsA(anything));
    final request2 = await waitWrite(1);
    request2.reject();
    await secondFailed;
    request1.reject();
    await firstFailed;
    final durable = (await database.getOutboxMutations()).single;
    expect(durable.status, localMutationStatusCancelled);
    final rollback = PocketsState.fromCacheJson(Map<String, dynamic>.from(
        (jsonDecode(durable.payloadJson) as Map)['rollbackState'] as Map));
    expect(rollback.saved.first.effectiveCarryCents, 60000);
    expect(current().effectiveCarryCents, 60000);
  });

  test('a disposed carry editor save reports failure without queuing',
      () async {
    final captured = notifier();
    container.invalidate(pocketsProvider(scope));
    await container.pump();
    expect(captured.mounted, isFalse);
    await expectLater(
      captured.saveCurrentCarryOverride(pocketId: 'target', cents: 10000),
      throwsStateError,
    );
    expect(writes, isEmpty);
    expect(await database.getOutboxMutations(), isEmpty);
  });

  test(
    'carry-only edit sends only the target and preserves sibling cents',
    () async {
      container.dispose();
      container = buildContainer(siblingBase: 40007);
      final pushed = notifier().saveCurrentCarryOverride(
        pocketId: 'target',
        cents: 10000,
      );
      final failed = expectLater(pushed, throwsA(anything));
      final request = await waitWrite(0);
      final snapshot = request.body['p_snapshot'] as Map;
      expect(snapshot['carryOverridesOnly'], isTrue);
      expect(snapshot['pockets'], [
        {'id': 'target', 'carryOverrideCents': 10000},
      ]);
      expect(
        container.read(pocketsProvider(scope)).saved.last.budgetAmountCents,
        40007,
      );
      request.reject();
      await failed;
    },
  );
  test(
    'carry saves use the profile financial cutoff and original cycle date',
    () async {
      final beforeCutoff = scope.copyWith(
        periodMonth: DateTime(2026, 11, 4),
        financialMonthStartDay: 4,
      );
      final afterCutoff = beforeCutoff.copyWith(
        periodMonth: DateTime(2026, 12, 4),
      );
      var instant = DateTime.utc(2026, 12, 3, 9, 59);
      container.dispose();
      container = buildContainer(
        timezone: 'Pacific/Kiritimati',
        extra: [
          pocketWallClockProvider.overrideWith((ref) {
            final zone = ref.watch(appPreferredTimezoneProvider);
            return () => profileFinancialWallTime(
                  instant: instant,
                  preferredTimezone: zone,
                );
          }),
          pocketsProvider(
            beforeCutoff,
          ).overrideWith((ref) => _AuditPockets(ref, beforeCutoff)),
          pocketsProvider(
            afterCutoff,
          ).overrideWith((ref) => _AuditPockets(ref, afterCutoff)),
        ],
      );
      final previous = container.read(pocketsProvider(beforeCutoff).notifier);
      final current = container.read(pocketsProvider(afterCutoff).notifier);
      await expectLater(
        current.saveCurrentCarryOverride(pocketId: 'target', cents: 10000),
        throwsStateError,
      );
      expect(writes, isEmpty);

      instant = DateTime.utc(2026, 12, 3, 13, 40);
      await expectLater(
        previous.saveCurrentCarryOverride(pocketId: 'target', cents: 10000),
        throwsStateError,
      );
      expect(writes, isEmpty);
      final pending = current.saveCurrentCarryOverride(
        pocketId: 'target',
        cents: 10000,
      );
      final request = await waitWrite(0).timeout(const Duration(seconds: 5));
      expect(request.body['p_period_month'], '2026-12-01');
      final durable = (await database.getOutboxMutations()).single;
      expect(durable.clientMutationId, contains('_2026-12-04_'));
      request.confirm();
      await pending;
      expect(
        container
            .read(pocketsProvider(afterCutoff))
            .saved
            .first
            .carryOverrideCents,
        10000,
      );
    },
  );

  testWidgets('a USD Pocket can edit carry when USD and EUR are selected', (
    tester,
  ) async {
    final aggregate = scope.copyWith(selectedCurrencies: const ['USD', 'EUR']);
    container.dispose();
    container = buildContainer(
      extra: [
        pocketsProvider(
          aggregate,
        ).overrideWith((ref) => _AuditPockets(ref, aggregate, canWrite: false)),
        scopedWalletsProvider.overrideWith(_AuditWallets.new),
        pocketDetailsProvider.overrideWith(
          (ref, query) => PocketDetailsData(
            transactions: [],
            aggregateTransactions: [],
            linkedCategories: [],
            categorySpending: [],
            dailySpending: [],
            totalSpentLastMonth: 0,
            projectedSpend: 0,
            dailyAverage: 0,
            rolloverHistory: [],
            rolloverBreakdown: null,
          )),
    ]);
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: PocketDetailsPage(pocketId: 'target', scopeParams: aggregate),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The exported English string (88b90edb) shadows the earlier fallback.
    final edit = find.text(
        lookupAppLocalizations(const Locale('en')).pocketEditCurrentCarry);
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('carry-target-input')), findsOneWidget);
    expect(find.text('USD'), findsWidgets);
  });
}
