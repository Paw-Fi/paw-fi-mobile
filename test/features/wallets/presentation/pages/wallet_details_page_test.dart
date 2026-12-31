import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/bank_account.dart';
import 'package:moneko/features/home/presentation/models/bank_connection.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/bank_accounts_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/pages/wallet_details_page.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_overflow_menu_button.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';

class _WalletDetailsAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@example.com');
}

class _WalletDetailsScopedWallets extends ScopedWalletsNotifier {
  _WalletDetailsScopedWallets(this.wallet);

  final WalletEntity wallet;

  @override
  Future<List<WalletEntity>> build() async => [wallet];
}

class _WalletDetailsDataService implements WalletsDataService {
  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async =>
      WalletsHistorySummary(
        availableMonths: [query.currentMonthStart],
        netWorthSeries: [
          WalletNetWorthPoint(
            monthStart: query.currentMonthStart,
            netWorthCents: 0,
          ),
        ],
      );

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
    WalletsMonthQuery query,
  ) async =>
      WalletsMonthSnapshot(
        monthStart: query.monthStart,
        monthEndExclusive: DateTime(
          query.monthStart.year,
          query.monthStart.month + 1,
          1,
        ),
        incomeTotalCents: 0,
        spentTotalCents: 0,
        netWorthCents: 0,
        walletBalances: const {'wallet-1': 0},
      );
}

/// Records wallet edits instead of sending them.
class _RecordingWalletActions extends WalletActions {
  _RecordingWalletActions(super.ref);

  final updates = <({bool includeLogoUrl, String? logoUrl})>[];
  final openingBalances = <int?>[];

  @override
  void setOptimisticWallet(WalletEntity account) {}

  @override
  void clearOptimisticWallet(String accountId) {}

  @override
  void refreshAccountData() {}

  @override
  Future<void> updateAccount({
    required String walletId,
    String? name,
    String? icon,
    String? color,
    String? logoUrl,
    int? openingBalanceCents,
    int? goalAmountCents,
    String? currency,
    bool includeGoalAmount = false,
    bool includeLogoUrl = false,
    bool? isDefault,
    bool? excludeFromAnalytics,
    bool invalidate = true,
  }) async {
    updates.add((includeLogoUrl: includeLogoUrl, logoUrl: logoUrl));
    openingBalances.add(openingBalanceCents);
  }
}

class _TransferFeedService extends EmptyTransactionsFeedService {
  const _TransferFeedService(this.rows);

  final List<ExpenseEntry> rows;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async =>
      TransactionsFeedPageResult(
          items: rows, hasMore: false, nextCursor: null);
}

class _DeletingWalletActions extends _RecordingWalletActions {
  _DeletingWalletActions(super.ref, this.delete);

  final Future<void> Function() delete;

  @override
  Future<void> deleteTransfer(WalletTransfer transfer) => delete();
}

void main() {
  const account = BankAccount(id: 'account-1', name: 'PayPal');
  const connection = BankConnection(id: 'connection-1');

  test('bank data resolution distinguishes loading and error from disconnected',
      () {
    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: true,
        bankAccountsAsync: const AsyncLoading<List<BankAccount>>(),
        bankConnectionsAsync:
            const AsyncData<List<BankConnection>>([connection]),
      ),
      WalletBankDataState.loading,
    );
    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: true,
        bankAccountsAsync: AsyncError<List<BankAccount>>(
          StateError('account read failed'),
          StackTrace.empty,
        ),
        bankConnectionsAsync:
            const AsyncData<List<BankConnection>>([connection]),
      ),
      WalletBankDataState.unavailable,
    );
    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: true,
        bankAccountsAsync: const AsyncData<List<BankAccount>>([account]),
        bankConnectionsAsync: const AsyncLoading<List<BankConnection>>(),
      ),
      WalletBankDataState.loading,
    );
    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: true,
        bankAccountsAsync: const AsyncData<List<BankAccount>>([account]),
        bankConnectionsAsync: AsyncError<List<BankConnection>>(
          StateError('connection read failed'),
          StackTrace.empty,
        ),
      ),
      WalletBankDataState.unavailable,
    );
  });

  test('bank data resolution keeps cached values during refresh or failure',
      () {
    final refreshingAccounts = const AsyncLoading<List<BankAccount>>()
        .copyWithPrevious(const AsyncData<List<BankAccount>>([account]));
    final failedConnections = AsyncError<List<BankConnection>>(
      StateError('connection refresh failed'),
      StackTrace.empty,
    ).copyWithPrevious(
      const AsyncData<List<BankConnection>>([connection]),
    );

    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: true,
        bankAccountsAsync: refreshingAccounts,
        bankConnectionsAsync: failedConnections,
      ),
      WalletBankDataState.ready,
    );
  });

  test('bank data resolution handles unlinked and fully resolved states', () {
    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: false,
        bankAccountsAsync: const AsyncLoading<List<BankAccount>>(),
        bankConnectionsAsync: const AsyncLoading<List<BankConnection>>(),
      ),
      WalletBankDataState.notLinked,
    );
    expect(
      resolveWalletBankDataState(
        hasLinkedBankAccount: true,
        bankAccountsAsync: const AsyncData<List<BankAccount>>([account]),
        bankConnectionsAsync:
            const AsyncData<List<BankConnection>>([connection]),
      ),
      WalletBankDataState.ready,
    );
  });

  testWidgets(
      'mounted wallet keeps bank state checking until both reads resolve',
      (tester) async {
    const wallet = WalletEntity(
      id: 'wallet-1',
      userId: 'user-1',
      householdId: null,
      name: 'PayPal',
      icon: 'wallet',
      color: '#6B7280',
      currency: 'USD',
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: false,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
      hasProviderBalance: true,
      linkedBankAccountId: 'account-1',
    );
    const accounts = <BankAccount>[
      BankAccount(
        id: 'account-1',
        name: 'PayPal',
        bankConnectionId: 'connection-1',
      ),
    ];
    const connections = <BankConnection>[
      BankConnection(
        id: 'connection-1',
        provider: 'plaid',
        itemStatus: 'active',
        itemHealthState: 'healthy',
      ),
    ];

    Future<void> pumpWallet({
      required Key key,
      required Future<List<BankAccount>> accountsFuture,
      required Future<List<BankConnection>> connectionsFuture,
    }) {
      return tester.pumpWidget(ProviderScope(
        key: key,
        overrides: [
          authProvider.overrideWith(_WalletDetailsAuth.new),
          appPreferredTimezoneProvider
              .overrideWith((ref) => 'America/New_York'),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          scopedWalletsProvider.overrideWith(
            () => _WalletDetailsScopedWallets(wallet),
          ),
          effectiveScopeWalletsProvider.overrideWith((ref) => const [wallet]),
          walletsDataServiceProvider.overrideWithValue(
            _WalletDetailsDataService(),
          ),
          transactionsRemoteFeedServiceProvider.overrideWithValue(
            const EmptyTransactionsFeedService(),
          ),
          transactionsFeedServiceProvider.overrideWithValue(
            const EmptyTransactionsFeedService(),
          ),
          bankAccountsProvider.overrideWith(
            (ref) => accountsFuture,
          ),
          bankConnectionsProvider.overrideWith(
            (ref) => connectionsFuture,
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: WalletDetailsPage(wallet: wallet),
        ),
      ));
    }

    final accountsCompleter = Completer<List<BankAccount>>();
    await pumpWallet(
      key: const ValueKey('accounts-loading'),
      accountsFuture: accountsCompleter.future,
      connectionsFuture: Future.value(connections),
    );
    await tester.pump();

    expect(find.text('Checking bank sync...'), findsOneWidget);
    expect(find.text('Bank connection unavailable'), findsNothing);
    accountsCompleter.complete(accounts);
    await tester.pump();
    expect(find.text('Bank connected. Initial sync pending'), findsOneWidget);
    expect(find.text('Bank connection unavailable'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));

    final connectionsCompleter = Completer<List<BankConnection>>();
    await pumpWallet(
      key: const ValueKey('connections-loading'),
      accountsFuture: Future.value(accounts),
      connectionsFuture: connectionsCompleter.future,
    );
    await tester.pump();
    expect(find.text('Checking bank sync...'), findsOneWidget);
    expect(find.text('Bank connection unavailable'), findsNothing);
    connectionsCompleter.complete(connections);
    await tester.pump();
    expect(find.text('Bank connected. Initial sync pending'), findsOneWidget);
    expect(find.text('Bank connection unavailable'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
  });

  group('editing a wallet whose logo another Space member uploaded', () {
    // The server accepts only logos under the caller's own folder, so an
    // unchanged logo must not be sent back.
    const wallet = WalletEntity(
      id: 'wallet-1',
      userId: 'user-2',
      householdId: null,
      name: 'Groceries',
      icon: 'wallet',
      color: '#6B7280',
      logoUrl: 'https://project.supabase.co/storage/v1/object/public/public/'
          'user-2/wallet-logos/logo.png',
      currency: 'USD',
      openingBalanceCents: -123456,
      goalAmountCents: null,
      isDefault: false,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
    );

    Future<_RecordingWalletActions> openEditSheet(WidgetTester tester) async {
      late _RecordingWalletActions actions;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith(_WalletDetailsAuth.new),
          appPreferredTimezoneProvider
              .overrideWith((ref) => 'America/New_York'),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          scopedWalletsProvider.overrideWith(
            () => _WalletDetailsScopedWallets(wallet),
          ),
          effectiveScopeWalletsProvider.overrideWith((ref) => const [wallet]),
          walletsDataServiceProvider.overrideWithValue(
            _WalletDetailsDataService(),
          ),
          transactionsRemoteFeedServiceProvider.overrideWithValue(
            const EmptyTransactionsFeedService(),
          ),
          transactionsFeedServiceProvider.overrideWithValue(
            const EmptyTransactionsFeedService(),
          ),
          bankAccountsProvider.overrideWith((ref) async => const []),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          walletActionsProvider.overrideWith(
            (ref) => actions = _RecordingWalletActions(ref),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: WalletDetailsPage(wallet: wallet),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byType(MonekoOverflowMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      return actions;
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byType(MonekoSheetConfirmButton));
      await tester.pumpAndSettle();
      // Let the confirmation toast expire.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }

    testWidgets('leaves the unchanged logo out of the update', (tester) async {
      final actions = await openEditSheet(tester);

      await save(tester);

      expect(actions.updates.single.includeLogoUrl, isFalse);
    });

    // A balance change made elsewhere moves the opening balance on the server:
    // sent back unchanged, the one shown here would undo it.
    testWidgets('leaves the unchanged opening balance out of the update', (
      tester,
    ) async {
      final actions = await openEditSheet(tester);

      await tester.enterText(find.byType(TextField).first, 'Food');
      await save(tester);

      expect(actions.openingBalances, [null]);
    });

    testWidgets('still sends an opening balance the user changed', (
      tester,
    ) async {
      final actions = await openEditSheet(tester);

      await tester.ensureVisible(find.text('-1234.56'));
      await tester.tap(find.text('-1234.56'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.refresh).last);
      await tester.pump();
      await tester.tap(find.text('7').last);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.check).last);
      await tester.pumpAndSettle();
      await save(tester);

      expect(actions.openingBalances, [700]);
    });

    testWidgets('still sends a logo the user removed', (tester) async {
      final actions = await openEditSheet(tester);

      // A built-in icon replaces the custom logo.
      await tester.tap(find.byIcon(Icons.groups_rounded));
      await tester.pumpAndSettle();
      await save(tester);

      expect(actions.updates.single, (includeLogoUrl: true, logoUrl: null));
    });
  });

  group('transfers in the list', () {
    const wallet = WalletEntity(
      id: 'wallet-1',
      userId: 'user-1',
      householdId: null,
      name: 'Main',
      icon: 'wallet',
      color: '#6B7280',
      currency: 'USD',
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: false,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
    );

    Future<void> pumpTransfers(
      WidgetTester tester,
      List<String> recorders, {
      Future<void> Function()? deleteTransfer,
    }) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final legs = [
        for (final recorder in recorders)
          ...buildWalletTransferFeedEntries(
            transferJson: {
              'id': 'by-$recorder',
              'from_account_id': 'wallet-1',
              'to_account_id': 'wallet-2',
              'amount_cents': 1000,
              'currency': 'USD',
              'date': '${now.year}-${'${now.month}'.padLeft(2, '0')}-01',
              'created_by_user_id': recorder,
              'created_at': now.toIso8601String(),
            },
            fallbackUserId: '',
          ),
      ];
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      await database.upsertTransactions(
          legs.where((leg) => leg.userId!.isNotEmpty).toList());
      final feed = _TransferFeedService(
          [...legs.where((leg) => leg.id.endsWith(':out'))]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith(_WalletDetailsAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          appPreferredTimezoneProvider
              .overrideWith((ref) => 'America/New_York'),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          scopedWalletsProvider.overrideWith(
            () => _WalletDetailsScopedWallets(wallet),
          ),
          effectiveScopeWalletsProvider.overrideWith((ref) => const [wallet]),
          walletsDataServiceProvider.overrideWithValue(
            _WalletDetailsDataService(),
          ),
          transactionsRemoteFeedServiceProvider.overrideWithValue(feed),
          transactionsFeedServiceProvider.overrideWithValue(feed),
          bankAccountsProvider.overrideWith((ref) async => const []),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          if (deleteTransfer != null)
            walletActionsProvider.overrideWith(
              (ref) => _DeletingWalletActions(ref, deleteTransfer),
            ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: WalletDetailsPage(wallet: wallet),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Finder deletable(String recorder) =>
        find.byWidgetPredicate((widget) =>
            widget is Slidable &&
            widget.key ==
                ValueKey('transaction-delete-transfer:by-$recorder:out'));

    testWidgets('only one another member recorded has no Delete',
        (tester) async {
      await pumpTransfers(tester, ['user-1', 'partner', '']);

      expect(find.byType(TransactionListTile), findsNWidgets(3));
      expect(deletable('user-1'), findsOneWidget);
      expect(deletable(''), findsOneWidget);
      expect(deletable('partner'), findsNothing);
    });

    for (final refused in [false, true]) {
      testWidgets(
          'a ${refused ? 'refused' : 'stored'} delete is '
          '${refused ? 'never' : 'only then'} shown as deleted',
          (tester) async {
        final answer = Completer<void>();
        await pumpTransfers(tester, ['user-1'],
            deleteTransfer: () => answer.future);
        final row = deletable('user-1');
        await tester.drag(row, const Offset(-300, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.delete));
        await tester.pumpAndSettle();
        await tester.tap(find.text('DELETE').last);
        await tester.pumpAndSettle();
        expect(find.text('Transaction deleted'), findsNothing);

        refused
            ? answer.completeError(StateError('refused'))
            : answer.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Transaction deleted'),
            refused ? findsNothing : findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
      });
    }
  });

  group('wallet menu', () {
    // Owner decisions 2026-12-22: wallets are optional, so the default wallet
    // can be archived and deleted like any other; in a Shared Space only the
    // wallet's creator, the Space owner or a Space admin may do either.
    // System wallets keep Archive but never offer Delete.
    WalletEntity walletWith({
      required bool isDefault,
      bool isSystem = false,
      bool isArchived = false,
      String userId = 'user-1',
      String? householdId,
    }) =>
        WalletEntity(
          id: 'wallet-1',
          userId: userId,
          householdId: householdId,
          name: 'Main',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'COP',
          openingBalanceCents: 0,
          goalAmountCents: null,
          isDefault: isDefault,
          isSystem: isSystem,
          isArchived: isArchived,
          currentBalanceCents: 0,
        );

    Future<void> openMenu(
      WidgetTester tester,
      WalletEntity wallet, {
      List<HouseholdMember>? members,
      List<WalletEntity>? allCurrencies,
    }) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          if (allCurrencies != null)
            shortcutDestinationWalletsByHouseholdIdProvider
                .overrideWith((ref, householdId) async => allCurrencies),
          authProvider.overrideWith(_WalletDetailsAuth.new),
          householdMembersProvider.overrideWith(
            (ref, householdId) => _LoadedMembersNotifier(householdId, members),
          ),
          appPreferredTimezoneProvider
              .overrideWith((ref) => 'America/New_York'),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          scopedWalletsProvider.overrideWith(
            () => _WalletDetailsScopedWallets(wallet),
          ),
          effectiveScopeWalletsProvider.overrideWith((ref) => [wallet]),
          walletsDataServiceProvider.overrideWithValue(
            _WalletDetailsDataService(),
          ),
          transactionsRemoteFeedServiceProvider.overrideWithValue(
            const EmptyTransactionsFeedService(),
          ),
          transactionsFeedServiceProvider.overrideWithValue(
            const EmptyTransactionsFeedService(),
          ),
          bankAccountsProvider.overrideWith((ref) async => const []),
          bankConnectionsProvider.overrideWith((ref) async => const []),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: WalletDetailsPage(wallet: wallet),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byType(MonekoOverflowMenuButton<String>));
      await tester.pumpAndSettle();
    }

    testWidgets('Transfer offers a wallet the currency filter hides',
        (tester) async {
      final pesos = walletWith(isDefault: false);
      await openMenu(tester, pesos, allCurrencies: [
        pesos,
        const WalletEntity(
          id: 'wallet-2',
          userId: 'user-1',
          householdId: null,
          name: 'Dollars',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'USD',
          openingBalanceCents: 0,
          goalAmountCents: null,
          isDefault: false,
          isSystem: false,
          isArchived: false,
          currentBalanceCents: 0,
        ),
      ]);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      final l10n = tester.element(find.byType(WalletDetailsPage)).l10n;
      expect(find.text(l10n.needTwoWalletsForTransfer), findsNothing);
      expect(find.text('Dollars'), findsWidgets);
    });

    testWidgets('Delete warns that transfers leave the other wallets',
        (tester) async {
      await openMenu(tester, walletWith(isDefault: false));
      await tester.tap(find.text('DELETE'));
      await tester.pumpAndSettle();

      final l10n = tester.element(find.byType(WalletDetailsPage)).l10n;
      expect(find.text(l10n.deleteWalletWarning), findsOneWidget);
    });

    testWidgets('an archived wallet, which the server never changes, has no '
        'Edit', (tester) async {
      await openMenu(tester, walletWith(isDefault: false));
      expect(find.text('Edit'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      await openMenu(tester, walletWith(isDefault: false, isArchived: true));
      expect(find.text('Edit'), findsNothing);
      expect(find.text('DELETE'), findsOneWidget);
    });

    testWidgets('the default wallet offers Archive and Delete', (tester) async {
      await openMenu(tester, walletWith(isDefault: true));

      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });

    testWidgets('a system default wallet offers Archive but not Delete', (
      tester,
    ) async {
      await openMenu(tester, walletWith(isDefault: true, isSystem: true));

      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('DELETE'), findsNothing);
    });

    group('another member\'s Space wallet', () {
      Future<void> openAs(WidgetTester tester, HouseholdRole? role) =>
          openMenu(
            tester,
            walletWith(
              isDefault: true,
              userId: 'creator-1',
              householdId: _menuSpace,
            ),
            members: role == null
                ? null
                : [
                    _menuMember('creator-1', HouseholdRole.member),
                    _menuMember('user-1', role),
                  ],
          );

      testWidgets('a member is offered neither Archive nor Delete', (
        tester,
      ) async {
        await openAs(tester, HouseholdRole.member);

        expect(find.text('Edit'), findsOneWidget);
        expect(find.text('Archive'), findsNothing);
        expect(find.text('DELETE'), findsNothing);
      });

      for (final role in [HouseholdRole.owner, HouseholdRole.admin]) {
        testWidgets('the Space ${role.name} is offered Archive and Delete', (
          tester,
        ) async {
          await openAs(tester, role);

          expect(find.text('Archive'), findsOneWidget);
          expect(find.text('DELETE'), findsOneWidget);
        });
      }

      testWidgets('while the role is unknown the server decides', (
        tester,
      ) async {
        await openAs(tester, null);

        expect(find.text('Archive'), findsOneWidget);
        expect(find.text('DELETE'), findsOneWidget);
      });
    });

    testWidgets('the creator of a Space wallet is offered Archive and Delete', (
      tester,
    ) async {
      await openMenu(
        tester,
        walletWith(isDefault: true, householdId: _menuSpace),
        members: [_menuMember('user-1', HouseholdRole.member)],
      );

      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });
  });
}

const _menuSpace = '22222222-2222-4222-8222-222222222222';

HouseholdMember _menuMember(String userId, HouseholdRole role) {
  final now = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: 'membership_$userId',
    householdId: _menuSpace,
    userId: userId,
    role: role,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

/// Space members as already loaded (null: still loading).
class _LoadedMembersNotifier extends HouseholdMembersNotifier {
  _LoadedMembersNotifier(String householdId, this.members)
    : super(_MockHouseholdRepository(), householdId);

  final List<HouseholdMember>? members;

  @override
  Future<void> load() async {
    final loaded = members;
    state = loaded == null
        ? const AsyncValue.loading()
        : AsyncValue.data(loaded);
  }
}
