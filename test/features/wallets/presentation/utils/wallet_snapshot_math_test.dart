import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_snapshot_math.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';

void main() {
  WalletEntity wallet({
    required String id,
    required int opening,
    int? current,
    bool hasProviderBalance = false,
    bool isDefault = false,
    bool isSystem = false,
    bool excludeFromAnalytics = false,
    String? linkedBankAccountId,
    DateTime? bankHistoryStart,
  }) {
    return WalletEntity(
      id: id,
      userId: 'user-1',
      householdId: null,
      name: isSystem ? 'Spending' : id,
      icon: 'wallet',
      color: '#6B7280',
      openingBalanceCents: opening,
      goalAmountCents: null,
      isDefault: isDefault,
      isSystem: isSystem,
      isArchived: false,
      currentBalanceCents: current ?? opening,
      hasProviderBalance: hasProviderBalance,
      linkedBankAccountId: linkedBankAccountId,
      bankHistoryStart: bankHistoryStart,
      excludeFromAnalytics: excludeFromAnalytics,
    );
  }

  ExpenseEntry tx({
    required String id,
    required DateTime date,
    required int cents,
    required String type,
    String? walletId,
    String? householdId,
    String currency = 'USD',
    bool isRecurring = false,
    bool analyticsIsFinal = true,
    String? bankAccountId,
  }) {
    return ExpenseEntry(
      id: id,
      date: date,
      amountCents: cents,
      createdAt: date,
      type: type,
      currency: currency,
      householdId: householdId,
      walletId: walletId,
      isRecurring: isRecurring,
      analyticsIsFinal: analyticsIsFinal,
      bankAccountId: bankAccountId,
    );
  }

  HouseholdScope personalScope() => const HouseholdScope(
        viewMode: ViewMode.personal,
        selected: SelectedHouseholdState(),
        portfolioHouseholdIds: <String>{},
      );

  test('foreign debt reduces net worth with signed cent-rounded conversion',
      () {
    final snapshot = buildWalletSnapshot(
      wallets: [
        wallet(id: 'cash', opening: 20000).copyWith(currency: 'EUR'),
        wallet(id: 'debt', opening: -10001),
      ],
      transactions: [
        tx(
            id: 'interest',
            date: DateTime(2026, 10, 6),
            cents: 100,
            type: 'expense',
            walletId: 'debt'),
      ],
      endExclusive: DateTime(2026, 11),
      targetCurrency: 'EUR',
      rates: const CurrencyRateTable(
          baseCurrency: 'USD', rates: {'USD': 1, 'EUR': 0.85}),
    );
    expect(snapshot.walletBalances, {'cash': 20000, 'debt': -10101});
    expect(snapshot.netWorthCents, 11414);
    expect(snapshot.totalSpentCents, 85);
  });

  test('a balance stays exact in the wallet currency, net worth is converted',
      () {
    final wallets = [
      wallet(id: 'vnd', opening: 0).copyWith(currency: 'VND'),
      wallet(id: 'usd', opening: 5000),
    ];
    final transactions = [
      tx(
          id: 'income',
          date: DateTime(2026, 10, 1),
          cents: 1000000000,
          type: 'income',
          walletId: 'vnd',
          currency: 'VND'),
      for (final (index, cents) in [3500000, 3050000, 4000000].indexed)
        tx(
            id: 'expense-$index',
            date: DateTime(2026, 10, 2 + index),
            cents: cents,
            type: 'expense',
            walletId: 'vnd',
            currency: 'VND'),
    ];
    const rates =
        CurrencyRateTable(baseCurrency: 'USD', rates: {'USD': 1, 'VND': 26317});
    final end = DateTime(2026, 11);
    final snapshot = buildWalletSnapshot(
      wallets: wallets,
      transactions: transactions,
      endExclusive: end,
      targetCurrency: 'USD',
      rates: rates,
    );
    expect(snapshot.walletBalances, {'vnd': 989450000, 'usd': 5000});
    // 9,894,500 VND / 26,317 = USD 375.97.
    expect(snapshot.netWorthCents, 37597 + 5000);
    expect(
        buildWalletNetWorthSeries(
          wallets: wallets,
          transactions: transactions,
          endsExclusive: [end],
          targetCurrency: 'USD',
          rates: rates,
        ),
        [snapshot.netWorthCents]);
  });

  test('debt repayment transfers reduce debt without creating income', () {
    final debt = wallet(id: 'debt', opening: -10000);
    expect(WalletEntity.fromJson(debt.toJson()).openingBalanceCents, -10000);
    final snapshot = buildWalletSnapshot(
      wallets: [wallet(id: 'cash', opening: 20000), debt],
      transactions: buildWalletTransferFeedEntries(transferJson: {
        'id': 'repayment',
        'from_account_id': 'cash',
        'to_account_id': 'debt',
        'amount_cents': 2500,
        'currency': 'USD',
        'date': '2026-10-06',
      }, fallbackUserId: 'user-1'),
      endExclusive: DateTime(2026, 11),
    );
    expect(snapshot.walletBalances, {'cash': 17500, 'debt': -7500});
    expect(snapshot.netWorthCents, 10000);
    expect(snapshot.totalIncomeCents, 0);
    expect(snapshot.totalSpentCents, 0);
    expect(
        retargetWalletBalanceForOpeningChange(
          previousOpeningBalanceCents: -10000,
          nextOpeningBalanceCents: -20000,
          currentBalanceCents: -7500,
        ),
        -17500);
  });

  for (final repayment in [0, 2500, 10000, 12500]) {
    test('debt balance remains signed after repayment of $repayment', () {
      final snapshot = buildWalletSnapshot(
        wallets: [wallet(id: 'debt', opening: -10000)],
        transactions: [
          tx(
              id: 'payment',
              date: DateTime(2026, 10, 6),
              cents: repayment,
              type: 'income',
              walletId: 'debt'),
        ],
        endExclusive: DateTime(2026, 11),
      );
      expect(snapshot.walletBalances['debt'], -10000 + repayment);
      expect(snapshot.netWorthCents, -10000 + repayment);
    });
  }

  test(
      'external transfers count as income and spending while own-wallet pair only moves balances',
      () {
    final date = DateTime(2026, 10, 6);
    final snapshot = buildWalletSnapshot(
      wallets: [wallet(id: 'w1', opening: 10000), wallet(id: 'w2', opening: 0)],
      transactions: [
        tx(
                id: 'received',
                date: date,
                cents: 600,
                type: 'income',
                walletId: 'w1')
            .copyWith(category: 'transfers'),
        tx(id: 'sent', date: date, cents: 1000, type: 'expense', walletId: 'w1')
            .copyWith(category: 'transfers'),
        ...buildWalletTransferFeedEntries(transferJson: {
          'id': 'own-transfer',
          'from_account_id': 'w1',
          'to_account_id': 'w2',
          'amount_cents': 200,
          'currency': 'USD',
          'date': '2026-10-06',
        }, fallbackUserId: 'user-1'),
      ],
      endExclusive: DateTime(2026, 11, 1),
      periodStart: DateTime(2026, 10, 1),
    );
    expect(snapshot.totalIncomeCents, 600);
    expect(snapshot.totalSpentCents, 1000);
    expect(snapshot.walletBalances, {'w1': 9400, 'w2': 200});
    expect(snapshot.netWorthCents, 9600);
  });

  test('buildWalletSnapshot is cumulative through selected month end', () {
    final wallets = [wallet(id: 'w1', opening: 10000, isDefault: true)];
    final transactions = [
      tx(
          id: 'i1',
          date: DateTime(2026, 3, 10),
          cents: 5000,
          type: 'income',
          walletId: 'w1'),
      tx(
          id: 'e1',
          date: DateTime(2026, 4, 10),
          cents: 2000,
          type: 'expense',
          walletId: 'w1'),
      tx(
          id: 'e2',
          date: DateTime(2026, 5, 1),
          cents: 9999,
          type: 'expense',
          walletId: 'w1'),
    ];

    final snapshot = buildWalletSnapshot(
      wallets: wallets,
      transactions: transactions,
      endExclusive: DateTime(2026, 5, 1),
    );

    expect(snapshot.totalIncomeCents, 5000);
    expect(snapshot.totalSpentCents, 2000);
    expect(snapshot.walletBalances['w1'], 13000);
    expect(snapshot.netWorthCents, 13000);
  });

  test('current snapshot preserves an authoritative provider zero', () {
    final snapshot = buildWalletSnapshot(
      wallets: [
        wallet(
          id: 'paypal',
          opening: 0,
          current: 0,
          hasProviderBalance: true,
        ),
      ],
      transactions: [
        tx(
          id: 'income',
          date: DateTime(2026, 9, 1),
          cents: 8988000,
          type: 'income',
          walletId: 'paypal',
        ),
        tx(
          id: 'expense',
          date: DateTime(2026, 9, 2),
          cents: 2018876,
          type: 'expense',
          walletId: 'paypal',
        ),
      ],
      endExclusive: DateTime(2026, 10, 1),
      useAuthoritativeCurrentBalances: true,
    );

    expect(snapshot.walletBalances['paypal'], 0);
  });

  test('PayPal ledger fallback adds income and subtracts expenses', () {
    final snapshot = buildWalletSnapshot(
      wallets: [wallet(id: 'paypal', opening: 0)],
      transactions: [
        tx(
          id: 'income',
          date: DateTime(2026, 9, 1),
          cents: 8988000,
          type: 'income',
          walletId: 'paypal',
        ),
        tx(
          id: 'expense',
          date: DateTime(2026, 9, 2),
          cents: 2018876,
          type: 'expense',
          walletId: 'paypal',
        ),
      ],
      endExclusive: DateTime(2026, 10, 1),
    );

    expect(snapshot.walletBalances['paypal'], 6969124);
    expect(snapshot.walletBalances['paypal'], isNot(-6969124));
  });

  test('current provider balance applies an optimistic create once', () {
    final optimistic = tx(
      id: 'optimistic_create',
      date: DateTime(2026, 9, 3),
      cents: 1500,
      type: 'expense',
      walletId: 'paypal',
    );
    final snapshot = buildWalletSnapshot(
      wallets: [
        wallet(
          id: 'paypal',
          opening: 0,
          current: 0,
          hasProviderBalance: true,
        ),
      ],
      transactions: [optimistic],
      endExclusive: DateTime(2026, 10, 1),
      useAuthoritativeCurrentBalances: true,
      authoritativeBalancePendingTransactions: [optimistic],
    );

    expect(snapshot.walletBalances['paypal'], -1500);
  });

  test(
      'current provider balance applies a provenance-approved non-prefixed create',
      () {
    final pendingIncome = tx(
      id: 'client-record-income-1',
      date: DateTime(2026, 9, 3),
      cents: 2500,
      type: 'income',
      walletId: 'paypal',
    );
    final snapshot = buildWalletSnapshot(
      wallets: [
        wallet(
          id: 'paypal',
          opening: 0,
          current: 0,
          hasProviderBalance: true,
        ),
      ],
      transactions: [pendingIncome],
      endExclusive: DateTime(2026, 10, 1),
      useAuthoritativeCurrentBalances: true,
      authoritativeBalancePendingTransactions: [pendingIncome],
    );

    expect(snapshot.walletBalances['paypal'], 2500);
  });

  test('current snapshot preserves signed provider balances exactly once', () {
    final snapshot = buildWalletSnapshot(
      wallets: [
        wallet(
          id: 'positive',
          opening: 1000,
          current: 2500,
          hasProviderBalance: true,
        ),
        wallet(
          id: 'credit',
          opening: 0,
          current: -4200,
          hasProviderBalance: true,
        ),
      ],
      transactions: const [],
      endExclusive: DateTime(2026, 10, 1),
      useAuthoritativeCurrentBalances: true,
    );

    expect(snapshot.walletBalances['positive'], 2500);
    expect(snapshot.walletBalances['credit'], -4200);
    expect(snapshot.netWorthCents, -1700);
  });

  test('absent provider balance keeps manual ledger reconstruction', () {
    final snapshot = buildWalletSnapshot(
      wallets: [wallet(id: 'manual', opening: 10000, current: 90000)],
      transactions: [
        tx(
          id: 'expense',
          date: DateTime(2026, 9, 2),
          cents: 2500,
          type: 'expense',
          walletId: 'manual',
        ),
      ],
      endExclusive: DateTime(2026, 10, 1),
      useAuthoritativeCurrentBalances: true,
    );

    expect(snapshot.walletBalances['manual'], 7500);
  });

  group("a bank wallet's past", () {
    ExpenseEntry imported(String id, DateTime date, int cents,
            {String type = 'expense', bool isFinal = true}) =>
        tx(
          id: id,
          date: date,
          cents: cents,
          type: type,
          walletId: 'bank',
          bankAccountId: 'account-1',
          analyticsIsFinal: isFinal,
        );
    final cash = wallet(id: 'cash', opening: 50000);
    WalletEntity bank({DateTime? start, bool excluded = false}) => wallet(
          id: 'bank',
          // A new bank wallet is created with 0.
          opening: 0,
          current: 200000,
          hasProviderBalance: true,
          linkedBankAccountId: 'account-1',
          bankHistoryStart: start,
          excludeFromAnalytics: excluded,
        );
    final rows = [
      imported('first', DateTime(2026, 10, 5), 300),
      imported('salary', DateTime(2026, 11, 20), 50000, type: 'income'),
      imported('rent', DateTime(2026, 12, 1), 20000),
      imported('pending', DateTime(2026, 12, 9), 777, isFinal: false),
      // Added in the app: the bank's balance never moved for these.
      tx(
          id: 'by-hand',
          date: DateTime(2026, 12, 5),
          cents: 9900,
          type: 'expense',
          walletId: 'bank'),
      tx(
          id: 'transfer:t1:out',
          date: DateTime(2026, 12, 6),
          cents: 4000,
          type: 'expense',
          walletId: 'bank'),
      tx(
          id: 'cash-1',
          date: DateTime(2026, 8, 2),
          cents: 1000,
          type: 'expense',
          walletId: 'cash'),
    ];

    test("is worked back from today's bank balance", () {
      WalletSnapshot at(DateTime end) => buildWalletSnapshot(
            wallets: [bank(start: DateTime(2026, 10, 5)), cash],
            transactions: rows,
            endExclusive: end,
          );

      final november = at(DateTime(2026, 12, 1));
      expect(november.walletBalances, {'bank': 220000, 'cash': 49000});
      expect(november.netWorthCents, 269000);
      expect(november.hasNetWorth, isTrue);
      expect(at(DateTime(2026, 11, 1)).walletBalances['bank'], 170000);
      expect(at(DateTime(2026, 10, 6)).walletBalances['bank'], 170000);
    });

    test('has no figure before the first imported entry', () {
      WalletSnapshot september({bool excluded = false}) => buildWalletSnapshot(
            wallets: [
              bank(start: DateTime(2026, 10, 5), excluded: excluded),
              cash
            ],
            transactions: rows,
            endExclusive: DateTime(2026, 10, 1),
          );

      expect(september().walletBalances, {'cash': 49000});
      expect(september().walletsWithoutBalance, {'bank'});
      expect(september().hasNetWorth, isFalse);
      // A wallet left out of the total doesn't hide it.
      expect(september(excluded: true).walletsWithoutBalance, {'bank'});
      expect(september(excluded: true).hasNetWorth, isTrue);
      expect(september(excluded: true).netWorthCents, 49000);
      expect(
        buildWalletNetWorthSeries(
          wallets: [bank(start: DateTime(2026, 10, 5)), cash],
          transactions: rows,
          endsExclusive: [
            DateTime(2026, 9, 1),
            DateTime(2026, 10, 1),
            DateTime(2026, 11, 1),
            DateTime(2026, 12, 1),
          ],
        ),
        [null, null, 219000, 269000],
      );
    });

    test('starts with the first imported row when the server names no start',
        () {
      WalletSnapshot at(DateTime end) => buildWalletSnapshot(
          wallets: [bank()], transactions: rows, endExclusive: end);

      expect(at(DateTime(2026, 11, 1)).walletBalances, {'bank': 170000});
      expect(at(DateTime(2026, 10, 1)).hasNetWorth, isFalse);
    });

    test('still counts the rows imported before the bank was reconnected', () {
      final snapshot = buildWalletSnapshot(
        wallets: [bank(start: DateTime(2026, 9, 3))],
        transactions: [
          // Imported by the earlier link: these name no bank account any more.
          tx(
              id: 'old-1',
              date: DateTime(2026, 9, 3),
              cents: 500,
              type: 'expense',
              walletId: 'bank'),
          tx(
              id: 'old-2',
              date: DateTime(2026, 10, 20),
              cents: 700,
              type: 'expense',
              walletId: 'bank'),
          tx(
              id: 'transfer:t2:out',
              date: DateTime(2026, 10, 21),
              cents: 60,
              type: 'expense',
              walletId: 'bank'),
          imported('new', DateTime(2026, 11, 15), 900),
          tx(
              id: 'by-hand',
              date: DateTime(2026, 11, 16),
              cents: 40,
              type: 'expense',
              walletId: 'bank'),
        ],
        endExclusive: DateTime(2026, 10, 1),
      );

      expect(snapshot.walletBalances['bank'], 201600);
    });
  });

  test(
      'wallet balance applies bound expenses, income, and recurring occurrences',
      () {
    final snapshot = buildWalletSnapshot(
      wallets: [wallet(id: 'w1', opening: 500000, isDefault: true)],
      transactions: [
        tx(
          id: 'expense-10',
          date: DateTime(2026, 8, 1),
          cents: 1000,
          type: 'expense',
          walletId: 'w1',
        ),
        tx(
          id: 'projected-recurring-200',
          date: DateTime(2026, 8, 2),
          cents: 20000,
          type: 'expense',
          walletId: 'w1',
        ),
        tx(
          id: 'income-50',
          date: DateTime(2026, 8, 3),
          cents: 5000,
          type: 'income',
          walletId: 'w1',
        ),
        tx(
          id: 'other-wallet',
          date: DateTime(2026, 8, 3),
          cents: 9000,
          type: 'expense',
          walletId: 'w2',
        ),
      ],
      endExclusive: DateTime(2026, 8, 4),
    );

    expect(snapshot.walletBalances['w1'], 484000);
  });

  test('buildWalletSnapshot limits income and spend to selected cycle', () {
    final wallets = [wallet(id: 'w1', opening: 10000, isDefault: true)];
    final transactions = [
      tx(
        id: 'prior-income',
        date: DateTime(2026, 7, 10),
        cents: 5000,
        type: 'income',
        walletId: 'w1',
      ),
      tx(
        id: 'in-cycle-expense',
        date: DateTime(2026, 7, 25),
        cents: 2000,
        type: 'expense',
        walletId: 'w1',
      ),
      tx(
        id: 'after-cycle',
        date: DateTime(2026, 8, 25),
        cents: 9999,
        type: 'expense',
        walletId: 'w1',
      ),
    ];

    final snapshot = buildWalletSnapshot(
      wallets: wallets,
      transactions: transactions,
      periodStart: DateTime(2026, 7, 25),
      endExclusive: DateTime(2026, 8, 25),
    );

    expect(snapshot.totalIncomeCents, 0);
    expect(snapshot.totalSpentCents, 2000);
    expect(snapshot.walletBalances['w1'], 13000);
    expect(snapshot.netWorthCents, 13000);
  });

  test('pending bank transactions do not change wallet totals or balance', () {
    final snapshot = buildWalletSnapshot(
      wallets: [wallet(id: 'w1', opening: 10000, isDefault: true)],
      transactions: [
        tx(
          id: 'pending',
          date: DateTime(2026, 7, 10),
          cents: 3000,
          type: 'expense',
          walletId: 'w1',
          analyticsIsFinal: false,
        ),
      ],
      endExclusive: DateTime(2026, 8, 1),
    );

    expect(snapshot.totalSpentCents, 0);
    expect(snapshot.walletBalances['w1'], 10000);
  });

  test('buildWalletAvailableMonths uses custom financial cycle anchors', () {
    final months = buildWalletAvailableMonths(
      now: DateTime(2026, 8, 10),
      financialMonthStartDay: 25,
      transactions: [
        tx(id: 'm1', date: DateTime(2026, 6, 1), cents: 100, type: 'expense'),
      ],
    );

    expect(months, [
      DateTime(2026, 7, 25),
      DateTime(2026, 6, 25),
      DateTime(2026, 5, 25),
    ]);
  });

  test(
      'filterWalletTransactions applies scope, currency and recurring exclusion',
      () {
    final filtered = filterWalletTransactions(
      allExpenses: [
        tx(
            id: 'ok',
            date: DateTime(2026, 4, 1),
            cents: 1000,
            type: 'expense',
            currency: 'USD'),
        tx(
            id: 'rec',
            date: DateTime(2026, 4, 1),
            cents: 1000,
            type: 'expense',
            currency: 'USD',
            isRecurring: true),
        tx(
            id: 'eur',
            date: DateTime(2026, 4, 1),
            cents: 1000,
            type: 'expense',
            currency: 'EUR'),
        tx(
            id: 'hh',
            date: DateTime(2026, 4, 1),
            cents: 1000,
            type: 'expense',
            currency: 'USD',
            householdId: 'h1'),
      ],
      scope: personalScope(),
      selectedCurrency: 'USD',
    );

    expect(filtered.map((e) => e.id).toList(), ['ok']);
  });

  test('buildWalletSnapshot keeps null wallet transactions unassigned', () {
    final wallets = [
      wallet(id: 'sys', opening: 10000, isSystem: true),
      wallet(id: 'd1', opening: 20000, isDefault: true),
    ];
    final snapshot = buildWalletSnapshot(
      wallets: wallets,
      transactions: [
        tx(id: 'x1', date: DateTime(2026, 4, 5), cents: 3000, type: 'expense'),
      ],
      endExclusive: DateTime(2026, 5, 1),
    );

    expect(snapshot.totalSpentCents, 3000);
    expect(snapshot.walletBalances['sys'], 10000);
    expect(snapshot.walletBalances['d1'], 20000);
    expect(snapshot.netWorthCents, 30000);
  });

  test('buildWalletSnapshot excludes flagged wallet from all header metrics',
      () {
    final snapshot = buildWalletSnapshot(
      wallets: [
        wallet(id: 'included', opening: 10000),
        wallet(
          id: 'excluded',
          opening: 50000,
          excludeFromAnalytics: true,
        ),
      ],
      transactions: [
        tx(
          id: 'included-income',
          date: DateTime(2026, 4, 5),
          cents: 3000,
          type: 'income',
          walletId: 'included',
        ),
        tx(
          id: 'excluded-expense',
          date: DateTime(2026, 4, 6),
          cents: 2000,
          type: 'expense',
          walletId: 'excluded',
        ),
        tx(
          id: 'unassigned-expense',
          date: DateTime(2026, 4, 7),
          cents: 500,
          type: 'expense',
        ),
      ],
      endExclusive: DateTime(2026, 5, 1),
    );

    expect(snapshot.totalIncomeCents, 3000);
    expect(snapshot.totalSpentCents, 500);
    expect(snapshot.walletBalances['included'], 13000);
    expect(snapshot.walletBalances['excluded'], 48000);
    expect(snapshot.netWorthCents, 13000);
  });

  test('retargetWalletBalance preserves transaction delta when opening changes',
      () {
    final nextBalance = retargetWalletBalanceForOpeningChange(
      previousOpeningBalanceCents: 0,
      nextOpeningBalanceCents: 100000,
      currentBalanceCents: -2000,
    );

    expect(nextBalance, 98000);
  });

  test('buildWalletAvailableMonths returns earliest to current shape', () {
    final months = buildWalletAvailableMonths(
      now: DateTime(2026, 4, 20),
      transactions: [
        tx(id: 'm1', date: DateTime(2026, 2, 10), cents: 100, type: 'expense'),
        tx(
            id: 'future',
            date: DateTime(2026, 7, 10),
            cents: 100,
            type: 'expense'),
      ],
    );

    expect(months, [
      DateTime(2026, 4, 1),
      DateTime(2026, 3, 1),
      DateTime(2026, 2, 1),
    ]);
  });

  test('the net worth series equals a snapshot per month, for any history', () {
    final random = Random(20261211);
    T pick<T>(List<T> values) => values[random.nextInt(values.length)];
    const currencies = ['USD', 'EUR', 'SGD'];
    const rates = CurrencyRateTable(
      baseCurrency: 'USD',
      rates: {'USD': 1, 'EUR': 0.853, 'SGD': 1.347},
    );

    for (var round = 0; round < 40; round++) {
      final wallets = [
        for (var index = 0; index < 1 + random.nextInt(5); index++)
          WalletEntity(
            id: 'wallet-$index',
            userId: 'user-1',
            householdId: null,
            name: 'Wallet $index',
            icon: 'wallet',
            color: '#6B7280',
            currency: pick(currencies),
            openingBalanceCents: random.nextInt(200000) - 50000,
            goalAmountCents: null,
            isDefault: index == 0,
            isSystem: false,
            isArchived: false,
            currentBalanceCents: random.nextInt(200000),
            hasProviderBalance: random.nextInt(4) == 0,
            linkedBankAccountId: pick<String?>([null, 'account-$index']),
            bankHistoryStart: pick<DateTime?>([
              null,
              DateTime(2024, 1, 1).add(Duration(days: random.nextInt(500))),
            ]),
            excludeFromAnalytics: random.nextInt(4) == 0,
          ),
      ];
      final transactions = [
        for (var index = 0; index < random.nextInt(400); index++)
          ExpenseEntry(
            id: 'tx-$index',
            userId: 'user-1',
            date: DateTime(2024, 1, 1).add(
              Duration(days: random.nextInt(900)),
            ),
            amountCents: random.nextInt(90000) * (random.nextInt(9) == 0 ? -1 : 1),
            // Null, a wallet's own currency, or one that does not match it.
            currency: pick<String?>([null, ...currencies]),
            createdAt: DateTime(2024),
            bankAccountId: pick<String?>([
              null,
              for (var wallet = 0; wallet < 5; wallet++) 'account-$wallet',
            ]),
            // No wallet, an unknown wallet, or one of the wallets.
            walletId: pick<String?>([
              null,
              'unknown',
              ...wallets.map((wallet) => wallet.id),
              ...wallets.map((wallet) => wallet.id),
            ]),
            type: pick<String?>(['expense', 'income', 'Income', null]),
            analyticsIsFinal: random.nextInt(10) != 0,
          ),
      ];
      // Ends in no particular order, with repeats and ends outside the data.
      final ends = [
        for (var index = 0; index < 1 + random.nextInt(40); index++)
          DateTime(2023, 12, 1).add(Duration(days: random.nextInt(1000))),
      ];
      if (ends.length > 2) ends.add(ends.first);

      for (final target in [null, 'EUR']) {
        final series = buildWalletNetWorthSeries(
          wallets: wallets,
          transactions: transactions,
          endsExclusive: ends,
          targetCurrency: target,
          rates: target == null ? null : rates,
        );
        final snapshots = [
          for (final end in ends)
            buildWalletSnapshot(
              wallets: wallets,
              transactions: transactions,
              endExclusive: end,
              targetCurrency: target,
              rates: target == null ? null : rates,
            ),
        ];
        expect(series, [
          for (final snapshot in snapshots)
            snapshot.hasNetWorth ? snapshot.netWorthCents : null,
        ], reason: 'round $round, target $target');
      }
    }
    expect(
      buildWalletNetWorthSeries(
        wallets: const [],
        transactions: const [],
        endsExclusive: const [],
      ),
      isEmpty,
    );
  });
}
