import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The Wallets month snapshot shows queued transfer creates, edits and deletes
// before the server confirms them: each leg moves its own wallet (the
// received principal on the destination), principals are never income or
// spending, the fee is spending. Balances and net worth are in the display
// currency, as the snapshot's are. Nothing is counted twice once the server
// confirms, and a terminal rejection puts the cached snapshot back.

const _transfer = '00000000-0000-4000-8000-0000000000a1';
final _month = DateTime(2026, 4, 1);

WalletEntity _wallet(String id, String currency, int opening) => WalletEntity(
  id: id,
  userId: 'user-1',
  householdId: null,
  name: id,
  icon: 'wallet',
  color: '#6B7280',
  currency: currency,
  openingBalanceCents: opening,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: opening,
);

Map<String, dynamic> _transferJson(
  String id, {
  String to = 'w2',
  int amount = 3000,
  String toCurrency = 'USD',
  int? received,
  String rate = '1',
  int fee = 0,
  String? feeId,
}) => {
  'id': id,
  'from_account_id': 'w1',
  'to_account_id': to,
  'amount_cents': amount,
  'currency': 'USD',
  'to_amount_cents': received ?? amount,
  'to_currency': toCurrency,
  'exchange_rate': rate,
  'fee_amount_cents': fee,
  'fee_expense_id': fee > 0 ? feeId : null,
  'transfer_contract_version': 2,
  'date': '2026-04-12',
  'created_by_user_id': 'user-1',
};

List<ExpenseEntry> _rows(Map<String, dynamic> json) =>
    buildWalletTransferFeedEntries(
      transferJson: json,
      fallbackUserId: 'user-1',
    );

class _Harness {
  _Harness(this.database, this.container, this.scope);

  final MonekoDatabase database;
  final ProviderContainer container;
  final WalletsScopeQuery scope;

  WalletsMonthSnapshot get snapshot => container
      .read(walletsPageStateProvider(scope))
      .requireValue
      .displayedSnapshot!;

  Future<void> settle() => pumpEventQueue();

  List<int> numbers(List<String> wallets) => [
    for (final wallet in wallets) snapshot.walletBalances[wallet] ?? 0,
    snapshot.netWorthCents,
    snapshot.spentTotalCents,
    snapshot.incomeTotalCents,
  ];
}

/// An offline Wallets page whose cached snapshot is [balances] (display
/// currency USD) over [wallets], with [selected] currencies.
Future<_Harness> _open(
  List<WalletEntity> wallets,
  Map<String, int> balances, {
  List<String> selected = const ['USD'],
}) async {
  final database = MonekoDatabase.inMemory();
  addTearDown(database.close);
  final scope = WalletsScopeQuery(
    userId: 'user-1',
    householdId: null,
    selectedCurrency: 'USD',
    selectedCurrencies: selected,
    currentMonthStart: _month,
  );
  final container = ProviderContainer(
    overrides: [
      appPreferredTimezoneProvider.overrideWith((ref) => null),
      walletAuthHeadersProvider.overrideWith(
        (ref) => const {'Authorization': 'Bearer test'},
      ),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      localDatabaseProvider.overrideWith((ref) async => database),
      currencyRateTableProvider.overrideWith(
        (ref) async => const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 0.8},
        ),
      ),
      householdScopeProvider.overrideWithValue(
        const HouseholdScope(
          viewMode: ViewMode.personal,
          selected: SelectedHouseholdState(),
          portfolioHouseholdIds: <String>{},
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.read(walletsListSessionCacheProvider.notifier).state = {
    walletsListCacheKey(
      userId: scope.userId,
      householdId: scope.householdId,
      selectedCurrency: scope.selectedCurrency,
      selectedCurrencies: scope.normalizedSelectedCurrencies,
      currentMonthStart: scope.currentMonthStart,
    ): wallets,
  };
  final netWorth = balances.values.fold<int>(0, (sum, value) => sum + value);
  container.read(walletsPageStateSessionCacheProvider.notifier).state = {
    walletsPageStateCacheKey(scope): WalletsPageState(
      history: WalletsHistorySummary(
        availableMonths: [_month],
        netWorthSeries: [
          WalletNetWorthPoint(monthStart: _month, netWorthCents: netWorth),
        ],
      ),
      visibleMonths: [_month],
      selectedMonthStart: _month,
      cachedSnapshotsByMonth: {
        _month: WalletsMonthSnapshot(
          monthStart: _month,
          monthEndExclusive: DateTime(2026, 5, 1),
          incomeTotalCents: 0,
          spentTotalCents: 0,
          netWorthCents: netWorth,
          walletBalances: balances,
        ),
      },
      loadingMonths: const <DateTime>{},
      monthErrorsByMonth: const <DateTime, Object>{},
      lastResolvedSelectedMonthStart: _month,
    ),
  };
  final network = container.listen(networkReachabilityProvider, (_, __) {});
  addTearDown(network.close);
  await container.read(localDatabaseProvider.future);
  await container.read(networkReachabilityProvider.future);
  final page = container.listen(walletsPageStateProvider(scope), (_, __) {});
  addTearDown(page.close);
  await container.read(walletsPageStateProvider(scope).future);
  await pumpEventQueue();
  return _Harness(database, container, scope);
}

final _usd = [_wallet('w1', 'USD', 10000), _wallet('w2', 'USD', 0)];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'test-anon-key',
      );
    } catch (_) {
      // Another test file may have initialized the singleton.
    }
  });

  group('a confirmed same-currency transfer of 30.00', () {
    // The server snapshot already includes it: w1 70.00, w2 30.00.
    Future<(_Harness, List<ExpenseEntry>)> stored() async {
      final harness = await _open(_usd, {'w1': 7000, 'w2': 3000});
      final rows = _rows(_transferJson(_transfer));
      await harness.database.upsertTransactions(rows);
      await harness.settle();
      expect(harness.numbers(['w1', 'w2']), [7000, 3000, 10000, 0, 0]);
      return (harness, rows);
    }

    Future<void> edit(_Harness harness, List<ExpenseEntry> rows) async {
      // 30.00 -> 35.00 with a 1.00 fee, queued.
      await harness.database.writeOptimisticWalletTransferUpdate(
        originalEntries: rows,
        updatedEntries: _rows(_transferJson(_transfer, amount: 3500, fee: 100)),
        clientMutationId: 'edit-1',
        transferId: _transfer,
        payload: {
          'functionName': 'update-wallet-transfer',
          'requestBody': {'transferId': _transfer},
        },
      );
      await harness.settle();
    }

    test(
      'a queued edit moves both wallets, the fee is spending; a retryable failure keeps it; confirmation does not count it twice',
      () async {
        final (harness, rows) = await stored();
        await edit(harness, rows);
        // w1 -5.00 more and -1.00 fee; w2 +5.00; the fee alone is spending.
        expect(harness.numbers(['w1', 'w2']), [6400, 3500, 9900, 100, 0]);

        await harness.database.markMutationFailed(
          clientMutationId: 'edit-1',
          error: 'offline',
          retryAfter: DateTime.now().add(const Duration(minutes: 1)),
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'w2']), [6400, 3500, 9900, 100, 0]);

        await harness.database.markOptimisticWalletTransferMutationSynced(
          clientMutationId: 'edit-1',
          isDelete: false,
          savedEntries: _rows(
            _transferJson(_transfer, amount: 3500, fee: 100, feeId: 'fee-1'),
          ),
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'w2']), [6400, 3500, 9900, 100, 0]);
      },
    );

    test('a terminal rejection of the edit restores the snapshot', () async {
      final (harness, rows) = await stored();
      await edit(harness, rows);
      await harness.database.rollbackOptimisticWalletTransferMutation(
        originalEntries: rows,
        clientMutationId: 'edit-1',
        isDelete: false,
        error: StateError('VALIDATION_ERROR'),
      );
      await harness.settle();
      expect(harness.numbers(['w1', 'w2']), [7000, 3000, 10000, 0, 0]);
    });

    test(
      'a queued delete returns both wallets; a terminal rejection puts it back',
      () async {
        final (harness, rows) = await stored();
        await harness.database.writeOptimisticWalletTransferDelete(
          entries: rows,
          clientMutationId: 'delete-1',
          transferId: _transfer,
          payload: {
            'functionName': 'delete-wallet-transfer',
            'requestBody': {'transferId': _transfer},
          },
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'w2']), [10000, 0, 10000, 0, 0]);

        await harness.database.rollbackOptimisticWalletTransferMutation(
          originalEntries: rows,
          clientMutationId: 'delete-1',
          isDelete: true,
          error: StateError('VALIDATION_ERROR'),
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'w2']), [7000, 3000, 10000, 0, 0]);
      },
    );
  });

  group('a cross-currency transfer USD -> EUR (1 USD = 0.80 EUR)', () {
    final wallets = [_wallet('w1', 'USD', 50000), _wallet('eur', 'EUR', 0)];
    Map<String, dynamic> cross(
      String id, {
      int amount = 10000,
      int fee = 200,
    }) => _transferJson(
      id,
      to: 'eur',
      amount: amount,
      toCurrency: 'EUR',
      received: amount * 8 ~/ 10,
      rate: '0.8',
      fee: fee,
    );

    Future<void> create(_Harness harness, List<ExpenseEntry> rows) async {
      await harness.database.writeOptimisticWalletTransfer(
        entries: rows,
        clientMutationId: 'create-1',
        entityId: 'optimistic-transfer-x',
        payload: const {'functionName': 'create-wallet-transfer'},
      );
      await harness.settle();
    }

    test(
      'a queued create debits principal and fee, credits the received principal, and only the fee is spending',
      () async {
        final harness = await _open(
          wallets,
          {'w1': 50000, 'eur': 0},
          selected: ['USD', 'EUR'],
        );
        await create(harness, _rows(cross('optimistic-transfer-x')));
        // EUR 80.00 received is USD 100.00 in the display currency.
        expect(harness.numbers(['w1', 'eur']), [39800, 10000, 49800, 200, 0]);
      },
    );

    test(
      'an edit and then a delete of a create that is still queued never count it twice',
      () async {
        final harness = await _open(
          wallets,
          {'w1': 50000, 'eur': 0},
          selected: ['USD', 'EUR'],
        );
        final created = _rows(cross('optimistic-transfer-x'));
        await create(harness, created);
        await harness.database.writeOptimisticWalletTransferUpdate(
          originalEntries: created,
          updatedEntries: _rows(
            cross('optimistic-transfer-x', amount: 20000, fee: 300),
          ),
          clientMutationId: 'edit-1',
          transferId: 'optimistic-transfer-x',
          payload: {
            'functionName': 'update-wallet-transfer',
            'requestBody': {'transferId': 'optimistic-transfer-x'},
          },
        );
        await harness.settle();
        // Only the latest values: -200.00 -3.00 on w1, +EUR 160.00 (USD 200.00).
        expect(harness.numbers(['w1', 'eur']), [29700, 20000, 49700, 300, 0]);

        final edited = await harness.database.getWalletTransferEntries(
          'optimistic-transfer-x',
        );
        await harness.database.writeOptimisticWalletTransferDelete(
          entries: edited,
          clientMutationId: 'delete-1',
          transferId: 'optimistic-transfer-x',
          payload: {
            'functionName': 'delete-wallet-transfer',
            'requestBody': {'transferId': 'optimistic-transfer-x'},
          },
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'eur']), [50000, 0, 50000, 0, 0]);
      },
    );

    test(
      'an edit made from the stored rows of a queued create replaces it; a retryable failure keeps it',
      () async {
        final harness = await _open(
          wallets,
          {'w1': 50000, 'eur': 0},
          selected: ['USD', 'EUR'],
        );
        await create(harness, _rows(cross('optimistic-transfer-x')));
        // As WalletActions does: the rows on this device are the originals.
        final stored = await harness.database.getWalletTransferEntries(
          'optimistic-transfer-x',
        );
        expect(stored.map((row) => row.clientMutationId).toSet(), {'create-1'});
        await harness.database.writeOptimisticWalletTransferUpdate(
          originalEntries: stored,
          updatedEntries: _rows(
            cross('optimistic-transfer-x', amount: 20000, fee: 0),
          ),
          clientMutationId: 'edit-1',
          transferId: 'optimistic-transfer-x',
          payload: {
            'functionName': 'update-wallet-transfer',
            'requestBody': {'transferId': 'optimistic-transfer-x'},
          },
        );
        await harness.settle();
        // The fee removed, the principals replaced.
        expect(harness.numbers(['w1', 'eur']), [30000, 20000, 50000, 0, 0]);
        await harness.database.markMutationFailed(
          clientMutationId: 'edit-1',
          error: 'offline',
          retryAfter: DateTime.now().add(const Duration(minutes: 1)),
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'eur']), [30000, 20000, 50000, 0, 0]);
      },
    );

    test(
      'confirmation of the create does not count it twice; a rejected create is removed',
      () async {
        final harness = await _open(
          wallets,
          {'w1': 50000, 'eur': 0},
          selected: ['USD', 'EUR'],
        );
        final created = _rows(cross('optimistic-transfer-x'));
        await create(harness, created);
        await harness.database.replaceOptimisticWalletTransfer(
          optimisticIds: walletTransferFeedEntryIds('optimistic-transfer-x'),
          savedEntries: _rows({...cross(_transfer), 'fee_expense_id': 'fee-1'}),
          clientMutationId: 'create-1',
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'eur']), [39800, 10000, 49800, 200, 0]);

        final second = _rows(
          cross('optimistic-transfer-y', amount: 5000, fee: 0),
        );
        await harness.database.writeOptimisticWalletTransfer(
          entries: second,
          clientMutationId: 'create-2',
          entityId: 'optimistic-transfer-y',
          payload: const {'functionName': 'create-wallet-transfer'},
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'eur']), [34800, 15000, 49800, 200, 0]);
        await harness.database.rollbackOptimisticWalletTransfer(
          optimisticIds: walletTransferFeedEntryIds('optimistic-transfer-y'),
          clientMutationId: 'create-2',
          error: StateError('VALIDATION_ERROR'),
        );
        await harness.settle();
        expect(harness.numbers(['w1', 'eur']), [39800, 10000, 49800, 200, 0]);
      },
    );
  });

  // A create queued, then an edit queued, then the create syncs while the
  // edit still waits: the edit's rows and its rollback rows are renamed from
  // the optimistic ids to the stored ones. The transfer must count exactly
  // once before and after that rename, after the edit syncs, and after a
  // terminal rejection of the edit (which restores the synced create).
  for (final scenario in [
    (
      name: 'same currency',
      wallets: [_wallet('w1', 'USD', 10000), _wallet('w2', 'USD', 0)],
      to: 'w2',
      toCurrency: 'USD',
      rate: '1',
      selected: ['USD'],
    ),
    (
      name: 'cross currency',
      wallets: [_wallet('w1', 'USD', 50000), _wallet('w2', 'EUR', 0)],
      to: 'w2',
      toCurrency: 'EUR',
      rate: '0.8',
      selected: ['USD', 'EUR'],
    ),
  ]) {
    final opening = scenario.wallets.first.openingBalanceCents;
    final toDisplay = scenario.toCurrency == 'USD' ? 1.0 : 1 / 0.8;
    Map<String, dynamic> json(
      String id,
      int amount,
      int fee, {
      String? feeId,
    }) => _transferJson(
      id,
      to: scenario.to,
      amount: amount,
      toCurrency: scenario.toCurrency,
      received: scenario.toCurrency == 'USD' ? amount : amount * 8 ~/ 10,
      rate: scenario.rate,
      fee: fee,
      feeId: feeId,
    );
    // w1, w2, net worth, spent, income, all in USD.
    List<int> expected(int amount, int fee) => [
      opening - amount - fee,
      ((scenario.toCurrency == 'USD' ? amount : amount * 8 ~/ 10) * toDisplay)
          .round(),
      opening - fee,
      fee,
      0,
    ];

    for (final outcome in ['edit syncs', 'edit is rejected']) {
      test(
        '${scenario.name}: create queued, edit queued, create syncs, then the $outcome',
        () async {
          final harness = await _open(scenario.wallets, {
            'w1': opening,
            'w2': 0,
          }, selected: scenario.selected);
          const optimistic = 'optimistic-transfer-x';

          await harness.database.writeOptimisticWalletTransfer(
            entries: _rows(json(optimistic, 3000, 100)),
            clientMutationId: 'create-1',
            entityId: optimistic,
            payload: const {'functionName': 'create-wallet-transfer'},
          );
          await harness.settle();
          expect(
            harness.numbers(['w1', 'w2']),
            expected(3000, 100),
            reason: 'create queued',
          );

          // As WalletActions does: an edit of a transfer whose create is queued.
          await harness.database.writeOptimisticWalletTransferUpdate(
            originalEntries: await harness.database.getWalletTransferEntries(
              optimistic,
            ),
            updatedEntries: _rows(json(optimistic, 3500, 150)),
            clientMutationId: 'edit-1',
            transferId: optimistic,
            payload: {
              'functionName': 'update-wallet-transfer',
              'requestBody': {'transferId': optimistic},
            },
          );
          await harness.settle();
          expect(
            harness.numbers(['w1', 'w2']),
            expected(3500, 150),
            reason: 'edit queued',
          );

          // The create syncs; the edit is still queued and is renamed.
          await harness.database.replaceOptimisticWalletTransfer(
            optimisticIds: walletTransferFeedEntryIds(optimistic),
            savedEntries: _rows(json(_transfer, 3000, 100, feeId: 'fee-1')),
            clientMutationId: 'create-1',
          );
          await harness.settle();
          final queued = (await harness.database.getOutboxMutations())
              .singleWhere((mutation) => mutation.clientMutationId == 'edit-1');
          final payload =
              jsonDecode(queued.payloadJson) as Map<String, dynamic>;
          expect(payload['requestBody']['transferId'], _transfer);
          final rollbackRows = [
            for (final row in payload['originalEntries'] as List)
              ExpenseEntry.fromJson(Map<String, dynamic>.from(row as Map)),
          ];
          expect(rollbackRows.map((row) => row.id), [
            'transfer:$_transfer:out',
            'transfer:$_transfer:in',
            'fee-1',
          ]);
          expect(
            (await harness.database.getWalletTransferEntries(
              _transfer,
            )).map((row) => row.amountCents),
            [3500, scenario.toCurrency == 'USD' ? 3500 : 2800, 150],
            reason: 'the queued edit still shows on the stored rows',
          );
          expect(
            harness.numbers(['w1', 'w2']),
            expected(3500, 150),
            reason: 'create synced, edit queued',
          );

          if (outcome == 'edit syncs') {
            await harness.database.markOptimisticWalletTransferMutationSynced(
              clientMutationId: 'edit-1',
              isDelete: false,
              savedEntries: _rows(json(_transfer, 3500, 150, feeId: 'fee-1')),
            );
            await harness.settle();
            expect(
              harness.numbers(['w1', 'w2']),
              expected(3500, 150),
              reason: 'edit synced',
            );
          } else {
            await harness.database.rollbackOptimisticWalletTransferMutation(
              originalEntries: rollbackRows,
              clientMutationId: 'edit-1',
              isDelete: false,
              error: StateError('VALIDATION_ERROR'),
            );
            await harness.settle();
            expect(
              harness.numbers(['w1', 'w2']),
              expected(3000, 100),
              reason: 'edit rejected: the synced create',
            );
          }
        },
      );
    }
  }
}
