import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_v2_loader.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';

/// Search and multi-select over the cycle's expenses that are not in the
/// Pocket yet. Confirming adds only the selected transactions.
class PocketAddExpensesSheet extends HookConsumerWidget {
  const PocketAddExpensesSheet({
    super.key,
    required this.query,
    required this.pocketCurrency,
    required this.excludedIds,
    required this.onAdd,
    this.showCurrencyFlag,
  });

  static Future<void> show(
    BuildContext context, {
    required PocketCandidatesQuery query,
    required String pocketCurrency,
    required Set<String> excludedIds,
    required Future<void> Function(List<ExpenseEntry> expenses) onAdd,
    bool? showCurrencyFlag,
  }) {
    return MonekoBottomSheet.show<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => PocketAddExpensesSheet(
        query: query,
        pocketCurrency: pocketCurrency,
        excludedIds: excludedIds,
        onAdd: onAdd,
        showCurrencyFlag: showCurrencyFlag,
      ),
    );
  }

  final PocketCandidatesQuery query;
  final String pocketCurrency;
  final Set<String> excludedIds;
  final Future<void> Function(List<ExpenseEntry> expenses) onAdd;
  final bool? showCurrencyFlag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final candidatesAsync = ref.watch(pocketCandidateExpensesProvider(query));
    final searchController = useTextEditingController();
    useListenable(searchController);
    final selected = useState<Set<String>>(const <String>{});
    final isSaving = useState(false);

    final candidates = (candidatesAsync.valueOrNull ?? const <ExpenseEntry>[])
        .where((expense) => !excludedIds.contains(expense.id))
        .toList(growable: false);
    final search = searchController.text.trim().toLowerCase();
    bool matches(ExpenseEntry expense) {
      if (search.isEmpty) return true;
      final category = expense.category ?? 'uncategorized';
      return [
        expense.rawText,
        expense.merchant,
        expense.merchantStructuredName,
        category,
        getCategoryTranslation(context, category),
      ].any((value) => value?.toLowerCase().contains(search) == true);
    }

    final visible = candidates.where(matches).toList(growable: false);

    Future<void> confirm() async {
      final chosen = candidates
          .where((expense) => selected.value.contains(expense.id))
          .toList(growable: false);
      if (chosen.isEmpty || isSaving.value) return;
      isSaving.value = true;
      try {
        await onAdd(chosen);
      } finally {
        if (context.mounted) {
          isSaving.value = false;
          Navigator.of(context).pop();
        }
      }
    }

    void toggle(String id) {
      final next = {...selected.value};
      if (!next.remove(id)) next.add(id);
      selected.value = next;
    }

    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);

    final Widget body;
    if (!candidatesAsync.hasValue && candidatesAsync.isLoading) {
      body = const AsyncDataSkeleton(
        key: ValueKey('loading'),
        rowCount: 5,
        shrinkWrap: true,
      );
    } else if (!candidatesAsync.hasValue && candidatesAsync.hasError) {
      body = _Message(key: const ValueKey('error'), text: l10n.failedToLoad);
    } else if (visible.isEmpty) {
      body = _Message(
        key: const ValueKey('empty'),
        text: candidates.isEmpty
            ? l10n.pocketAddExpensesEmpty
            : l10n.noResultsFound,
      );
    } else {
      body = ListView.builder(
        key: const ValueKey('list'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        itemCount: visible.length,
        itemBuilder: (context, index) {
          final expense = visible[index];
          return _CandidateRow(
            key: ValueKey('pocket-candidate-${expense.id}'),
            expense: expense,
            pocketCurrency: pocketCurrency,
            showCurrencyFlag: showCurrencyFlag,
            isSelected: selected.value.contains(expense.id),
            onTap: isSaving.value ? null : () => toggle(expense.id),
          );
        },
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MonekoSheetHeader(
          title: l10n.pocketAddExpenses,
          onCloseWithContext: (context) => Navigator.of(context).pop(),
          confirmButton: MonekoSheetConfirmButton(
            onPressed: selected.value.isEmpty ? null : confirm,
            isLoading: isSaving.value,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.homeSearchFieldBackground,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: colorScheme.border),
            ),
            child: Row(
              children: [
                Icon(
                  PlatformInfo.isIOS ? CupertinoIcons.search : Icons.search,
                  color: colorScheme.primary,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: searchController,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: l10n.search,
                      hintStyle: TextStyle(
                        color: colorScheme.mutedForeground,
                        fontSize: 14,
                      ),
                    ),
                    style: TextStyle(
                      color: colorScheme.foreground,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Flexible(
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: body,
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          color: Theme.of(context).colorScheme.mutedForeground,
        ),
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({
    super.key,
    required this.expense,
    required this.pocketCurrency,
    required this.isSelected,
    required this.onTap,
    this.showCurrencyFlag,
  });

  final ExpenseEntry expense;
  final String pocketCurrency;
  final bool isSelected;
  final VoidCallback? onTap;
  final bool? showCurrencyFlag;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final category = expense.category ?? 'uncategorized';
    return Semantics(
      selected: isSelected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Row(
          children: [
            Expanded(
              child: TransactionListTile(
                transactionId: expense.id,
                category: category,
                title: getCategoryTranslation(context, category),
                description: expense.rawText,
                date: expense.date,
                amount: expense.amount,
                currency: expense.currency ?? pocketCurrency,
                isIncome: isPocketMoneyBack(expense),
                showCurrencyFlag: showCurrencyFlag,
                merchantId: expense.merchantId,
                merchantDomain: expense.merchantDomain,
                merchantLogoUrl: expense.merchantLogoUrl,
                merchantStructuredName: expense.merchantStructuredName,
                merchantName: expense.merchant,
                categoryIconKey: expense.categoryIconKey,
              ),
            ),
            const SizedBox(width: 12),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              transitionBuilder: (child, animation) =>
                  ScaleTransition(scale: animation, child: child),
              child: Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                key: ValueKey(isSelected),
                size: 22,
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
