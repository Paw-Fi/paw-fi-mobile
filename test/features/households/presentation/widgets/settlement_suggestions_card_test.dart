import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/domain/utils/settlement_net_calculator.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/utils/pending_settlement_payment.dart';
import 'package:moneko/features/households/presentation/widgets/settlement_suggestions_card.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:skeletonizer/skeletonizer.dart';

class _SettlementAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'me', email: 'me@example.com');
}

void main() {
  testWidgets(
      'unknown durable payments cannot publish a pre-payment debt during startup',
      (tester) async {
    final hydration = Completer<List<SettlementPaymentRecord>>();
    const payment = SettlementPaymentRecord(
        payerUserId: 'alex',
        participantUserId: 'me',
        amountCents: 400,
        currency: 'USD');
    addTearDown(() {
      if (!hydration.isCompleted) hydration.complete(const []);
    });
    await _pumpSettlementCard(tester,
        selectedCurrencies: const ['USD'],
        pendingPaymentsFuture: hydration.future,
        payments: const [payment],
        splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
        balances: const [
          SettlementPairwiseBalance(
              otherUserId: 'alex',
              currency: 'USD',
              splitToCents: 1000,
              splitFromCents: 0,
              paidToCents: 0,
              paidFromCents: 0,
              netCents: 1000)
        ]);
    expect(find.text(r'$10'), findsNothing);
    hydration.complete(const [payment]);
    await tester.pumpAndSettle();
    expect(find.text(r'$6'), findsWidgets);
  });
  testWidgets(
      'retiring pending state never restores an older pairwise balance during refresh',
      (tester) async {
    const payment = SettlementPaymentRecord(
        payerUserId: 'alex',
        participantUserId: 'me',
        amountCents: 400,
        currency: 'USD');
    var pending = <SettlementPaymentRecord>[payment];
    var reads = 0;
    final refreshed = Completer<List<SettlementPairwiseBalance>>();
    addTearDown(() {
      if (!refreshed.isCompleted) refreshed.complete(const []);
    });
    await _pumpSettlementCard(tester,
        splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
        selectedCurrencies: const ['USD'],
        payments: const [payment],
        pendingLoader: () async => pending,
        pairwiseLoader: () async => ++reads == 1
            ? const [
                SettlementPairwiseBalance(
                    otherUserId: 'alex',
                    currency: 'USD',
                    splitToCents: 1000,
                    splitFromCents: 0,
                    paidToCents: 0,
                    paidFromCents: 0,
                    netCents: 1000)
              ]
            : await refreshed.future);
    await tester.pumpAndSettle();
    expect(find.text(r'$6'), findsWidgets);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(SettlementSuggestionsCard)));
    pending = [];
    container.invalidate(householdPairwiseSettlementBalancesV2Provider);
    container.invalidate(pendingHouseholdSettlementPaymentsProvider(
        '00000000-0000-0000-0000-000000000001'));
    await container.read(pendingHouseholdSettlementPaymentsProvider(
            '00000000-0000-0000-0000-000000000001')
        .future);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(r'$10'), findsNothing);
    expect(find.text(r'$6'), findsWidgets);
    refreshed.complete(const [
      SettlementPairwiseBalance(
          otherUserId: 'alex',
          currency: 'USD',
          splitToCents: 1000,
          splitFromCents: 0,
          paidToCents: 400,
          paidFromCents: 0,
          netCents: 600)
    ]);
    await tester.pumpAndSettle();
    expect(find.text(r'$6'), findsWidgets);
  });
  testWidgets('who left the Space is named while a balance with them is open',
      (tester) async {
    SettlementPairwiseBalance owedTo(String userId, int cents) =>
        SettlementPairwiseBalance(
            otherUserId: userId,
            currency: 'USD',
            splitToCents: cents,
            splitFromCents: 0,
            paidToCents: 0,
            paidFromCents: 0,
            netCents: cents);
    final names = {
      for (final id in ['left', 'unreadable', 'settled'])
        id: Completer<String?>(),
    };
    final read = <String>[];
    await _pumpSettlementCard(tester,
        splits: const [],
        selectedCurrencies: const ['USD'],
        formerMemberName: (id) {
          read.add(id);
          return names[id]!.future;
        },
        balances: [
          owedTo('left', 3000),
          owedTo('unreadable', 2000),
          owedTo('settled', 0),
          owedTo('alex', 1000),
        ]);
    await tester.pump();
    // Only the names wait: the amounts are known.
    expect(find.text(r'$30'), findsOneWidget);
    expect(find.text('You owe Alex'), findsOneWidget);
    Iterable<bool> skeletons() => tester
        .widgetList<Skeletonizer>(find.byWidgetPredicate(
            (widget) => widget is Skeletonizer))
        .map((widget) => widget.enabled);
    expect(skeletons(), unorderedEquals([true, true, false]));
    names['left']!.complete('Ngozi Ẹ̀kọ́');
    names['unreadable']!.complete(null);
    await tester.pumpAndSettle();
    expect(skeletons(), everyElement(isFalse));
    expect(find.text('You owe Ngozi Ẹ̀kọ́'), findsOneWidget);
    expect(find.text('You owe A former Space member'), findsOneWidget);
    expect(find.text('You owe Alex'), findsOneWidget);
    expect(find.text(r'$60'), findsOneWidget);
    expect(read.toSet(), {'left', 'unreadable'});
  });
  testWidgets('payment credit remains visible when no split obligations remain',
      (tester) async {
    await _pumpSettlementCard(tester,
        splits: const [],
        selectedCurrencies: const [
          'USD',
          'EUR'
        ],
        balancesByCurrency: const {
          'USD': <SettlementPairwiseBalance>[],
          'EUR': [
            SettlementPairwiseBalance(
                otherUserId: 'alex',
                currency: 'EUR',
                splitToCents: 0,
                splitFromCents: 0,
                paidToCents: 4000,
                paidFromCents: 0,
                netCents: -4000)
          ],
        });
    await tester.pumpAndSettle();
    expect(find.text('Alex Owes you'), findsOneWidget);
  });
  testWidgets(
      'card amount always follows the pairwise RPC, never the local split cache',
      (tester) async {
    var overviewReads = 0;
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      onOverviewRead: () => overviewReads += 1,
      // A stale persisted split cache would still say $10.
      splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
      balances: const [
        SettlementPairwiseBalance(
            otherUserId: 'alex',
            currency: 'USD',
            splitToCents: 700,
            splitFromCents: 0,
            paidToCents: 0,
            paidFromCents: 0,
            netCents: 700)
      ],
    );
    await tester.pumpAndSettle();
    expect(overviewReads, 0);
    expect(find.text(r'$10'), findsNothing);
    expect(find.text(r'$7'), findsWidgets);
  });
  testWidgets(
      'durable pending payment already in the ledger is not counted twice',
      (tester) async {
    final pending = pendingSettlementPaymentRecord(
      currentUserId: 'me',
      memberUserId: 'alex',
      mode: 'to_member',
      amountCents: 400,
      currency: 'USD',
      clientMutationId: 'm1',
    )!;
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
      pendingLoader: () async => [pending],
      payments: const [
        SettlementPaymentRecord(
            eventId: 'event-1',
            actorUserId: 'me',
            clientMutationId: 'm1',
            payerUserId: 'alex',
            participantUserId: 'me',
            amountCents: 400,
            currency: 'USD')
      ],
      balances: const [
        SettlementPairwiseBalance(
            otherUserId: 'alex',
            currency: 'USD',
            splitToCents: 1000,
            splitFromCents: 0,
            paidToCents: 400,
            paidFromCents: 0,
            netCents: 600)
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text(r'$2'), findsNothing);
    expect(find.text(r'$6'), findsWidgets);
  });
  testWidgets(
      'fresh hydration never exposes the stale pairwise settlement balance',
      (tester) async {
    var pairwiseReads = 0;
    final hydration = Completer<List<SettlementPaymentRecord>>();
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      pendingPaymentsFuture: hydration.future,
      onPairwiseRead: () => pairwiseReads += 1,
      balances: const [
        SettlementPairwiseBalance(
          otherUserId: 'alex',
          currency: 'USD',
          splitToCents: 1000,
          splitFromCents: 0,
          paidToCents: 0,
          paidFromCents: 0,
          netCents: 1000,
        ),
      ],
      splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
    );

    expect(pairwiseReads, 1);
    expect(find.text('\$10'), findsNothing);

    hydration.complete(const <SettlementPaymentRecord>[]);
    await tester.pumpAndSettle();

    expect(pairwiseReads, 1);
    expect(find.text('\$10'), findsWidgets);
  });

  testWidgets('multi-currency settlement rows display source amounts',
      (tester) async {
    await _pumpSettlementCard(
      tester,
      splits: const [],
      balancesByCurrency: _multiCurrencyBalances,
    );

    await tester.pumpAndSettle();

    expect(find.text('\$10'), findsOneWidget);
    expect(find.text('€20'), findsOneWidget);
    expect(find.text('RM30'), findsOneWidget);
    expect(find.text('USD'), findsNothing);
    expect(find.text('EUR'), findsNothing);
    expect(find.text('MYR'), findsNothing);
    expect(_flagImageFinder('lib/assets/images/flags/us.png'), findsOneWidget);
    expect(
      _flagImageFinder('lib/assets/images/flags/europe.png'),
      findsOneWidget,
    );
    expect(_flagImageFinder('lib/assets/images/flags/my.png'), findsOneWidget);
  });

  testWidgets('multi-currency summary totals remain in base currency',
      (tester) async {
    await _pumpSettlementCard(
      tester,
      rates: const {'USD': 1, 'EUR': 2, 'MYR': 5},
      splits: const [],
      balancesByCurrency: _multiCurrencyBalances,
    );

    await tester.pumpAndSettle();

    expect(find.text('\$26'), findsOneWidget);
    expect(find.text('€20'), findsOneWidget);
    expect(find.text('RM30'), findsOneWidget);
  });

  testWidgets('a currency without an exchange rate is never summed one to one',
      (tester) async {
    await _pumpSettlementCard(
      tester,
      // MYR has no quote: its 30 must not count as 30 dollars.
      rates: const {'USD': 1, 'EUR': 2},
      splits: const [],
      balancesByCurrency: const {
        'USD': [
          SettlementPairwiseBalance(
              otherUserId: 'alex',
              currency: 'USD',
              splitToCents: 0,
              splitFromCents: 500,
              paidToCents: 0,
              paidFromCents: 0,
              netCents: -500)
        ],
        'EUR': [
          SettlementPairwiseBalance(
              otherUserId: 'alex',
              currency: 'EUR',
              splitToCents: 2000,
              splitFromCents: 0,
              paidToCents: 0,
              paidFromCents: 0,
              netCents: 2000)
        ],
        'MYR': [
          SettlementPairwiseBalance(
              otherUserId: 'alex',
              currency: 'MYR',
              splitToCents: 3000,
              splitFromCents: 0,
              paidToCents: 0,
              paidFromCents: 0,
              netCents: 3000)
        ],
      },
    );
    await tester.pumpAndSettle();

    expect(find.text(r'$40'), findsNothing, reason: '10 + 30 one to one');
    expect(find.text(r'$10'), findsNothing, reason: 'a partial total');
    expect(find.text('Failed to load'), findsOneWidget);
    expect(tester.getTopLeft(find.text('You owe')).dy,
        tester.getTopLeft(find.text('You are owed')).dy);
    // The other direction is complete, and every row keeps its own amount.
    expect(find.text(r'$5'), findsNWidgets(2));
    expect(find.text('€20'), findsOneWidget);
    expect(find.text('RM30'), findsOneWidget);
    // A row that can't be compared comes after the ones that can.
    expect(tester.getTopLeft(find.text('RM30')).dy,
        greaterThan(tester.getTopLeft(find.text(r'$5').last).dy));
  });

  testWidgets('single-currency settlement rows do not display flags',
      (tester) async {
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      balances: const [
        SettlementPairwiseBalance(
          otherUserId: 'alex',
          currency: 'USD',
          splitToCents: 1000,
          splitFromCents: 0,
          paidToCents: 0,
          paidFromCents: 0,
          netCents: 1000,
        ),
      ],
      splits: [
        _splitGroup(currency: 'USD', amountCents: 1000),
      ],
    );

    await tester.pump();

    expect(find.text('\$10'), findsWidgets);
    expect(_flagImageFinder('lib/assets/images/flags/us.png'), findsNothing);
  });

  testWidgets('single-currency path does not load the full settlement overview',
      (tester) async {
    var pairwiseReads = 0;
    var overviewReads = 0;
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      onPairwiseRead: () => pairwiseReads += 1,
      onOverviewRead: () => overviewReads += 1,
      balances: const [
        SettlementPairwiseBalance(
          otherUserId: 'alex',
          currency: 'USD',
          splitToCents: 1000,
          splitFromCents: 0,
          paidToCents: 0,
          paidFromCents: 0,
          netCents: 1000,
        ),
      ],
      splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
    );

    expect(pairwiseReads, 1);
    expect(overviewReads, 0);
  });

  testWidgets('single-currency RPC failure never uses the legacy calculation',
      (tester) async {
    var overviewReads = 0;
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      pairwiseError: Exception('optimized RPC unavailable'),
      onOverviewRead: () => overviewReads += 1,
      splits: [_splitGroup(currency: 'USD', amountCents: 1000)],
    );

    await tester.pump();

    expect(overviewReads, 0);
    expect(find.text('\$10'), findsNothing);
    expect(find.textContaining('Error loading dashboard'), findsOneWidget);
  });

  testWidgets(
      'multi-currency failure in one currency never shows a partial balance',
      (tester) async {
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD', 'EUR'],
      splits: const [],
      pairwiseLoader: () async => throw StateError('EUR unavailable'),
      balancesByCurrency: const {
        'USD': [
          SettlementPairwiseBalance(
              otherUserId: 'alex',
              currency: 'USD',
              splitToCents: 1000,
              splitFromCents: 0,
              paidToCents: 0,
              paidFromCents: 0,
              netCents: 1000)
        ],
      },
    );
    await tester.pump();

    expect(find.text('\$10'), findsNothing);
    expect(find.textContaining('Error loading dashboard'), findsOneWidget);
  });

  testWidgets('new empty shared space still fails closed when RPC fails',
      (tester) async {
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD'],
      pairwiseError: Exception('optimized RPC unavailable'),
      splits: const <ExpenseSplitGroup>[],
    );

    await tester.pump();

    expect(find.textContaining('Error loading dashboard'), findsOneWidget);
  });

  testWidgets('optimistic household ID never starts settlement providers',
      (tester) async {
    var pairwiseReads = 0;
    var overviewReads = 0;
    await _pumpSettlementCard(
      tester,
      householdId: 'optimistic-household-1783843926425266',
      selectedCurrencies: const ['USD'],
      onPairwiseRead: () => pairwiseReads += 1,
      onOverviewRead: () => overviewReads += 1,
      splits: const <ExpenseSplitGroup>[],
    );

    expect(pairwiseReads, 0);
    expect(overviewReads, 0);
    expect(find.byType(SettlementSuggestionsCard), findsOneWidget);
  });

  testWidgets(
      'multi-currency path reads one pairwise RPC per currency and no overview',
      (tester) async {
    var pairwiseReads = 0;
    var overviewReads = 0;
    await _pumpSettlementCard(
      tester,
      selectedCurrencies: const ['USD', 'EUR'],
      onPairwiseRead: () => pairwiseReads += 1,
      onOverviewRead: () => overviewReads += 1,
      splits: const [],
      balancesByCurrency: _multiCurrencyBalances,
    );

    expect(pairwiseReads, 2);
    expect(overviewReads, 0);
  });

  testWidgets('multi-currency settlement rows avoid narrow layout overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpSettlementCard(
      tester,
      members: [
        _member(userId: 'me'),
        _member(
          userId: 'alex',
          userName: 'Alexandria With A Very Long Household Name',
        ),
      ],
      splits: const [],
      balancesByCurrency: const {
        'MYR': [
          SettlementPairwiseBalance(
              otherUserId: 'alex',
              currency: 'MYR',
              splitToCents: 1234567890,
              splitFromCents: 0,
              paidToCents: 0,
              paidFromCents: 0,
              netCents: 1234567890)
        ],
      },
    );

    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}

const _multiCurrencyBalances = <String, List<SettlementPairwiseBalance>>{
  'USD': [
    SettlementPairwiseBalance(
        otherUserId: 'alex',
        currency: 'USD',
        splitToCents: 1000,
        splitFromCents: 0,
        paidToCents: 0,
        paidFromCents: 0,
        netCents: 1000)
  ],
  'EUR': [
    SettlementPairwiseBalance(
        otherUserId: 'alex',
        currency: 'EUR',
        splitToCents: 2000,
        splitFromCents: 0,
        paidToCents: 0,
        paidFromCents: 0,
        netCents: 2000)
  ],
  'MYR': [
    SettlementPairwiseBalance(
        otherUserId: 'alex',
        currency: 'MYR',
        splitToCents: 3000,
        splitFromCents: 0,
        paidToCents: 0,
        paidFromCents: 0,
        netCents: 3000)
  ],
};

Finder _flagImageFinder(String assetName) {
  return find.byWidgetPredicate((widget) {
    if (widget is! Image) return false;
    final image = widget.image;
    return image is AssetImage && image.assetName == assetName;
  });
}

Future<void> _pumpSettlementCard(
  WidgetTester tester, {
  required List<ExpenseSplitGroup> splits,
  String householdId = '00000000-0000-0000-0000-000000000001',
  List<HouseholdMember>? members,
  List<String> selectedCurrencies = const ['USD', 'EUR', 'MYR'],
  List<SettlementPairwiseBalance> balances =
      const <SettlementPairwiseBalance>[],
  Map<String, List<SettlementPairwiseBalance>>? balancesByCurrency,
  Map<String, double> rates = const {'USD': 1, 'EUR': 1, 'MYR': 1},
  VoidCallback? onPairwiseRead,
  VoidCallback? onOverviewRead,
  Object? pairwiseError,
  Object? overviewError,
  Future<List<SettlementPaymentRecord>>? pendingPaymentsFuture,
  List<SettlementPaymentRecord> payments = const [],
  Future<List<SettlementPairwiseBalance>> Function()? pairwiseLoader,
  Future<List<SettlementPaymentRecord>> Function()? pendingLoader,
  Future<String?> Function(String userId)? formerMemberName,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(_SettlementAuth.new),
        if (formerMemberName != null)
          formerMemberNameProvider
              .overrideWith((ref, userId) => formerMemberName(userId)),
        currencyRateTableProvider.overrideWith(
          (ref) async => CurrencyRateTable(
            baseCurrency: 'USD',
            rates: rates,
            isStale: false,
          ),
        ),
        householdPairwiseSettlementBalancesV2Provider.overrideWith(
          (ref, params) async {
            onPairwiseRead?.call();
            final perCurrency = balancesByCurrency?[params.currency];
            if (perCurrency != null) return perCurrency;
            if (pairwiseLoader != null) return pairwiseLoader();
            if (pairwiseError != null) {
              throw pairwiseError;
            }
            return balances;
          },
        ),
        householdSettlementPaymentsProvider.overrideWith(
          (ref, householdId) async => payments,
        ),
        settlementOverviewProvider.overrideWith(
          (ref, householdId) {
            onOverviewRead?.call();
            if (overviewError != null) {
              return AsyncValue.error(overviewError, StackTrace.current);
            }
            return AsyncValue.data(
              SettlementOverviewData(
                splits: splits,
                payments: payments,
              ),
            );
          },
        ),
        pendingHouseholdSettlementPaymentsProvider.overrideWith(
          (ref, householdId) {
            if (pendingLoader != null) return pendingLoader();
            if (pendingPaymentsFuture != null) {
              return pendingPaymentsFuture;
            }
            return const <SettlementPaymentRecord>[];
          },
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettlementSuggestionsCard(
            householdId: householdId,
            currency: 'USD',
            selectedCurrencies: selectedCurrencies,
            members:
                members ?? [_member(userId: 'me'), _member(userId: 'alex')],
            currentUserId: 'me',
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

HouseholdMember _member({required String userId, String? userName}) {
  final now = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: '$userId-member',
    householdId: '00000000-0000-0000-0000-000000000001',
    userId: userId,
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
    userName: userName ?? (userId == 'me' ? 'You' : 'Alex'),
  );
}

ExpenseSplitGroup _splitGroup({
  required String currency,
  required int amountCents,
}) {
  final now = DateTime(2026, 1, 1);
  final normalizedCurrency = currency.toUpperCase();
  return ExpenseSplitGroup(
    id: 'group-$normalizedCurrency',
    householdId: '00000000-0000-0000-0000-000000000001',
    expenseId: 'expense-$normalizedCurrency',
    payerUserId: 'alex',
    splitType: SplitType.equal,
    currency: normalizedCurrency,
    totalAmountCents: amountCents,
    createdAt: now,
    updatedAt: now,
    splitLines: [
      ExpenseSplitLine(
        id: 'line-$normalizedCurrency',
        splitGroupId: 'group-$normalizedCurrency',
        userId: 'me',
        amountCents: amountCents,
        isSettled: false,
        createdAt: now,
        updatedAt: now,
      ),
    ],
  );
}
