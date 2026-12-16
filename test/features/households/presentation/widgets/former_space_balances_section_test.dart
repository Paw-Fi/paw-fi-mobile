import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/data/services/household_service.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/former_space_balances_section.dart';
import 'package:moneko/l10n/app_localizations.dart';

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

  setUp(() {
    service = _MockHouseholdService();
    readCount = 0;
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_User.new),
          householdServiceProvider.overrideWithValue(service),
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

  testWidgets('a failed request keeps the balance and says so', (tester) async {
    reads = [
      () async => const [_owedToUser],
    ];
    stubSettle(() async => throw Exception('offline'));
    await pump(tester);
    await tester.pumpAndSettle();
    await confirmSettle(tester);
    await tester.pumpAndSettle();
    expect(
      find.text("Couldn't record the settlement. Please try again."),
      findsOneWidget,
    );
    expect(find.textContaining('Ana owes you'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump(const Duration(seconds: 8));
  });
}
