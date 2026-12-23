import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_snapshot_math.dart';

const _user = 'user-1';
const _space = 'space-1';

/// The narrow ledger read must give the wallet arithmetic exactly what the
/// full read gives it: same rows, same balances, same totals, to the cent.
void main() {
  late MonekoDatabase database;

  setUp(() {
    database = MonekoDatabase.inMemory();
    database.bindTransactionSession(_user);
  });
  tearDown(() => database.close());

  test('wallet results are identical with the narrow ledger read', () async {
    final random = Random(20261212);
    T pick<T>(List<T> values) => values[random.nextInt(values.length)];
    const currencies = ['EUR', 'USD', 'SGD', 'JPY'];
    final wallets = [
      for (var index = 0; index < 6; index++)
        WalletEntity(
          id: 'wallet-$index',
          userId: _user,
          householdId: null,
          name: 'Wallet $index',
          icon: 'wallet',
          color: '#6B7280',
          currency: currencies[index % currencies.length],
          openingBalanceCents: random.nextInt(500000) - 100000,
          goalAmountCents: null,
          isDefault: index == 0,
          isSystem: false,
          isArchived: false,
          currentBalanceCents: random.nextInt(500000),
          hasProviderBalance: index == 3,
          linkedBankAccountId: index == 3 ? 'bank-account' : null,
          excludeFromAnalytics: index == 5,
        ),
    ];

    final synced = <ExpenseEntry>[];
    for (var index = 0; index < 3000; index++) {
      final isTransfer = index % 17 == 0;
      final type = pick(['expense', 'expense', 'income', 'Income']);
      final final_ = random.nextInt(12) != 0;
      final created = DateTime.utc(
        2024,
        1,
        1,
      ).add(Duration(minutes: random.nextInt(60 * 24 * 900)));
      final currency = pick<String?>([...currencies, null]);
      synced.add(
        ExpenseEntry(
          id: isTransfer
              ? 'transfer:${index.toString().padLeft(8, '0')}:${pick(['in', 'out'])}'
              : '${index.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-000000000000',
          userId: pick([_user, _user, 'user-2']),
          householdId: random.nextInt(5) == 0 ? _space : null,
          date: DateTime(created.year, created.month, created.day),
          createdAt: created,
          updatedAt: created,
          amountCents:
              random.nextInt(250000) * (random.nextInt(15) == 0 ? -1 : 1),
          currency: currency,
          category: pick(['food', 'rent', 'transfers', null]),
          bankAccountId: pick<String?>([null, 'bank-account']),
          walletId: pick<String?>([
            null,
            'unknown-wallet',
            ...wallets.map((wallet) => wallet.id),
          ]),
          type: isTransfer ? pick(['income', 'expense']) : type,
          analyticsIsFinal: final_,
          analyticsSpendingMultiplier: isTransfer
              ? 0
              : pick<int?>([null, 1, 1, -1, 0]),
          analyticsCountsTowardIncome: isTransfer
              ? false
              : pick<bool?>([null, true, false]),
          isRecurring: random.nextInt(40) == 0,
          rawText: 'Row $index with some text to decode',
          breakdown: index % 5 == 0 ? const ['a 1.00', 'b 2.00'] : null,
          merchant: 'Merchant ${index % 90}',
        ),
      );
    }
    await database.upsertTransactions(synced);
    // Pending local rows count; failed ones do not.
    for (var index = 0; index < 20; index++) {
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: 'optimistic_$index',
          userId: _user,
          date: DateTime(2026, 11, 1 + index),
          createdAt: DateTime.utc(2026, 11, 1 + index),
          amountCents: 1000 + index,
          currency: pick(currencies),
          walletId: pick(wallets).id,
          type: pick(['expense', 'income']),
        ),
        clientMutationId: 'mutation-$index',
        operation: 'create',
        payload: {'functionName': 'save-expense', 'userId': _user},
      );
    }

    const rates = CurrencyRateTable(
      baseCurrency: 'USD',
      rates: {'USD': 1, 'EUR': 0.8531, 'SGD': 1.3427, 'JPY': 151.37},
    );
    for (final householdId in [null, _space]) {
      final query = LocalTransactionsFeedQuery(
        userId: _user,
        householdId: householdId,
        pageSize: 500,
      );
      final full = await database.getTransactionsFeedItems(query);
      final narrow = await database.getTransactionsLedgerItems(query);
      expect(narrow.map((entry) => entry.id), full.map((entry) => entry.id));
      expect(full.length, greaterThan(100));

      final scope = HouseholdScope(
        viewMode: householdId == null ? ViewMode.personal : ViewMode.household,
        selected: SelectedHouseholdState(householdId: householdId),
        portfolioHouseholdIds: const {},
      );
      for (final selection in <List<String>?>[
        null,
        ['EUR'],
        ['EUR', 'USD', 'JPY'],
      ]) {
        for (final target in ['EUR', 'USD', 'JPY']) {
          List<ExpenseEntry> filter(List<ExpenseEntry> rows) =>
              filterWalletTransactions(
                allExpenses: rows,
                scope: scope,
                selectedCurrency: target,
                selectedCurrencies: selection,
              );
          final fullRows = filter(full);
          final narrowRows = filter(narrow);
          expect(
            narrowRows.map((entry) => entry.id),
            fullRows.map((entry) => entry.id),
          );
          final ends = [
            for (var month = 0; month < 36; month += 5)
              DateTime(2024, 1 + month, 1),
          ];
          for (final end in ends) {
            for (final authoritative in [false, true]) {
              WalletSnapshot snapshot(List<ExpenseEntry> rows) =>
                  buildWalletSnapshot(
                    wallets: wallets,
                    transactions: rows,
                    endExclusive: end,
                    periodStart: DateTime(end.year, end.month - 1, 1),
                    periodEndExclusive: end,
                    targetCurrency: target,
                    rates: rates,
                    useAuthoritativeCurrentBalances: authoritative,
                  );
              final expected = snapshot(fullRows);
              final actual = snapshot(narrowRows);
              expect(actual.walletBalances, expected.walletBalances);
              expect(actual.netWorthCents, expected.netWorthCents);
              expect(actual.totalSpentCents, expected.totalSpentCents);
              expect(actual.totalIncomeCents, expected.totalIncomeCents);
            }
          }
          expect(
            buildWalletNetWorthSeries(
              wallets: wallets,
              transactions: narrowRows,
              endsExclusive: ends,
              targetCurrency: target,
              rates: rates,
            ),
            buildWalletNetWorthSeries(
              wallets: wallets,
              transactions: fullRows,
              endsExclusive: ends,
              targetCurrency: target,
              rates: rates,
            ),
          );
          expect(
            buildWalletAvailableMonths(
              now: DateTime(2026, 12, 12),
              transactions: narrowRows,
              financialMonthStartDay: 15,
            ),
            buildWalletAvailableMonths(
              now: DateTime(2026, 12, 12),
              transactions: fullRows,
              financialMonthStartDay: 15,
            ),
          );
        }
      }
    }
  });
}
