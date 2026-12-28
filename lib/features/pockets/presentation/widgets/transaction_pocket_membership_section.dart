import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_transaction_reference.dart';
import 'package:moneko/features/pockets/presentation/pocket_picker_labels.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_feature_hint_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';

/// Secondary "Pockets" row in transaction details (Pockets V2).
///
/// Lists the Pockets of the transaction's financial cycle it counts in and
/// lets the user change that with explicit decisions. The transaction itself,
/// including its category, is never modified. Hidden unless the server admits
/// transaction decisions for this Space.
class TransactionPocketMembershipSection extends ConsumerWidget {
  const TransactionPocketMembershipSection({super.key, required this.expense});

  final ExpenseEntry expense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAvailable = ref.watch(pocketAssignmentsAvailableHintProvider);
    final params = isAvailable ? _scopeParamsFor(ref, expense) : null;
    final state = params == null ? null : ref.watch(pocketsProvider(params));
    final pockets = state == null || !canAssignTransactionToPocket(expense)
        ? const <PocketEnvelope>[]
        : assignablePocketsFor(state, expense);
    final isVisible =
        state != null &&
        state.features.canAssignTransactions &&
        pockets.isNotEmpty;

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: !isVisible
            ? const SizedBox.shrink(key: ValueKey('pockets-hidden'))
            : Padding(
                key: const ValueKey('pockets-visible'),
                padding: const EdgeInsets.only(top: 16),
                child: MonekoInput(
                  child: MonekoDisclosureRow(
                    label: context.l10n.pockets,
                    value: _memberNames(context, state, pockets, expense),
                    isFirst: true,
                    onTap: () => unawaited(
                      TransactionPocketPicker.show(
                        context,
                        expense: expense,
                        params: params!,
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Single-select of the cycle's Pockets for one transaction: an explicitly
/// chosen Pocket is the only one it counts in (choosing another moves it).
class TransactionPocketPicker extends HookConsumerWidget {
  const TransactionPocketPicker({
    super.key,
    required this.expense,
    required this.params,
  });

  final ExpenseEntry expense;
  final PocketsScopeParams params;

  static Future<void> show(
    BuildContext context, {
    required ExpenseEntry expense,
    required PocketsScopeParams params,
  }) {
    return MonekoBottomSheet.show<void>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.pockets,
      builder: (_) => TransactionPocketPicker(expense: expense, params: params),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final state = ref.watch(pocketsProvider(params));
    final pockets = assignablePocketsFor(state, expense);
    final labels = pocketPickerLabels(pockets);
    final isExplicitOnly = state.assignmentIndex.isExplicitOnly(expense.id);
    // null: tracked automatically (no explicit choice yet).
    final initial = useMemoized(
      () => explicitPocketSelection(state.assignmentIndex, expense.id),
    );
    final selected = useState<String?>(initial);
    final isSaving = useState(false);
    final saveError = useState<String?>(null);

    Future<void> submit(Future<bool> Function(PocketsNotifier) write) async {
      if (isSaving.value) return;
      isSaving.value = true;
      saveError.value = null;
      try {
        final accepted = await write(
          ref.read(pocketsProvider(params).notifier),
        );
        if (!accepted) {
          if (context.mounted) {
            saveError.value = context.l10n.failedToUpdateBudget;
          }
          return;
        }
        if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      } catch (error) {
        if (context.mounted) {
          saveError.value = ErrorHandler.getUserFriendlyMessage(error);
        }
      } finally {
        if (context.mounted) isSaving.value = false;
      }
    }

    Future<void> trackAutomatically() => submit(
      (notifier) => notifier.restoreAutomaticPocketTracking(expense: expense),
    );

    Future<void> save() async {
      if (isSaving.value) return;
      final choice = selected.value;
      final changes = choice == null
          ? const <String, PocketAssignmentState>{}
          : pocketSelectionChanges(state.assignmentIndex, expense.id, choice);
      if (changes.isEmpty) {
        Navigator.of(context).maybePop();
        return;
      }
      await submit(
        (notifier) => notifier.setTransactionPocketMembership(
          expense: expense,
          statesByPocketId: changes,
        ),
      );
    }

    void choose(String id) {
      if (!isSaving.value) selected.value = id;
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        // The choices scroll inside the height-bounded sheet so every
        // Pocket and the actions below stay reachable.
        child: SheetScrollableBody(
          scrollKey: const ValueKey('pocket-picker-list'),
          header: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                isExplicitOnly
                    ? context.l10n.pocketExplicitOnlySingleHint
                    : context.l10n.pocketChooseSingleHint,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ),
          ],
          children: [
            if (pockets.isEmpty) Text(context.l10n.noPocketsAvailable),
            // An explicit-only expense can also be in no Pocket.
            if (isExplicitOnly)
              _PocketChoiceTile(
                name: context.l10n.aiPocketNone,
                isSelected: selected.value == noPocketSelection,
                checkColor: colorScheme.primary,
                idleColor: colorScheme.mutedForeground,
                onTap: () => choose(noPocketSelection),
              ),
            for (final pocket in pockets)
              _PocketChoiceTile(
                name: labels[pocket.id] ?? pocket.name,
                isSelected: selected.value == pocket.rolloverGroupId,
                checkColor: colorScheme.primary,
                idleColor: colorScheme.mutedForeground,
                onTap: () => choose(pocket.rolloverGroupId!),
              ),
          ],
          footer: [
            const SizedBox(height: 12),
            if (saveError.value case final message?)
              Text(message, style: TextStyle(color: colorScheme.error)),
            PrimaryAdaptiveButton(
              onPressed: isSaving.value || selected.value == null
                  ? null
                  : () => unawaited(save()),
              child: Text(
                isSaving.value ? context.l10n.saving : context.l10n.done,
              ),
            ),
            if (isExplicitOnly) ...[
              const SizedBox(height: 4),
              AdaptiveButton(
                onPressed: isSaving.value
                    ? null
                    : () => unawaited(trackAutomatically()),
                style: AdaptiveButtonStyle.plain,
                label: context.l10n.pocketTrackAutomatically,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PocketChoiceTile extends StatelessWidget {
  const _PocketChoiceTile({
    required this.name,
    required this.isSelected,
    required this.checkColor,
    required this.idleColor,
    required this.onTap,
  });

  final String name;
  final bool isSelected;
  final Color checkColor;
  final Color idleColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(name, style: const TextStyle(fontSize: 16)),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    isSelected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    key: ValueKey(isSelected),
                    color: isSelected ? checkColor : idleColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pockets that can hold [expense]. Explicit inclusions count in any
/// currency (converted into the Pocket's base currency), so every saved
/// Pocket of the cycle is offered.
List<PocketEnvelope> assignablePocketsFor(
  PocketsState state,
  ExpenseEntry expense,
) {
  final seen = <String>{};
  return state.saved
      .where(
        (pocket) =>
            pocket.rolloverGroupId != null && seen.add(pocket.rolloverGroupId!),
      )
      .toList(growable: false);
}

/// Current membership of [expense] in [pocket] under the loaded state.
PocketMembership? transactionPocketMembership(
  PocketsState state,
  PocketEnvelope pocket,
  ExpenseEntry expense,
) {
  return resolvePocketMembership(
    expenseId: expense.id,
    isProjected: false,
    category: expense.category,
    expenseCurrency: expense.currency ?? pocket.currency,
    pocketId: pocket.rolloverGroupId,
    pocketCurrency: pocket.currency,
    tracksAllCurrencies: pocket.tracksAllCurrencies,
    pocketCategories: {
      for (final category
          in state.envelopeCategories[pocket.id] ?? const <String>[])
        category.trim().toLowerCase(),
    },
    assignments: state.assignmentIndex,
    nullCategoryKey: pocket.usesV2Calculation ? 'uncategorized' : '',
  );
}

/// Rows a Pocket decision can name: projected recurring rows and unsynced
/// recurring occurrences get the row once they are stored.
bool canAssignTransactionToPocket(ExpenseEntry expense) =>
    expense.type != 'income' &&
    !expense.isRecurring &&
    expense.effectiveSpendingMultiplier != 0 &&
    canReferencePocketTransaction(expense);

String _memberNames(
  BuildContext context,
  PocketsState state,
  List<PocketEnvelope> pockets,
  ExpenseEntry expense,
) {
  final labels = pocketPickerLabels(pockets);
  final names = [
    for (final pocket in pockets)
      if (transactionPocketMembership(state, pocket, expense) != null)
        labels[pocket.id] ?? pocket.name,
  ];
  return names.isEmpty ? context.l10n.transactionPocketsNone : names.join(', ');
}

PocketsScopeParams _scopeParamsFor(WidgetRef ref, ExpenseEntry expense) {
  final startDay = ref.watch(financialMonthStartDayProvider);
  final householdScope = ref.watch(householdScopeProvider);
  final includeRecurring = ref.watch(includeUpcomingRecurringInPocketsProvider);
  final householdId = expense.householdId;
  final scope = householdId == null
      ? PocketsScopeType.personal
      : householdScope.activeAccountType == ActiveWalletType.portfolio &&
            householdScope.activeAccountHouseholdId == householdId
      ? PocketsScopeType.portfolio
      : PocketsScopeType.household;
  // Pockets of the Home budget currencies (the selection, or the Home
  // currency without one) and of the expense's own currency: an explicit
  // inclusion can sit in a Pocket of another currency.
  final expenseCurrency = (expense.currency ?? '').trim().toUpperCase();
  final homeCurrencies =
      ref.watch(homeFilterProvider).normalizedSelectedCurrencies ??
      [ref.watch(selectedHomeCurrencyCodeProvider).trim().toUpperCase()];
  final currencies = <String>{
    for (final currency in homeCurrencies)
      if (currency.isNotEmpty) currency,
    if (expenseCurrency.isNotEmpty) expenseCurrency,
  }.toList()..sort();
  return PocketsScopeParams(
    scope: scope,
    householdId: householdId,
    periodMonth: financialCycleStartForDate(expense.date, startDay: startDay),
    currency: expenseCurrency,
    selectedCurrencies: currencies.length > 1 ? currencies : null,
    financialMonthStartDay: startDay,
    isBootstrapCurrency: false,
    includeUpcomingRecurring: includeRecurring,
  );
}
