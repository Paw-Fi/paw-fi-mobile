import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/plaid/models/bank_sync_review_session.dart';
import 'package:moneko/core/plaid/models/synced_transaction.dart';
import 'package:moneko/core/plaid/plaid_sync_review_state.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_sync_result_provider.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/widgets/import_category_apply_helper.dart';
import 'package:moneko/features/import/presentation/widgets/import_edit_row_sheet.dart';
import 'package:moneko/features/import/presentation/widgets/persisted_transaction_editing_helper.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/widgets/create_edit_wallet_sheet.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_stack_card.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_switch.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';
import 'package:moneko/shared/widgets/shimmering_text.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

@visibleForTesting
String plaidClassificationOverrideRpcName(SyncedTransaction transaction) =>
    transaction.needsClassificationReview
        ? 'set_transaction_analytics_override_group_v1'
        : 'set_transaction_analytics_override_v1';

class PlaidSyncReviewPage extends ConsumerStatefulWidget {
  const PlaidSyncReviewPage({
    super.key,
    required this.session,
  });

  final BankSyncReviewSession session;

  @override
  ConsumerState<PlaidSyncReviewPage> createState() =>
      _PlaidSyncReviewPageState();
}

class _PlaidSyncReviewPageState extends ConsumerState<PlaidSyncReviewPage> {
  static const Duration _syncPollInterval = Duration(seconds: 2);
  static const Duration _syncWaitTimeout = Duration(seconds: 45);
  static const Duration _historicalPollInterval = Duration(seconds: 5);
  static const Duration _historicalWaitTimeout = Duration(minutes: 2);

  late List<BankSyncReviewAccount> _accounts;

  /// One save-wallet clientMutationId per bank account, reused by Retry so a
  /// create whose reply was lost is not stored twice.
  final _walletCreateIds = <String, String>{};
  late String _selectedBankAccountId;
  List<SyncedTransaction> _transactions = const [];
  Set<String> _transferSuggestionIds = const {};
  PlaidSyncStatus? _syncStatus;
  _PlaidReviewCursor? _reviewCursor;
  int _serverUnresolvedCount = 0;
  bool _hasMoreTransactions = false;
  bool _isLoadingMoreTransactions = false;
  bool _isPreparing = true;
  bool _isUpdatingWallet = false;
  bool _isCompleting = false;
  bool _showCompletingHint = false;
  Timer? _completingHintTimer;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _accounts = widget.session.accounts;
    _selectedBankAccountId =
        _accounts.isEmpty ? '' : _accounts.first.bankAccountId;
    // _prepareReview reads localized strings via context.l10n, so it must
    // start after the first frame instead of during initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_prepareReview());
    });
  }

  @override
  void dispose() {
    _completingHintTimer?.cancel();
    super.dispose();
  }

  BankSyncReviewAccount? get _selectedAccount {
    for (final account in _accounts) {
      if (account.bankAccountId == _selectedBankAccountId) {
        return account;
      }
    }
    return _accounts.isEmpty ? null : _accounts.first;
  }

  List<SyncedTransaction> get _selectedTransactions {
    final selected = _selectedAccount;
    if (selected == null) {
      return const [];
    }

    return _transactions
        .where((tx) => tx.expense.bankAccountId == selected.bankAccountId)
        .toList(growable: false);
  }

  bool get _isTransactionsStillSyncing {
    if (_isPreparing || widget.session.provider != 'plaid') {
      return false;
    }
    return isPlaidInitialImportIncomplete(_syncStatus);
  }

  bool get _canCompleteReview => canFinishPlaidReview(
        isPlaid: widget.session.provider == 'plaid',
        syncStatus: _syncStatus,
        isPreparing: _isPreparing,
        isUpdatingWallet: _isUpdatingWallet,
        isCompleting: _isCompleting,
        hasError: _errorMessage != null,
        hasUnresolvedReview: _serverUnresolvedCount > 0 ||
            hasUnresolvedPlaidReview(
              _transactions,
              _transferSuggestionIds,
            ),
      );

  bool get _canExitAfterFailure =>
      !_isPreparing && !_isUpdatingWallet && _errorMessage != null;

  int _displayBalanceCentsForAccount(BankSyncReviewAccount account) {
    final providerBalance = account.providerDisplayBalanceCents;
    if (providerBalance != null) {
      return providerBalance;
    }
    final syncedDeltaCents = _transactions
        .where((item) => item.expense.bankAccountId == account.bankAccountId)
        .fold<int>(0, (sum, item) {
      final type = (item.expense.type ?? 'expense').toLowerCase();
      final signedAmount = type == 'income'
          ? item.expense.amountCents
          : -item.expense.amountCents;
      return sum + signedAmount;
    });

    return account.openingBalanceCents + syncedDeltaCents;
  }

  Future<void> _prepareReview() async {
    if (!mounted) return;
    setState(() {
      _isPreparing = true;
      _errorMessage = null;
    });

    try {
      await _ensureLinkedWallets();
      final result = await _awaitBackendSyncAndLoadTransactions();
      final transferSuggestionIds =
          await _loadTransferSuggestionIds(result.transactions);
      final resolvedCurrency = _resolveCurrencyCode(result.transactions);

      ref.read(bankSyncResultProvider.notifier).state = BankSyncResult(
        currencyCode: resolvedCurrency,
      );
      try {
        await _refreshAfterSync();
      } catch (error) {
        if (mounted) {
          AppToast.error(context, error.toString());
        }
      }

      if (!mounted) return;
      setState(() {
        _transactions = result.transactions;
        _transferSuggestionIds = transferSuggestionIds;
        _syncStatus = result.syncStatus;
        _isPreparing = false;
      });
      if (widget.session.provider == 'plaid' &&
          result.syncStatus?.historicalUpdateComplete != true) {
        unawaited(_refreshRecurringAfterHistoricalImport());
      }
    } catch (error) {
      assert(() {
        return true;
      }());
      if (!mounted) return;
      setState(() {
        _isPreparing = false;
        _errorMessage = error is _PlaidReviewException
            ? error.message
            : ErrorHandler.getUserFriendlyMessage(error);
      });
      if (ErrorHandler.isPlusFeatureLimitError(error)) {
        await PlusLockedSheet.show(
          context,
          highlightedFeature: PlusFeature.walletCreation,
        );
      }
    }
  }

  Future<void> _ensureLinkedWallets() async {
    final client = Supabase.instance.client;
    final l10n = context.l10n;
    final updatedAccounts = <BankSyncReviewAccount>[];

    for (final account in _accounts) {
      if (account.hasLinkedWallet) {
        updatedAccounts.add(account);
        continue;
      }

      final response = await client.functions.invoke(
        'save-wallet',
        body: {
          'name': account.walletName,
          'icon': account.walletIcon,
          'color': account.walletColor,
          'currency': account.currency,
          'openingBalanceCents': account.openingBalanceCents,
          'goalAmountCents': account.goalAmountCents,
          'isDefault': account.isDefault,
          'excludeFromAnalytics': account.excludeFromAnalytics,
          if (account.walletLogoUrl != null) 'logoUrl': account.walletLogoUrl,
          'linkedBankAccountId': account.bankAccountId,
          'clientMutationId': _walletCreateIds.putIfAbsent(
            account.bankAccountId,
            () => const Uuid().v4(),
          ),
          if (widget.session.targetHouseholdId != null)
            'householdId': widget.session.targetHouseholdId,
        },
      );

      final payload = response.data as Map<String, dynamic>?;
      if (response.status >= 400 ||
          payload == null ||
          payload['success'] != true) {
        final message =
            payload?['error']?.toString() ?? l10n.failedToCreateLinkedWallet;
        throw Exception(message);
      }

      final walletData = payload['data'] as Map<String, dynamic>?;
      final updatedAccount = account.copyWith(
        walletId: walletData?['id'] as String?,
        walletName: (walletData?['name'] as String?)?.trim(),
        walletIcon: (walletData?['icon'] as String?)?.trim(),
        walletColor: (walletData?['color'] as String?)?.trim(),
        walletLogoUrl: (walletData?['logo_url'] as String?)?.trim(),
        includeWalletLogoUrl: true,
        currency: (walletData?['currency'] as String?)?.trim().toUpperCase(),
        goalAmountCents: (walletData?['goal_amount_cents'] as num?)?.round(),
        openingBalanceCents:
            (walletData?['opening_balance_cents'] as num?)?.round(),
        isDefault: walletData?['is_default'] == true,
        excludeFromAnalytics: walletData?['exclude_from_analytics'] == true,
      );
      updatedAccounts.add(updatedAccount);
      _accounts = List<BankSyncReviewAccount>.from(updatedAccounts)
        ..addAll(_accounts.skip(updatedAccounts.length));
    }

    _accounts = updatedAccounts;
  }

  Future<ParsedSyncedTransactions>
      _awaitBackendSyncAndLoadTransactions() async {
    final deadline = DateTime.now().add(_syncWaitTimeout);
    final reconnectMessage = context.l10n.thisBankNeedsToBeReconnected;
    final preparingMessage = context.l10n.plaidStillPreparingFirstDownload;
    PlaidSyncStatus? latestSyncStatus;
    var attemptedDirectPlaidFetch = false;

    while (DateTime.now().isBefore(deadline)) {
      final snapshot = await _fetchConnectionSyncSnapshot();
      latestSyncStatus = _mergePlaidSyncStatus(
        latestSyncStatus,
        snapshot.effectiveSyncStatus,
      );

      if (snapshot.requiresReconnect) {
        throw _PlaidReviewException(reconnectMessage);
      }

      final transactions = await _loadSyncedTransactionsFromDatabase();
      final isStillWaitingForPlaidImport =
          transactions.isEmpty && _isPlaidStillImporting(snapshot.syncStatus);
      if (transactions.isNotEmpty &&
          (widget.session.provider != 'plaid' ||
              latestSyncStatus?.initialUpdateComplete == true)) {
        return ParsedSyncedTransactions(
          transactions: transactions,
          syncStatus: latestSyncStatus,
        );
      }

      if (widget.session.provider == 'plaid' && !attemptedDirectPlaidFetch) {
        attemptedDirectPlaidFetch = true;
        final directResult = await _loadTransactionsFromPlaidSyncFunction();
        latestSyncStatus = _mergePlaidSyncStatus(
          latestSyncStatus,
          directResult.syncStatus,
        );

        if (directResult.requiresReconnect) {
          throw _PlaidReviewException(reconnectMessage);
        }

        if (directResult.transactions.isNotEmpty &&
            (widget.session.provider != 'plaid' ||
                latestSyncStatus?.initialUpdateComplete == true)) {
          final persistedTransactions =
              await _loadSyncedTransactionsFromDatabase();
          return ParsedSyncedTransactions(
            transactions: persistedTransactions.isNotEmpty
                ? persistedTransactions
                : directResult.transactions,
            syncStatus: latestSyncStatus,
          );
        }
      }

      if (snapshot.lastSuccessfulSyncAt != null &&
          !isStillWaitingForPlaidImport &&
          (widget.session.provider != 'plaid' ||
              latestSyncStatus?.initialUpdateComplete == true)) {
        return ParsedSyncedTransactions(
          transactions: const [],
          syncStatus: latestSyncStatus,
        );
      }

      await Future<void>.delayed(_syncPollInterval);
    }

    final fallbackTransactions = await _loadSyncedTransactionsFromDatabase();
    if (widget.session.provider != 'plaid' ||
        (fallbackTransactions.isNotEmpty &&
            latestSyncStatus?.initialUpdateComplete == true)) {
      return ParsedSyncedTransactions(
        transactions: fallbackTransactions,
        syncStatus: latestSyncStatus,
      );
    }

    final directResult = await _loadTransactionsFromPlaidSyncFunction();
    final persistedTransactions = await _loadSyncedTransactionsFromDatabase();
    final finalSyncStatus = _mergePlaidSyncStatus(
      latestSyncStatus,
      directResult.syncStatus,
    );
    if (widget.session.provider == 'plaid' &&
        isPlaidInitialImportIncomplete(finalSyncStatus)) {
      throw _PlaidReviewException(preparingMessage);
    }
    return ParsedSyncedTransactions(
      transactions: persistedTransactions.isNotEmpty
          ? persistedTransactions
          : directResult.transactions,
      syncStatus: finalSyncStatus,
    );
  }

  Future<void> _refreshAfterSync() async {
    final user = ref.read(authProvider);
    if (user.uid.isEmpty) return;

    ref.invalidate(bankConnectionsProvider);
    ref.read(walletActionsProvider).refreshAccountData();
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
    if (widget.session.targetHouseholdId != null) {
      ref.invalidate(userHouseholdsProvider(user.uid));
      ref.invalidate(householdExpensesProvider);
      ref.invalidate(householdSplitsProvider);
      ref.invalidate(householdBudgetsProvider);
      ref.invalidate(householdMembersProvider);
    }
    await ref
        .read(recurringTransactionsProvider(widget.session.targetHouseholdId)
            .notifier)
        .refresh(user.uid);
    await ref.read(analyticsProvider.notifier).loadData(
          user.uid,
          forceReload: true,
        );
  }

  Future<void> _refreshRecurringAfterHistoricalImport() async {
    final deadline = DateTime.now().add(_historicalWaitTimeout);
    while (mounted && DateTime.now().isBefore(deadline)) {
      try {
        final snapshot = await _fetchConnectionSyncSnapshot();
        if (!mounted || snapshot.requiresReconnect) return;
        final mergedStatus = _mergePlaidSyncStatus(
          _syncStatus,
          snapshot.effectiveSyncStatus,
        );
        if (mergedStatus?.historicalUpdateComplete == true) {
          setState(() => _syncStatus = mergedStatus);
          final userId = ref.read(authProvider).uid;
          if (userId.isNotEmpty) {
            await ref
                .read(recurringTransactionsProvider(
                  widget.session.targetHouseholdId,
                ).notifier)
                .refresh(userId);
          }
          return;
        }
      } catch (error) {
        assert(() {
          return true;
        }());
      }
      await Future<void>.delayed(_historicalPollInterval);
    }
  }

  Future<void> _editSelectedWallet() async {
    final selected = _selectedAccount;
    if (selected == null || !selected.hasLinkedWallet) {
      return;
    }

    final user = ref.read(authProvider);
    final result = await showCreateEditWalletSheet(
      context,
      initial: WalletEntity(
        id: selected.walletId!,
        userId: user.uid,
        householdId: widget.session.targetHouseholdId,
        name: selected.walletName,
        icon: selected.walletIcon,
        color: selected.walletColor,
        logoUrl: selected.walletLogoUrl,
        currency: selected.currency,
        openingBalanceCents: selected.openingBalanceCents,
        goalAmountCents: selected.goalAmountCents,
        isDefault: selected.isDefault,
        excludeFromAnalytics: selected.excludeFromAnalytics,
        isSystem: false,
        isArchived: false,
        currentBalanceCents: 0,
        linkedBankAccountId: selected.bankAccountId,
      ),
    );

    if (result == null) return;

    setState(() => _isUpdatingWallet = true);
    try {
      await ref.read(walletActionsProvider).updateAccount(
            walletId: selected.walletId!,
            name: result.name,
            icon: result.icon,
            color: result.color,
            logoUrl: result.logoUrl,
            // Only a logo the user changed (see WalletDetailsPage): an
            // omitted logo is kept as stored.
            includeLogoUrl: result.logoUrl != selected.walletLogoUrl,
            currency: result.currency,
            // Likewise the opening balance, which a balance change or the bank
            // sync may have moved.
            openingBalanceCents:
                result.openingBalanceCents == selected.openingBalanceCents
                    ? null
                    : result.openingBalanceCents,
            goalAmountCents: result.goalAmountCents,
            includeGoalAmount: true,
            isDefault: result.isDefault,
            excludeFromAnalytics: result.excludeFromAnalytics,
          );

      if (!mounted) return;
      setState(() {
        _accounts = _accounts.map((account) {
          if (account.bankAccountId != selected.bankAccountId) {
            return account;
          }

          return account.copyWith(
            walletName: result.name,
            walletIcon: result.icon,
            walletColor: result.color,
            walletLogoUrl: result.logoUrl,
            includeWalletLogoUrl: true,
            currency: result.currency,
            openingBalanceCents: result.openingBalanceCents,
            goalAmountCents: result.goalAmountCents,
            isDefault: result.isDefault,
            excludeFromAnalytics: result.excludeFromAnalytics,
          );
        }).toList(growable: false);
        _isUpdatingWallet = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _isUpdatingWallet = false);
      AppToast.error(context, error.toString());
    }
  }

  Future<void> _setSelectedWalletAnalyticsExclusion(bool value) async {
    final selected = _selectedAccount;
    if (selected == null || !selected.hasLinkedWallet || _isUpdatingWallet) {
      return;
    }

    setState(() {
      _isUpdatingWallet = true;
      _accounts = _accounts.map((account) {
        return account.bankAccountId == selected.bankAccountId
            ? account.copyWith(excludeFromAnalytics: value)
            : account;
      }).toList(growable: false);
    });

    try {
      await ref.read(walletActionsProvider).updateAccount(
            walletId: selected.walletId!,
            excludeFromAnalytics: value,
            invalidate: false,
          );
      ref.read(walletActionsProvider).refreshAccountData();
      if (mounted) {
        setState(() => _isUpdatingWallet = false);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isUpdatingWallet = false;
        _accounts = _accounts.map((account) {
          return account.bankAccountId == selected.bankAccountId
              ? account.copyWith(
                  excludeFromAnalytics: selected.excludeFromAnalytics,
                )
              : account;
        }).toList(growable: false);
      });
      AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
    }
  }

  Future<void> _deleteTransaction(SyncedTransaction transaction) async {
    final user = ref.read(authProvider);
    final l10n = context.l10n;
    final response = await Supabase.instance.client.functions.invoke(
      'delete-expense',
      body: {
        'userId': user.uid,
        'expenseIds': transaction.expense.id,
      },
    );

    final payload = response.data as Map<String, dynamic>?;
    final success = response.status < 400 &&
        (payload?['success'] == true || payload == null);
    if (!success) {
      final message =
          payload?['error']?.toString() ?? l10n.failedToDeleteTransaction;
      if (!mounted) return;
      AppToast.error(context, message);
      return;
    }

    await _reloadAuthoritativeReviewData();
  }

  Future<void> _editTransaction(SyncedTransaction transaction) async {
    bool isSaving = false;
    final sheetKey = GlobalKey<EditRowSheetState>();
    final originalCategory =
        normalizeEditableCategory(transaction.expense.category);

    final result = await MonekoBottomSheet.show<dynamic>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.importEditRowTitle,
      onClose: () {
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      onConfirm: () async {
        if (isSaving) return;
        isSaving = true;
        try {
          await sheetKey.currentState?.save();
        } catch (error) {
          isSaving = false;
          if (!mounted) return;
          AppToast.error(context, error.toString());
        }
      },
      builder: (sheetContext) {
        return EditRowSheet(
          key: sheetKey,
          row: buildImportParsedRowFromExpense(
            expense: transaction.expense,
            index: _transactions.indexWhere(
              (item) => item.expense.id == transaction.expense.id,
            ),
          ),
          showTypeToggle: false,
          onSave: (updatedRow) async {
            isSaving = true;
            final updatedExpense = await _saveReviewEdit(
              transaction.expense,
              updatedRow,
            );
            if (sheetContext.mounted) {
              Navigator.of(sheetContext).pop(updatedExpense);
            }
          },
        );
      },
    );

    if (result == 'delete') {
      await _deleteTransaction(transaction);
      return;
    }

    if (result is! ExpenseEntry || !mounted) {
      return;
    }

    final newCategory = normalizeEditableCategory(result.category);
    if (newCategory.toLowerCase() != originalCategory.toLowerCase() &&
        mounted) {
      await _maybeApplyCategoryToAll(
        originalCategory: originalCategory,
        newCategory: newCategory,
      );
    }
    await _reloadAuthoritativeReviewData();
  }

  Future<void> _reviewClassification(SyncedTransaction transaction) async {
    const analyticsClasses = [
      'consumer_spend',
      'income',
      'transfer_out',
      'transfer_in',
      'debt_payment',
      'loan_disbursement',
      'refund_or_reversal',
      'bank_fee',
      'cash_movement',
      'unknown',
    ];
    final selectedClass = await MonekoBottomSheet.show<String>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.plaidOverrideClassification,
      onClose: () => Navigator.of(context).pop(),
      builder: (sheetContext) => PlaidClassificationOptions(
        analyticsClasses: analyticsClasses,
        currentClass: transaction.analyticsClass,
        needsReview: transaction.needsClassificationReview,
        canRestoreProvider: transaction.hasUserClassificationOverride,
        onSelected: (value) => Navigator.of(sheetContext).pop(value),
      ),
    );
    if (selectedClass == null || !mounted) return;

    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty) return;
    try {
      final result = await Supabase.instance.client.rpc(
        plaidClassificationOverrideRpcName(transaction),
        params: {
          'p_user_id': userId,
          'p_expense_id': transaction.expense.id,
          'p_analytics_class': selectedClass,
        },
      );
      final resultMap = result is Map<String, dynamic>
          ? result
          : result is Map
              ? Map<String, dynamic>.from(result)
              : const <String, dynamic>{};
      final updatedIds =
          (resultMap['updated_ids'] as List<dynamic>? ?? const [])
              .map((value) => value.toString())
              .toSet();
      if (updatedIds.isEmpty) {
        updatedIds.add(transaction.expense.id);
      }
      if (selectedClass != 'provider' && mounted) {
        setState(() {
          final resolvedReviewCount = _transactions
              .where((item) =>
                  updatedIds.contains(item.expense.id) &&
                  item.needsClassificationReview)
              .length;
          _transactions = _transactions.map((item) {
            if (!updatedIds.contains(item.expense.id)) return item;
            return _withResolvedClassification(item, selectedClass);
          }).toList(growable: false);
          _transferSuggestionIds = Set<String>.from(_transferSuggestionIds)
            ..removeAll(updatedIds);
          _serverUnresolvedCount = math.max(
            0,
            _serverUnresolvedCount - resolvedReviewCount,
          );
        });
      }
      final refreshedTransactions = await _loadSyncedTransactionsFromDatabase();
      final transferSuggestionIds =
          await _loadTransferSuggestionIds(refreshedTransactions);
      if (!mounted) return;
      setState(() {
        _transactions = refreshedTransactions;
        _transferSuggestionIds = transferSuggestionIds;
      });
      await _refreshAfterSync();
      if (!mounted) return;
      AppToast.success(context, context.l10n.plaidClassificationUpdated);
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
    }
  }

  Future<void> _maybeApplyCategoryToAll({
    required String originalCategory,
    required String newCategory,
  }) async {
    final normalizedOriginal = originalCategory.trim().toLowerCase();

    final matchingTransactions = _transactions.where((t) {
      final txCategory =
          normalizeEditableCategory(t.expense.category).toLowerCase();
      return txCategory == normalizedOriginal;
    }).toList();

    final shouldApply = await confirmApplyCategoryToAll(
      context: context,
      matchingCount: matchingTransactions.length,
      originalCategory: originalCategory,
      newCategory: newCategory,
    );

    if (shouldApply && mounted) {
      await _applyCategoryToAllTransactions(matchingTransactions, newCategory);
    }
  }

  Future<void> _applyCategoryToAllTransactions(
    List<SyncedTransaction> transactions,
    String newCategory,
  ) async {
    try {
      final batchResult = await updatePersistedExpensesInChunks(
        expenses:
            transactions.map((transaction) => transaction.expense).toList(),
        buildRow: (expense, index) => buildImportParsedRowFromExpense(
          expense: expense,
          index: index,
        ),
        transformRow: (row) => row.copyWith(category: newCategory),
        updateExpense: _saveReviewEdit,
      );

      await _refreshTransactionsAfterBatchUpdate(batchResult.updatedExpenses);

      if (!mounted) {
        return;
      }

      if (batchResult.updatedExpenses.isNotEmpty &&
          batchResult.failures.isEmpty) {
        AppToast.success(
          context,
          context.l10n.updatedTransactionsCount(
            batchResult.updatedExpenses.length.toString(),
          ),
        );
        return;
      }

      if (batchResult.updatedExpenses.isNotEmpty) {
        AppToast.error(
          context,
          context.l10n.failedToUpdateSomeTransactions(
            context.l10n.updatedFailedCounts(
              batchResult.updatedExpenses.length.toString(),
              batchResult.failures.length.toString(),
            ),
          ),
        );
        return;
      }

      if (batchResult.failures.isNotEmpty) {
        AppToast.error(
          context,
          context.l10n.failedToUpdateSomeTransactions(
            batchResult.failures.first.error.toString(),
          ),
        );
        return;
      }
    } catch (error) {
      if (mounted) {
        AppToast.error(context,
            context.l10n.failedToUpdateSomeTransactions(error.toString()));
      }
    }
  }

  /// Sent at once, or behind an earlier change of the entry that still waits
  /// to be sent (see [savePersistedExpenseFromImportRow]).
  Future<ExpenseEntry> _saveReviewEdit(
    ExpenseEntry expense,
    ImportParsedRow row,
  ) async {
    MonekoDatabase? database;
    try {
      database = await ref.read(localDatabaseProvider.future);
    } catch (_) {
      // Without local storage nothing can be waiting.
    }
    return savePersistedExpenseFromImportRow(
      expense: expense,
      row: row,
      database: database,
      queue: ref.read(transactionEditProvider.notifier),
    );
  }

  Future<void> _refreshTransactionsAfterBatchUpdate(
    List<ExpenseEntry> updatedExpenses,
  ) async {
    if (updatedExpenses.isEmpty || !mounted) return;
    await _reloadAuthoritativeReviewData();
  }

  Future<void> _reloadAuthoritativeReviewData() async {
    final transactions = await _loadSyncedTransactionsFromDatabase();
    final transferSuggestionIds =
        await _loadTransferSuggestionIds(transactions);
    if (!mounted) return;
    setState(() {
      _transactions = transactions;
      _transferSuggestionIds = transferSuggestionIds;
    });
  }

  Future<_ConnectionSyncSnapshot> _fetchConnectionSyncSnapshot() async {
    final row = await Supabase.instance.client.rpc(
      'get_mobile_bank_connection_sync_snapshot',
      params: {'p_connection_id': widget.session.connectionId},
    ).maybeSingle();

    if (row == null) {
      return const _ConnectionSyncSnapshot();
    }

    final metadata = row['metadata'];
    final metadataMap =
        metadata is Map<String, dynamic> ? metadata : <String, dynamic>{};
    final syncStatus = _parseConnectionSyncStatus(metadataMap);

    return _ConnectionSyncSnapshot(
      itemStatus: row['item_status']?.toString(),
      requiresReconnect: row['status'] == 'needs_reauth' ||
          row['relink_state'] == 'required' ||
          row['item_status'] == 'pending_relink',
      lastSuccessfulSyncAt: row['last_successful_sync_at'] != null
          ? DateTime.tryParse(row['last_successful_sync_at'].toString())
          : null,
      syncStatus: syncStatus,
    );
  }

  Future<List<SyncedTransaction>> _loadSyncedTransactionsFromDatabase() async {
    const pageSize = 200;
    final bankAccountIds = _accounts
        .map((account) => account.bankAccountId)
        .toList(growable: false);
    if (bankAccountIds.isEmpty) {
      _reviewCursor = null;
      _hasMoreTransactions = false;
      _serverUnresolvedCount = 0;
      return const [];
    }

    final page = await _loadSyncedTransactionRowsPage(
      bankAccountIds: bankAccountIds,
      cursor: null,
      limit: pageSize,
    );
    _reviewCursor = page.nextCursor;
    _hasMoreTransactions = page.hasMore;
    _serverUnresolvedCount = page.unresolvedCount;
    return _parseSyncedTransactionRows(page.rows);
  }

  List<SyncedTransaction> _parseSyncedTransactionRows(
    List<Map<String, dynamic>> rows,
  ) {
    final transactions = rows
        .map((row) => SyncedTransaction(
              expense: ExpenseEntry.fromJson(row),
              isRecurring: row['is_recurring'] == true,
              recurrenceRule: row['recurrence_rule'] as Map<String, dynamic>?,
              analyticsClass: row['analytics_class'] as String?,
              classificationSource: row['classification_source'] as String?,
              classificationReviewState:
                  row['classification_review_state'] as String? ??
                      'not_required',
              classificationReviewReason:
                  row['classification_review_reason'] as String?,
              providerPfcConfidence: row['provider_pfc_confidence'] as String?,
            ))
        .toList(growable: false);
    return inferSyncedRecurringTransactions(transactions);
  }

  Future<void> _loadMoreTransactions() async {
    if (_isLoadingMoreTransactions || !_hasMoreTransactions) return;
    final cursor = _reviewCursor;
    if (cursor == null) return;
    setState(() => _isLoadingMoreTransactions = true);
    try {
      final page = await _loadSyncedTransactionRowsPage(
        bankAccountIds:
            _accounts.map((account) => account.bankAccountId).toList(),
        cursor: cursor,
        limit: 200,
      );
      if (page.nextCursor == cursor) {
        throw StateError('Plaid review pagination did not advance');
      }
      final existingIds =
          _transactions.map((transaction) => transaction.expense.id).toSet();
      final additionalTransactions = _parseSyncedTransactionRows(page.rows)
          .where((transaction) => existingIds.add(transaction.expense.id));
      if (!mounted) return;
      setState(() {
        _transactions = [..._transactions, ...additionalTransactions];
        _reviewCursor = page.nextCursor;
        _hasMoreTransactions = page.hasMore;
        _serverUnresolvedCount = page.unresolvedCount;
      });
    } catch (error) {
      if (mounted) {
        AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoadingMoreTransactions = false);
      }
    }
  }

  Future<Set<String>> _loadTransferSuggestionIds(
    List<SyncedTransaction> transactions,
  ) async {
    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty || widget.session.provider != 'plaid') {
      return const {};
    }
    final result = await Supabase.instance.client.rpc(
      'get_plaid_transfer_suggestions_v1',
      params: {
        'p_user_id': userId,
        'p_bank_connection_id': widget.session.connectionId,
        'p_bank_account_ids':
            _accounts.map((account) => account.bankAccountId).toList(),
        'p_household_id': widget.session.targetHouseholdId,
      },
    );
    final suggestions =
        (result as List<dynamic>?)?.map((value) => value.toString()).toSet() ??
            const {};
    final resolvedIds = transactions
        .where((transaction) => transaction.hasUserClassificationOverride)
        .map((transaction) => transaction.expense.id);
    return Set<String>.from(suggestions)..removeAll(resolvedIds);
  }

  Future<_PlaidReviewPage> _loadSyncedTransactionRowsPage({
    required List<String> bankAccountIds,
    required _PlaidReviewCursor? cursor,
    required int limit,
  }) async {
    final userId = ref.read(authProvider).uid;
    final rows = await Supabase.instance.client.rpc(
      'get_plaid_sync_review_transactions_v3',
      params: {
        'p_user_id': userId,
        'p_bank_connection_id': widget.session.connectionId,
        'p_bank_account_ids': bankAccountIds,
        'p_household_id': widget.session.targetHouseholdId,
        'p_cursor_review_priority': cursor?.reviewPriority,
        'p_cursor_date': cursor?.date,
        'p_cursor_created_at': cursor?.createdAt,
        'p_cursor_id': cursor?.id,
        'p_limit': limit,
      },
    );
    if (rows is! Map) {
      throw const FormatException('Invalid Plaid review response');
    }
    final payload = Map<String, dynamic>.from(rows);
    final items = (payload['items'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);
    final hasMore = payload['has_more'] == true;
    final nextCursorJson = payload['next_cursor'];
    if (hasMore && nextCursorJson is! Map) {
      throw const FormatException('Plaid review response missing next cursor');
    }
    return _PlaidReviewPage(
      rows: items,
      hasMore: hasMore,
      unresolvedCount: (payload['unresolved_count'] as num?)?.round() ?? 0,
      nextCursor: nextCursorJson is Map
          ? _PlaidReviewCursor.fromJson(
              Map<String, dynamic>.from(nextCursorJson),
            )
          : null,
    );
  }

  Future<_DirectPlaidFetchResult>
      _loadTransactionsFromPlaidSyncFunction() async {
    final failedSyncMessage = context.l10n.failedToSyncTransactions;
    late final FunctionResponse response;
    try {
      response = await Supabase.instance.client.functions.invoke(
        'plaid-sync-transactions',
        body: {
          'connectionId': widget.session.connectionId,
          if (widget.session.targetHouseholdId != null)
            'targetHouseholdId': widget.session.targetHouseholdId,
        },
      );
    } on FunctionException catch (error) {
      final details = error.details;
      final errorCode =
          details is Map ? details['errorCode']?.toString().trim() : null;
      if (error.status == 429 || errorCode == 'MANUAL_SYNC_COOLDOWN') {
        final parsed = details is Map
            ? parseSyncedTransactionPayload(Map<String, dynamic>.from(details))
            : const ParsedSyncedTransactions(transactions: []);
        return _DirectPlaidFetchResult(
          transactions: const [],
          syncStatus: parsed.syncStatus,
        );
      }
      rethrow;
    }

    if (response.status >= 400) {
      final payload = response.data;
      final message = payload is Map ? payload['error']?.toString() : null;
      throw Exception(message ?? failedSyncMessage);
    }

    if (response.data is Map &&
        (response.data as Map)['status'] == 'partial_error') {
      final connections = (response.data as Map)['connections'];
      final connectionRows = connections is List
          ? connections.whereType<Map>().toList(growable: false)
          : const <Map>[];
      if (plaidSyncPayloadRequiresReconnect(response.data)) {
        final parsed = parseSyncedTransactionPayload(response.data);
        return _DirectPlaidFetchResult(
          transactions: const [],
          syncStatus: parsed.syncStatus,
          requiresReconnect: true,
        );
      }
      if (connectionRows.isNotEmpty &&
          connectionRows.every(
            (item) => const {
              'INVALID_CURSOR',
              'STALE_CURSOR_GENERATION',
              'SYNC_IN_PROGRESS',
              'TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION',
            }.contains(item['errorCode']),
          )) {
        final parsed = parseSyncedTransactionPayload(response.data);
        return _DirectPlaidFetchResult(
          transactions: const [],
          syncStatus: parsed.syncStatus,
        );
      }
      final firstError = connections is List
          ? connections
              .whereType<Map>()
              .map((item) => item['error']?.toString())
              .whereType<String>()
              .firstOrNull
          : null;
      throw Exception(firstError ?? failedSyncMessage);
    }

    final parsed = parseSyncedTransactionPayload(response.data);
    return _DirectPlaidFetchResult(
      transactions: parsed.transactions,
      syncStatus: parsed.syncStatus,
      requiresReconnect: plaidSyncPayloadRequiresReconnect(response.data),
    );
  }

  Future<void> _handleDone() async {
    if (hasUnresolvedPlaidReview(_transactions, _transferSuggestionIds)) {
      AppToast.info(
        context,
        context.l10n.plaidReviewFlaggedBeforeContinue,
      );
      return;
    }
    if (!_canCompleteReview) {
      if (_isTransactionsStillSyncing) {
        AppToast.info(
          context,
          context.l10n.plaidStillSyncingBackground,
        );
      }
      return;
    }

    setState(() {
      _isCompleting = true;
      _showCompletingHint = false;
    });
    _completingHintTimer?.cancel();
    _completingHintTimer = Timer(const Duration(seconds: 10), () {
      if (mounted && _isCompleting) {
        setState(() {
          _showCompletingHint = true;
        });
      }
    });
    try {
      await _reloadAuthoritativeReviewData();
      if (_serverUnresolvedCount > 0 ||
          hasUnresolvedPlaidReview(
            _transactions,
            _transferSuggestionIds,
          )) {
        if (!mounted) return;
        _completingHintTimer?.cancel();
        setState(() {
          _isCompleting = false;
          _showCompletingHint = false;
        });
        AppToast.info(
          context,
          context.l10n.plaidReviewFlaggedBeforeContinue,
        );
        return;
      }
      await _refreshAfterSync();
    } catch (error) {
      if (!mounted) return;
      _completingHintTimer?.cancel();
      setState(() {
        _isCompleting = false;
        _showCompletingHint = false;
      });
      AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = _selectedAccount;
    final recurringTransactions = ref
            .watch(recurringTransactionsProvider(
              widget.session.targetHouseholdId,
            ))
            .data
            .valueOrNull ??
        const <RecurringTransaction>[];
    final recurringSignatures = _buildRecurringReviewSignatures(
      recurringTransactions,
    );
    final grouped = _groupByMonth(_selectedTransactions);
    final monthKeys = grouped.keys.toList()
      ..sort((a, b) => b.asDate.compareTo(a.asDate));
    final showHistoricalSyncBanner = !_isPreparing &&
        _errorMessage == null &&
        widget.session.provider == 'plaid' &&
        _shouldShowHistoricalSyncStatus(_syncStatus);
    final hasUnresolvedTransactions = _serverUnresolvedCount > 0 ||
        hasUnresolvedPlaidReview(
          _transactions,
          _transferSuggestionIds,
        );

    return PopScope(
      canPop: _canExitAfterFailure,
      onPopInvokedWithResult: (didPop, _) {},
      child: Scaffold(
        backgroundColor: colorScheme.appBackground,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: colorScheme.appBackground,
          elevation: 0,
          leading: _canExitAfterFailure
              ? IconButton(
                  tooltip: context.l10n.back,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded),
                )
              : null,
          title: Text(
            selected == null ? context.l10n.transactions : selected.walletName,
          ),
        ),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _isCompleting,
            child: _errorMessage != null
                ? _ReviewErrorState(
                    message: _errorMessage!,
                    onRetry: _prepareReview,
                  )
                : _isPreparing
                    ? _ReviewLoadingState(
                        accountName: selected?.walletName,
                      )
                    : CustomScrollView(
                        physics: const BouncingScrollPhysics(),
                        slivers: [
                          if (_accounts.length > 1)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 16, 0),
                                child: SizedBox(
                                  height: 40,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemBuilder: (context, index) {
                                      final account = _accounts[index];
                                      final isSelected =
                                          account.bankAccountId ==
                                              _selectedBankAccountId;
                                      return ChoiceChip(
                                        label: Text(account.displayName),
                                        selected: isSelected,
                                        onSelected: (_) {
                                          setState(() {
                                            _selectedBankAccountId =
                                                account.bankAccountId;
                                          });
                                        },
                                      );
                                    },
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(width: 8),
                                    itemCount: _accounts.length,
                                  ),
                                ),
                              ),
                            ),
                          if (selected != null)
                            SliverPersistentHeader(
                              pinned: true,
                              delegate: _WalletHeaderDelegate(
                                account: selected,
                                displayBalanceCents:
                                    _displayBalanceCentsForAccount(selected),
                                isBusy: _isPreparing || _isUpdatingWallet,
                                onEdit: _editSelectedWallet,
                                onAnalyticsExclusionChanged:
                                    _setSelectedWalletAnalyticsExclusion,
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: AnimatedSize(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              child: hasUnresolvedTransactions
                                  ? const Padding(
                                      key: ValueKey(
                                        'plaid-review-required-banner',
                                      ),
                                      padding: EdgeInsets.fromLTRB(
                                        16,
                                        0,
                                        16,
                                        12,
                                      ),
                                      child: _ReviewRequiredBanner(),
                                    )
                                  : const SizedBox.shrink(
                                      key: ValueKey(
                                        'plaid-review-required-banner-hidden',
                                      ),
                                    ),
                            ),
                          ),
                          if (showHistoricalSyncBanner)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  12,
                                ),
                                child: _HistoricalSyncStatusCard(
                                  syncStatus: _syncStatus!,
                                ),
                              ),
                            ),
                          if (_selectedTransactions.isEmpty &&
                              _isTransactionsStillSyncing)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _ReviewLoadingState(
                                accountName: selected?.walletName,
                                title: context
                                    .l10n.plaidStillImportingTransactions,
                                description:
                                    context.l10n.keepScreenOpenForImport,
                              ),
                            )
                          else if (_selectedTransactions.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        context.l10n.noTransactionsFound,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: colorScheme.mutedForeground,
                                        ),
                                      ),
                                      if (_hasMoreTransactions) ...[
                                        const SizedBox(height: 16),
                                        OutlinedButton(
                                          onPressed: _isLoadingMoreTransactions
                                              ? null
                                              : _loadMoreTransactions,
                                          child: Text(
                                            context.l10n.plaidReviewLoadMore,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                              sliver: SliverList.builder(
                                itemCount: monthKeys.length + 1,
                                itemBuilder: (context, index) {
                                  if (index == monthKeys.length) {
                                    return Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 12),
                                      child: AnimatedSwitcher(
                                        duration:
                                            const Duration(milliseconds: 180),
                                        child: _hasMoreTransactions
                                            ? OutlinedButton(
                                                key: const ValueKey(
                                                    'plaid-review-load-more'),
                                                onPressed:
                                                    _isLoadingMoreTransactions
                                                        ? null
                                                        : _loadMoreTransactions,
                                                child:
                                                    _isLoadingMoreTransactions
                                                        ? const SizedBox.square(
                                                            dimension: 18,
                                                            child:
                                                                CircularProgressIndicator(
                                                              strokeWidth: 2,
                                                            ),
                                                          )
                                                        : Text(context.l10n
                                                            .plaidReviewLoadMore),
                                              )
                                            : const SizedBox.shrink(),
                                      ),
                                    );
                                  }
                                  final month = monthKeys[index];
                                  return _MonthSection(
                                    title: DateFormat('MMMM yyyy').format(
                                      month.asDate,
                                    ),
                                    transactions: grouped[month]!,
                                    onDelete: _deleteTransaction,
                                    onEdit: _editTransaction,
                                    onReviewClassification:
                                        _reviewClassification,
                                    transferSuggestionIds:
                                        _transferSuggestionIds,
                                    recurringSignatures: recurringSignatures,
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
          ),
        ),
        bottomNavigationBar: (_canCompleteReview || _isCompleting)
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 52,
                        child: FilledButton(
                          onPressed: _isCompleting ? null : _handleDone,
                          style: FilledButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                            disabledBackgroundColor: colorScheme.primary,
                            disabledForegroundColor: colorScheme.onPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: _isCompleting
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.0,
                                        color: colorScheme.onPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      context.l10n.plaidSyncFinalizing,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0,
                                      ),
                                    ),
                                  ],
                                )
                              : Text(
                                  context.l10n.done,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0,
                                  ),
                                ),
                        ),
                      ),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: _showCompletingHint
                            ? Padding(
                                key: const ValueKey('review-completing-hint'),
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  context.l10n.plaidSyncThisMightTakeAMoment,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colorScheme.mutedForeground,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('review-empty-hint')),
                      ),
                    ],
                  ),
                ),
              )
            : null,
      ),
    );
  }
}

bool _isPlaidStillImporting(PlaidSyncStatus? syncStatus) {
  return isPlaidInitialImportIncomplete(syncStatus);
}

bool _shouldShowHistoricalSyncStatus(PlaidSyncStatus? syncStatus) {
  if (syncStatus == null) {
    return false;
  }

  return syncStatus.initialUpdateComplete == false ||
      syncStatus.historicalUpdateComplete == false;
}

const _plaidReconnectErrorCodes = {
  'ITEM_LOGIN_REQUIRED',
  'ACCESS_NOT_GRANTED',
  'ADDITIONAL_CONSENT_REQUIRED',
  'ITEM_LOCKED',
  'NO_ACCOUNTS',
  'USER_SETUP_REQUIRED',
};

@visibleForTesting
bool plaidSyncPayloadRequiresReconnect(dynamic payload) {
  if (payload is! Map<String, dynamic>) {
    return false;
  }

  final connections = payload['connections'];
  if (connections is! List) {
    return false;
  }

  for (final item in connections.whereType<Map<String, dynamic>>()) {
    if (_plaidReconnectErrorCodes.contains(item['errorCode'])) {
      return true;
    }
  }

  return false;
}

class _PlaidReviewException implements Exception {
  const _PlaidReviewException(this.message);

  final String message;

  @override
  String toString() => message;
}

PlaidSyncStatus? _mergePlaidSyncStatus(
  PlaidSyncStatus? current,
  PlaidSyncStatus? incoming,
) {
  if (current == null) return incoming;
  if (incoming == null) return current;
  return PlaidSyncStatus(
    initialUpdateComplete: current.initialUpdateComplete == true ||
            incoming.initialUpdateComplete == true
        ? true
        : incoming.initialUpdateComplete ?? current.initialUpdateComplete,
    historicalUpdateComplete: current.historicalUpdateComplete == true ||
            incoming.historicalUpdateComplete == true
        ? true
        : incoming.historicalUpdateComplete ?? current.historicalUpdateComplete,
    webhookCode: incoming.webhookCode ?? current.webhookCode,
    updatedAt: incoming.updatedAt ?? current.updatedAt,
  );
}

PlaidSyncStatus? _parseConnectionSyncStatus(Map<String, dynamic> metadata) {
  final nested = metadata['plaid_sync_status'];
  final syncStatus =
      nested is Map<String, dynamic> ? nested : <String, dynamic>{};
  final initialUpdateComplete = syncStatus['initial_update_complete'] as bool?;
  final historicalUpdateComplete =
      syncStatus['historical_update_complete'] as bool?;
  final webhookCode = syncStatus['webhook_code']?.toString();
  final updatedAt =
      DateTime.tryParse(syncStatus['updated_at']?.toString() ?? '');

  if (initialUpdateComplete == null &&
      historicalUpdateComplete == null &&
      webhookCode == null &&
      updatedAt == null) {
    return null;
  }

  return PlaidSyncStatus(
    initialUpdateComplete: initialUpdateComplete,
    historicalUpdateComplete: historicalUpdateComplete,
    webhookCode: webhookCode,
    updatedAt: updatedAt,
  );
}

class _ConnectionSyncSnapshot {
  const _ConnectionSyncSnapshot({
    this.itemStatus,
    this.requiresReconnect = false,
    this.lastSuccessfulSyncAt,
    this.syncStatus,
  });

  final String? itemStatus;
  final bool requiresReconnect;
  final DateTime? lastSuccessfulSyncAt;
  final PlaidSyncStatus? syncStatus;

  PlaidSyncStatus? get effectiveSyncStatus => syncStatus;
}

class _DirectPlaidFetchResult {
  const _DirectPlaidFetchResult({
    required this.transactions,
    this.syncStatus,
    this.requiresReconnect = false,
  });

  final List<SyncedTransaction> transactions;
  final PlaidSyncStatus? syncStatus;
  final bool requiresReconnect;
}

class _PlaidReviewPage {
  const _PlaidReviewPage({
    required this.rows,
    required this.hasMore,
    required this.unresolvedCount,
    required this.nextCursor,
  });

  final List<Map<String, dynamic>> rows;
  final bool hasMore;
  final int unresolvedCount;
  final _PlaidReviewCursor? nextCursor;
}

class _PlaidReviewCursor {
  const _PlaidReviewCursor({
    required this.reviewPriority,
    required this.date,
    required this.createdAt,
    required this.id,
  });

  factory _PlaidReviewCursor.fromJson(Map<String, dynamic> json) {
    final reviewPriority = json['review_priority'];
    final date = json['date']?.toString().trim();
    final createdAt = json['created_at']?.toString().trim();
    final id = json['id']?.toString().trim();
    if (reviewPriority is! bool ||
        date == null ||
        date.isEmpty ||
        createdAt == null ||
        createdAt.isEmpty ||
        id == null ||
        id.isEmpty) {
      throw const FormatException('Invalid Plaid review cursor');
    }
    return _PlaidReviewCursor(
      reviewPriority: reviewPriority,
      date: date,
      createdAt: createdAt,
      id: id,
    );
  }

  final bool reviewPriority;
  final String date;
  final String createdAt;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is _PlaidReviewCursor &&
      reviewPriority == other.reviewPriority &&
      date == other.date &&
      createdAt == other.createdAt &&
      id == other.id;

  @override
  int get hashCode => Object.hash(reviewPriority, date, createdAt, id);
}

class _WalletHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _WalletHeaderDelegate({
    required this.account,
    required this.displayBalanceCents,
    required this.isBusy,
    required this.onEdit,
    required this.onAnalyticsExclusionChanged,
  });

  final BankSyncReviewAccount account;
  final int displayBalanceCents;
  final bool isBusy;
  final VoidCallback onEdit;
  final ValueChanged<bool> onAnalyticsExclusionChanged;

  @override
  double get minExtent => 131;

  @override
  double get maxExtent => 276;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final progress = ((shrinkOffset) / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final easedProgress = Curves.easeOutCubic.transform(progress);
    final cardHeight = lerpDouble(260, 90, easedProgress)!;

    return ColoredBox(
      color: colorScheme.appBackground,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: cardHeight,
            child: _ReviewWalletCard(
              account: account,
              displayBalanceCents: displayBalanceCents,
              isBusy: isBusy,
              onEdit: onEdit,
              onAnalyticsExclusionChanged: onAnalyticsExclusionChanged,
              isExpanded: easedProgress < 0.45,
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _WalletHeaderDelegate oldDelegate) {
    return account != oldDelegate.account ||
        displayBalanceCents != oldDelegate.displayBalanceCents ||
        isBusy != oldDelegate.isBusy;
  }
}

class _ReviewWalletCard extends StatelessWidget {
  const _ReviewWalletCard({
    required this.account,
    required this.displayBalanceCents,
    required this.isBusy,
    required this.onEdit,
    required this.onAnalyticsExclusionChanged,
    required this.isExpanded,
  });

  final BankSyncReviewAccount account;
  final int displayBalanceCents;
  final bool isBusy;
  final VoidCallback onEdit;
  final ValueChanged<bool> onAnalyticsExclusionChanged;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return WalletStackCard(
      wallet: WalletEntity(
        id: account.walletId ?? account.bankAccountId,
        userId: '',
        householdId: null,
        name: account.walletName,
        icon: account.walletIcon,
        color: account.walletColor,
        logoUrl: account.walletLogoUrl,
        currency: account.currency,
        openingBalanceCents: account.openingBalanceCents,
        goalAmountCents: account.goalAmountCents,
        isDefault: account.isDefault,
        isSystem: false,
        isArchived: false,
        currentBalanceCents: displayBalanceCents,
        excludeFromAnalytics: account.excludeFromAnalytics,
      ),
      currencyCode: account.currency,
      displayBalanceCents: displayBalanceCents,
      isExpanded: isExpanded,
      subtitle: account.displayName,
      showBalanceChevron: false,
      showGoalProgress: false,
      showAnalyticsExclusionStatus: false,
      headerAction: TextButton(
        onPressed: isBusy ? null : onEdit,
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.foreground,
          backgroundColor: colorScheme.surface.withValues(alpha: 0.72),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
            side: BorderSide(color: colorScheme.border),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
        child: Text(
          context.l10n.edit,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      footer: _WalletAnalyticsExclusionSwitch(
        value: account.excludeFromAnalytics,
        isBusy: isBusy,
        onChanged: onAnalyticsExclusionChanged,
      ),
      metadataChips: const [],
    );
  }
}

class _WalletAnalyticsExclusionSwitch extends StatelessWidget {
  const _WalletAnalyticsExclusionSwitch({
    required this.value,
    required this.isBusy,
    required this.onChanged,
  });

  final bool value;
  final bool isBusy;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: SizedBox(
        height: 48,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      context.l10n.excludeFromWalletAnalytics,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colorScheme.foreground,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: context.l10n.excludeFromWalletAnalyticsDetails,
                    triggerMode: TooltipTriggerMode.tap,
                    showDuration: const Duration(seconds: 8),
                    child: Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: colorScheme.mutedForeground,
                      semanticLabel:
                          context.l10n.excludeFromWalletAnalyticsDetails,
                    ),
                  ),
                ],
              ),
            ),
            MonekoSwitch(
              value: value,
              onChanged: isBusy ? null : onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoricalSyncStatusCard extends StatelessWidget {
  const _HistoricalSyncStatusCard({
    required this.syncStatus,
  });

  final PlaidSyncStatus? syncStatus;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final initialComplete = syncStatus?.initialUpdateComplete;
    final title = initialComplete == false
        ? l10n.plaidStillPreparingFirstDownload
        : l10n.recentTransactionsReadyHistoricalSyncing;
    final description = initialComplete == false
        ? l10n.keepWalletConnectedForBackgroundImport
        : l10n.newestActivityAvailableOlderBackground;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.sheetBackground,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colorScheme.sheetBorder),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.04),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.42),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.history_rounded,
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: colorScheme.foreground,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: TextStyle(
                    color: colorScheme.mutedForeground,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewLoadingState extends StatelessWidget {
  const _ReviewLoadingState({
    required this.accountName,
    this.title,
    this.description,
  });

  final String? accountName;
  final String? title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ShimmeringText(
              text: title ??
                  (accountName == null
                      ? l10n.preparingBankSync
                      : l10n.syncingTransactionsIntoWallet(accountName!)),
              style: TextStyle(
                color: colorScheme.foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              description ?? l10n.creatingWalletLinksAndImportingTransactions,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewErrorState extends StatelessWidget {
  const _ReviewErrorState({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: colorScheme.destructive,
              size: 36,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: colorScheme.foreground),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onRetry,
              child: Text(context.l10n.retry),
            ),
          ],
        ),
      ),
    );
  }
}

Map<_MonthKey, List<SyncedTransaction>> _groupByMonth(
  List<SyncedTransaction> items,
) {
  final map = <_MonthKey, List<SyncedTransaction>>{};
  for (final tx in items) {
    final key = _MonthKey(tx.expense.date.year, tx.expense.date.month);
    map.putIfAbsent(key, () => []).add(tx);
  }
  for (final entry in map.entries) {
    entry.value.sort((a, b) => b.expense.date.compareTo(a.expense.date));
  }
  return map;
}

SyncedTransaction _withResolvedClassification(
  SyncedTransaction transaction,
  String analyticsClass,
) {
  return SyncedTransaction(
    expense: transaction.expense,
    isRecurring: transaction.isRecurring,
    recurrenceRule: transaction.recurrenceRule,
    analyticsClass: analyticsClass,
    classificationSource: 'user_override',
    classificationReviewState: 'user_override',
    providerPfcConfidence: transaction.providerPfcConfidence,
  );
}

class _ReviewRequiredBanner extends StatelessWidget {
  const _ReviewRequiredBanner();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.errorSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colorScheme.errorBorder),
        ),
        child: Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: colorScheme.errorAccent,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.priority_high_rounded,
                color: colorScheme.onError,
                size: 15,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10n.plaidReviewFlaggedBeforeContinue,
                style: TextStyle(
                  color: colorScheme.foreground,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthSection extends StatelessWidget {
  const _MonthSection({
    required this.title,
    required this.transactions,
    required this.onDelete,
    required this.onEdit,
    required this.onReviewClassification,
    required this.transferSuggestionIds,
    required this.recurringSignatures,
  });

  final String title;
  final List<SyncedTransaction> transactions;
  final Future<void> Function(SyncedTransaction) onDelete;
  final Future<void> Function(SyncedTransaction) onEdit;
  final Future<void> Function(SyncedTransaction) onReviewClassification;
  final Set<String> transferSuggestionIds;
  final Set<String> recurringSignatures;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: colorScheme.homeCardSurface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: colorScheme.homeCardBorder,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: colorScheme.homeCardShadow,
            blurRadius: 32,
            offset: const Offset(0, 8),
            spreadRadius: -4,
          ),
        ],
      ),
      child: Material(
        color: colorScheme.surface.withValues(alpha: 0.0),
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(
            dividerColor: colorScheme.surface.withValues(alpha: 0.0),
          ),
          child: ExpansionTile(
            iconColor: colorScheme.mutedForeground,
            collapsedIconColor: colorScheme.mutedForeground,
            initiallyExpanded: true,
            title: Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: colorScheme.foreground,
              ),
            ),
            children: [
              for (final tx in transactions)
                _ReviewTransactionRow(
                  key: ValueKey(tx.expense.id),
                  transaction: tx,
                  requiresReview: tx.needsClassificationReview ||
                      transferSuggestionIds.contains(tx.expense.id),
                  isRecurring: tx.isRecurring ||
                      _hasRecurringReviewSignature(
                        tx.expense,
                        recurringSignatures,
                      ),
                  onDelete: () => onDelete(tx),
                  onEdit: () => onEdit(tx),
                  onReviewClassification: () => onReviewClassification(tx),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewTransactionRow extends StatelessWidget {
  const _ReviewTransactionRow({
    super.key,
    required this.transaction,
    required this.requiresReview,
    required this.isRecurring,
    required this.onDelete,
    required this.onEdit,
    required this.onReviewClassification,
  });

  final SyncedTransaction transaction;
  final bool requiresReview;
  final bool isRecurring;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onReviewClassification;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final expense = transaction.expense;
    return Slidable(
      endActionPane: ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.22,
        children: [
          SlidableAction(
            onPressed: (_) => onDelete(),
            backgroundColor: colorScheme.destructive,
            foregroundColor: colorScheme.onError,
            icon: Icons.delete,
            label: context.l10n.delete,
            borderRadius: BorderRadius.circular(12),
          ),
        ],
      ),
      child: Semantics(
        container: requiresReview,
        label:
            requiresReview ? context.l10n.plaidClassificationNeedsReview : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: requiresReview
                ? colorScheme.errorSurface
                : colorScheme.surface.withValues(alpha: 0.0),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: requiresReview
                  ? colorScheme.errorBorder
                  : colorScheme.surface.withValues(alpha: 0.0),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: colorScheme.surface.withValues(alpha: 0.0),
            child: InkWell(
              onTap: requiresReview ? onReviewClassification : onEdit,
              borderRadius: BorderRadius.circular(16),
              child: Row(
                children: [
                  if (requiresReview)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: ExcludeSemantics(
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: colorScheme.errorAccent,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.priority_high_rounded,
                            color: colorScheme.onError,
                            size: 17,
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: buildExpenseTransactionTile(
                      context: context,
                      expense: expense,
                      category: expense.category,
                      rawText: expense.rawText ?? expense.merchant,
                      date: expense.date,
                      amount: expense.amount,
                      currency: expense.currency ?? 'USD',
                      isIncome:
                          (expense.type ?? 'expense').toLowerCase() == 'income',
                      onTap: null,
                      showRecurringChip: isRecurring,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Set<String> _buildRecurringReviewSignatures(
  Iterable<RecurringTransaction> transactions,
) {
  return transactions.expand(_recurringReviewSignaturesForTemplate).toSet();
}

Set<String> _recurringReviewSignaturesForTemplate(
  RecurringTransaction transaction,
) {
  final label = _normalizeRecurringReviewLabel(
    transaction.merchant ?? transaction.description ?? transaction.source,
  );
  final identity = _recurringReviewIdentity(
    currency: transaction.currency,
    amountCents: (transaction.amount * 100).round(),
    label: label ?? '*',
  );
  final signatures = <String>{};
  final bankAccountId = transaction.bankAccountId?.trim();
  final walletId = transaction.accountId?.trim();
  if (bankAccountId != null && bankAccountId.isNotEmpty) {
    signatures.add('bank:$bankAccountId|$identity');
  }
  if (walletId != null && walletId.isNotEmpty) {
    signatures.add('wallet:$walletId|$identity');
  }
  if (signatures.isEmpty) signatures.add('connection|$identity');
  return signatures;
}

bool _hasRecurringReviewSignature(
  ExpenseEntry expense,
  Set<String> recurringSignatures,
) {
  final label = _normalizeRecurringReviewLabel(
    expense.merchant ?? expense.rawText,
  );
  if (label == null) return false;

  final identities = {
    _recurringReviewIdentity(
      currency: expense.currency ?? '',
      amountCents: expense.amountCents,
      label: label,
    ),
    _recurringReviewIdentity(
      currency: expense.currency ?? '',
      amountCents: expense.amountCents,
      label: '*',
    ),
  };
  bool hasScopedSignature(String scope) => identities.any(
        (identity) => recurringSignatures.contains('$scope|$identity'),
      );
  final bankAccountId = expense.bankAccountId?.trim();
  if (bankAccountId != null &&
      bankAccountId.isNotEmpty &&
      hasScopedSignature('bank:$bankAccountId')) {
    return true;
  }
  final walletId = expense.walletId?.trim();
  if (walletId != null &&
      walletId.isNotEmpty &&
      hasScopedSignature('wallet:$walletId')) {
    return true;
  }
  return hasScopedSignature('connection');
}

String _recurringReviewIdentity({
  required String currency,
  required int amountCents,
  required String label,
}) {
  return '${currency.trim().toUpperCase()}|$amountCents|$label';
}

String? _normalizeRecurringReviewLabel(String? value) {
  final normalized = (value ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
      .replaceAll(RegExp(r'\b\d{2,}\b'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return normalized.length >= 3 ? normalized : null;
}

class _MonthKey {
  _MonthKey(this.year, this.month);

  final int year;
  final int month;

  DateTime get asDate => DateTime(year, month, 1);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _MonthKey && year == other.year && month == other.month;

  @override
  int get hashCode => year.hashCode ^ month.hashCode;
}

String? _resolveCurrencyCode(List<SyncedTransaction> transactions) {
  for (final transaction in transactions) {
    final currency = transaction.expense.currency?.trim().toUpperCase();
    if (currency != null && currency.isNotEmpty) {
      return currency;
    }
  }
  return null;
}

/// Choices of the classification override sheet. The list scrolls inside
/// the height-bounded sheet so every class and the restore row stay
/// reachable on small screens.
class PlaidClassificationOptions extends StatelessWidget {
  const PlaidClassificationOptions({
    super.key,
    required this.analyticsClasses,
    required this.currentClass,
    required this.needsReview,
    required this.canRestoreProvider,
    required this.onSelected,
  });

  final List<String> analyticsClasses;
  final String? currentClass;
  final bool needsReview;
  final bool canRestoreProvider;

  /// Called with the chosen class, or `'provider'` to restore it.
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SheetScrollableBody(
      scrollKey: const ValueKey('plaid-classification-list'),
      header: [
        if (needsReview)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              context.l10n.plaidClassificationNeedsReviewDescription,
              style: TextStyle(
                color: Theme.of(context).colorScheme.mutedForeground,
              ),
            ),
          ),
      ],
      children: [
        for (final analyticsClass in analyticsClasses)
          ListTile(
            title: Text(
              context.l10n.plaidAnalyticsClassLabel(analyticsClass),
            ),
            selected: currentClass == analyticsClass,
            onTap: () => onSelected(analyticsClass),
          ),
        if (canRestoreProvider)
          ListTile(
            leading: const Icon(Icons.restore),
            title: Text(
              context.l10n.plaidRestoreProviderClassification,
            ),
            onTap: () => onSelected('provider'),
          ),
      ],
      footer: const [SizedBox(height: 12)],
    );
  }
}
