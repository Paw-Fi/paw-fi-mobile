import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/subscription/plan_access.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/widgets/create_edit_wallet_sheet.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/profile/presentation/user_label.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/import/presentation/widgets/import_category_apply_helper.dart';
import 'package:moneko/features/import/presentation/widgets/import_edit_row_sheet.dart';
import 'package:moneko/features/import/presentation/widgets/persisted_transaction_editing_helper.dart';
import 'package:moneko/features/import/presentation/widgets/import_shared_widgets.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_transaction_card.dart'
    show localizedFrequency;
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/outlined_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';

/// The third wizard step: transaction preview and import trigger.
class PreviewStep extends ConsumerWidget {
  const PreviewStep({
    super.key,
    required this.state,
    required this.lockPersonalTarget,
  });

  final ImportWizardState state;
  final bool lockPersonalTarget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(importWizardProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    final importableRows = state.parsedRows
        .where((row) => row.isValid && !(state.skipDuplicates && row.isDuplicate))
        .length;
    // Nothing imports until every row is compared against the Space's rows
    // and the recurring series among them are shown.
    final isChecking = state.isCheckingDuplicates || state.isPlanningRecurring;
    final canImport = importableRows > 0 &&
        !state.isImporting &&
        !isChecking &&
        !state.needsAnswer;

    final rowsToDisplay = state.parsedRows;
    final recurringRows = {
      for (final series in state.importedRecurringSeries) ...series.rows,
    };

    // +1 for auto-skip banner when applicable
    final hasAutoSkipBanner = state.didAutoSkipMapping;
    final headerCount = hasAutoSkipBanner ? 4 : 3;

    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            itemCount: rowsToDisplay.length + headerCount,
            itemBuilder: (context, index) {
              // Auto-skip banner (shown first when mapping was auto-skipped)
              if (hasAutoSkipBanner && index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _AutoSkipBanner(
                    onReviewMapping: () => notifier.goBackToMapColumns(),
                  ),
                );
              }

              final adjustedIndex = hasAutoSkipBanner ? index - 1 : index;

              if (adjustedIndex == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (state.ambiguousDate case final date?)
                        _buildDateOrderQuestion(context, notifier, date),
                      if (state.unknownType case final type?)
                        _buildTypeQuestion(context, notifier, type),
                      _buildOverviewCard(
                        context,
                        ref,
                        lockPersonalTarget: lockPersonalTarget,
                      ),
                    ],
                  ),
                );
              }
              if (adjustedIndex == 1) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildOptionsCard(context, ref, scheme),
                      _buildRecurringCard(context, ref),
                    ],
                  ),
                );
              }
              if (adjustedIndex == 2) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    context.l10n.transactions.toUpperCase(),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: scheme.mutedForeground,
                    ),
                  ),
                );
              }

              final row = rowsToDisplay[adjustedIndex - 3];
              final isFirst = adjustedIndex == 3;
              final isLast = adjustedIndex == rowsToDisplay.length + 2;

              return TransactionPreviewTile(
                row: row,
                isFirst: isFirst,
                isLast: isLast,
                isAwaitingDuplicateCheck: state.isCheckingDuplicates &&
                    row.isValid &&
                    !row.isDuplicate,
                onTap: state.isImporting
                    ? null
                    : () => _openEditRowSheet(context, ref, row),
                isRecurring: recurringRows.contains(row.index),
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surface,
            border: Border(top: BorderSide(color: scheme.border)),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.05),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: OutlinedAdaptiveButton(
                    onPressed: () => notifier.setStep(ImportStep.mapColumns),
                    child: Text(context.l10n.back),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: PrimaryAdaptiveButton(
                    onPressed: canImport ? () => notifier.importRows() : null,
                    child: Text(
                      state.isImporting
                          ? context.l10n.importing
                          : isChecking
                              ? context.l10n.importCheckingDuplicates
                              : '${context.l10n.importConfirm} ($importableRows)',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Asks once which day a date of the file is; the answer applies to all its
  /// dates.
  Widget _buildDateOrderQuestion(
      BuildContext context, ImportWizardNotifier notifier, String date) {
    final format = DateFormat.yMMMMd(
        Localizations.localeOf(context).toLanguageTag());
    return ImportQuestionCard(
      question: context.l10n.importDateOrderQuestion(date),
      hint: context.l10n.importDateOrderHint,
      isEnabled: !state.isImporting,
      options: [
        for (final order in const [
          ImportDateOrderHint.dayMonthYear,
          ImportDateOrderHint.monthDayYear,
        ])
          (
            label: format.format(parseDateValue(date, orderHint: order)!),
            isSelected: state.answers.dateOrder == order,
            onSelected: () => notifier.setDateOrder(order),
          ),
      ],
    );
  }

  /// Asks once for the type of the rows whose direction the file leaves open.
  Widget _buildTypeQuestion(
          BuildContext context, ImportWizardNotifier notifier, String type) =>
      ImportQuestionCard(
        question: context.l10n.importTypeQuestion,
        hint: type.isEmpty
            ? context.l10n.importNoTypeHint
            : context.l10n.importTypeHint(type),
        isEnabled: !state.isImporting,
        options: [
          for (final (value, label) in [
            ('expense', context.l10n.expenses),
            ('income', context.l10n.income),
          ])
            (
              label: label,
              isSelected: state.answers.type == value,
              onSelected: () => notifier.setUnknownType(value),
            ),
        ],
      );

  Widget _buildOverviewCard(
    BuildContext context,
    WidgetRef ref, {
    required bool lockPersonalTarget,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return GroupedSectionCard(
      title: context.l10n.summary.toUpperCase(),
      children: [
        lockPersonalTarget
            ? _buildPersonalTargetRow(context, scheme)
            : _buildSpaceSelectorRow(context, ref, scheme),
        _buildFinancialAccountRow(context, ref, scheme),
        MetricRow(
          leftLabel: context.l10n.rows,
          leftValue: '${state.totalRows}',
          rightLabel: context.l10n.valid,
          rightValue: '${state.validRows}',
        ),
        MetricRow(
          leftLabel: context.l10n.errors,
          leftValue: '${state.errorRows}',
          rightLabel: context.l10n.duplicates,
          // Not a count yet while the rows are being compared.
          rightValue:
              state.isCheckingDuplicates ? '…' : '${state.duplicateRows}',
        ),
      ],
    );
  }

  Widget _buildPersonalTargetRow(BuildContext context, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.importInto,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: scheme.foreground,
              ),
            ),
          ),
          Container(
            height: 36,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            decoration: BoxDecoration(
              color: scheme.cardSurface,
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.center,
            child: Text(
              context.l10n.importPersonalAccount,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: scheme.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpaceSelectorRow(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
  ) {
    final notifier = ref.read(importWizardProvider.notifier);
    final user = ref.watch(authProvider);
    final profileFullName = user.uid.isEmpty
        ? null
        : ref.watch(userProfileProvider(user.uid)).valueOrNull?.fullName;
    final householdsAsync = ref.watch(userHouseholdsProvider(user.uid));
    final households = householdsAsync.valueOrNull ?? const [];
    final selectedHouseholdId = state.targetHouseholdId;

    Household? selectedHousehold;
    if (selectedHouseholdId != null) {
      for (final household in households) {
        if (household.id == selectedHouseholdId) {
          selectedHousehold = household;
          break;
        }
      }
    }

    final selectedLabel = selectedHouseholdId == null
        ? userLabel(user, profileFullName: profileFullName, shortenEmail: false)
        : (selectedHousehold?.name ?? context.l10n.forUs);
    final pillLabel = truncateMenuLabel(selectedLabel, maxLength: 18);
    final personalLabel = truncateMenuLabel(
        userLabel(user, profileFullName: profileFullName, shortenEmail: true));

    final items = <AdaptivePopupMenuItem>[
      AdaptivePopupMenuItem(
        label: personalLabel,
        icon: PlatformInfo.isIOS26OrHigher()
            ? 'person.crop.circle.fill'
            : Icons.account_circle,
        value: 'personal',
      ),
      ...households.map(
        (household) => AdaptivePopupMenuItem(
          label: truncateMenuLabel(household.name),
          icon: household.isPortfolio
              ? (PlatformInfo.isIOS26OrHigher()
                  ? 'person.crop.circle.fill'
                  : Icons.person)
              : (PlatformInfo.isIOS26OrHigher()
                  ? 'person.2.fill'
                  : Icons.group),
          value: 'household:${household.id}',
        ),
      ),
    ];

    final selector = AdaptivePopupMenuButton.widget(
      items: items,
      onSelected: (index, item) {
        HapticFeedback.selectionClick();
        SystemSound.play(SystemSoundType.click);

        if (item.value == 'personal') {
          notifier.setTargetWallet(householdId: null, isPortfolio: false);
          return;
        }

        if (item.value is String &&
            (item.value as String).startsWith('household:')) {
          final householdId = (item.value as String).split(':').last;
          Household? picked;
          for (final household in households) {
            if (household.id == householdId) {
              picked = household;
              break;
            }
          }
          notifier.setTargetWallet(
            householdId: householdId,
            isPortfolio: picked?.isPortfolio ?? false,
          );
        }
      },
      child: Container(
        height: 36,
        padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
        decoration: BoxDecoration(
          color: scheme.cardSurface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 150,
              ),
              child: Text(
                pillLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: scheme.foreground,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: scheme.mutedForeground,
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.importInto,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: scheme.foreground,
              ),
            ),
          ),
          selector,
        ],
      ),
    );
  }

  Widget _buildFinancialAccountRow(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
  ) {
    final notifier = ref.read(importWizardProvider.notifier);
    final targetHouseholdId = state.targetHouseholdId;
    final primaryCurrency = ref.watch(selectedHomeCurrencyCodeProvider);
    final targetCurrency = resolveImportTargetWalletCurrency(
      rows: state.parsedRows,
      primaryCurrency: primaryCurrency,
    );
    final accountsAsync = ref.watch(
      walletsByCurrencyStateProvider(
        WalletsCurrencyQuery(
          householdId: targetHouseholdId,
          currency: targetCurrency,
        ),
      ),
    );
    final allAccounts = accountsAsync.valueOrNull ?? const <WalletEntity>[];
    final accounts = allAccounts
        .where((account) => !account.isArchived)
        .toList(growable: false);

    final selectedAccountId = state.targetAccountId?.trim();
    WalletEntity? selectedAccount;
    if (selectedAccountId != null) {
      for (final account in accounts) {
        if (account.id == selectedAccountId) {
          selectedAccount = account;
          break;
        }
      }
    }

    final hasExplicitSelection =
        selectedAccountId != null && selectedAccountId.isNotEmpty;

    if (accounts.isNotEmpty &&
        selectedAccount == null &&
        !hasExplicitSelection) {
      final preferredAccountId = _resolvePreferredDefaultAccountId(accounts);
      if (preferredAccountId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final preferredAccount = accounts.firstWhere(
            (account) => account.id == preferredAccountId,
          );
          notifier.setTargetFinancialWallet(
            preferredAccountId,
            currency: preferredAccount.currency,
          );
        });
      }
    }

    final selectedLabel = selectedAccount?.name ??
        (accounts.isEmpty ? context.l10n.noWallet : context.l10n.tapToSet);
    final pillLabel = truncateMenuLabel(selectedLabel, maxLength: 18);

    final items = <AdaptivePopupMenuItem>[
      ...accounts.map(
        (account) => AdaptivePopupMenuItem(
          label: truncateMenuLabel(account.name, maxLength: 26),
          icon: Icons.account_balance_wallet_outlined,
          value: 'account:${account.id}',
        ),
      ),
      AdaptivePopupMenuItem(
        label: context.l10n.createAccount,
        icon: Icons.add_circle_outline_rounded,
        value: 'create_account',
      ),
    ];

    final selector = accountsAsync.when(
      loading: () => Container(
        height: 36,
        width: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.cardSurface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (_, __) => Container(
        height: 36,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        decoration: BoxDecoration(
          color: scheme.cardSurface,
          borderRadius: BorderRadius.circular(18),
        ),
        alignment: Alignment.center,
        child: Text(
          context.l10n.tapToSet,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: scheme.foreground,
          ),
        ),
      ),
      data: (_) => accounts.isEmpty
          ? Container(
              height: 36,
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              decoration: BoxDecoration(
                color: scheme.cardSurface,
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: Text(
                context.l10n.noWallet,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: scheme.mutedForeground,
                ),
              ),
            )
          : AdaptivePopupMenuButton.widget(
              items: items,
              onSelected: (index, item) {
                HapticFeedback.selectionClick();
                SystemSound.play(SystemSoundType.click);
                if (item.value == 'create_account') {
                  _handleCreateAccount(context, ref);
                  return;
                }

                final raw = item.value;
                if (raw is String && raw.startsWith('account:')) {
                  final accountId = raw.replaceFirst('account:', '').trim();
                  final selectedAccount = accounts.firstWhere(
                    (account) => account.id == accountId,
                  );
                  notifier.setTargetFinancialWallet(
                    accountId,
                    currency: selectedAccount.currency,
                  );
                }
              },
              child: Container(
                height: 36,
                padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
                decoration: BoxDecoration(
                  color: scheme.cardSurface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: Text(
                        pillLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: scheme.foreground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: scheme.mutedForeground,
                    ),
                  ],
                ),
              ),
            ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.wallet,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: scheme.foreground,
              ),
            ),
          ),
          selector,
        ],
      ),
    );
  }

  Future<void> _handleCreateAccount(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(importWizardProvider.notifier);
    final subscriptionAsync = ref.read(subscriptionNotifierProvider);
    var hasPlusAccess = true;
    try {
      final subscription = subscriptionAsync.hasValue
          ? subscriptionAsync.valueOrNull
          : await ref.read(subscriptionNotifierProvider.future);
      hasPlusAccess = hasPremiumFeatureAccess(subscription);
    } catch (_) {
      // Unknown entitlement state is not a confirmed free plan. Let the
      // backend decide and map any authoritative limit response below.
    }

    if (!context.mounted) return;
    final activeWalletCount = hasPlusAccess
        ? 0
        : await readWalletsForFreeLimitCount(
            ref,
            householdId: state.targetHouseholdId,
            fallback: ref
                    .read(walletsByHouseholdIdProvider(state.targetHouseholdId))
                    .valueOrNull ??
                const <WalletEntity>[],
          );
    if (!hasPlusAccess && activeWalletCount >= 2) {
      if (!context.mounted) return;
      await PlusLockedSheet.show(
        context,
        highlightedFeature: PlusFeature.walletCreation,
      );
      return;
    }

    if (!context.mounted) return;
    final result = await showCreateEditWalletSheet(context);
    if (result == null) return;

    try {
      final createdId = await notifier.createWalletForTarget(
        name: result.name,
        icon: result.icon,
        color: result.color,
        currency: result.currency,
        openingBalanceCents: result.openingBalanceCents,
        goalAmountCents: result.goalAmountCents,
        isDefault: result.isDefault,
      );
      if (createdId != null && createdId.isNotEmpty) {
        notifier.setTargetFinancialWallet(
          createdId,
          currency: result.currency,
        );
      }
      if (context.mounted) {
        AppToast.success(context, context.l10n.walletCreatedSuccessfully);
      }
    } catch (error) {
      if (context.mounted) {
        if (ErrorHandler.isPlusFeatureLimitError(error)) {
          await PlusLockedSheet.show(
            context,
            highlightedFeature: PlusFeature.walletCreation,
          );
          return;
        }
        AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
      }
    }
  }

  Widget _buildOptionsCard(
      BuildContext context, WidgetRef ref, ColorScheme scheme) {
    final notifier = ref.read(importWizardProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupedSectionCard(
          title: context.l10n.options.toUpperCase(),
          children: [
            StandardTile(
              leadingIcon: Icons.copy_rounded,
              title: context.l10n.skipDuplicates,
              trailing: AdaptiveSwitch(
                value: state.skipDuplicates,
                // Chosen on the final duplicate marking only.
                onChanged: state.isCheckingDuplicates
                    ? null
                    : (value) => notifier.setSkipDuplicates(value),
              ),
            ),
          ],
        ),
        if (state.isImporting) ...[
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: const LinearProgressIndicator(minHeight: 6),
          ),
        ],
        if (state.importedCount > 0 || state.failedCount > 0) ...[
          const SizedBox(height: 12),
          Text(
            '${context.l10n.imported}: ${state.importedCount} · ${context.l10n.failed}: ${state.failedCount}',
            style: TextStyle(color: scheme.mutedForeground),
          ),
        ],
      ],
    );
  }

  Future<void> _openEditRowSheet(
    BuildContext context,
    WidgetRef ref,
    ImportParsedRow row,
  ) async {
    final notifier = ref.read(importWizardProvider.notifier);
    bool isSaving = false;
    final sheetKey = GlobalKey<EditRowSheetState>();
    final originalCategory = normalizeEditableCategory(row.category);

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
        await sheetKey.currentState?.save();
      },
      builder: (context) {
        return EditRowSheet(
          key: sheetKey,
          row: row,
          // The import's own choice, never a guessed currency.
          defaultCurrency: notifier.chosenImportCurrency,
          onSave: (updatedRow) async {
            isSaving = true;
            notifier.updateParsedRow(updatedRow);
            if (context.mounted) {
              Navigator.of(context).pop(updatedRow);
            }
          },
        );
      },
    );

    if (result == 'delete') {
      notifier.deleteParsedRow(row.index);
    } else if (result is ImportParsedRow) {
      // Check if category changed and offer to apply to all matching rows
      final newCategory = normalizeEditableCategory(result.category);
      final originalNormalized = originalCategory.trim().toLowerCase();
      final newNormalized = newCategory.trim().toLowerCase();

      if (newNormalized != originalNormalized && context.mounted) {
        await _maybeApplyCategoryToAllImportRows(
          context: context,
          ref: ref,
          originalCategory: originalCategory,
          newCategory: newCategory,
        );
      }
    }
  }

  Future<void> _maybeApplyCategoryToAllImportRows({
    required BuildContext context,
    required WidgetRef ref,
    required String originalCategory,
    required String newCategory,
  }) async {
    final notifier = ref.read(importWizardProvider.notifier);
    final state = ref.read(importWizardProvider);
    final normalizedOriginal = originalCategory.trim().toLowerCase();

    // Count how many rows have the original category (excluding the one just edited)
    final matchingRows = state.parsedRows.where((r) {
      final rowCategory = normalizeEditableCategory(r.category).toLowerCase();
      return rowCategory == normalizedOriginal;
    }).toList();

    final shouldApply = await confirmApplyCategoryToAll(
      context: context,
      matchingCount: matchingRows.length,
      originalCategory: originalCategory,
      newCategory: newCategory,
    );

    if (shouldApply) {
      notifier.applyCategoryToAllRows(originalCategory, newCategory);
    }
  }

  /// The recurring series this import creates or continues, one line each.
  /// Tapping one offers to import it as separate transactions instead.
  Widget _buildRecurringCard(BuildContext context, WidgetRef ref) {
    final series = state.importedRecurringSeries;
    return AnimatedSize(
      duration: MediaQuery.of(context).disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: series.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 24),
              child: GroupedSectionCard(
                title: context.l10n.recurring,
                children: [
                  for (final item in series)
                    if (_seriesRows(item) case final rows when rows.isNotEmpty)
                      StandardTile(
                        leadingIcon: Icons.repeat_rounded,
                        title: _rowTitle(context, rows.first),
                        subtitle: _seriesDetails(context, item),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: state.isImporting
                            ? null
                            : () => _confirmReleaseRecurringSeries(
                                context, ref, item),
                      ),
                ],
              ),
            ),
    );
  }

  List<ImportParsedRow> _seriesRows(ImportPreviewSeries series) {
    final byIndex = {for (final row in state.parsedRows) row.index: row};
    return [for (final index in series.rows) ?byIndex[index]];
  }

  String _seriesDetails(BuildContext context, ImportPreviewSeries series) {
    final plan = series.plan;
    final next = DateTime.tryParse(plan.nextOccurrenceDate ?? '');
    return [
      localizedFrequency(context, plan.frequency, plan.interval),
      context.l10n.importSeriesTransactionCount(series.rows.length),
      if (plan.existingRecurringId != null)
        context.l10n.importAddedToExistingSeries
      else if (plan.ended)
        context.l10n.ended
      else if (next != null)
        '${context.l10n.nextPaymentDue}: ${DateFormat.yMMMd(
          Localizations.localeOf(context).toLanguageTag(),
        ).format(next)}',
    ].join(' · ');
  }

  Future<void> _confirmReleaseRecurringSeries(
    BuildContext context,
    WidgetRef ref,
    ImportPreviewSeries series,
  ) async {
    final confirmed = await MonekoBottomSheet.show<bool>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.importReleaseSeriesTitle,
      onClose: () => Navigator.of(context).pop(false),
      builder: (sheetContext) => _ReleaseRecurringSeriesSheet(
        rows: _seriesRows(series),
        onConfirm: () => Navigator.of(sheetContext).pop(true),
      ),
    );
    if (confirmed != true || !context.mounted) return;

    ref.read(importWizardProvider.notifier).releaseRecurringSeries(series);
  }
}

String _rowTitle(BuildContext context, ImportParsedRow row) =>
    row.merchant?.isNotEmpty == true
        ? row.merchant!
        : row.description?.isNotEmpty == true
            ? row.description!
            : getCategoryTranslation(context, row.category ?? 'uncategorized');

String? _resolvePreferredDefaultAccountId(List<WalletEntity> accounts) {
  for (final account in accounts) {
    if (account.isDefault) {
      return account.id;
    }
  }
  return null;
}

typedef ImportQuestionOption = ({
  String label,
  bool isSelected,
  VoidCallback onSelected,
});

/// Something the file does not show, asked once for all its rows. The answer
/// can be changed until the import starts.
class ImportQuestionCard extends StatelessWidget {
  const ImportQuestionCard({
    super.key,
    required this.question,
    required this.hint,
    required this.options,
    this.isEnabled = true,
  });

  final String question;
  final String hint;
  final List<ImportQuestionOption> options;
  final bool isEnabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      decoration: BoxDecoration(
        color: scheme.warningSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.warning.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              question,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: scheme.foreground,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(
              hint,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: scheme.mutedForeground,
              ),
            ),
          ),
          for (final option in options)
            Semantics(
              inMutuallyExclusiveGroup: true,
              checked: option.isSelected,
              child: StandardTile(
                title: option.label,
                onTap: isEnabled ? option.onSelected : null,
                trailing: AnimatedSwitcher(
                  duration: MediaQuery.of(context).disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  child: Icon(
                    option.isSelected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    key: ValueKey(option.isSelected),
                    size: 22,
                    color: option.isSelected
                        ? scheme.primary
                        : scheme.mutedForeground,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Banner shown when the map-columns step was auto-skipped due to high
/// confidence auto-mapping.
class _AutoSkipBanner extends StatelessWidget {
  const _AutoSkipBanner({required this.onReviewMapping});

  final VoidCallback onReviewMapping;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.successSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: scheme.successBorder.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_rounded, size: 18, color: scheme.success),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.importAutoMappedBanner,
              style: TextStyle(
                fontSize: 13,
                color: scheme.success,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onReviewMapping,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: scheme.success.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                context.l10n.importReviewMapping,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.success,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A single transaction row in the preview list.
class TransactionPreviewTile extends StatelessWidget {
  const TransactionPreviewTile({
    super.key,
    required this.row,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
    this.isAwaitingDuplicateCheck = false,
    this.isRecurring = false,
  });

  final ImportParsedRow row;
  final bool isFirst;
  final bool isLast;
  final VoidCallback? onTap;

  /// Not yet compared against the Space's rows: shown dimmed, not as new.
  final bool isAwaitingDuplicateCheck;

  /// A payment of a recurring series this import creates or continues.
  final bool isRecurring;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final isError = row.errors.isNotEmpty;
    final isDuplicate = row.isDuplicate;
    final localizedCategory =
        getCategoryTranslation(context, row.category ?? 'uncategorized');

    final amount = (row.amountCents ?? 0) / 100.0;
    final isIncome = (row.type ?? '').toLowerCase() == 'income';

    return Container(
      decoration: BoxDecoration(
        color: scheme.homeCardSurface,
        borderRadius: BorderRadius.vertical(
          top: isFirst ? const Radius.circular(24) : Radius.zero,
          bottom: isLast ? const Radius.circular(24) : Radius.zero,
        ),
        border: Border.all(
          color: scheme.homeCardBorder,
          width: 1,
        ),
        boxShadow: isLight
            ? [
                BoxShadow(
                  color: scheme.homeCardShadow,
                  blurRadius: 32,
                  offset: const Offset(0, 8),
                  spreadRadius: -4,
                ),
              ]
            : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedOpacity(
            opacity: isAwaitingDuplicateCheck ? 0.5 : 1,
            duration: MediaQuery.of(context).disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 0),
              child: TransactionListTile(
                category: row.category ?? 'uncategorized',
                title: row.merchant?.isNotEmpty == true
                    ? row.merchant!
                    : row.description?.isNotEmpty == true
                        ? row.description!
                        : localizedCategory,
                date: row.date,
                amount: amount,
                currency: row.currency ?? 'USD',
                isIncome: isIncome,
                onTap: onTap,
                dense: true,
                merchantName: row.merchant,
                showRecurringChip: isRecurring,
                trailingWidget: isError
                    ? StatusBadge(
                        label: _issueLabel(context.l10n, row),
                        color: scheme.errorAccent,
                        backgroundColor: scheme.errorSurface,
                      )
                    : isDuplicate
                        ? StatusBadge(
                            label: _duplicateLabel(context.l10n, row),
                            color: scheme.warning,
                            backgroundColor: scheme.warningSurface,
                          )
                        : null,
              ),
            ),
          ),
          if (!isLast)
            Padding(
              padding: const EdgeInsets.only(left: 56),
              child: Divider(
                height: 1,
                thickness: 0.5,
                color: scheme.border.withValues(alpha: 0.35),
              ),
            ),
        ],
      ),
    );
  }

  /// Returns a specific label for the first structured issue on the row,
  /// falling back to generic "Invalid" if no [RowIssue] is present.
  static String _issueLabel(AppLocalizations l10n, ImportParsedRow row) {
    if (row.issues.isEmpty) return l10n.importIssueInvalid;
    switch (row.issues.first) {
      case RowIssue.invalidDate:
        return l10n.importIssueInvalidDate;
      case RowIssue.invalidAmount:
        return l10n.importIssueInvalidAmount;
      case RowIssue.missingCurrency:
        return l10n.importIssueMissingCurrency;
      case RowIssue.unknownType:
        return l10n.importIssueUnknownType;
      case RowIssue.invalidCategory:
        return l10n.importIssueInvalidCategory;
      case RowIssue.lowConfidenceMapping:
        return l10n.importIssueLowConfidence;
      case RowIssue.duplicateInFile:
      case RowIssue.duplicateInDb:
        return l10n.importRowDuplicate;
    }
  }

  /// Returns a specific duplicate badge label distinguishing in-file from
  /// in-database duplicates.
  static String _duplicateLabel(AppLocalizations l10n, ImportParsedRow row) {
    switch (row.duplicateReason) {
      case DuplicateReason.inFile:
        return l10n.importDuplicateInFile;
      case DuplicateReason.inDb:
        return l10n.importDuplicateInDb;
      case DuplicateReason.none:
        return l10n.importRowDuplicate;
    }
  }
}

class _ReleaseRecurringSeriesSheet extends StatelessWidget {
  const _ReleaseRecurringSeriesSheet({
    required this.rows,
    required this.onConfirm,
  });

  final List<ImportParsedRow> rows;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxListHeight = MediaQuery.sizeOf(context).height * 0.42;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.importReleaseSeriesDescription(rows.length),
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: scheme.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              context.l10n.importReleaseSeriesOverview(rows.length),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxListHeight),
                child: Semantics(
                  explicitChildNodes: true,
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      thickness: 0.5,
                      color: scheme.sheetBorder,
                    ),
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final localizedCategory = getCategoryTranslation(
                        context,
                        row.category ?? 'uncategorized',
                      );
                      return TransactionListTile(
                        category: row.category ?? 'uncategorized',
                        title: row.merchant?.isNotEmpty == true
                            ? row.merchant!
                            : row.description?.isNotEmpty == true
                                ? row.description!
                                : localizedCategory,
                        date: row.date,
                        amount: (row.amountCents ?? 0) / 100.0,
                        currency: row.currency ?? 'USD',
                        isIncome: (row.type ?? '').toLowerCase() == 'income',
                        dense: true,
                        showCurrencyFlag: true,
                        merchantName: row.merchant,
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            PrimaryAdaptiveButton(
              onPressed: onConfirm,
              child: Text(context.l10n.importReleaseSeriesConfirm),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small pill badge showing a row's validation status.
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    required this.backgroundColor,
  });

  final String label;
  final Color color;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
