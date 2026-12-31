import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/data/services/household_service.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/settle_up_sheet.dart';
import 'package:moneko/features/households/presentation/widgets/settlement_suggestions_card.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _household = '99999999-9999-4999-8999-999999999999';
const _actor = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';
const _third = '33333333-3333-4333-8333-333333333333';
const _waitsForPayment =
    "Another payment in this Space hasn't synced yet. "
    'You can settle once it has.';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _actor, email: 'test@example.com');
}

class _Service extends Mock implements HouseholdService {}

class _Repository extends Mock implements HouseholdRepository {}

class _Client extends Mock implements SupabaseClient {}

class _AuthClient extends Mock implements GoTrueClient {}

class _User extends Mock implements User {}

/// The settlement RPC: bound to the snapshot and idempotent per key.
class _Server {
  int net = 10000;
  bool loseReply = false;
  bool dropRequest = false;

  /// Holds back the sheet's own reply until completed.
  Completer<void>? replyGate;

  /// Holds back the outbox's request until completed.
  Completer<void>? outboxGate;

  /// The outbox reaches a server that is down.
  bool outboxFails = false;
  final payments = <int>[];
  final events = <Map<String, dynamic>>[];
  final _answers = <String, Map<String, dynamic>>{};

  String get token =>
      'v1:${payments.length.toRadixString(16).padLeft(64, '0')}';

  Map<String, dynamic> get balance => {
    'other_user_id': _other,
    'currency': 'EUR',
    'split_to_cents': net,
    'split_from_cents': 0,
    'paid_to_cents': 0,
    'paid_from_cents': 0,
    'net_cents': net,
  };

  Map<String, dynamic> settle(String key, int amount, String snapshot) {
    final known = _answers[key];
    if (known != null) return {...known, 'replayed': true};
    final before = net;
    final applied = snapshot == token && amount <= net;
    if (applied) {
      net -= amount;
      payments.add(amount);
      events.add({
        'id': 'event-${payments.length}',
        'household_id': _household,
        'actor_user_id': _actor,
        'participant_user_id': _actor,
        'payer_user_id': _other,
        'amount_cents': amount,
        'currency': 'EUR',
        'is_express_netting': true,
        'created_at': '2026-10-12T00:00:00Z',
        'client_mutation_id': key,
      });
    }
    return _answers[key] = {
      'status': applied ? 'applied' : 'snapshot_conflict',
      'replayed': false,
      'client_mutation_id': key,
      'settlement_event_id': applied ? 'event-${payments.length}' : null,
      'requested_amount_cents': amount,
      'applied_amount_cents': applied ? amount : 0,
      'pair_balance_before_cents': before,
      'pair_balance_after_cents': net,
      'current_net_cents': net,
      'cleared_pair_balance': net == 0,
      'result_snapshot_token': token,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://settlement.test',
      anonKey: 'test',
      httpClient: MockClient(
        (request) async => http.Response(
          '{}',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  late _Server server;
  late MonekoDatabase database;

  Future<void> pumpCard(WidgetTester tester, {String? leftAs}) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    server = _Server();
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final service = _Service();
    final repository = _Repository();
    final client = _Client();
    final auth = _AuthClient();
    final user = _User();
    when(() => user.id).thenReturn(_actor);
    when(() => auth.currentUser).thenReturn(user);
    when(
      () => auth.onAuthStateChange,
    ).thenAnswer((_) => const Stream<AuthState>.empty());
    when(() => client.auth).thenReturn(auth);
    // The outbox replays through the client, with the durable payload.
    final replay = SupabaseClient(
      'https://settlement.test',
      'test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        await server.outboxGate?.future;
        if (server.outboxFails) {
          return http.Response(
            '{"message":"down"}',
            503,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final args = jsonDecode(request.body) as Map<String, dynamic>;
        final key = args['p_client_mutation_id'] as String;
        final amount = args['p_amount_cents'] as int;
        return http.Response(
          jsonEncode(
            args['p_member_user_id'] == _third
                // Between the user and someone else: B's balance stays.
                ? {
                    ...(_Server()..net = amount).settle(
                      key,
                      amount,
                      _Server().token,
                    ),
                    'settlement_event_id': 'event-of-someone-else',
                  }
                : server.settle(
                    key,
                    amount,
                    args['p_expected_snapshot_token'] as String,
                  ),
          ),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    when(
      () => client.rpc<Object?>(any(), params: any(named: 'params')),
    ).thenAnswer(
      (call) => replay.rpc<Object?>(
        call.positionalArguments.first as String,
        params: call.namedArguments[#params] as Map<String, dynamic>?,
      ),
    );
    final date = DateTime.utc(2026, 10, 12);
    final members = [
      for (final entry in {
        'A': _actor,
        if (leftAs == null) 'B': _other,
      }.entries)
        HouseholdMember(
          id: entry.value,
          householdId: _household,
          userId: entry.value,
          role: HouseholdRole.member,
          userName: entry.key,
          joinedAt: date,
          createdAt: date,
          updatedAt: date,
        ),
    ];
    when(
      () => repository.getHouseholdMembers(_household),
    ).thenAnswer((_) async => members);
    when(
      () => repository.getHouseholdSplits(householdId: _household),
    ).thenAnswer((_) async => []);
    when(
      () => service.getPairwiseSettlementBalancesV2(
        householdId: _household,
        currency: 'EUR',
      ),
    ).thenAnswer((_) async => [server.balance]);
    when(
      () => service.getSettlementCalculationV3(
        householdId: _household,
        memberUserId: _other,
        currency: 'EUR',
      ),
    ).thenAnswer(
      (_) async => {
        ...server.balance,
        'snapshot_version': 1,
        'snapshot_token': server.token,
        'household_id': _household,
        'member_user_id': _other,
        'rows': <dynamic>[],
      },
    );
    when(
      () => service.getHouseholdSettlementEvents(_household),
    ).thenAnswer((_) async => server.events);
    when(
      () => service.settleAmountAndNotifyV2(
        householdId: _household,
        memberUserId: _other,
        mode: any(named: 'mode'),
        amountCents: any(named: 'amountCents'),
        currency: 'EUR',
        expectedSnapshotToken: any(named: 'expectedSnapshotToken'),
        clientMutationId: any(named: 'clientMutationId'),
        settlementNote: any(named: 'settlementNote'),
      ),
    ).thenAnswer((call) async {
      if (server.dropRequest) throw http.ClientException('offline');
      final result = server.settle(
        call.namedArguments[#clientMutationId] as String,
        call.namedArguments[#amountCents] as int,
        call.namedArguments[#expectedSnapshotToken] as String,
      );
      await server.replyGate?.future;
      if (server.loseReply) {
        throw http.ClientException('Connection closed before full header');
      }
      return result;
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          formerMemberNameProvider.overrideWith(
            (ref, userId) async => userId == _other ? leftAs : null,
          ),
          localDatabaseProvider.overrideWith((ref) async => database),
          supabaseClientProvider.overrideWithValue(client),
          mobileOutboxSupabaseClientProvider.overrideWithValue(client),
          householdServiceProvider.overrideWithValue(service),
          householdRepositoryProvider.overrideWithValue(repository),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
          ),
          cachedHouseholdExpensesProvider.overrideWith((ref, p) async => []),
          cachedHouseholdSplitsProvider.overrideWith((ref, p) async => []),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: ListView(
              children: [
                // The app shell shows what the outbox reports.
                Consumer(
                  builder: (context, ref, _) {
                    listenForAppMutationErrors(context, ref);
                    return const SizedBox.shrink();
                  },
                ),
                SettlementSuggestionsCard(
                  householdId: _household,
                  currency: 'EUR',
                  selectedCurrencies: const ['EUR'],
                  currentUserId: _actor,
                  members: members,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openSheet(WidgetTester tester, {String name = 'B'}) async {
    await tester.tap(find.text('You owe $name'));
    await tester.pumpAndSettle();
    expect(find.byType(SettleUpSheet), findsOneWidget);
  }

  Future<void> tapAndWait(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pay(WidgetTester tester, String amount) async {
    await tapAndWait(tester, 'Settle');
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, amount);
    await tapAndWait(tester, 'Settle');
  }

  Future<int> pendingSettlements() async =>
      (await database.getPendingHouseholdSettlementMutations(
        householdId: _household,
      )).length;

  Future<void> finish(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> loseReplyAndClose(WidgetTester tester) async {
    await pumpCard(tester);
    await openSheet(tester);
    server.loseReply = true;
    await pay(tester, '40.00');
    server.loseReply = false;
    expect(server.payments, [4000]);
    expect(await pendingSettlements(), 1);
    await tester.pump(const Duration(seconds: 10));
    await tapAndWait(tester, 'Cancel');
    await tester.pumpAndSettle();
  }

  VoidCallback? settleButton(WidgetTester tester) => tester
      .widget<FilledButton>(
        find.descendant(
          of: find.byType(SettleUpSheet),
          matching: find.widgetWithText(FilledButton, 'Settle'),
        ),
      )
      .onPressed;

  testWidgets('a balance with somebody who left is settled under their name', (
    tester,
  ) async {
    const name = 'Александра Константинопольская-Преображенская';
    await pumpCard(tester, leftAs: name);
    await openSheet(tester, name: name);
    expect(
      find.descendant(
        of: find.byType(SettleUpSheet),
        matching: find.text(name),
      ),
      findsOneWidget,
    );
    // The name leaves room for the arrow on a phone.
    tester.view.physicalSize = const Size(400, 1600);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SettleUpSheet),
        matching: find.byIcon(Icons.arrow_forward),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(900, 1600);
    await tester.pumpAndSettle();
    await pay(tester, '40.00');
    expect(server.payments, [4000]);
    await finish(tester);
  });

  testWidgets(
    'a payment without a reply is pending in a reopened sheet, and reported '
    'before the rest can be paid',
    (tester) async {
      await loseReplyAndClose(tester);

      // Still in the outbox: nothing is offered, whatever the balance says.
      server.outboxGate = Completer<void>();
      await openSheet(tester);
      expect(await pendingSettlements(), 1);
      expect(find.text('Pending settlement'), findsOneWidget);
      expect(settleButton(tester), isNull);

      // It reaches the server with the same key: told, then the rest.
      server.outboxGate!.complete();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(server.payments, [4000]);
      expect(find.text('Settlement completed'), findsOneWidget);
      expect(find.text('Pending settlement'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(SettleUpSheet),
          matching: find.text('€60'),
        ),
        findsOneWidget,
      );
      expect(settleButton(tester), isNotNull);

      // Paying the rest is a new decision.
      await pay(tester, '60.00');
      expect(server.payments, [4000, 6000]);
      await finish(tester);
    },
  );

  for (final reopenedFirst in [true, false]) {
    testWidgets(
      'a reply that lands after the sheet was dismissed is reported, '
      '${reopenedFirst ? 'also in an already reopened sheet' : 'and the reopened sheet shows the rest'}',
      (tester) async {
        await pumpCard(tester);
        await openSheet(tester);
        final reply = server.replyGate = Completer<void>();
        await pay(tester, '40.00');
        expect(server.payments, [4000]);
        await tester.tapAt(const Offset(10, 10));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.byType(SettleUpSheet), findsNothing);

        Future<void> reopen() async {
          await tester.tap(find.text('You owe B'));
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }
        }

        final outbox = server.outboxGate = Completer<void>();
        if (reopenedFirst) await reopen();
        reply.complete();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        if (!reopenedFirst) await reopen();
        outbox.complete();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }

        expect(server.payments, [4000]);
        expect(await pendingSettlements(), 0);
        expect(find.text('Settlement completed'), findsOneWidget);
        expect(find.text('Pending settlement'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(SettleUpSheet),
            matching: find.text('€60'),
          ),
          findsOneWidget,
        );
        expect(settleButton(tester), isNotNull);
        await finish(tester);
      },
    );
  }

  Future<void> queuePaymentToSomeoneElse() =>
      database.enqueueHouseholdSettlementMutation(
        userId: _actor,
        householdId: _household,
        memberUserId: _third,
        mode: 'both',
        amountCents: 700,
        currency: 'EUR',
        note: null,
        expectedSnapshotToken: server.token,
        clientMutationId: 'to-someone-else',
      );

  testWidgets('while a payment to someone else in the Space waits, the sheet '
      'says that this one has to wait for it', (tester) async {
    await pumpCard(tester);
    server.outboxGate = Completer<void>();
    await queuePaymentToSomeoneElse();
    await openSheet(tester);
    expect(find.text(_waitsForPayment), findsOneWidget);
    expect(find.text('Pending settlement'), findsNothing);
    expect(settleButton(tester), isNull);

    // It arrives: this one can be settled, without opening the sheet again.
    server.outboxGate!.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(await pendingSettlements(), 0);
    expect(find.text(_waitsForPayment), findsNothing);
    expect(settleButton(tester), isNotNull);
    await pay(tester, '40.00');
    expect(server.payments, [4000]);
    await finish(tester);
  });

  testWidgets('a payment that is refused a place in the queue says why, and '
      'is not sent', (tester) async {
    await pumpCard(tester);
    await openSheet(tester);
    server.outboxFails = true;
    await queuePaymentToSomeoneElse();
    await pay(tester, '40.00');
    expect(find.textContaining('Bad state'), findsNothing);
    expect(find.text(_waitsForPayment), findsWidgets);
    expect(server.payments, isEmpty);
    expect(await pendingSettlements(), 1);
    await finish(tester);
  });

  testWidgets('a payment the server never took is not reported as completed', (
    tester,
  ) async {
    await pumpCard(tester);
    await openSheet(tester);
    server.dropRequest = true;
    await pay(tester, '40.00');
    server.dropRequest = false;
    // Without a reply it is waiting, not failed, and no raw error is shown.
    expect(find.text('Pending settlement'), findsOneWidget);
    expect(find.textContaining('Closure'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tapAndWait(tester, 'Cancel');
    await tester.pumpAndSettle();
    expect(server.payments, isEmpty);

    // Another device settled 10 meanwhile, so the queued 40 is refused.
    server
      ..net = 9000
      ..payments.add(1000);
    await openSheet(tester);
    expect(await pendingSettlements(), 0);
    expect(server.payments, [1000]);
    expect(find.text('Settlement completed'), findsNothing);
    expect(find.text('Pending settlement'), findsNothing);
    expect(settleButton(tester), isNotNull);
    await finish(tester);
  });
}
