import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/data/services/household_service.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/former_space_balances_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthClientOptions, PostgrestException, SupabaseClient;

class _User extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'leaver', email: 'leaver@test.com');
}

class _MockHouseholdService extends Mock implements HouseholdService {}

const _token =
    'v1:1111111111111111111111111111111111111111111111111111111111111111';

const _owedToUser = FormerSpaceBalance(
  householdId: 'space_1',
  householdName: 'Flat',
  otherUserId: 'owner',
  otherDisplayName: 'Ana',
  currency: 'EUR',
  netCents: -1250,
  snapshotToken: _token,
);

Map<String, dynamic> _result(String status) => {
  'status': status,
  'replayed': false,
  'client_mutation_id': 'mutation',
  'settlement_event_id': status == 'applied' ? 'event' : null,
  'requested_amount_cents': 1250,
  'applied_amount_cents': status == 'applied' ? 1250 : 0,
  'pair_balance_before_cents': -1250,
  'pair_balance_after_cents': status == 'applied' ? 0 : -1250,
  'current_net_cents': status == 'applied' ? 0 : -1250,
  'cleared_pair_balance': status == 'applied',
  'result_snapshot_token': _token,
};

void main() {
  late _MockHouseholdService service;
  late List<Future<List<FormerSpaceBalance>> Function()> reads;
  late int readCount;
  late MonekoDatabase database;
  late List<String> sentByQueue;

  setUp(() {
    service = _MockHouseholdService();
    readCount = 0;
    database = MonekoDatabase.inMemory();
    sentByQueue = [];
  });
  tearDown(() => database.close());

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
          authProvider.overrideWith(_User.new),
          householdServiceProvider.overrideWithValue(service),
          localDatabaseProvider.overrideWith((ref) async => database),
          mobileOutboxSyncCoordinatorProvider.overrideWith(
            (ref) async => SyncCoordinator(
              database: database,
              dispatchMutation: (mutation) async {
                sentByQueue.add(mutation.clientMutationId);
                throw TimeoutException('no reply');
              },
            ),
          ),
          formerSpaceBalancesProvider.overrideWith((ref) {
            final read =
                reads[readCount < reads.length ? readCount : reads.length - 1];
            readCount += 1;
            return read();
          }),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: FormerSpaceBalancesSection()),
        ),
      ),
    );
  }

  void stubSettle(Future<Map<String, dynamic>> Function() answer) {
    when(
      () => service.settleAmountAndNotifyV2(
        householdId: any(named: 'householdId'),
        memberUserId: any(named: 'memberUserId'),
        mode: any(named: 'mode'),
        amountCents: any(named: 'amountCents'),
        currency: any(named: 'currency'),
        expectedSnapshotToken: any(named: 'expectedSnapshotToken'),
        clientMutationId: any(named: 'clientMutationId'),
      ),
    ).thenAnswer((_) => answer());
  }

  Future<void> confirmSettle(WidgetTester tester) async {
    await tester.tap(find.text('Mark as settled'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as settled').last);
    await tester.pump();
  }

  testWidgets('shows nothing while loading or when nothing is owed', (
    tester,
  ) async {
    final pending = Completer<List<FormerSpaceBalance>>();
    reads = [() => pending.future];
    await pump(tester);
    expect(find.text('Balances from Spaces you left'), findsNothing);
    pending.complete(const []);
    await tester.pumpAndSettle();
    expect(find.text('Balances from Spaces you left'), findsNothing);
  });

  testWidgets(
    'settles the whole pair balance with the confirmed snapshot and refreshes',
    (tester) async {
      reads = [
        () async => const [_owedToUser],
        () async => const <FormerSpaceBalance>[],
      ];
      final answer = Completer<Map<String, dynamic>>();
      stubSettle(() => answer.future);
      await pump(tester);
      await tester.pumpAndSettle();
      expect(find.text('Balances from Spaces you left'), findsOneWidget);
      expect(find.textContaining('Ana owes you'), findsOneWidget);
      expect(find.text('Flat'), findsOneWidget);

      await confirmSettle(tester);
      // Pending until the server answers; nothing is claimed before.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Balance settled'), findsNothing);
      final call = verify(
        () => service.settleAmountAndNotifyV2(
          householdId: 'space_1',
          memberUserId: 'owner',
          mode: 'both',
          amountCents: 1250,
          currency: 'EUR',
          expectedSnapshotToken: _token,
          clientMutationId: captureAny(named: 'clientMutationId'),
        ),
      );
      call.called(1);

      answer.complete(_result('applied'));
      await tester.pumpAndSettle();
      expect(find.text('Balance settled'), findsOneWidget);
      expect(find.textContaining('Ana owes you'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    },
  );

  testWidgets('a failed read says so and can be tried again', (tester) async {
    reads = [
      () async => throw StateError('offline'),
      () async => const [_owedToUser],
    ];
    await pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('Error loading data'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Error loading data'), findsNothing);
    expect(find.textContaining('Ana owes you'), findsOneWidget);
  });

  testWidgets('offline nothing is said, nor while it is read back online', (
    tester,
  ) async {
    final online = StreamController<bool>();
    addTearDown(online.close);
    final reply = Completer<String>();
    var requests = 0;
    final client = SupabaseClient(
      'http://localhost',
      'anon',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) {
        requests += 1;
        if (requests == 1) throw http.ClientException('offline');
        return reply.future.then(
          (body) => http.Response(
            body,
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          ),
        );
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          networkReachabilityProvider.overrideWith((ref) => online.stream),
          authProvider.overrideWith(_User.new),
          supabaseClientProvider.overrideWithValue(client),
          localDatabaseProvider.overrideWith((ref) async => database),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: FormerSpaceBalancesSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Retry'),
      findsOneWidget,
      reason: 'online as far as known',
    );

    requests = 0;
    online.add(false);
    await tester.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
    expect(requests, 1);

    online.add(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests, 2);
    expect(find.byType(Text), findsNothing);

    reply.complete(
      '[{"household_id":"space_1","household_name":"Flat",'
      '"other_user_id":"owner","other_display_name":"Ana",'
      '"currency":"EUR","net_cents":-1250,"snapshot_token":"$_token"}]',
    );
    // The reply is decoded outside the test's clock.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Ana'), findsOneWidget);
  });

  testWidgets('a changed balance records nothing and asks to check again', (
    tester,
  ) async {
    reads = [
      () async => const [_owedToUser],
    ];
    stubSettle(() async => _result('snapshot_conflict'));
    await pump(tester);
    await tester.pumpAndSettle();
    await confirmSettle(tester);
    await tester.pumpAndSettle();
    expect(
      find.text('This balance changed. Check the new amount and try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('Ana owes you'), findsOneWidget);
    expect(readCount, 2, reason: 'the balance is read again');
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a payment without a reply stays pending and is sent again with '
      'its key, not offered a second time', (tester) async {
    reads = [
      () async => const [_owedToUser],
    ];
    stubSettle(() async => throw TimeoutException('no reply'));
    await pump(tester);
    await tester.pumpAndSettle();
    await confirmSettle(tester);
    await tester.pumpAndSettle();
    final waiting = (await database.getOpenSettlements('leaver')).single;
    final sent = verify(
      () => service.settleAmountAndNotifyV2(
        householdId: any(named: 'householdId'),
        memberUserId: any(named: 'memberUserId'),
        mode: any(named: 'mode'),
        amountCents: any(named: 'amountCents'),
        currency: any(named: 'currency'),
        expectedSnapshotToken: any(named: 'expectedSnapshotToken'),
        clientMutationId: captureAny(named: 'clientMutationId'),
      ),
    ).captured;
    expect(sent, [waiting.clientMutationId]);
    expect(sentByQueue, sent, reason: 'the same payment, never a second one');
    expect(find.textContaining('Ana owes you'), findsOneWidget);
    expect(find.text('Mark as settled'), findsNothing);
    expect(find.text('Pending settlement'), findsWidgets);
    expect(
      find.text("Couldn't record the settlement. Please try again."),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a payment that can no longer be recorded is listed with its '
      'reason until it is dismissed', (tester) async {
    await database.enqueueHouseholdSettlementMutation(
      userId: 'leaver',
      householdId: 'space_2',
      memberUserId: 'gone',
      mode: 'to_member',
      amountCents: 4000,
      currency: 'EUR',
      note: 'März',
      expectedSnapshotToken: _token,
      clientMutationId: 'held',
    );
    await database.markMutationNeedsReviewIfPayloadMatches(
      clientMutationId: 'held',
      expectedPayloadJson: (await database.getHouseholdSettlementMutation(
        'held',
      ))!.payloadJson,
      error: householdSettlementUnavailableCode,
    );
    reads = [() async => const <FormerSpaceBalance>[]];
    await pump(tester);
    await tester.pumpAndSettle();
    final title = tester.widget<Text>(find.textContaining('Payment of')).data!;
    expect(title, startsWith('Payment of €40'));
    expect(find.text('März'), findsOneWidget);
    expect(
      find.text(
        "This payment isn't recorded. You and this person no longer share "
        'the Space, or it was deleted.',
      ),
      findsOneWidget,
    );
    expect(find.text('Payments not recorded'), findsOneWidget);
    expect(find.text('Balances from Spaces you left'), findsNothing);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payment of'), findsNothing);
    expect(await database.getOpenSettlements('leaver'), isEmpty);
    expect(sentByQueue, isEmpty);
  });

  testWidgets('a payment of an earlier build that nobody can be proven to '
      'have recorded is listed without its details until it is dismissed', (
    tester,
  ) async {
    await database.close();
    final raw = sqlite.sqlite3.openInMemory();
    database = MonekoDatabase.fromExistingDatabaseForTesting(raw);
    await database.enqueueHouseholdSettlementMutation(
      userId: 'leaver',
      householdId: 'space_2',
      memberUserId: 'gone',
      mode: 'to_member',
      amountCents: 4000,
      currency: 'EUR',
      note: 'März',
      expectedSnapshotToken: _token,
      clientMutationId: 'unnamed',
    );
    // It names nobody, and the device was used by two accounts.
    raw.execute(
      "UPDATE local_mutation_outbox SET created_at = '2026-12-03T10:00:00Z', "
      "payload_json = json_remove(payload_json, '\$.userId')",
    );
    await database.upsertTransactions([
      for (final account in ['leaver', 'partner'])
        ExpenseEntry(
          id: 'entry-$account',
          userId: account,
          amountCents: 5000,
          currency: 'EUR',
          date: DateTime(2026, 11, 20),
          createdAt: DateTime.utc(2026, 11, 20, 8),
          type: 'expense',
        ),
    ]);
    database.bindTransactionSession('leaver');
    reads = [() async => const <FormerSpaceBalance>[]];
    await pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('Payments not recorded'), findsOneWidget);
    expect(
      find.text(
        "A payment saved on this device can't be sent, because it isn't known "
        'which account it belongs to. Check your balances and record it again '
        "if it's missing.",
      ),
      findsOneWidget,
    );
    expect(find.text('Dec 3, 2026'), findsOneWidget);
    // It may be somebody else's.
    expect(find.textContaining('40'), findsNothing);
    expect(find.text('März'), findsNothing);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Payments not recorded'), findsNothing);
    expect(sentByQueue, isEmpty);
  });

  testWidgets('while a payment to one person waits, one to another person of '
      'that Space says that it has to wait for it', (tester) async {
    await database.enqueueHouseholdSettlementMutation(
      userId: 'leaver',
      householdId: 'space_1',
      memberUserId: 'ben',
      mode: 'both',
      amountCents: 700,
      currency: 'EUR',
      note: null,
      expectedSnapshotToken: _token,
      clientMutationId: 'to-ben',
    );
    reads = [
      () async => const [_owedToUser],
    ];
    await pump(tester);
    await tester.pumpAndSettle();
    await confirmSettle(tester);
    await tester.pumpAndSettle();
    expect(
      find.text(
        "Another payment in this Space hasn't synced yet. "
        'You can settle once it has.',
      ),
      findsOneWidget,
    );
    expect(
      find.text("Couldn't record the settlement. Please try again."),
      findsNothing,
    );
    expect(find.text('Pending settlement'), findsNothing);
    expect(
      (await database.getOpenSettlements('leaver')).single.clientMutationId,
      'to-ben',
    );
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a payment the queue settled during the request is told once', (
    tester,
  ) async {
    reads = [
      () async => const [_owedToUser],
    ];
    stubSettle(() async {
      final waiting = (await database.getOpenSettlements('leaver')).single;
      await database.markMutationSynced(waiting.clientMutationId);
      return _result('applied');
    });
    await pump(tester);
    await tester.pumpAndSettle();
    await confirmSettle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Balance settled'), findsNothing);
    expect(find.text('Mark as settled'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a refused request keeps the balance and says so', (
    tester,
  ) async {
    reads = [
      () async => const [_owedToUser],
    ];
    stubSettle(
      () async => throw const PostgrestException(
        message:
            'households_settle_amount_and_notify: '
            'computed payment must be positive',
        code: 'P0001',
      ),
    );
    await pump(tester);
    await tester.pumpAndSettle();
    await confirmSettle(tester);
    await tester.pumpAndSettle();
    expect(
      find.text("Couldn't record the settlement. Please try again."),
      findsOneWidget,
    );
    expect(find.textContaining('Ana owes you'), findsOneWidget);
    expect(find.text('Mark as settled'), findsOneWidget);
    expect(await database.getOpenSettlements('leaver'), isEmpty);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump(const Duration(seconds: 8));
  });
}
