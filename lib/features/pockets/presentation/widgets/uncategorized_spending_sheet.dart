import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_icon_constants.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_style_constants.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/transaction_pocket_membership_section.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';

String _formatLocalizedCurrency(
  BuildContext context,
  double amount,
  String currency,
) {
  final normalized = double.parse(formatAmount(amount));
  final symbol = resolveCurrencySymbol(currency);
  final localized = formatLocalizedNumber(context, normalized);
  return '$symbol$localized';
}

void showUncategorizedSheet(
  BuildContext context,
  ColorScheme colorScheme,
  String currency,
  List<UncategorizedCategory> uncategorized,
  List<PocketEnvelope> availablePockets,
  Function(String pocketId, String category) onAssignCategory, {
  Map<String, List<Map<String, dynamic>>>? uncategorizedExpenses,
  // Pockets V2: adds one expense to a Pocket (never its whole category).
  PocketsScopeParams? assignmentScope,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: colorScheme.surface.withValues(alpha: 0.0),
    builder: (sheetContext) {
      final sorted = [...uncategorized]
        ..sort((a, b) => b.amount.compareTo(a.amount));

      Future<void> addExpense(ExpenseEntry expense) async {
        if (assignmentScope == null ||
            ModalRoute.of(sheetContext)?.isCurrent != true) {
          return;
        }
        await TransactionPocketPicker.show(
          sheetContext,
          expense: expense.copyWith(
            householdId: expense.householdId ?? assignmentScope.householdId,
          ),
          params: assignmentScope,
        );
      }

      return StatefulBuilder(
        builder: (context, setState) {
          return Consumer(
            builder: (context, ref, _) {
              // Keep the opened list in place while using the month provider's
              // current assignments, including optimistic choices and rollbacks.
              final month = assignmentScope == null
                  ? null
                  : ref.watch(pocketsProvider(assignmentScope));
              final assignments = month?.assignmentIndex;
              final pocketNames = {
                for (final pocket in month?.saved ?? const <PocketEnvelope>[])
                  if (pocket.rolloverGroupId case final id?) id: pocket.name,
              };
              final remainingAmounts = {
                for (final category
                    in month?.uncategorized ?? const <UncategorizedCategory>[])
                  category.category: category.amount,
              };
              return ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(32),
                ),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(sheetContext).size.height * 0.85,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.sheetBackground.withValues(
                        alpha: 0.96,
                      ),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(32),
                      ),
                      border: Border(
                        top: BorderSide(
                          color: colorScheme.sheetBorder.withValues(alpha: 0.5),
                          width: 1,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: colorScheme.shadow.withValues(alpha: 0.1),
                          blurRadius: 40,
                          offset: const Offset(0, -10),
                        ),
                      ],
                    ),
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.of(sheetContext).padding.bottom + 24,
                      left: 24,
                      right: 24,
                      top: 16,
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Handle bar
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.3,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),

                          // Header
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      context.l10n.uncategorizedSpendingTitle,
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.5,
                                        color: colorScheme.foreground,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      context
                                          .l10n
                                          .uncategorizedSpendingDescription,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: colorScheme.mutedForeground,
                                        height: 1.3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),

                          // List
                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: sorted.length,
                              physics: const BouncingScrollPhysics(),
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (context, index) {
                                final item = sorted[index];
                                final expensesForCategory =
                                    uncategorizedExpenses?[item.category] ??
                                    uncategorizedExpenses?[item.category
                                        .toLowerCase()] ??
                                    const [];

                                return _UncategorizedCategoryTile(
                                  key: ValueKey(item.category),
                                  item: month?.hasDisplayData != true
                                      ? item
                                      : UncategorizedCategory(
                                          category: item.category,
                                          amount:
                                              remainingAmounts[item.category] ??
                                              0,
                                        ),
                                  currency: currency,
                                  colorScheme: colorScheme,
                                  expenses: expensesForCategory,
                                  addedPocketName: (expenseId) =>
                                      assignments == null
                                      ? null
                                      : pocketNames[explicitPocketSelection(
                                          assignments,
                                          expenseId,
                                        )],
                                  onAddExpense: assignmentScope == null
                                      ? null
                                      : addExpense,
                                  onAssign: () {
                                    _showPocketSelectionModal(
                                      context,
                                      availablePockets,
                                      (pocket) {
                                        onAssignCategory(
                                          pocket.id,
                                          item.category,
                                        );
                                        Navigator.of(sheetContext).pop();
                                        setState(() {
                                          sorted.removeWhere(
                                            (e) => e.category == item.category,
                                          );
                                        });
                                        if (sorted.isEmpty &&
                                            Navigator.of(
                                              sheetContext,
                                            ).canPop()) {
                                          Navigator.of(sheetContext).pop();
                                        }
                                      },
                                      colorScheme,
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    },
  );
}

class _UncategorizedCategoryTile extends StatefulWidget {
  const _UncategorizedCategoryTile({
    super.key,
    required this.item,
    required this.currency,
    required this.colorScheme,
    required this.expenses,
    required this.onAssign,
    required this.addedPocketName,
    this.onAddExpense,
  });

  final UncategorizedCategory item;
  final String currency;
  final ColorScheme colorScheme;
  final List<Map<String, dynamic>> expenses;
  final VoidCallback onAssign;
  final String? Function(String expenseId) addedPocketName;
  final Future<void> Function(ExpenseEntry expense)? onAddExpense;

  @override
  State<_UncategorizedCategoryTile> createState() =>
      _UncategorizedCategoryTileState();
}

class _UncategorizedCategoryTileState extends State<_UncategorizedCategoryTile>
    with SingleTickerProviderStateMixin {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = widget.colorScheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOutCubic,
      decoration: BoxDecoration(
        color: colorScheme.pocketCardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _isExpanded
              ? colorScheme.primary.withValues(alpha: 0.2)
              : colorScheme.pocketCardBorder,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _isExpanded = !_isExpanded),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  TransactionCategoryAvatar(
                    category: widget.item.category,
                    size: 40,
                    imageSize: 24,
                  ),
                  const SizedBox(width: 12),

                  // Category Name & Count
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.item.category,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.foreground,
                          ),
                        ),
                        Text(
                          context.l10n.importSeriesTransactionCount(
                            widget.expenses.length,
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Amount & Expand Icon
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _formatLocalizedCurrency(
                          context,
                          widget.item.amount,
                          widget.currency,
                        ),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.foreground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedRotation(
                        turns: _isExpanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Expanded Content
          AnimatedSize(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: _isExpanded
                ? Column(
                    children: [
                      Container(
                        height: 1,
                        color: colorScheme.sheetBorder.withValues(alpha: 0.4),
                      ),
                      if (widget.expenses.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            context.l10n.noDetailedExpensesFound,
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.mutedForeground,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: widget.expenses.length,
                          separatorBuilder: (_, __) => Divider(
                            height: 1,
                            indent: 56,
                            endIndent: 16,
                            color: colorScheme.sheetBorder.withValues(
                              alpha: 0.3,
                            ),
                          ),
                          itemBuilder: (context, index) {
                            final exp = widget.expenses[index];
                            final expense = widget.onAddExpense == null
                                ? null
                                : ExpenseEntry.fromJson(exp);
                            final addedPocket = expense == null
                                ? null
                                : widget.addedPocketName(expense.id);
                            final motion =
                                MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 200);
                            final desc = (exp['raw_text'] as String?)?.trim();
                            final amountCents =
                                (exp['amount_cents'] as num?)?.toDouble() ?? 0;
                            final dateStr = exp['date'] as String?;
                            DateTime? date;
                            if (dateStr != null) {
                              date = DateTime.tryParse(dateStr);
                            }

                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 0,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          desc?.isNotEmpty == true
                                              ? desc!
                                              : context.l10n.expense,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: colorScheme.foreground,
                                          ),
                                        ),
                                        if (date != null)
                                          Text(
                                            '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color:
                                                  colorScheme.mutedForeground,
                                            ),
                                          ),
                                        AnimatedSize(
                                          duration: motion,
                                          curve: Curves.easeOutCubic,
                                          alignment:
                                              AlignmentDirectional.topStart,
                                          child: addedPocket == null
                                              ? const SizedBox.shrink()
                                              : Semantics(
                                                  liveRegion: true,
                                                  child: Text(
                                                    context.l10n
                                                        .pocketAddedToPocket(
                                                          addedPocket,
                                                        ),
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color:
                                                          colorScheme.success,
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    _formatLocalizedCurrency(
                                      context,
                                      amountCents / 100.0,
                                      exp['currency']
                                                  ?.toString()
                                                  .trim()
                                                  .isNotEmpty ==
                                              true
                                          ? exp['currency'].toString()
                                          : widget.currency,
                                    ),
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.foreground,
                                    ),
                                  ),
                                  if (expense != null &&
                                      canAssignTransactionToPocket(expense))
                                    SizedBox.square(
                                      dimension: 48,
                                      child: IgnorePointer(
                                        ignoring: addedPocket != null,
                                        child: AnimatedSwitcher(
                                          duration: motion,
                                          switchInCurve: Curves.easeOutCubic,
                                          transitionBuilder:
                                              (child, animation) =>
                                                  FadeTransition(
                                                    opacity: animation,
                                                    child: ScaleTransition(
                                                      scale: Tween<double>(
                                                        begin: 0.88,
                                                        end: 1,
                                                      ).animate(animation),
                                                      child: child,
                                                    ),
                                                  ),
                                          child: addedPocket == null
                                              ? IconButton(
                                                  key: const ValueKey('add'),
                                                  tooltip: context
                                                      .l10n
                                                      .pocketAddToPocket,
                                                  onPressed: () =>
                                                      widget.onAddExpense!(
                                                        expense,
                                                      ),
                                                  icon: Icon(
                                                    Icons
                                                        .add_circle_outline_rounded,
                                                    size: 22,
                                                    color: colorScheme.primary,
                                                  ),
                                                )
                                              : Icon(
                                                  Icons
                                                      .check_circle_outline_rounded,
                                                  key: const ValueKey('added'),
                                                  size: 22,
                                                  color: colorScheme.success,
                                                ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),

                      // Action Button Area
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: widget.onAssign,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  widget.onAddExpense != null
                                      ? context.l10n
                                            .pocketTrackCategoryInPocket(
                                              widget.item.category,
                                            )
                                      : context.l10n.assignToPocket,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

void _showPocketSelectionModal(
  BuildContext context,
  List<PocketEnvelope> pockets,
  ValueChanged<PocketEnvelope> onSelected,
  ColorScheme colorScheme,
) {
  showModalBottomSheet(
    context: context,
    backgroundColor: colorScheme.surface.withValues(alpha: 0.0),
    isScrollControlled: true,
    builder: (context) => ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75,
          ),
          decoration: BoxDecoration(
            color: colorScheme.sheetBackground.withValues(alpha: 0.96),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          padding: EdgeInsets.only(
            top: 24,
            bottom: MediaQuery.of(context).padding.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Text(
                      context.l10n.selectPocket,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: colorScheme.foreground,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: context.l10n.close,
                      onPressed: () => Navigator.of(context).pop(),
                      style: IconButton.styleFrom(
                        backgroundColor: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.5),
                      ),
                      icon: Icon(
                        Icons.close,
                        size: 20,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (pockets.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    children: [
                      Icon(
                        Icons.money_off_rounded,
                        size: 48,
                        color: colorScheme.mutedForeground.withValues(
                          alpha: 0.5,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.l10n.noPocketsAvailable,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: pockets.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final pocket = pockets[index];
                      final iconData = getPocketIconData(pocket.icon);
                      final pocketColor = getPocketIconColor(
                        pocket.color,
                        colorScheme,
                      );

                      return Material(
                        color: colorScheme.surface.withValues(alpha: 0.0),
                        child: InkWell(
                          onTap: () => onSelected(pocket),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: colorScheme.pocketCardBorder,
                              ),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: pocketColor.withValues(alpha: 0.15),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    iconData,
                                    color: pocketColor,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        pocket.name,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: colorScheme.foreground,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: colorScheme.mutedForeground.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
