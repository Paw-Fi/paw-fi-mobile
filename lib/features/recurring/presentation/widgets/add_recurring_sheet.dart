import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/home/presentation/widgets/remember_category_prompt.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/pending_reminder_history_provider.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/core/ui/widgets/transaction_category_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_currency_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_frequency_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_date_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_selection_sheet.dart';
import 'package:moneko/shared/widgets/moneko_list_picker.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/destructive_text_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:uuid/uuid.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/space_transaction_permissions_provider.dart';
import 'package:moneko/features/recurring/presentation/recurring_space_l10n.dart';
import 'package:moneko/features/households/presentation/utils/household_split_update_intent.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    hide SplitType;
import 'package:moneko/features/home/presentation/widgets/custom_split_config_codec.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';
import 'package:moneko/features/home/presentation/pages/merchant_selection_page.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/core/utils/money_parser.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/recurring/presentation/utils/reminder_before_affixes.dart';
import 'package:moneko/features/recurring/pages/recurring_history_page.dart';
import 'package:skeletonizer/skeletonizer.dart';

// Prevent accidental PII/financial logging.
// Enable explicitly with: --dart-define=MONEKO_DEBUG_LOGS=true

TimeOfDay _timeOfDayFromDueTime(String value) {
  final parts = value.split(':');
  final hour = int.tryParse(parts.isEmpty ? '' : parts.first) ?? 9;
  final minute = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
  return TimeOfDay(
    hour: hour.clamp(0, 23).toInt(),
    minute: minute.clamp(0, 59).toInt(),
  );
}

String _canonicalDueTime(TimeOfDay value) =>
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}:00';

String _formatDueTime(BuildContext context, String value) =>
    _timeOfDayFromDueTime(value).format(context);

enum _RecurringEnd { never, onDate, afterCount }

class _RecurringAccountOption {
  final ActiveWalletType type;
  final String? householdId;
  final String label;
  final bool isPortfolio;

  const _RecurringAccountOption({
    required this.type,
    required this.label,
    this.householdId,
    this.isPortfolio = false,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _RecurringAccountOption) return false;
    return type == other.type && householdId == other.householdId;
  }

  @override
  int get hashCode => Object.hash(type, householdId);
}

class AddRecurringSheet extends HookConsumerWidget {
  /// 'expense', 'income' or 'reminder'. A new reminder is an expense-type
  /// series with the reminder flag; an existing item uses its own type.
  final String type;
  final RecurringTransaction? existingTransaction; // For editing
  final MonekoSheetConfirmController? confirmController;

  const AddRecurringSheet({
    super.key,
    required this.type,
    this.existingTransaction,
    this.confirmController,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final selectedType = useState<String>(
      type == 'income' ? 'income' : 'expense',
    );
    final isExpense = selectedType.value == 'expense';
    final isEditing = existingTransaction != null;
    // Ensure custom category style overrides are loaded for display widgets.
    ref.watch(userCategoryConfigProvider);

    final txn = existingTransaction;
    final amountText = txn != null
        ? (txn.amount == txn.amount.toInt()
              ? txn.amount.toInt().toString()
              : txn.amount.toString())
        : '';
    final amountController = useTextEditingController(text: amountText);
    // The type the editor loaded. A save sends a type only when the user
    // changed it, so a stale editor cannot undo a conversion made elsewhere.
    final loadedIsReminder =
        existingTransaction?.recurrenceRule?.isReminder == true;
    final isRecurringReminder = useState(
      existingTransaction == null ? type == 'reminder' : loadedIsReminder,
    );
    final previousFinancialAmount = useRef(amountText);
    // Split, bank-detected and stopped schedules keep their type.
    final conversionAllowed =
        existingTransaction == null ||
        (existingTransaction!.splitGroupId == null &&
            existingTransaction!.bankAccountId == null &&
            !existingTransaction!.providerRecurring &&
            existingTransaction!.recurrenceRule?.stoppedAt == null);
    // Due or recorded occurrences pin the cadence; it changes by replacement.
    final scheduleLocked = existingTransaction?.hasHistory == true;
    final isStopped = existingTransaction?.recurrenceRule?.stoppedAt != null;
    final descriptionController = useTextEditingController(
      text: existingTransaction?.description ?? '',
    );
    final merchantController = useTextEditingController(
      text: existingTransaction?.merchant ?? '',
    );
    final selectedMerchantId = useState<String?>(
      existingTransaction?.merchantId,
    );
    final selectedMerchantDomain = useState<String?>(
      existingTransaction?.merchantDomain,
    );
    final selectedMerchantLogoUrl = useState<String?>(
      existingTransaction?.merchantLogoUrl,
    );
    final selectedMerchantStructuredName = useState<String?>(
      existingTransaction?.merchantStructuredName,
    );

    // Rebuild when amount changes so splits can use the latest value
    useListenable(amountController);
    useListenable(descriptionController);
    useListenable(merchantController);
    final currentAmountText = amountController.text;

    final selectedCategory = useState<String?>(existingTransaction?.category);
    final selectedFrequency = useState<String>(
      existingTransaction?.recurrenceRule?.frequency ?? 'monthly',
    );
    final selectedDueTime = useState<String?>(
      isEditing
          ? existingTransaction?.recurrenceRule?.dueTime
          : selectedFrequency.value == 'daily'
          ? '09:00:00'
          : null,
    );

    // Bills & subscriptions, Income or Reminder. An existing series offers
    // only what its persisted type and the conversion rules allow.
    final kindOptions = recurringItemKindOptions(
      existing: existingTransaction,
      conversionAllowed: conversionAllowed,
      frequency: selectedFrequency.value,
    );
    final currentKind = isRecurringReminder.value
        ? RecurringItemKind.reminder
        : isExpense
        ? RecurringItemKind.bills
        : RecurringItemKind.income;
    void selectKind(RecurringItemKind kind) {
      final toReminder = kind == RecurringItemKind.reminder;
      if (toReminder != isRecurringReminder.value) {
        if (toReminder) previousFinancialAmount.value = amountController.text;
        amountController.text = toReminder
            ? '0'
            : previousFinancialAmount.value;
        isRecurringReminder.value = toReminder;
      }
      // A new reminder is an expense-type series; an existing one keeps its
      // persisted type.
      final financialType = kind == RecurringItemKind.income
          ? 'income'
          : 'expense';
      if ((!toReminder || !isEditing) && selectedType.value != financialType) {
        selectedType.value = financialType;
        selectedCategory.value = null;
      }
    }

    final String? kindHint = !isEditing
        ? (isRecurringReminder.value
              ? context.l10n.recurringReminderCreateHint
              : null)
        : kindOptions.length > 1
        ? context.l10n.recurringReminderConversionHint
        : loadedIsReminder && !conversionAllowed
        ? context.l10n.recurringReminderConversionUnavailable
        : null;

    // Default currency:
    // - Edit: use the existing transaction's currency
    // - Add: use the currency its user chose (fallback to USD)
    final newEntryCurrency = ref.read(newEntryCurrencyProvider);
    final selectedCurrency = useState<String>(
      existingTransaction?.currency ?? newEntryCurrency.code,
    );
    final currencyIsFallback = useState(newEntryCurrency.isFallback);
    // For edit mode, prefer the row's `date` column (date-only) as the source
    // of truth for the user-selected calendar day. `recurrence_rule.anchor_date`
    // has historically been susceptible to timezone drift depending on backend
    // serialization.
    final startDate = useState<DateTime>(() {
      final existing = existingTransaction;
      if (existing == null) {
        return effectiveToday(
          preferredTimezone: ref.read(appPreferredTimezoneProvider),
        );
      }
      final d = existing.date;
      return DateTime(d.year, d.month, d.day);
    }());
    final hasEditedStartDate = useRef(false);
    // The profile loaded while the sheet was open.
    ref.listen(appPreferredTimezoneProvider, (_, timezone) {
      if (isEditing || hasEditedStartDate.value) return;
      startDate.value = effectiveToday(preferredTimezone: timezone);
    });
    final savedCount = existingTransaction?.recurrenceRule?.occurrenceCount;
    final hasEndDate = useState<bool>(
      savedCount == null &&
          existingTransaction?.recurrenceRule?.endDate != null,
    );
    final useCount = useState(savedCount != null);
    final countController = useTextEditingController(
      text: '${savedCount ?? 12}',
    );
    useListenable(countController);
    final countFocus = useFocusNode();
    final endDate = useState<DateTime?>(() {
      final existingEndDate = existingTransaction?.recurrenceRule?.endDate;
      if (existingEndDate == null) return null;
      return DateTime(
        existingEndDate.year,
        existingEndDate.month,
        existingEndDate.day,
      );
    }());
    final customInterval = useState<int?>(
      existingTransaction?.recurrenceRule?.interval,
    );

    // Reminder: on edit, initialize from recurrenceRule.reminder; on add, use defaults
    final existingRule = existingTransaction?.recurrenceRule;
    final hasReminder = useState<bool>(
      isEditing ? (existingRule?.reminderEnabled ?? false) : true,
    );
    final reminderValue = useState<int>(existingRule?.reminderValue ?? 1);
    final reminderUnit = useState<String>(existingRule?.reminderUnit ?? 'days');
    final reminderBeforeAffixes = resolveReminderBeforeAffixes(
      before: context.l10n.before,
      beforePrefix: context.l10n.beforePrefix,
      beforeSuffix: context.l10n.beforeSuffix,
    );
    final isLoading = useState<bool>(false);

    // View mode / household selection for default sharing behaviour
    final householdScope = ref.watch(householdScopeProvider);
    final authState = ref.watch(authProvider);
    final currentUserId = authState.uid.isNotEmpty ? authState.uid : null;

    final existingHouseholdId = existingTransaction?.householdId;
    final isExistingPortfolio =
        existingHouseholdId != null &&
        householdScope.isPortfolioId(existingHouseholdId);

    final initialAccountType = () {
      if (isExistingPortfolio) {
        return ActiveWalletType.portfolio;
      }
      if (existingHouseholdId != null) {
        return ActiveWalletType.household;
      }
      return householdScope.activeAccountType;
    }();
    final initialAccountHouseholdId =
        existingHouseholdId ?? householdScope.activeAccountHouseholdId;
    final selectedAccountType = useState<ActiveWalletType>(initialAccountType);
    final selectedAccountHouseholdId = useState<String?>(
      initialAccountHouseholdId,
    );

    // Sharing + split state
    final isSharedWithHousehold = useState<bool>(
      selectedAccountType.value == ActiveWalletType.household &&
          selectedAccountHouseholdId.value != null,
    );
    final selectedHouseholdId = useState<String?>(
      selectedAccountType.value == ActiveWalletType.household
          ? selectedAccountHouseholdId.value
          : null,
    );
    // Initialize payer to current user for ADD mode + household sharing
    final selectedPayerUserId = useState<String?>(
      existingTransaction?.payerUserId ??
          (!isEditing &&
                  selectedAccountType.value == ActiveWalletType.household &&
                  selectedAccountHouseholdId.value != null
              ? currentUserId
              : null),
    );
    final customSplitType = useState<SplitType?>(null);
    final customSplits = useState<List<MemberSplit>?>(null);
    final hasEditedSplit = useRef(false);
    final hasManuallyChangedPayer = useState(false);
    // The payer left the Space: whoever confirms a payment paid it.
    final hasSeriesNoPayer = useState(false);
    final loadedSplitGroupId = useState<String?>(
      existingTransaction?.splitGroupId,
    );
    final initialSplitSignature = useRef<String?>(null);

    final householdsAsync = currentUserId != null
        ? ref.watch(userHouseholdsProvider(currentUserId))
        : const AsyncValue<List<Household>>.data([]);
    final selectedFinancialAccountId = useState<String?>(
      existingTransaction?.accountId,
    );
    final hasManuallySelectedFinancialAccount = useState<bool>(false);
    final hasChosenNoWallet = useState<bool>(false);
    final availableHouseholds =
        householdsAsync.valueOrNull ?? const <Household>[];
    final shareableHouseholds = availableHouseholds
        .where((household) => !household.isPortfolio)
        .toList(growable: false);
    final portfolioHouseholds = availableHouseholds
        .where((household) => household.isPortfolio)
        .toList(growable: false);

    Household? findHouseholdById(String? householdId) {
      if (householdId == null) return null;
      for (final household in availableHouseholds) {
        if (household.id == householdId) return household;
      }
      return null;
    }

    List<_RecurringAccountOption> buildAccountOptions() {
      final options = <_RecurringAccountOption>[
        _RecurringAccountOption(
          type: ActiveWalletType.personal,
          label: context.l10n.personalScope,
        ),
      ];

      for (final household in availableHouseholds) {
        final isPortfolio = household.isPortfolio;
        options.add(
          _RecurringAccountOption(
            type: isPortfolio
                ? ActiveWalletType.portfolio
                : ActiveWalletType.household,
            householdId: household.id,
            isPortfolio: isPortfolio,
            label: isPortfolio
                ? '${household.name} · ${context.l10n.privateSpace}'
                : '${household.name} · ${context.l10n.sharedSpace}',
          ),
        );
      }

      return options;
    }

    _RecurringAccountOption currentAccountOption() {
      return _RecurringAccountOption(
        type: selectedAccountType.value,
        householdId: selectedAccountType.value == ActiveWalletType.personal
            ? null
            : selectedAccountHouseholdId.value,
        label: '',
        isPortfolio: selectedAccountType.value == ActiveWalletType.portfolio,
      );
    }

    String accountDisplayValue() {
      if (householdsAsync.isLoading &&
          selectedAccountType.value != ActiveWalletType.personal) {
        return context.l10n.loading;
      }

      switch (selectedAccountType.value) {
        case ActiveWalletType.personal:
          return context.l10n.personalScope;
        case ActiveWalletType.portfolio:
          final household = findHouseholdById(selectedAccountHouseholdId.value);
          return household?.name ?? context.l10n.privateSpace;
        case ActiveWalletType.household:
          final household = findHouseholdById(selectedAccountHouseholdId.value);
          return household?.name ?? context.l10n.tapToSet;
      }
    }

    void clearSplitConfig() {
      customSplitType.value = null;
      customSplits.value = null;
      hasEditedSplit.value = false;
      initialSplitSignature.value = null;
      loadedSplitGroupId.value = null;
    }

    Future<void> handleEditSpace() async {
      if (householdsAsync.isLoading) return;

      final options = buildAccountOptions();
      if (options.length <= 1) return;

      final current = currentAccountOption();
      final initial = options.contains(current) ? current : options.first;

      final selected =
          await showTransactionSelectionSheet<_RecurringAccountOption>(
            context: context,
            items: options,
            getLabel: (option) => option.label,
            initial: initial,
          );

      if (selected == null || selected == current) return;

      final previousHouseholdId = selectedHouseholdId.value;
      final nextHouseholdId = selected.type == ActiveWalletType.household
          ? selected.householdId
          : null;

      selectedAccountType.value = selected.type;
      selectedAccountHouseholdId.value = selected.householdId;
      selectedFinancialAccountId.value = null;
      hasManuallySelectedFinancialAccount.value = false;
      hasChosenNoWallet.value = false;

      if (selected.type == ActiveWalletType.household) {
        isSharedWithHousehold.value = nextHouseholdId != null;
        selectedHouseholdId.value = nextHouseholdId;
        if (previousHouseholdId != nextHouseholdId) {
          clearSplitConfig();
        }
        selectedPayerUserId.value ??=
            existingTransaction?.payerUserId ?? currentUserId;
      } else {
        isSharedWithHousehold.value = false;
        selectedHouseholdId.value = null;
        if (previousHouseholdId != null) {
          clearSplitConfig();
        }
      }
    }

    final canShowSharingSection =
        currentUserId != null &&
        selectedAccountType.value == ActiveWalletType.household &&
        selectedAccountHouseholdId.value != null;
    final walletScopeHouseholdId = switch (selectedAccountType.value) {
      ActiveWalletType.personal => null,
      ActiveWalletType.portfolio => selectedAccountHouseholdId.value,
      ActiveWalletType.household => selectedHouseholdId.value,
    };

    final scopedAccountsAsync = ref.watch(
      walletsByCurrencyStateProvider(
        WalletsCurrencyQuery(
          householdId: walletScopeHouseholdId,
          currency: selectedCurrency.value,
        ),
      ),
    );
    final activeAccounts =
        scopedAccountsAsync.valueOrNull ?? const <WalletEntity>[];
    // The series' own wallet stays a choice where the list lacks it (archived,
    // or not loaded) until the user changes the currency or Space.
    final ownAccountId = existingTransaction?.accountId;
    final scopedAccounts = [
      ...activeAccounts,
      if (ownAccountId != null &&
          selectedCurrency.value.toUpperCase() ==
              existingTransaction!.currency.toUpperCase() &&
          walletScopeHouseholdId == existingHouseholdId &&
          !activeAccounts.any((account) => account.id == ownAccountId))
        WalletEntity(
          id: ownAccountId,
          userId: existingTransaction!.userId ?? '',
          householdId: existingHouseholdId,
          name: context.l10n.wallet,
          icon: 'wallet',
          color: '',
          currency: selectedCurrency.value,
          openingBalanceCents: 0,
          goalAmountCents: null,
          isDefault: false,
          isSystem: false,
          isArchived: true,
          currentBalanceCents: 0,
        ),
    ];
    final canSelectFinancialAccount =
        scopedAccountsAsync.hasValue && scopedAccounts.isNotEmpty;
    // "No wallet" is a choice: editing another field must not bind the series
    // to a wallet, whose balance its payments would then change.
    final keepsNoWallet =
        hasChosenNoWallet.value ||
        (isEditing &&
            ownAccountId == null &&
            walletScopeHouseholdId == existingHouseholdId &&
            !hasManuallySelectedFinancialAccount.value);

    useEffect(
      () {
        if (scopedAccounts.isEmpty) {
          if (selectedFinancialAccountId.value != null) {
            selectedFinancialAccountId.value = null;
          }
          hasManuallySelectedFinancialAccount.value = false;
          return null;
        }

        final currentId = selectedFinancialAccountId.value;
        final hasCurrent =
            currentId != null &&
            scopedAccounts.any((account) => account.id == currentId);
        final defaultId = () {
          for (final account in scopedAccounts) {
            if (account.isDefault) return account.id;
          }
          return null;
        }();

        String? desiredId;

        if (keepsNoWallet) {
          desiredId = null;
        } else if (isEditing) {
          if (hasCurrent) {
            desiredId = currentId;
          } else {
            final boundId = existingTransaction?.accountId;
            if (boundId != null &&
                scopedAccounts.any((account) => account.id == boundId)) {
              desiredId = boundId;
            } else {
              desiredId = defaultId;
            }
          }
        } else {
          if (hasManuallySelectedFinancialAccount.value && hasCurrent) {
            desiredId = currentId;
          } else {
            desiredId = defaultId;
          }
        }

        if (selectedFinancialAccountId.value != desiredId) {
          selectedFinancialAccountId.value = desiredId;
        }
        return null;
      },
      [
        scopedAccounts,
        isEditing,
        existingTransaction?.accountId,
        hasManuallySelectedFinancialAccount.value,
        keepsNoWallet,
      ],
    );

    useEffect(
      () {
        String? resolvePreferredHouseholdId(List<Household> households) {
          if (households.isEmpty) return null;
          final preferredIds = <String?>[
            existingHouseholdId,
            selectedAccountHouseholdId.value,
            householdScope.activeAccountHouseholdId,
          ];
          for (final candidateId in preferredIds) {
            if (candidateId != null &&
                households.any((household) => household.id == candidateId)) {
              return candidateId;
            }
          }
          return households.first.id;
        }

        switch (selectedAccountType.value) {
          case ActiveWalletType.personal:
            if (selectedAccountHouseholdId.value != null) {
              selectedAccountHouseholdId.value = null;
            }
            if (selectedHouseholdId.value != null) {
              clearSplitConfig();
              selectedHouseholdId.value = null;
            }
            if (isSharedWithHousehold.value) {
              isSharedWithHousehold.value = false;
            }
            return null;
          case ActiveWalletType.portfolio:
            final resolvedPortfolioId = resolvePreferredHouseholdId(
              portfolioHouseholds,
            );
            if (selectedAccountHouseholdId.value != resolvedPortfolioId) {
              selectedAccountHouseholdId.value = resolvedPortfolioId;
            }
            if (selectedHouseholdId.value != null) {
              clearSplitConfig();
              selectedHouseholdId.value = null;
            }
            if (isSharedWithHousehold.value) {
              isSharedWithHousehold.value = false;
            }
            return null;
          case ActiveWalletType.household:
            final resolvedHouseholdId = resolvePreferredHouseholdId(
              shareableHouseholds,
            );
            if (selectedAccountHouseholdId.value != resolvedHouseholdId) {
              selectedAccountHouseholdId.value = resolvedHouseholdId;
            }
            if (selectedHouseholdId.value != resolvedHouseholdId) {
              if (selectedHouseholdId.value != null &&
                  selectedHouseholdId.value != resolvedHouseholdId) {
                clearSplitConfig();
              }
              selectedHouseholdId.value = resolvedHouseholdId;
            }
            final shouldShare = resolvedHouseholdId != null;
            if (isSharedWithHousehold.value != shouldShare) {
              isSharedWithHousehold.value = shouldShare;
            }
            if (shouldShare) {
              selectedPayerUserId.value ??=
                  existingTransaction?.payerUserId ?? currentUserId;
            }
            return null;
        }
      },
      [
        selectedAccountType.value,
        shareableHouseholds,
        portfolioHouseholds,
        householdScope.activeAccountHouseholdId,
        existingHouseholdId,
        existingTransaction?.payerUserId,
        currentUserId,
      ],
    );

    final membersAsync =
        (selectedAccountType.value == ActiveWalletType.household &&
            isSharedWithHousehold.value &&
            selectedHouseholdId.value != null)
        ? ref.watch(householdMembersProvider(selectedHouseholdId.value!))
        : const AsyncValue<List<HouseholdMember>>.data([]);

    useEffect(() {
      hasManuallySelectedFinancialAccount.value = false;
      return null;
    }, [walletScopeHouseholdId]);

    // When editing a shared recurring transaction, load existing split configuration
    // from the household split groups so the inline split editor reflects the
    // latest backend state.
    useEffect(
      () {
        if (!isEditing) {
          return null;
        }
        if (existingTransaction?.householdId == null) {
          return null;
        }
        if (!isSharedWithHousehold.value) {
          return null;
        }
        if (selectedHouseholdId.value != existingTransaction?.householdId) {
          return null;
        }

        if (!membersAsync.hasValue) {
          return null;
        }

        final members = membersAsync.value;
        if (members == null || members.isEmpty) {
          return null;
        }

        Future.microtask(() async {
          final householdId = existingTransaction!.householdId!;
          final expenseId = existingTransaction!.id;

          try {
            // IMPORTANT: For the recurring edit sheet we always want
            // the freshest split data from the backend, not a
            // potentially stale cached snapshot. Use the base
            // householdSplitsProvider here (no RequestDeduplicator),
            // which is exactly what happens after a full app restart
            // when you see the correct 500/900 amounts.
            final effectiveSplits = await ref.read(
              householdSplitsProvider(
                HouseholdSplitsParams(householdId: householdId),
              ).future,
            );

            final matchingGroups = effectiveSplits
                .where((g) => g.expenseId == expenseId)
                .toList();

            if (matchingGroups.isEmpty) {
              return;
            }

            // If there are multiple groups (should be rare), prefer the newest
            matchingGroups.sort((a, b) => b.createdAt.compareTo(a.createdAt));
            final splitGroup = matchingGroups.first;
            loadedSplitGroupId.value = splitGroup.id;

            final lines = splitGroup.splitLines;
            if (lines == null || lines.isEmpty) {
              return;
            }

            final memberSplits = <MemberSplit>[];
            for (final member in members) {
              ExpenseSplitLine? matchingLine;
              for (final line in lines) {
                if (line.userId == member.userId) {
                  matchingLine = line;
                  break;
                }
              }

              if (matchingLine == null) {
                continue;
              }

              memberSplits.add(
                MemberSplit(
                  member: member,
                  amount: matchingLine.amountCents != null
                      ? matchingLine.amountCents! / 100.0
                      : null,
                  percentage: matchingLine.percentage,
                  shares: matchingLine.shares,
                  includedInAmount: true,
                  includedInPercentage: true,
                ),
              );
            }

            if (memberSplits.isEmpty) {
              return;
            }

            final uiSplitType = _mapDbSplitTypeToUiSplitType(
              splitGroup.splitType,
            );

            customSplitType.value = uiSplitType;
            customSplits.value = memberSplits;
            initialSplitSignature.value = _buildSplitSignature(
              uiSplitType,
              memberSplits,
            );

            hasSeriesNoPayer.value = splitGroup.payerUserId.isEmpty;
            if (selectedPayerUserId.value == null) {
              selectedPayerUserId.value = hasSeriesNoPayer.value
                  ? currentUserId
                  : splitGroup.payerUserId;
            }
          } catch (error) {}
        });

        return null;
      },
      [
        isEditing,
        existingTransaction?.id,
        existingTransaction?.householdId,
        selectedHouseholdId.value,
        isSharedWithHousehold.value,
        membersAsync,
      ],
    );

    // Parsed amount used for split editor defaults
    final parsedAmount = double.tryParse(amountController.text.trim());
    final hasAmountForSplit = parsedAmount != null && parsedAmount > 0;
    final previousAmountRef = useRef<double?>(
      isEditing ? existingTransaction?.amount : null,
    );
    useEffect(() {
      if (previousAmountRef.value == null && hasAmountForSplit) {
        previousAmountRef.value = parsedAmount;
      }
      return null;
    }, [hasAmountForSplit]);

    // Initialize payer when household mode is active on mount
    useEffect(
      () {
        // For EDIT mode, we must NOT blindly override the payer with the
        // current user. The authoritative source for payer on shared
        // recurring expenses is the split group, which is loaded
        // asynchronously in the RECURRENT LOAD SPLIT effect above.
        // Only seed from existingTransaction.payerUserId when it is
        // actually present.
        if (isEditing &&
            isSharedWithHousehold.value &&
            selectedHouseholdId.value != null &&
            selectedPayerUserId.value == null &&
            existingTransaction?.payerUserId != null) {
          selectedPayerUserId.value = existingTransaction!.payerUserId;
        }

        // Only for ADD mode in household mode
        if (!isEditing &&
            selectedAccountType.value == ActiveWalletType.household &&
            isSharedWithHousehold.value &&
            selectedHouseholdId.value != null &&
            selectedPayerUserId.value == null &&
            currentUserId != null) {
          selectedPayerUserId.value = currentUserId;
        }
        return null;
      },
      [
        isEditing,
        selectedAccountType.value,
        isSharedWithHousehold.value,
        selectedHouseholdId.value,
        selectedPayerUserId.value,
        currentUserId,
        existingTransaction?.payerUserId,
      ],
    );

    // Whenever the amount changes for NEW recurring expenses, clear any
    // previously configured custom splits so the split editor can
    // re-initialize based on the new total. For EDIT mode, we must
    // preserve the current split configuration so user edits are
    // actually sent to the backend.
    useEffect(() {
      if (!isEditing) {
        customSplitType.value = null;
        customSplits.value = null;
        hasEditedSplit.value = false;
      }
      return null;
    }, [currentAmountText]);

    useEffect(() {
      if (!isEditing) return null;
      if (!hasAmountForSplit) return null;
      if (customSplitType.value != SplitType.amount) return null;
      final splits = customSplits.value;
      if (splits == null || splits.isEmpty) return null;

      final currentTotal = parsedAmount;
      final previousTotal = previousAmountRef.value;
      previousAmountRef.value = currentTotal;
      if (previousTotal == null ||
          (previousTotal - currentTotal).abs() < 0.01) {
        return null;
      }

      customSplits.value = rescaleAmountSplits(
        splits: splits,
        previousTotal: previousTotal,
        newTotal: currentTotal,
      );
      return null;
    }, [parsedAmount, customSplitType.value]);

    final lifecycleActor = ref.watch(authProvider.select((state) => state.uid));
    final lifecycleState = existingTransaction != null
        ? ref.watch(pendingRecurringSeriesLifecycleProvider(lifecycleActor))
        : null;
    final lifecyclePending =
        existingTransaction != null &&
        lifecycleState?.valueOrNull?.contains(existingTransaction!.id) == true;
    // Another member's Space series is read-only unless the user is its
    // creator, the Space owner or an admin: no save, stop, replacement or
    // delete. Unknown while the role loads: the server decides.
    final managementRefused =
        existingTransaction != null &&
        ref.watch(
              canManageSpaceTransactionProvider((
                householdId: existingTransaction!.householdId,
                transactionUserId: existingTransaction!.userId,
              )),
            ) ==
            false;
    final canManageSchedule =
        existingTransaction != null &&
        !managementRefused &&
        !isStopped &&
        existingTransaction!.bankAccountId == null &&
        !existingTransaction!.providerRecurring;

    // Stop and replacement are durable lifecycle commands in the shared outbox.
    Future<bool> queueSeriesLifecycle(Map<String, dynamic> body) async {
      final series = existingTransaction;
      if (series == null ||
          lifecycleActor.isEmpty ||
          lifecyclePending ||
          isLoading.value) {
        return false;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      isLoading.value = true;
      try {
        final db = await container.read(localDatabaseProvider.future);
        if (!context.mounted ||
            container.read(authProvider).uid != lifecycleActor) {
          return false;
        }
        final requestId =
            'series:${series.id}:${DateTime.now().microsecondsSinceEpoch}';
        await db.enqueueMutation(
          clientMutationId: requestId,
          entityType: 'recurring_occurrence',
          entityId: series.id,
          operation: 'invoke_function',
          payload: {
            'userId': lifecycleActor,
            'householdId': series.householdId,
            'functionName': 'recurring-lifecycle',
            'requestBody': {'recurringId': series.id, ...body},
          },
        );
        container.read(recurringReadRefreshSignalProvider.notifier).state++;
        scheduleMobileOutboxDrain(container);
        return true;
      } catch (_) {
        if (context.mounted) {
          AppToast.error(context, context.l10n.failedToUpdateRecurringExpense);
        }
        return false;
      } finally {
        if (context.mounted) isLoading.value = false;
      }
    }

    Future<void> handleStop() async {
      final confirmed = await MonekoAlertDialog.show(
        context: context,
        title: context.l10n.recurringStopSchedule,
        description: context.l10n.recurringStopScheduleDescription,
        confirmLabel: context.l10n.recurringStopSchedule,
        cancelLabel: context.l10n.cancel,
        isDestructive: true,
      );
      if (!context.mounted || confirmed?.confirmed != true) return;
      if (await queueSeriesLifecycle({'operation': 'stop'}) &&
          context.mounted) {
        Navigator.of(context).pop(true);
      }
    }

    // Cadence changes on a series with history start a replacement series; the
    // server ends the original after its due and recorded occurrences.
    Future<void> handleReplaceSchedule() async {
      final series = existingTransaction;
      if (series == null) return;
      final rule = series.recurrenceRule;
      final counted = rule?.occurrenceCount != null;
      final cadence = await showRecurrencePicker(
        context: context,
        currentFrequency: rule?.frequency ?? 'monthly',
        currentInterval: rule?.interval,
      );
      if (cadence == null || !context.mounted) return;
      final today = effectiveToday(
        preferredTimezone: ref.read(appPreferredTimezoneProvider),
      );
      ({int? remainingCount, DateTime firstStartDate})? budget;
      try {
        final repository = await ref.read(
          recurringReadRepositoryProvider.future,
        );
        budget = await repository.fetchReplacementBudget(
          userId: lifecycleActor,
          recurringId: series.id,
        );
      } catch (_) {
        // Offline: the server recalculates the start window and count.
      }
      if (!context.mounted || ref.read(authProvider).uid != lifecycleActor) {
        return;
      }
      final firstDay =
          budget?.firstStartDate ??
          DateTime(today.year, today.month, today.day + 1);
      final lastDay = !counted && rule?.endDate != null
          ? rule!.endDate!
          : DateTime(firstDay.year + 10, 12, 31);
      if (lastDay.isBefore(firstDay)) {
        AppToast.error(context, context.l10n.recurringOccurrenceNotAvailable);
        return;
      }
      final start = await showTransactionDatePicker(
        context: context,
        currentDate: firstDay,
        firstDate: firstDay,
        lastDate: lastDay,
      );
      if (start == null || !context.mounted) return;
      final choice = await MonekoBottomSheet.show<_ReplacementChoice>(
        context: context,
        title: context.l10n.recurringChangeSchedule,
        builder: (_) => _ReplaceScheduleConfirmation(
          startDate: start,
          isCounted: counted,
          remainingCount: budget?.remainingCount,
          endDate: counted ? null : rule?.endDate,
        ),
      );
      if (choice == null || !context.mounted) return;
      final queued = await queueSeriesLifecycle({
        'operation': 'replace',
        'replacementId': const Uuid().v4(),
        'startDate': formatDateOnlyYmd(start),
        'frequency': cadence.frequency,
        'interval': cadence.frequency == 'biweekly' ? 1 : cadence.interval ?? 1,
        if (choice.count != null) 'occurrenceCount': choice.count,
        if (counted && choice.count == null && budget?.remainingCount != null)
          'expectedRemainingCount': budget!.remainingCount,
      });
      if (queued && context.mounted) Navigator.of(context).pop(true);
    }

    // "3 of 12 due · last on 15 Jun 2027" for an occurrence limit.
    String? occurrenceProgressLabel() {
      final count = int.tryParse(countController.text.trim());
      if (count == null || count < 1 || count > 10000) return null;
      final last = RecurrenceRule.finalSlotDate(
        startDate.value,
        selectedFrequency.value,
        customInterval.value ?? 1,
        count,
      );
      if (last == null) return null;
      final elapsed = count == savedCount
          ? existingTransaction?.scheduledElapsed ?? 0
          : (existingTransaction?.scheduledElapsed ?? 0).clamp(0, count);
      // Generated placeholders are ordered (date, elapsed, total).
      return context.l10n.recurringOccurrenceProgress(
        formatLocalizedDate(context, last, includeYear: true),
        elapsed,
        count,
      );
    }

    Future<void> handleSave() async {
      if (lifecyclePending || managementRefused) return;
      final occurrenceCount = useCount.value
          ? int.tryParse(countController.text.trim())
          : null;
      final finalSlot = occurrenceCount == null
          ? null
          : RecurrenceRule.finalSlotDate(
              startDate.value,
              selectedFrequency.value,
              customInterval.value ?? 1,
              occurrenceCount,
            );
      if (useCount.value &&
          (finalSlot == null ||
              occurrenceCount == null ||
              occurrenceCount < 1 ||
              occurrenceCount > 10000)) {
        AppToast.error(context, context.l10n.recurringOccurrenceCountInvalid);
        return;
      }
      final l10n = context.l10n;
      if (selectedCategory.value == null && !isRecurringReminder.value) {
        AppToast.error(context, context.l10n.pleaseSelectCategory);
        return;
      }

      final amountText = amountController.text.trim();
      if (amountText.isEmpty && !isRecurringReminder.value) {
        AppToast.error(context, context.l10n.pleaseEnterAmount);
        return;
      }

      final amountCents = isRecurringReminder.value
          ? 0
          : tryParseMoneyToCents(amountText);
      final amount = amountCents == null ? null : centsToAmount(amountCents);
      if (amount == null ||
          amountCents == null ||
          (amountCents <= 0 && !isRecurringReminder.value)) {
        AppToast.error(context, context.l10n.pleaseEnterValidAmount);
        return;
      }

      if (ref.read(previewModeProvider).isActive) {
        final nav = Navigator.of(context, rootNavigator: true);
        if (nav.canPop()) nav.pop();
        AppToast.success(
          context,
          isEditing
              ? context.l10n.previewRecurringUpdatedForDemo
              : context.l10n.previewRecurringScheduledForDemo,
        );
        return;
      }

      if (!isRecurringReminder.value &&
          isSharedWithHousehold.value &&
          customSplitType.value != null &&
          customSplits.value != null &&
          customSplits.value!.isNotEmpty) {
        final isValid = splitValuesAddUp(
          type: customSplitType.value!,
          splits: customSplits.value!,
          totalAmount: amount,
        );
        if (!isValid && customSplitType.value == SplitType.percentage) {
          AppToast.error(context, context.l10n.percentagesMustTotal100);
          return;
        }
        if (!isValid) {
          final currencySymbol = resolveCurrencySymbol(selectedCurrency.value);
          AppToast.error(
            context,
            context.l10n.splitAmountsMustEqual(
              currencySymbol,
              formatLocalizedNumber(
                context,
                double.parse(formatAmount(amount)),
              ),
              currencySymbol,
            ),
          );
          return;
        }
      }

      final editedSeries = existingTransaction;
      final rememberedCategory = selectedCategory.value?.trim().toLowerCase();
      final rememberedMerchant = merchantController.text.trim();
      final rememberedDescription = descriptionController.text.trim();
      final rememberedHouseholdId = switch (selectedAccountType.value) {
        ActiveWalletType.personal => null,
        ActiveWalletType.portfolio => selectedAccountHouseholdId.value,
        ActiveWalletType.household => selectedHouseholdId.value,
      };
      final rememberedType = selectedType.value;
      final container = ProviderScope.containerOf(context, listen: false);
      final shouldOfferRememberCategory =
          editedSeries != null &&
          rememberedCategory != null &&
          shouldOfferToRememberCategory(
            merchant: rememberedMerchant,
            description: rememberedDescription,
            previousCategory: editedSeries.category,
            category: rememberedCategory,
          );

      // The sheet has already closed, so the prompt runs on the root context.
      Future<void> offerToRememberCategory({
        required BuildContext toastContext,
        required String userId,
        required String successMessage,
      }) async {
        await promptToRememberCategory(
          context: toastContext,
          container: container,
          userId: userId,
          expenseId: editedSeries!.id,
          householdId: rememberedHouseholdId,
          transactionType: rememberedType,
          merchant: rememberedMerchant,
          description: rememberedDescription,
          category: rememberedCategory!,
        );
        if (toastContext.mounted)
          AppToast.success(toastContext, successMessage);
      }

      final rootNavigator = Navigator.of(context, rootNavigator: true);
      final toastContext = rootNavigator.context;
      isLoading.value = true;
      var dialogOpen = false;
      showBlockingProcessingDialog(
        context: toastContext,
        message: context.l10n.saving,
      );
      dialogOpen = true;
      var saveCommitted = false;
      String? committedUserId;

      void closeDialog() {
        if (!dialogOpen) return;
        if (rootNavigator.canPop()) rootNavigator.pop();
        dialogOpen = false;
      }

      try {
        final userId = ref.read(authProvider).uid;
        if (userId.isEmpty) {
          AppToast.error(toastContext, context.l10n.userNotAuthenticated);
          isLoading.value = false;
          closeDialog();
          return;
        }

        RecurringTransaction? result;
        final effectiveHouseholdId = switch (selectedAccountType.value) {
          ActiveWalletType.personal => null,
          ActiveWalletType.portfolio => selectedAccountHouseholdId.value,
          ActiveWalletType.household => selectedHouseholdId.value,
        };

        final isPortfolioScope =
            selectedAccountType.value == ActiveWalletType.portfolio ||
            (effectiveHouseholdId != null &&
                householdScope.isPortfolioId(effectiveHouseholdId));
        final selectedAccountId =
            selectedFinancialAccountId.value ??
            (() {
              if (keepsNoWallet) return null;
              for (final account in scopedAccounts) {
                if (account.isDefault) return account.id;
              }
              return null;
            })();
        // A new series saved before the wallet list has loaded leaves the
        // wallet to the server (its primary one), unless "No wallet" was chosen.
        final isWalletKnown =
            isRecurringReminder.value ||
            scopedAccountsAsync.hasValue ||
            keepsNoWallet ||
            selectedAccountId != null;
        // Only household-group accounts support shared splits.
        final shareWithHousehold =
            selectedAccountType.value == ActiveWalletType.household &&
            !isPortfolioScope &&
            isSharedWithHousehold.value &&
            selectedHouseholdId.value != null;
        final activeHouseholdId = effectiveHouseholdId;
        final originalHouseholdId = existingTransaction?.householdId;
        final hasSplitConfig =
            customSplitType.value != null &&
            customSplits.value != null &&
            customSplits.value!.isNotEmpty;
        // For a new split, equal amounts the user entered are a choice. Those
        // of an untouched editor leave the Space's default split in place.
        final newSplitType =
            hasSplitConfig &&
                hasEditedSplit.value &&
                hasEqualPositiveValues(
                  customSplitType.value!,
                  customSplits.value!,
                )
            ? SplitType.equal
            : customSplitType.value;
        final currentSplitSignature = hasSplitConfig
            ? _buildSplitSignature(customSplitType.value!, customSplits.value!)
            : null;
        final initialSignature = initialSplitSignature.value;
        final sameSharedHousehold =
            shareWithHousehold &&
            originalHouseholdId != null &&
            originalHouseholdId == activeHouseholdId;
        final existingSplitGroupId =
            existingTransaction?.splitGroupId ?? loadedSplitGroupId.value;
        final amountChanged =
            isEditing &&
            existingTransaction != null &&
            (existingTransaction!.amount - amount).abs() > 0.0001;
        final currencyChanged =
            isEditing &&
            existingTransaction != null &&
            existingTransaction!.currency.toUpperCase() !=
                selectedCurrency.value.toUpperCase();
        final splitConfigChanged =
            initialSignature != null &&
            currentSplitSignature != null &&
            currentSplitSignature != initialSignature;
        final payerChangedByUser = hasManuallyChangedPayer.value;
        // Without a payer it stays that way until the user chooses one.
        final keepsNoPayer =
            hasSeriesNoPayer.value &&
            sameSharedHousehold &&
            !payerChangedByUser;
        final shouldCreateSplitGroup =
            shareWithHousehold &&
            hasSplitConfig &&
            (!sameSharedHousehold || existingSplitGroupId == null);
        final shouldSendSplitUpdate =
            shareWithHousehold &&
            hasSplitConfig &&
            sameSharedHousehold &&
            existingSplitGroupId != null &&
            (amountChanged ||
                currencyChanged ||
                splitConfigChanged ||
                payerChangedByUser);

        if (isExpense) {
          if (isEditing) {
            result = await ref
                .read(recurringTransactionSaveProvider.notifier)
                .updateRecurringExpense(
                  originalTransaction: existingTransaction,
                  isRecurringReminder:
                      isRecurringReminder.value == loadedIsReminder
                      ? null
                      : isRecurringReminder.value,
                  userId: userId,
                  expenseId: existingTransaction!.id,
                  amount: amount,
                  category: selectedCategory.value ?? 'uncategorized',
                  currency: selectedCurrency.value,
                  startDate: startDate.value,
                  frequency: selectedFrequency.value,
                  dueTime: selectedDueTime.value,
                  endDate:
                      finalSlot ?? (hasEndDate.value ? endDate.value : null),
                  occurrenceCount: occurrenceCount,
                  interval: customInterval.value,
                  description: descriptionController.text.trim().isEmpty
                      ? null
                      : descriptionController.text.trim(),
                  merchant: merchantController.text.trim().isEmpty
                      ? null
                      : merchantController.text.trim(),
                  merchantId: selectedMerchantId.value,
                  merchantDomain: selectedMerchantDomain.value,
                  merchantStructuredName: selectedMerchantStructuredName.value,
                  hasReminder: hasReminder.value,
                  reminderValue: hasReminder.value ? reminderValue.value : null,
                  reminderUnit: hasReminder.value ? reminderUnit.value : null,
                  householdId: activeHouseholdId,
                  previousHouseholdId: existingTransaction?.householdId,
                  customSplitType: shouldCreateSplitGroup
                      ? newSplitType
                      : shouldSendSplitUpdate
                      ? customSplitType.value
                      : null,
                  customSplits:
                      (shouldCreateSplitGroup || shouldSendSplitUpdate)
                      ? customSplits.value
                      : null,
                  payerUserId: shareWithHousehold && !keepsNoPayer
                      ? (selectedPayerUserId.value ?? userId)
                      : null,
                  createSplitGroup: shouldCreateSplitGroup,
                  reSplitRequested: isExplicitHouseholdReSplitRequested(
                    splitChangedByUser: splitConfigChanged,
                    payerChangedByUser: payerChangedByUser,
                  ),
                  accountId: isRecurringReminder.value
                      ? null
                      : selectedAccountId,
                );
          } else {
            // CREATE new expense
            final saveFuture = ref
                .read(recurringTransactionSaveProvider.notifier)
                .saveRecurringExpense(
                  isRecurringReminder: isRecurringReminder.value,
                  userId: userId,
                  amount: amount,
                  category: selectedCategory.value ?? 'uncategorized',
                  currency: selectedCurrency.value,
                  currencyIsFallback: currencyIsFallback.value,
                  startDate: startDate.value,
                  frequency: selectedFrequency.value,
                  dueTime: selectedDueTime.value,
                  endDate:
                      finalSlot ?? (hasEndDate.value ? endDate.value : null),
                  occurrenceCount: occurrenceCount,
                  interval: customInterval.value,
                  description: descriptionController.text.trim().isEmpty
                      ? null
                      : descriptionController.text.trim(),
                  merchant: merchantController.text.trim().isEmpty
                      ? null
                      : merchantController.text.trim(),
                  merchantId: selectedMerchantId.value,
                  merchantDomain: selectedMerchantDomain.value,
                  merchantStructuredName: selectedMerchantStructuredName.value,
                  hasReminder: hasReminder.value,
                  reminderValue: hasReminder.value ? reminderValue.value : null,
                  reminderUnit: hasReminder.value ? reminderUnit.value : null,
                  householdId: activeHouseholdId,
                  customSplitType: shareWithHousehold ? newSplitType : null,
                  customSplits: shareWithHousehold && !isRecurringReminder.value
                      ? customSplits.value
                      : null,
                  payerUserId: shareWithHousehold
                      ? (selectedPayerUserId.value ?? userId)
                      : null,
                  accountId: isRecurringReminder.value
                      ? null
                      : selectedAccountId,
                  isWalletKnown: isWalletKnown,
                );
            final providerContainer = ProviderScope.containerOf(
              context,
              listen: false,
            );
            isLoading.value = false;
            if (context.mounted) {
              closeDialog();
              Navigator.of(context).pop(true);
              AppToast.success(
                toastContext,
                l10n.recurringExpenseAddedSuccessfully,
              );
            }
            unawaited(
              saveFuture.then((saved) {
                if (saved != null) {
                  providerContainer
                      .read(walletActionsProvider)
                      .refreshAccountData();
                  providerContainer.invalidate(pocketDetailsProvider);
                  return;
                }
                if (!toastContext.mounted) return;
                AppToast.error(
                  toastContext,
                  l10n.failedToSaveRecurringTransaction,
                );
              }),
            );
            return;
          }
        } else {
          if (isEditing) {
            result = await ref
                .read(recurringTransactionSaveProvider.notifier)
                .updateRecurringIncome(
                  originalTransaction: existingTransaction,
                  isRecurringReminder:
                      isRecurringReminder.value == loadedIsReminder
                      ? null
                      : isRecurringReminder.value,
                  userId: userId,
                  expenseId: existingTransaction!.id,
                  amount: amount,
                  category: selectedCategory.value ?? 'uncategorized',
                  currency: selectedCurrency.value,
                  startDate: startDate.value,
                  frequency: selectedFrequency.value,
                  dueTime: selectedDueTime.value,
                  endDate:
                      finalSlot ?? (hasEndDate.value ? endDate.value : null),
                  occurrenceCount: occurrenceCount,
                  interval: customInterval.value,
                  description: descriptionController.text.trim().isEmpty
                      ? null
                      : descriptionController.text.trim(),
                  merchant: merchantController.text.trim().isEmpty
                      ? null
                      : merchantController.text.trim(),
                  merchantId: selectedMerchantId.value,
                  merchantDomain: selectedMerchantDomain.value,
                  merchantStructuredName: selectedMerchantStructuredName.value,
                  hasReminder: hasReminder.value,
                  reminderValue: hasReminder.value ? reminderValue.value : null,
                  reminderUnit: hasReminder.value ? reminderUnit.value : null,
                  householdId: activeHouseholdId,
                  previousHouseholdId: existingTransaction?.householdId,
                  customSplitType: shouldCreateSplitGroup
                      ? newSplitType
                      : shouldSendSplitUpdate
                      ? customSplitType.value
                      : null,
                  customSplits:
                      (shouldCreateSplitGroup || shouldSendSplitUpdate)
                      ? customSplits.value
                      : null,
                  payerUserId: shareWithHousehold && !keepsNoPayer
                      ? (selectedPayerUserId.value ?? userId)
                      : null,
                  createSplitGroup: shouldCreateSplitGroup,
                  reSplitRequested: isExplicitHouseholdReSplitRequested(
                    splitChangedByUser: splitConfigChanged,
                    payerChangedByUser: payerChangedByUser,
                  ),
                  accountId: isRecurringReminder.value
                      ? null
                      : selectedAccountId,
                );
          } else {
            // CREATE new income
            final saveFuture = ref
                .read(recurringTransactionSaveProvider.notifier)
                .saveRecurringIncome(
                  isRecurringReminder: isRecurringReminder.value,
                  userId: userId,
                  amount: amount,
                  category: selectedCategory.value ?? 'uncategorized',
                  currency: selectedCurrency.value,
                  currencyIsFallback: currencyIsFallback.value,
                  startDate: startDate.value,
                  frequency: selectedFrequency.value,
                  dueTime: selectedDueTime.value,
                  endDate:
                      finalSlot ?? (hasEndDate.value ? endDate.value : null),
                  occurrenceCount: occurrenceCount,
                  interval: customInterval.value,
                  description: descriptionController.text.trim().isEmpty
                      ? null
                      : descriptionController.text.trim(),
                  merchant: merchantController.text.trim().isEmpty
                      ? null
                      : merchantController.text.trim(),
                  merchantId: selectedMerchantId.value,
                  merchantDomain: selectedMerchantDomain.value,
                  merchantStructuredName: selectedMerchantStructuredName.value,
                  hasReminder: hasReminder.value,
                  reminderValue: hasReminder.value ? reminderValue.value : null,
                  reminderUnit: hasReminder.value ? reminderUnit.value : null,
                  householdId: activeHouseholdId,
                  customSplitType: shareWithHousehold ? newSplitType : null,
                  customSplits: shareWithHousehold && !isRecurringReminder.value
                      ? customSplits.value
                      : null,
                  payerUserId: shareWithHousehold
                      ? (selectedPayerUserId.value ?? userId)
                      : null,
                  accountId: isRecurringReminder.value
                      ? null
                      : selectedAccountId,
                  isWalletKnown: isWalletKnown,
                );
            final providerContainer = ProviderScope.containerOf(
              context,
              listen: false,
            );
            isLoading.value = false;
            if (context.mounted) {
              closeDialog();
              Navigator.of(context).pop(true);
              AppToast.success(
                toastContext,
                l10n.recurringIncomeAddedSuccessfully,
              );
            }
            unawaited(
              saveFuture.then((saved) {
                if (saved != null) {
                  providerContainer
                      .read(walletActionsProvider)
                      .refreshAccountData();
                  providerContainer.invalidate(pocketDetailsProvider);
                  return;
                }
                if (!toastContext.mounted) return;
                AppToast.error(
                  toastContext,
                  l10n.failedToSaveRecurringTransaction,
                );
              }),
            );
            return;
          }
        }

        isLoading.value = false;

        if (result != null) {
          saveCommitted = true;
          committedUserId = userId;

          // Get current view mode to determine which scope to refresh
          final currentScope = ref.read(householdScopeProvider);
          final currentHouseholdId = currentScope.activeAccountHouseholdId;

          // CRITICAL: Force refresh based on CURRENT VIEW MODE
          // This ensures the page the user is viewing refreshes immediately
          if (currentScope.activeAccountType != ActiveWalletType.personal &&
              currentHouseholdId != null) {
            // Invalidate RequestDeduplicator cache for household data
            ref
                .read(cacheInvalidatorProvider)
                .invalidateHouseholdData(currentHouseholdId);
            // Mirror unified_transaction_sheet: invalidate the full
            // household split provider families so ALL consumers
            // (recurring sheet, dashboard, etc.) are forced to
            // reload from the backend.
            ref.invalidate(householdSplitsProvider);
            ref.invalidate(cachedHouseholdSplitsProvider);

            // Force refresh (not invalidate) to reload data while keeping state

            await ref
                .read(
                  recurringTransactionsProvider(currentHouseholdId).notifier,
                )
                .refresh(userId);

            ref.invalidate(pocketsProvider);
          } else {
            // Force refresh (not invalidate) to reload data while keeping state

            await ref
                .read(recurringTransactionsProvider(null).notifier)
                .refresh(userId);

            ref.invalidate(pocketsProvider);
          }

          // ALSO refresh the scope where the transaction is actually stored (if different from current view)
          // This ensures consistency across all scopes
          if (activeHouseholdId != null &&
              activeHouseholdId != currentHouseholdId) {
            ref
                .read(cacheInvalidatorProvider)
                .invalidateHouseholdData(activeHouseholdId);
            // Ensure all household split consumers for this scope
            // also reload, not just the cached provider.
            ref.invalidate(householdSplitsProvider);
            ref.invalidate(cachedHouseholdSplitsProvider);

            await ref
                .read(recurringTransactionsProvider(activeHouseholdId).notifier)
                .refresh(userId);

            ref.invalidate(pocketsProvider);
          } else if (activeHouseholdId == null &&
              currentScope.activeAccountType != ActiveWalletType.personal) {
            // Transaction is personal but we're in household view - also refresh personal scope

            await ref
                .read(recurringTransactionsProvider(null).notifier)
                .refresh(userId);

            ref.invalidate(pocketsProvider);
          }

          final previousHouseholdId = existingTransaction?.householdId;
          if (isEditing && previousHouseholdId != activeHouseholdId) {
            if (previousHouseholdId != null &&
                previousHouseholdId != currentHouseholdId &&
                previousHouseholdId != activeHouseholdId) {
              ref
                  .read(cacheInvalidatorProvider)
                  .invalidateHouseholdData(previousHouseholdId);
              ref.invalidate(householdSplitsProvider);
              ref.invalidate(cachedHouseholdSplitsProvider);
              await ref
                  .read(
                    recurringTransactionsProvider(previousHouseholdId).notifier,
                  )
                  .refresh(userId);
              ref.invalidate(pocketsProvider);
            } else if (previousHouseholdId == null &&
                currentScope.activeAccountType != ActiveWalletType.personal &&
                activeHouseholdId != null) {
              await ref
                  .read(recurringTransactionsProvider(null).notifier)
                  .refresh(userId);
              ref.invalidate(pocketsProvider);
            }
          }

          ref.read(walletActionsProvider).refreshAccountData();
          ref.invalidate(pocketDetailsProvider);

          if (context.mounted) {
            closeDialog();
            Navigator.of(context).pop(true);
            final successMsg = isExpense
                ? (isEditing
                      ? l10n.recurringExpenseUpdatedSuccessfully
                      : l10n.recurringExpenseAddedSuccessfully)
                : (isEditing
                      ? l10n.recurringIncomeUpdatedSuccessfully
                      : l10n.recurringIncomeAddedSuccessfully);

            if (shouldOfferRememberCategory) {
              unawaited(
                offerToRememberCategory(
                  toastContext: toastContext,
                  userId: userId,
                  successMessage: successMsg,
                ),
              );
              return;
            }

            AppToast.success(toastContext, successMsg);
          }
        } else {
          Object? saveError;
          final saveState = ref.read(recurringTransactionSaveProvider);

          saveState.when(
            data: (_) {},
            loading: () {},
            error: (err, _) {
              saveError = err;
            },
          );

          final msg = ErrorHandler.getUserFriendlyMessage(
            saveError ?? l10n.failedToSaveRecurringTransaction,
            context: BackendErrorContext.saveRecurring,
          );

          if (context.mounted) {
            closeDialog();
            AppToast.error(toastContext, msg);
          }
        }
      } catch (e) {
        isLoading.value = false;
        if (saveCommitted) {
          closeDialog();
          if (!context.mounted) return;
          Navigator.of(context).pop(true);
          final successMsg = isExpense
              ? (isEditing
                    ? l10n.recurringExpenseUpdatedSuccessfully
                    : l10n.recurringExpenseAddedSuccessfully)
              : (isEditing
                    ? l10n.recurringIncomeUpdatedSuccessfully
                    : l10n.recurringIncomeAddedSuccessfully);
          final savedUserId = committedUserId;
          if (shouldOfferRememberCategory && savedUserId != null) {
            unawaited(
              offerToRememberCategory(
                toastContext: toastContext,
                userId: savedUserId,
                successMessage: successMsg,
              ),
            );
          } else {
            AppToast.success(toastContext, successMsg);
          }

          return;
        }
        if (!context.mounted) {
          return;
        }

        Object? saveError;
        final saveState = ref.read(recurringTransactionSaveProvider);

        saveState.when(
          data: (_) {},
          loading: () {},
          error: (err, _) {
            saveError = err;
          },
        );

        final msg = ErrorHandler.getUserFriendlyMessage(
          saveError ?? e,
          context: BackendErrorContext.saveRecurring,
        );

        closeDialog();
        AppToast.error(toastContext, msg);
      } finally {
        closeDialog();
      }
    }

    Future<void> handleDelete() async {
      if (!isEditing || existingTransaction == null) return;

      final l10n = context.l10n;
      MonekoAlertDialogAction? choice;

      await AdaptiveAlertDialog.show(
        context: context,
        title: l10n.deleteRecurringTransaction,
        message: l10n.areYouSureYouWantToDeleteThisRecurringTransaction,
        actions: [
          AlertAction(
            title: l10n.delete,
            style: AlertActionStyle.destructive,
            onPressed: () async {
              choice = MonekoAlertDialogAction.confirm;
              Navigator.pop(context);
            },
          ),
          AlertAction(
            title: l10n.cancel,
            style: AlertActionStyle.secondary,
            onPressed: () async {
              choice = MonekoAlertDialogAction.cancel;
              Navigator.pop(context);
            },
          ),
        ],
      );

      if (choice == null || choice == MonekoAlertDialogAction.cancel) {
        return;
      }

      if (!context.mounted) return;

      final user = ref.read(authProvider);
      if (user.uid.isEmpty) {
        AppToast.error(context, l10n.userNotAuthenticated);
        return;
      }

      final rootNavigator = Navigator.of(context, rootNavigator: true);
      final toastContext = rootNavigator.context;
      var dialogOpen = false;

      void closeDialog() {
        if (!dialogOpen) return;
        if (rootNavigator.canPop()) rootNavigator.pop();
        dialogOpen = false;
      }

      showBlockingProcessingDialog(
        context: toastContext,
        message: '${l10n.delete}...',
      );
      dialogOpen = true;

      try {
        final notifier = ref.read(
          recurringTransactionsProvider(
            existingTransaction!.householdId,
          ).notifier,
        );

        final result = await notifier.deleteRecurring(
          user.uid,
          existingTransaction!.id,
          transaction: existingTransaction,
        );

        if (!context.mounted) return;

        closeDialog();

        if (result.success) {
          ref.read(walletActionsProvider).refreshAccountData();
          ref.invalidate(pocketDetailsProvider);
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop(true);
          }
          AppToast.success(toastContext, l10n.recurringTransactionDeleted);
          return;
        }

        if (result.error == 'preview_mode_blocked') {
          return;
        }

        final spaceRefusal = recurringSpaceRefusalMessage(l10n, result.code);
        final message = result.code == recurringHasHistoryCode
            ? l10n.recurringHasHistoryCannotDelete
            : spaceRefusal != null
            ? spaceRefusal
            : (result.error != null && result.error!.trim().isNotEmpty)
            ? result.error!
            : l10n.failedToDeleteRecurringTransaction;
        AppToast.error(toastContext, message);
      } catch (e) {
        closeDialog();
        if (!context.mounted) return;
        AppToast.error(toastContext, ErrorHandler.getUserFriendlyMessage(e));
      } finally {
        closeDialog();
      }
    }

    Future<void> handleEditMerchant() async {
      final isIncomeMode = !isExpense;
      final result = await showMerchantSelectionPage(
        context: context,
        title: isIncomeMode ? context.l10n.source : context.l10n.merchant,
        category: selectedCategory.value ?? 'other',
        initialQuery: merchantController.text.trim(),
      );

      if (!context.mounted || result == null) return;

      if (result.isCustomText) {
        merchantController.text = result.merchant ?? '';
        selectedMerchantId.value = null;
        selectedMerchantDomain.value = null;
        selectedMerchantLogoUrl.value = null;
        selectedMerchantStructuredName.value = null;
      } else {
        merchantController.text =
            result.merchantName ?? result.descriptor ?? '';
        selectedMerchantId.value = result.merchantId;
        selectedMerchantDomain.value = result.merchantDomain;
        selectedMerchantLogoUrl.value = null;
        selectedMerchantStructuredName.value = result.merchantName;
      }
    }

    Future<void> handleEditCategory() async {
      final isIncomeMode = !isExpense;
      UserCategoryLists? lists;
      try {
        lists = await ref.read(userCategoryListsProvider.future);
      } catch (_) {
        lists = null;
      }
      if (!context.mounted) return;

      final categories = isIncomeMode
          ? (lists?.incomeCategories ?? getIncomeCategories())
          : (lists?.expenseCategories ?? getExpenseCategories());

      final result = await showCategoryPicker(
        context: context,
        currentCategory: selectedCategory.value ?? '',
        isIncome: isIncomeMode,
        allCategories: categories,
        onCreateCategory: (name) => createUserCustomCategory(
          ref: ref,
          name: name,
          isIncome: isIncomeMode,
        ),
      );
      if (result != null) {
        selectedCategory.value = result;
      }
    }

    Future<void> handleEditAmount() async {
      final isIncomeMode = !isExpense;
      final displayCategory = selectedCategory.value ?? 'other';
      final categoryColor = getCategoryColor(displayCategory, context);
      final categoryIcon = buildCategoryIcon(displayCategory, size: 12);
      final localizedCategory = getCategoryTranslation(
        context,
        displayCategory,
      );
      final displayMerchant = merchantController.text.trim();
      final displayDescription = descriptionController.text.trim();
      final effectiveTitle = displayDescription.isNotEmpty
          ? displayDescription
          : (displayMerchant.isNotEmpty ? displayMerchant : null);

      final header = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isIncomeMode
                      ? colorScheme.success.withValues(alpha: 0.12)
                      : colorScheme.destructive.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(
                    color: isIncomeMode
                        ? colorScheme.success.withValues(alpha: 0.2)
                        : colorScheme.destructive.withValues(alpha: 0.2),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isIncomeMode
                            ? colorScheme.success
                            : colorScheme.destructive,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isIncomeMode ? context.l10n.income : context.l10n.expense,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isIncomeMode
                            ? colorScheme.success
                            : colorScheme.destructive,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: categoryColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(
                    color: categoryColor.withValues(alpha: 0.25),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    categoryIcon,
                    const SizedBox(width: 6),
                    Text(
                      localizedCategory,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (effectiveTitle != null && effectiveTitle.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              effectiveTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colorScheme.foreground,
              ),
            ),
            const SizedBox(height: 1),
          ],
        ],
      );

      final value = await showCalculatorKeypadSheet(
        context: context,
        initialValue: amountController.text.trim().isEmpty
            ? ''
            : amountController.text.trim(),
        prefix: resolveCurrencySymbol(selectedCurrency.value),
        currency: selectedCurrency.value,
        header: header,
      );
      if (value != null) {
        amountController.text = value;
      }
    }

    confirmController?.attach(handleSave);
    useEffect(() => confirmController?.detach, [confirmController]);

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        confirmController?.setLoading(isLoading.value);
      });
      return null;
    }, [confirmController, isLoading.value]);

    final displayCategory = selectedCategory.value ?? 'other';
    final categoryColor = getCategoryColor(displayCategory, context);
    final gradientColors = AppTheme.pocketDetailsGradient(
      categoryColor,
      colorScheme,
    );
    final isBackgroundLight = gradientColors.first.computeLuminance() > 0.5;
    final textColor = isBackgroundLight
        ? AppTheme.lightForeground
        : AppTheme.darkForeground;
    final secondaryTextColor = textColor.withValues(alpha: 0.7);

    final merchantDomain = selectedMerchantDomain.value;
    final merchantId = selectedMerchantId.value;
    final merchantLogoUrl = selectedMerchantLogoUrl.value;
    final hasResolvableMerchantLogo =
        buildMerchantLogoUrl(
          logoUrl: merchantLogoUrl,
          merchantId: merchantId,
          domain: merchantDomain,
          merchantStructuredName: selectedMerchantStructuredName.value,
          merchantName: merchantController.text,
        ) !=
        null;
    final isIncomeMode = !isExpense;
    final l10n = context.l10n;
    final endMode = useCount.value
        ? _RecurringEnd.afterCount
        : hasEndDate.value
        ? _RecurringEnd.onDate
        : _RecurringEnd.never;
    final occurrenceCount = int.tryParse(countController.text.trim());
    final endSummary = switch (endMode) {
      _RecurringEnd.never => l10n.recurringEndsNever,
      _RecurringEnd.onDate =>
        endDate.value == null
            ? l10n.recurringEndsOnDate
            : formatLocalizedDate(context, endDate.value!, includeYear: true),
      _RecurringEnd.afterCount =>
        occurrenceCount != null &&
                occurrenceCount >= 1 &&
                occurrenceCount <= 10000
            ? l10n.recurringEndsAfterTimes(
                occurrenceCount,
                formatLocalizedNumber(context, occurrenceCount.toDouble()),
              )
            : l10n.recurringEndsAfterOccurrences,
    };

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.95,
      ),
      decoration: BoxDecoration(
        color: colorScheme.sheetBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Scaffold(
        backgroundColor: colorScheme.surface.withValues(alpha: 0.0),
        body: PopScope(
          canPop: !isLoading.value,
          child: Stack(
            children: [
              CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  MonekoSheetSliverAppBar(
                    forceMaterialTransparency: true,
                    onClose: isLoading.value
                        ? null
                        : () => Navigator.of(context).pop(),
                    onConfirm: managementRefused ? null : handleSave,
                    isConfirmLoading: isLoading.value,
                  ),
                  SliverToBoxAdapter(
                    child: Container(
                      decoration: BoxDecoration(
                        color: colorScheme.sheetBackground,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(32),
                          topRight: Radius.circular(32),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          MonekoInput(
                            child: Column(
                              children: [
                                _RecurringPickerRow<RecurringItemKind>(
                                  key: const ValueKey('recurring-type'),
                                  label: l10n.type,
                                  value: recurringItemKindLabel(
                                    context,
                                    currentKind,
                                  ),
                                  selected: currentKind,
                                  isFirst: true,
                                  enabled: kindOptions.length > 1,
                                  onSelected: selectKind,
                                  options: [
                                    for (final kind in kindOptions)
                                      (
                                        value: kind,
                                        label: recurringItemKindLabel(
                                          context,
                                          kind,
                                        ),
                                        icon: switch (kind) {
                                          RecurringItemKind.bills =>
                                            Icons.receipt_long_outlined,
                                          RecurringItemKind.income =>
                                            Icons.call_received_rounded,
                                          RecurringItemKind.reminder =>
                                            Icons.notifications_none_rounded,
                                        },
                                      ),
                                  ],
                                ),
                                _buildDivider(colorScheme),
                                _buildDetailCard(
                                  colorScheme: colorScheme,
                                  label: context.l10n.amount,
                                  value: amountController.text.trim().isEmpty
                                      ? '0.00'
                                      : amountController.text.trim(),
                                  onTap: isRecurringReminder.value
                                      ? null
                                      : handleEditAmount,
                                ),
                                AnimatedSize(
                                  alignment: AlignmentDirectional.topStart,
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 180),
                                  child: kindHint == null
                                      ? const SizedBox.shrink()
                                      : Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            0,
                                            16,
                                            8,
                                          ),
                                          child: Text(
                                            kindHint,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color:
                                                  colorScheme.mutedForeground,
                                            ),
                                          ),
                                        ),
                                ),
                                const SizedBox(height: 8),
                                _buildDivider(colorScheme),
                                _buildDetailCard(
                                  colorScheme: colorScheme,
                                  label: context.l10n.space,
                                  value: accountDisplayValue(),
                                  isValuePlaceholder:
                                      householdsAsync.isLoading &&
                                      selectedAccountType.value !=
                                          ActiveWalletType.personal,
                                  onTap: handleEditSpace,
                                ),
                                // Reminders carry no wallet or category.
                                if (!isRecurringReminder.value) ...[
                                  _buildDivider(colorScheme),
                                  _buildDetailCard(
                                    colorScheme: colorScheme,
                                    label: context.l10n.wallet,
                                    value: scopedAccountsAsync.when(
                                      data: (_) {
                                        if (scopedAccounts.isEmpty ||
                                            keepsNoWallet) {
                                          return context.l10n.noWallet;
                                        }
                                        final currentId =
                                            selectedFinancialAccountId.value;
                                        if (currentId != null) {
                                          for (final account
                                              in scopedAccounts) {
                                            if (account.id == currentId) {
                                              return account.name;
                                            }
                                          }
                                        }
                                        for (final account in scopedAccounts) {
                                          if (account.isDefault) {
                                            return account.name;
                                          }
                                        }
                                        return context.l10n.tapToSet;
                                      },
                                      loading: () => context.l10n.loading,
                                      error: (_, __) => context.l10n.tapToSet,
                                    ),
                                    isValuePlaceholder: scopedAccounts.isEmpty,
                                    onTap: canSelectFinancialAccount
                                        ? () async {
                                            const ({WalletEntity? wallet})
                                            noWallet = (wallet: null);
                                            final choices = [
                                              noWallet,
                                              for (final account
                                                  in scopedAccounts)
                                                (
                                                  wallet:
                                                      account as WalletEntity?,
                                                ),
                                            ];
                                            final currentId =
                                                selectedFinancialAccountId
                                                    .value;
                                            final initial = choices.firstWhere(
                                              (choice) =>
                                                  choice.wallet?.id ==
                                                  currentId,
                                              orElse: () => choices.first,
                                            );
                                            final selected =
                                                await showTransactionSelectionSheet<
                                                  ({WalletEntity? wallet})
                                                >(
                                                  context: context,
                                                  items: choices,
                                                  getLabel: (choice) =>
                                                      choice.wallet?.name ??
                                                      context.l10n.noWallet,
                                                  initial: initial,
                                                );
                                            if (selected != null) {
                                              final wallet = selected.wallet;
                                              // A wallet settles the currency;
                                              // "No wallet" says nothing of it.
                                              if (wallet != null) {
                                                currencyIsFallback.value =
                                                    false;
                                              }
                                              selectedFinancialAccountId.value =
                                                  wallet?.id;
                                              hasManuallySelectedFinancialAccount
                                                      .value =
                                                  wallet != null;
                                              hasChosenNoWallet.value =
                                                  wallet == null;
                                            }
                                          }
                                        : null,
                                  ),
                                  _buildDivider(colorScheme),
                                  _buildDetailCard(
                                    colorScheme: colorScheme,
                                    label: context.l10n.category,
                                    value: selectedCategory.value != null
                                        ? getCategoryTranslation(
                                            context,
                                            selectedCategory.value!,
                                          )
                                        : context.l10n.selectCategory,
                                    isValuePlaceholder:
                                        selectedCategory.value == null,
                                    onTap: handleEditCategory,
                                  ),
                                ],
                                _buildDivider(colorScheme),
                                _buildDetailCard(
                                  colorScheme: colorScheme,
                                  label: isExpense
                                      ? context.l10n.merchant
                                      : context.l10n.source,
                                  value: merchantController.text.trim().isEmpty
                                      ? (isExpense
                                            ? context.l10n.addMerchant
                                            : context.l10n.addSource)
                                      : merchantController.text.trim(),
                                  isValuePlaceholder: merchantController.text
                                      .trim()
                                      .isEmpty,
                                  onTap: handleEditMerchant,
                                ),
                                if (!isRecurringReminder.value) ...[
                                  _buildDivider(colorScheme),
                                  _buildDetailCard(
                                    colorScheme: colorScheme,
                                    label: context.l10n.currency,
                                    value: selectedCurrency.value.toUpperCase(),
                                    isLast: true,
                                    onTap: () async {
                                      final result = await showCurrencyPicker(
                                        context: context,
                                        currentCurrency: selectedCurrency.value,
                                      );
                                      if (result != null) {
                                        selectedCurrency.value = result;
                                        currencyIsFallback.value = false;
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),

                          const SizedBox(height: 12),

                          // Frequency and date settings grouped in single section
                          MonekoInput(
                            child: Column(
                              children: [
                                _buildDetailCard(
                                  colorScheme: colorScheme,
                                  label: context.l10n.frequency,
                                  value: formatRecurrenceSelectionLabel(
                                    context,
                                    frequency: selectedFrequency.value,
                                    interval: customInterval.value,
                                  ),
                                  isFirst: true,
                                  onTap: scheduleLocked
                                      ? null
                                      : () async {
                                          final result =
                                              await showRecurrencePicker(
                                                context: context,
                                                currentFrequency:
                                                    selectedFrequency.value,
                                                currentInterval:
                                                    customInterval.value,
                                              );
                                          if (result == null) return;

                                          // A daily series saved without a
                                          // time keeps none.
                                          if (result.frequency == 'daily' &&
                                              selectedFrequency.value !=
                                                  'daily' &&
                                              selectedDueTime.value == null) {
                                            selectedDueTime.value = '09:00:00';
                                          }
                                          selectedFrequency.value =
                                              result.frequency;
                                          final interval = result.interval;
                                          customInterval.value =
                                              (interval != null && interval > 1)
                                              ? interval
                                              : null;
                                        },
                                ),
                                _buildDivider(colorScheme),
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeInOut,
                                  // A series every 15 days saved without a
                                  // time is not due at 09:00.
                                  child:
                                      selectedFrequency.value == 'daily' &&
                                          (selectedDueTime.value != null ||
                                              (customInterval.value ?? 1) < 15)
                                      ? Column(
                                          children: [
                                            _buildDetailCard(
                                              colorScheme: colorScheme,
                                              label: context.l10n.time,
                                              value: _formatDueTime(
                                                context,
                                                selectedDueTime.value ??
                                                    '09:00:00',
                                              ),
                                              onTap: () async {
                                                final initialTime =
                                                    _timeOfDayFromDueTime(
                                                      selectedDueTime.value ??
                                                          '09:00:00',
                                                    );
                                                final result =
                                                    await AdaptiveTimePicker.show(
                                                      context: context,
                                                      initialTime: initialTime,
                                                      use24HourFormat:
                                                          MediaQuery.of(
                                                            context,
                                                          ).alwaysUse24HourFormat,
                                                    );
                                                if (result != null &&
                                                    context.mounted) {
                                                  selectedDueTime.value =
                                                      _canonicalDueTime(result);
                                                }
                                              },
                                            ),
                                            _buildDivider(colorScheme),
                                          ],
                                        )
                                      : const SizedBox.shrink(),
                                ),
                                _buildDetailCard(
                                  colorScheme: colorScheme,
                                  label: context.l10n.startDate,
                                  value: formatLocalizedDate(
                                    context,
                                    startDate.value,
                                    includeYear: true,
                                  ),
                                  onTap: scheduleLocked
                                      ? null
                                      : () async {
                                          final result =
                                              await showTransactionDatePicker(
                                                context: context,
                                                currentDate: startDate.value,
                                                firstDate: DateTime(2020),
                                                lastDate: DateTime(2030),
                                              );
                                          if (result != null) {
                                            hasEditedStartDate.value = true;
                                            startDate.value = result;
                                          }
                                        },
                                ),
                                _buildDivider(colorScheme),
                                _RecurringPickerRow<_RecurringEnd>(
                                  key: const ValueKey('recurring-termination'),
                                  label: l10n.recurringEnds,
                                  value: endSummary,
                                  selected: endMode,
                                  enabled: !isStopped,
                                  isLast: endMode == _RecurringEnd.never,
                                  onSelected: (mode) {
                                    useCount.value =
                                        mode == _RecurringEnd.afterCount;
                                    hasEndDate.value =
                                        mode == _RecurringEnd.onDate;
                                    if (mode != _RecurringEnd.onDate) {
                                      endDate.value = null;
                                    }
                                  },
                                  options: [
                                    (
                                      value: _RecurringEnd.never,
                                      label: l10n.recurringEndsNever,
                                      icon: Icons.all_inclusive,
                                    ),
                                    (
                                      value: _RecurringEnd.onDate,
                                      label: l10n.recurringEndsOnDate,
                                      icon: Icons.event_outlined,
                                    ),
                                    if (useCount.value ||
                                        RecurrenceRule.lifecycleFrequencies
                                            .contains(selectedFrequency.value))
                                      (
                                        value: _RecurringEnd.afterCount,
                                        label:
                                            l10n.recurringEndsAfterOccurrences,
                                        icon: Icons.numbers_rounded,
                                      ),
                                  ],
                                ),
                                AnimatedSize(
                                  alignment: AlignmentDirectional.topStart,
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 180),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (useCount.value) ...[
                                        _buildDivider(colorScheme),
                                        MonekoDisclosureRow(
                                          label: l10n.recurringOccurrences,
                                          value: countController.text,
                                          isLast: true,
                                          onTap: isStopped
                                              ? null
                                              : countFocus.requestFocus,
                                          trailingIcon: null,
                                          valueContent: TextField(
                                            key: const ValueKey(
                                              'recurring-occurrence-count',
                                            ),
                                            controller: countController,
                                            focusNode: countFocus,
                                            readOnly: isStopped,
                                            keyboardType: TextInputType.number,
                                            textAlign: TextAlign.end,
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w400,
                                              color: colorScheme.onSurface
                                                  .withValues(
                                                    alpha: isStopped
                                                        ? 0.4
                                                        : 0.6,
                                                  ),
                                            ),
                                            decoration: InputDecoration(
                                              isCollapsed: true,
                                              border: InputBorder.none,
                                              hintText:
                                                  l10n.recurringOccurrences,
                                            ),
                                          ),
                                        ),
                                        if (occurrenceProgressLabel()
                                            case final progress?)
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              16,
                                              0,
                                              16,
                                              8,
                                            ),
                                            child: Text(
                                              progress,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    colorScheme.mutedForeground,
                                              ),
                                            ),
                                          ),
                                      ],
                                      // End date picker (if enabled)
                                      if (hasEndDate.value &&
                                          !useCount.value) ...[
                                        _buildDivider(colorScheme),
                                        _buildDetailCard(
                                          colorScheme: colorScheme,
                                          label: context.l10n.endDate,
                                          value: endDate.value != null
                                              ? formatLocalizedDate(
                                                  context,
                                                  endDate.value!,
                                                  includeYear: true,
                                                )
                                              : context.l10n.selectEndDate,
                                          isValuePlaceholder:
                                              endDate.value == null,
                                          isLast: true,
                                          onTap: isStopped
                                              ? null
                                              : () async {
                                                  final result =
                                                      await showTransactionDatePicker(
                                                        context: context,
                                                        currentDate:
                                                            endDate.value ??
                                                            startDate.value.add(
                                                              const Duration(
                                                                days: 365,
                                                              ),
                                                            ),
                                                        firstDate:
                                                            startDate.value,
                                                        lastDate: DateTime(
                                                          2100,
                                                          12,
                                                          31,
                                                        ),
                                                      );
                                                  if (result != null) {
                                                    endDate.value = DateTime(
                                                      result.year,
                                                      result.month,
                                                      result.day,
                                                    );
                                                  }
                                                },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 20),

                          // Reminder section - 3 rows
                          MonekoInput(
                            child: Column(
                              children: [
                                // Row 1: Title + switch
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        context.l10n.setReminder,
                                        style: TextStyle(
                                          color: colorScheme.onSurface,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const Spacer(),
                                      AdaptiveSwitch(
                                        value: hasReminder.value,
                                        onChanged: (value) {
                                          hasReminder.value = value;
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                // Row 2: Configuration (when enabled)
                                if (hasReminder.value) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 16,
                                      right: 16,
                                      bottom: 8,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        if (reminderBeforeAffixes
                                            .prefix
                                            .isNotEmpty) ...[
                                          Text(
                                            reminderBeforeAffixes.prefix,
                                            style: TextStyle(
                                              fontSize: 16,
                                              color: colorScheme.onSurface,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        // Value picker
                                        GestureDetector(
                                          onTap: () async {
                                            final numbers = List.generate(
                                              31,
                                              (index) => index + 1,
                                            );
                                            final result =
                                                await MonekoListPicker.show<
                                                  int
                                                >(
                                                  context: context,
                                                  items: numbers,
                                                  labelBuilder: (number) =>
                                                      number.toString(),
                                                  initial: reminderValue.value,
                                                );
                                            if (result != null) {
                                              reminderValue.value = result;
                                            }
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colorScheme.muted
                                                  .withValues(alpha: 0.08),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  reminderValue.value
                                                      .toString(),
                                                  style: TextStyle(
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w600,
                                                    color:
                                                        colorScheme.foreground,
                                                  ),
                                                ),
                                                Icon(
                                                  Icons.arrow_drop_down,
                                                  color: colorScheme
                                                      .mutedForeground,
                                                  size: 20,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        // Unit picker
                                        GestureDetector(
                                          onTap: () async {
                                            final result =
                                                await showTransactionSelectionSheet<
                                                  String
                                                >(
                                                  context: context,
                                                  items: ['days'],
                                                  getLabel: (unit) {
                                                    if (unit == 'days') {
                                                      return context.l10n.days;
                                                    }
                                                    return unit;
                                                  },
                                                  initial: reminderUnit.value,
                                                );
                                            if (result != null) {
                                              reminderUnit.value = result;
                                            }
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colorScheme.muted
                                                  .withValues(alpha: 0.08),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  reminderUnit.value == 'days'
                                                      ? context.l10n.days
                                                      : context.l10n.hours,
                                                  style: TextStyle(
                                                    fontSize: 16,
                                                    color:
                                                        colorScheme.foreground,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                Icon(
                                                  Icons.arrow_drop_down,
                                                  color: colorScheme
                                                      .mutedForeground,
                                                  size: 20,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (reminderBeforeAffixes
                                            .suffix
                                            .isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            reminderBeforeAffixes.suffix,
                                            style: TextStyle(
                                              fontSize: 16,
                                              color: colorScheme.onSurface,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                                // Row 3: Helper text (when enabled)
                                if (hasReminder.value) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 16,
                                      right: 16,
                                      bottom: 12,
                                    ),
                                    child: Text(
                                      context.l10n
                                          .youWillBeNotifiedBeforeEachOccurrence(
                                            reminderValue.value,
                                            reminderUnit.value == 'days'
                                                ? context.l10n.days
                                                : context.l10n.hours,
                                          ),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colorScheme.mutedForeground,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),

                          // Sharing section for household recurring transactions.
                          if (canShowSharingSection) ...[
                            const SizedBox(height: 20),
                            if (!hasAmountForSplit)
                              Text(
                                context.l10n.pleaseEnterAmount,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: colorScheme.mutedForeground,
                                ),
                              )
                            else if (shareableHouseholds.isNotEmpty)
                              _buildSharingAndSplitSection(
                                context: context,
                                colorScheme: colorScheme,
                                households: shareableHouseholds,
                                isSharedWithHousehold: isSharedWithHousehold,
                                selectedHouseholdId: selectedHouseholdId,
                                membersAsync: membersAsync,
                                selectedPayerUserId: selectedPayerUserId,
                                hasManuallyChangedPayer:
                                    hasManuallyChangedPayer,
                                customSplitType: customSplitType,
                                customSplits: customSplits,
                                onSplitEdited: () =>
                                    hasEditedSplit.value = true,
                                amountController: amountController,
                                currencySymbol: resolveCurrencySymbol(
                                  selectedCurrency.value,
                                ),
                                isEditing: isEditing,
                                currentUserId: currentUserId,
                                isIncome: !isExpense,
                              ),
                          ],

                          // Additional Info section - Notes
                          const SizedBox(height: 20),
                          MonekoInput(
                            child: InkWell(
                              onTap: () async {
                                final result = await MonekoAlertDialog.show(
                                  context: context,
                                  title: context.l10n.descriptionOptional,
                                  description: null,
                                  confirmLabel: context.l10n.save,
                                  cancelLabel: context.l10n.cancel,
                                  inputConfig: MonekoAlertDialogInputConfig(
                                    initialValue: descriptionController.text
                                        .trim(),
                                    placeholder: context.l10n.addANote,
                                    isRequired: false,
                                    keyboardType: TextInputType.multiline,
                                  ),
                                );

                                if (!context.mounted ||
                                    result == null ||
                                    !result.confirmed ||
                                    result.text == null) {
                                  return;
                                }

                                descriptionController.text = result.text!
                                    .trim();
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16.0,
                                  vertical: 12.0,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 70, // Fixed label width
                                      child: Text(
                                        context.l10n.notes,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w500,
                                          color: colorScheme.onSurface,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        descriptionController.text
                                                .trim()
                                                .isEmpty
                                            ? context.l10n.addANote
                                            : descriptionController.text.trim(),
                                        textAlign: TextAlign.start,
                                        maxLines: 4,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w400,
                                          color:
                                              descriptionController.text
                                                  .trim()
                                                  .isEmpty
                                              ? colorScheme.onSurface
                                                    .withValues(alpha: 0.3)
                                              : colorScheme.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          if (isEditing) ...[
                            const SizedBox(height: 24),
                            _PaymentHistorySection(tx: existingTransaction!),
                            const SizedBox(height: 12),
                            AnimatedSize(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeInOut,
                              child: lifecyclePending
                                  ? Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: Text(
                                        context
                                            .l10n
                                            .recurringScheduleChangePending,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: colorScheme.mutedForeground,
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            AnimatedSize(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeInOut,
                              child: managementRefused
                                  ? Padding(
                                      key: const ValueKey(
                                        'recurring-space-manage-restricted',
                                      ),
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: Text(
                                        context
                                            .l10n
                                            .recurringSpaceManageRestricted,
                                        style: TextStyle(
                                          color: colorScheme.mutedForeground,
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            if (scheduleLocked && canManageSchedule) ...[
                              Text(
                                context.l10n.recurringScheduleLockedHint,
                                style: TextStyle(
                                  color: colorScheme.mutedForeground,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (existingTransaction!.splitGroupId == null)
                                PrimaryAdaptiveButton(
                                  key: const ValueKey(
                                    'recurring-change-schedule',
                                  ),
                                  onPressed: lifecyclePending || isLoading.value
                                      ? null
                                      : handleReplaceSchedule,
                                  child: Text(
                                    context.l10n.recurringChangeSchedule,
                                  ),
                                ),
                              const SizedBox(height: 12),
                            ],
                            // An established schedule is stopped; deletion is
                            // only for a schedule without history.
                            if (canManageSchedule &&
                                existingTransaction!.hasHistory != false &&
                                existingTransaction!.isActive)
                              DestructiveAdaptiveButton(
                                key: const ValueKey('recurring-stop-schedule'),
                                onPressed: lifecyclePending || isLoading.value
                                    ? null
                                    : handleStop,
                                child: Text(context.l10n.recurringStopSchedule),
                              ),
                            if (existingTransaction!.hasHistory != true &&
                                !managementRefused) ...[
                              const SizedBox(height: 12),
                              DestructiveAdaptiveButton(
                                onPressed: lifecyclePending || isLoading.value
                                    ? null
                                    : handleDelete,
                                child: Text(
                                  context.l10n.deleteRecurringTransaction,
                                ),
                              ),
                            ],
                          ],
                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailCard({
    required ColorScheme colorScheme,
    required String label,
    required String value,
    required VoidCallback? onTap,
    bool isValuePlaceholder = false,
    bool isFirst = false,
    bool isLast = false,
  }) {
    return MonekoDisclosureRow(
      label: label,
      value: value,
      onTap: onTap,
      isFirst: isFirst,
      isLast: isLast,
      isValuePlaceholder: isValuePlaceholder,
    );
  }

  Widget _buildDivider(ColorScheme colorScheme) {
    return Divider(
      height: 1,
      thickness: 0.5,
      indent: 16,
      endIndent: 0,
      color: colorScheme.onSurface.withValues(alpha: 0.1),
    );
  }

  /// Full sharing + split editor section for recurring transactions
  Widget _buildSharingAndSplitSection({
    required BuildContext context,
    required ColorScheme colorScheme,
    required List<Household> households,
    required ValueNotifier<bool> isSharedWithHousehold,
    required ValueNotifier<String?> selectedHouseholdId,
    required AsyncValue<List<HouseholdMember>> membersAsync,
    required ValueNotifier<String?> selectedPayerUserId,
    required ValueNotifier<bool> hasManuallyChangedPayer,
    required ValueNotifier<SplitType?> customSplitType,
    required ValueNotifier<List<MemberSplit>?> customSplits,
    required VoidCallback onSplitEdited,
    required TextEditingController amountController,
    required String currencySymbol,
    required bool isEditing,
    required String? currentUserId,
    required bool isIncome,
  }) {
    if (households.isEmpty) {
      if (isSharedWithHousehold.value) {
        isSharedWithHousehold.value = false;
      }
      selectedHouseholdId.value = null;
      customSplitType.value = null;
      customSplits.value = null;
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isSharedWithHousehold.value)
          membersAsync.when(
            data: (members) {
              if (members.isEmpty) {
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.muted.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    context.l10n.selectHouseholdToConfigureSplit,
                    style: TextStyle(color: colorScheme.mutedForeground),
                  ),
                );
              }

              final totalAmount =
                  double.tryParse(amountController.text.trim()) ?? 0.0;
              // Initialize payer if not set.
              if (selectedPayerUserId.value == null && members.isNotEmpty) {
                if (!isEditing) {
                  // For ADD mode: prefer current user if they're a member.
                  final isCurrentUserMember =
                      currentUserId != null &&
                      members.any((m) => m.userId == currentUserId);
                  selectedPayerUserId.value = isCurrentUserMember
                      ? currentUserId
                      : members.first.userId;
                }
                // For EDIT mode we intentionally do NOT override here.
                // The authoritative value should come from:
                // - existingTransaction.payerUserId (seeded in the
                //   initialization effect above), or
                // - the split group loader which reads payerUserId from
                //   the backend. This avoids clobbering the real payer with
                //   an arbitrary default like the first member.
              }
              if (selectedPayerUserId.value != null &&
                  !members.any((m) => m.userId == selectedPayerUserId.value)) {
                selectedPayerUserId.value = members.isNotEmpty
                    ? members.first.userId
                    : null;
              }

              return GroupSplitEditorSection(
                members: members,
                selectedPayerUserId: selectedPayerUserId.value,
                onPayerChanged: (v) {
                  selectedPayerUserId.value = v;
                  hasManuallyChangedPayer.value = true;
                },
                totalAmount: totalAmount,
                currencySymbol: currencySymbol,
                initialSplitType: customSplitType.value,
                initialSplits: customSplits.value,
                splitEditorKey: ValueKey(
                  'recurring_split_${selectedHouseholdId.value}_${members.length}_${(totalAmount * 100).round()}',
                ),
                onSplitChanged: (splitType, splits) {
                  customSplitType.value = splitType;
                  customSplits.value = splits;
                },
                onSplitEdited: onSplitEdited,
                isIncome: isIncome,
              );
            },
            loading: () => const Skeletonizer(
              enabled: true,
              child: Column(
                children: [
                  Bone.text(words: 3, fontSize: 14),
                  SizedBox(height: 12),
                  Bone.multiText(lines: 3),
                ],
              ),
            ),
            error: (_, __) => const SizedBox.shrink(),
          ),
      ],
    );
  }

  /// Map database SplitType (from expense_split.dart) to UI SplitType
  SplitType _mapDbSplitTypeToUiSplitType(dynamic dbSplitType) {
    final typeString = dbSplitType.toString().split('.').last;
    switch (typeString) {
      case 'equal':
        return SplitType.equal;
      case 'amount':
        return SplitType.amount;
      case 'percentage':
        return SplitType.percentage;
      case 'shares':
        return SplitType.shares;
      default:
        return SplitType.amount;
    }
  }

  SplitType _normalizeUiSplitTypeForEditor(SplitType type) {
    // The editor UI currently exposes Amount / Percent / Share. Represent Equal
    // splits as Amount so users see a selected chip and can edit amounts.
    return type == SplitType.equal ? SplitType.amount : type;
  }

  String _buildSplitSignature(SplitType type, List<MemberSplit> splits) {
    final effectiveType = _normalizeUiSplitTypeForEditor(type);
    final entries = splits.map((split) {
      final userId = split.member.userId;
      switch (effectiveType) {
        case SplitType.amount:
          final cents = ((split.amount ?? 0) * 100).round();
          return MapEntry(userId, cents.toString());
        case SplitType.percentage:
          final basisPoints = ((split.percentage ?? 0) * 100)
              .round(); // 100.00% = 10000
          return MapEntry(userId, basisPoints.toString());
        case SplitType.shares:
          final shares = (split.shares ?? 0) > 0 ? split.shares : null;
          return MapEntry(userId, shares?.toString() ?? 'n');
        case SplitType.equal:
          // Normalized above, but keep a safe fallback.
          final cents = ((split.amount ?? 0) * 100).round();
          return MapEntry(userId, cents.toString());
      }
    }).toList()..sort((a, b) => a.key.compareTo(b.key));

    return '${effectiveType.name}|${entries.map((e) => '${e.key}:${e.value}').join(',')}';
  }
}

class _ReplacementChoice {
  const _ReplacementChoice(this.count);

  /// Null keeps the unused scheduled times (or the existing end date).
  final int? count;
}

class _RecurringPickerRow<T> extends StatelessWidget {
  const _RecurringPickerRow({
    super.key,
    required this.label,
    required this.value,
    required this.selected,
    required this.enabled,
    required this.options,
    required this.onSelected,
    this.isFirst = false,
    this.isLast = false,
  });

  final String label;
  final String value;
  final T selected;
  final bool enabled;
  final List<({T value, String label, IconData icon})> options;
  final ValueChanged<T> onSelected;
  final bool isFirst;
  final bool isLast;

  Future<void> _pick(BuildContext context) async {
    final selection = await MonekoBottomSheet.show<T>(
      context: context,
      title: label,
      onCloseWithContext: (sheetContext) => Navigator.of(sheetContext).pop(),
      builder: (sheetContext) => ListView(
        key: const ValueKey('recurring-options'),
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            ListTile(
              leading: Icon(option.icon),
              title: Text(option.label),
              selected: option.value == selected,
              trailing: option.value == selected
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                if (ModalRoute.isCurrentOf(sheetContext) == true) {
                  Navigator.of(sheetContext).pop(option.value);
                }
              },
            ),
        ],
      ),
    );
    if (context.mounted && selection != null) onSelected(selection);
  }

  @override
  Widget build(BuildContext context) => MonekoDisclosureRow(
    label: label,
    value: value,
    isFirst: isFirst,
    isLast: isLast,
    trailingIcon: Icons.expand_more,
    onTap: enabled ? () => _pick(context) : null,
  );
}

class _ReplaceScheduleConfirmation extends HookWidget {
  const _ReplaceScheduleConfirmation({
    required this.startDate,
    required this.isCounted,
    required this.remainingCount,
    required this.endDate,
  });

  final DateTime startDate;
  final bool isCounted;
  final int? remainingCount;
  final DateTime? endDate;

  @override
  Widget build(BuildContext context) {
    final inherited = remainingCount != null && remainingCount! > 0
        ? remainingCount
        : null;
    final controller = useTextEditingController(
      text: inherited?.toString() ?? '',
    );
    useListenable(controller);
    final l10n = context.l10n;
    final text = controller.text.trim();
    final parsed = int.tryParse(text);
    // Unknown remaining (offline) lets the server hand over the unused times.
    final keepsInherited =
        (inherited != null && parsed == inherited) ||
        (text.isEmpty && remainingCount == null);
    final valid =
        !isCounted ||
        keepsInherited ||
        (parsed != null && parsed >= 1 && parsed <= 10000);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.recurringReplaceScheduleDescription(
              formatLocalizedDate(context, startDate, includeYear: true),
            ),
          ),
          const SizedBox(height: 16),
          if (isCounted) ...[
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l10n.recurringReplacementCount,
                helperText: remainingCount == 0
                    ? l10n.recurringReplacementCountRequired
                    : null,
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: 16),
          ] else if (endDate != null) ...[
            Text(
              l10n.recurringReplacementEndsOn(
                formatLocalizedDate(context, endDate!, includeYear: true),
              ),
            ),
            const SizedBox(height: 16),
          ],
          PrimaryAdaptiveButton(
            onPressed: valid
                ? () => Navigator.of(context).pop(
                    _ReplacementChoice(
                      isCounted && !keepsInherited ? parsed : null,
                    ),
                  )
                : null,
            child: Text(l10n.recurringChangeSchedule),
          ),
        ],
      ),
    );
  }
}

String recurringItemKindLabel(BuildContext context, RecurringItemKind kind) =>
    switch (kind) {
      RecurringItemKind.bills => context.l10n.recurringBillsAndSubscriptions,
      RecurringItemKind.income => context.l10n.income,
      RecurringItemKind.reminder => context.l10n.recurringReminderLabel,
    };

Future<bool?> showAddRecurringSheet(
  BuildContext context, {
  required String type,
  RecurringTransaction? existingTransaction,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.5),
    enableDrag: true,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: true,
    backgroundColor: Theme.of(
      context,
    ).colorScheme.surface.withValues(alpha: 0.0),
    builder: (context) =>
        AddRecurringSheet(type: type, existingTransaction: existingTransaction),
  );
}

Future<bool?> showLazyEditRecurringSheet(
  BuildContext context, {
  required RecurringTransaction summary,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.5),
    enableDrag: true,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: true,
    backgroundColor: Theme.of(
      context,
    ).colorScheme.surface.withValues(alpha: 0.0),
    builder: (context) => _LazyRecurringEditor(summary: summary),
  );
}

Future<bool?> showLazyRecurringSheetById(
  BuildContext context, {
  required String userId,
  required String recurringId,
  String? recurringType,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.5),
    enableDrag: true,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: true,
    backgroundColor: Theme.of(
      context,
    ).colorScheme.surface.withValues(alpha: 0.0),
    builder: (_) =>
        _LazyRecurringEditorById(userId: userId, recurringId: recurringId),
  );
}

class _LazyRecurringEditorById extends ConsumerWidget {
  const _LazyRecurringEditorById({
    required this.userId,
    required this.recurringId,
  });

  final String userId;
  final String recurringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = RecurringSeriesDetailQuery(
      userId: userId,
      recurringId: recurringId,
    );
    final detail = ref.watch(recurringSeriesDetailProvider(query));
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: detail.when(
        data: (transaction) => AddRecurringSheet(
          key: const ValueKey('recurring-detail'),
          type: transaction.type,
          existingTransaction: transaction,
        ),
        loading: () => const _RecurringEditorSkeleton(
          key: ValueKey('recurring-detail-loading'),
        ),
        error: (_, __) => Center(
          key: const ValueKey('recurring-detail-error'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: PrimaryAdaptiveButton(
              isExpanded: false,
              onPressed: () =>
                  ref.invalidate(recurringSeriesDetailProvider(query)),
              child: Text(context.l10n.retry),
            ),
          ),
        ),
      ),
    );
  }
}

class _LazyRecurringEditor extends ConsumerWidget {
  const _LazyRecurringEditor({required this.summary});

  final RecurringTransaction summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(authProvider).uid;
    if (userId.isEmpty || ref.watch(previewModeProvider).isActive) {
      return AddRecurringSheet(
        type: summary.type,
        existingTransaction: summary,
      );
    }

    final query = RecurringSeriesDetailQuery(
      userId: userId,
      recurringId: summary.id,
    );
    final detail = ref.watch(recurringSeriesDetailProvider(query));
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: detail.when(
        data: (transaction) => Padding(
          key: const ValueKey('recurring-detail'),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: AddRecurringSheet(
            type: transaction.type,
            existingTransaction: transaction,
          ),
        ),
        loading: () => const _RecurringEditorSkeleton(
          key: ValueKey('recurring-detail-loading'),
        ),
        error: (_, __) => Center(
          key: const ValueKey('recurring-detail-error'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: PrimaryAdaptiveButton(
              isExpanded: false,
              onPressed: () =>
                  ref.invalidate(recurringSeriesDetailProvider(query)),
              child: Text(context.l10n.retry),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecurringEditorSkeleton extends StatelessWidget {
  const _RecurringEditorSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Skeletonizer(
      enabled: true,
      effect: ShimmerEffect(
        baseColor: colorScheme.skeletonBase,
        highlightColor: colorScheme.skeletonHighlight,
      ),
      child: const Padding(
        padding: EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Bone.text(words: 2),
            SizedBox(height: 20),
            Bone(
              height: 56,
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            SizedBox(height: 12),
            Bone(
              height: 56,
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            SizedBox(height: 12),
            Bone(
              height: 56,
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            SizedBox(height: 20),
            Bone(
              height: 48,
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentHistorySection extends StatelessWidget {
  final RecurringTransaction tx;

  const _PaymentHistorySection({required this.tx});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return MonekoInput(
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RecurringHistoryPage(transaction: tx),
            ),
          );
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.event_repeat_rounded,
                  size: 20,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  context.l10n.paymentHistoryAndUpcoming,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colorScheme.onSurface.withValues(alpha: 0.2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
