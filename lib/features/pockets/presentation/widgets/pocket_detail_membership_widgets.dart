import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';

const _transitionDuration = Duration(milliseconds: 220);

String formatPocketAmount(BuildContext context, int cents, String currency) {
  final normalized = double.parse(formatAmount(cents.abs() / 100.0));
  return '${resolveCurrencySymbol(currency)}'
      '${formatLocalizedNumber(context, normalized)}';
}

/// Section title for the Pocket's rows with an optional "Add expenses"
/// action. Without the action it renders [child] unchanged.
class PocketTransactionsHeader extends StatelessWidget {
  const PocketTransactionsHeader({
    super.key,
    required this.child,
    this.onAddExpenses,
  });

  final Widget child;
  final VoidCallback? onAddExpenses;

  @override
  Widget build(BuildContext context) {
    final onAdd = onAddExpenses;
    if (onAdd == null) return child;
    return Row(
      children: [
        Expanded(child: child),
        const SizedBox(width: 8),
        PlainAdaptiveButton(
          onPressed: onAdd,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.add_rounded, size: 18),
              const SizedBox(width: 4),
              Text(context.l10n.pocketAddExpenses),
            ],
          ),
        ),
      ],
    );
  }
}

/// Pocket-level note under the spending total of a multi-currency Pocket:
/// expenses without an exchange rate are not counted, and estimated or
/// provisional conversions are flagged. Hidden when every amount is exact.
class PocketConversionNotice extends StatelessWidget {
  const PocketConversionNotice({super.key, required this.pocket});

  final PocketEnvelope? pocket;

  /// The note for [pocket], or null when its total is exact.
  static String? messageFor(BuildContext context, PocketEnvelope? pocket) {
    if (pocket == null || !pocket.hasIncompleteConversion) return null;
    final l10n = context.l10n;
    if (pocket.missingConversionCount > 0) {
      return l10n.pocketConversionMissing(pocket.missingConversionCount);
    }
    return l10n.pocketConversionEstimated;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final message = messageFor(context, pocket);
    final isMissing = (pocket?.missingConversionCount ?? 0) > 0;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: message == null
            ? const SizedBox(
                key: ValueKey('pocket-conversion-exact'),
                width: double.infinity,
              )
            : Padding(
                key: ValueKey(message),
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: isMissing
                          ? colorScheme.warning
                          : colorScheme.mutedForeground,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        message,
                        style: TextStyle(
                          fontSize: 13,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// What a foreign-currency row adds to the Pocket, shown under the original
/// amount. Exact conversions show the amount, estimates a subtle "≈".
class PocketContributionNote extends StatelessWidget {
  const PocketContributionNote({
    super.key,
    required this.member,
    required this.pocketCurrency,
  });

  final PocketDetailMember member;
  final String pocketCurrency;

  static bool appliesTo(PocketDetailMember? member, String pocketCurrency) {
    if (member == null) return false;
    final rowCurrency = (member.expense.currency ?? pocketCurrency)
        .trim()
        .toUpperCase();
    return rowCurrency != pocketCurrency.trim().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final style = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: colorScheme.mutedForeground,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final cents = member.contributionCents;
    if (cents == null) {
      return Text(l10n.pocketNoExchangeRate, style: style);
    }
    final amount = formatPocketAmount(context, cents, pocketCurrency);
    if (!member.isApproximate) return Text(amount, style: style);
    return Text(
      '≈ $amount',
      semanticsLabel: l10n.pocketApproximateAmount(amount),
      style: style,
    );
  }
}

/// One row of a Pocket's list: the existing transaction row plus the Pocket
/// contribution and the "Remove from Pocket" swipe action when available.
class PocketMemberTransactionRow extends StatelessWidget {
  const PocketMemberTransactionRow({
    super.key,
    required this.expense,
    required this.member,
    required this.pocketCurrency,
    required this.isLast,
    this.showCurrencyFlag,
    this.onTap,
    this.onDelete,
    this.onRemove,
  });

  /// The row in its native currency.
  final ExpenseEntry expense;
  final PocketDetailMember? member;
  final String pocketCurrency;
  final bool isLast;
  final bool? showCurrencyFlag;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final isIncome = (expense.type ?? 'expense').toLowerCase() == 'income';
    final note = PocketContributionNote.appliesTo(member, pocketCurrency)
        ? PocketContributionNote(
            member: member!,
            pocketCurrency: pocketCurrency,
          )
        : null;
    final content = Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TransactionListTile(
                transactionId: expense.id,
                category: expense.category ?? 'uncategorized',
                title: getCategoryTranslation(
                  context,
                  expense.category ?? 'uncategorized',
                ),
                description: expense.rawText,
                date: expense.date,
                amount: expense.amount,
                currency: expense.currency ?? pocketCurrency,
                isIncome: isIncome,
                showRecurringChip: shouldShowRecurringChipForExpense(expense),
                showPendingChip:
                    expense.isProviderPending ||
                    (member?.isPendingDecision ?? false),
                showCurrencyFlag: showCurrencyFlag,
                accountLabel: expense.accountName,
                merchantId: expense.merchantId,
                merchantDomain: expense.merchantDomain,
                merchantLogoUrl: expense.merchantLogoUrl,
                merchantStructuredName: expense.merchantStructuredName,
                merchantName: expense.merchant,
                categoryIconKey: expense.categoryIconKey,
                useCustomCategoryStyleOverrides:
                    expense.householdId?.trim().isEmpty ?? true,
                trailingWidget: note,
              ),
            ),
            if (!isLast)
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 56,
                color: colorScheme.outline.withValues(alpha: 0.2),
              ),
          ],
        ),
      ),
    );
    final remove = onRemove;
    final delete = onDelete;
    final actions = <Widget>[
      if (remove != null)
        SlidableAction(
          key: const ValueKey('pocket-remove-action'),
          onPressed: (_) => remove(),
          backgroundColor: colorScheme.muted,
          foregroundColor: colorScheme.foreground,
          icon: Icons.playlist_remove_rounded,
          spacing: 2,
          borderRadius: BorderRadius.zero,
        ),
      if (delete != null)
        SlidableAction(
          onPressed: (_) => delete(),
          backgroundColor: colorScheme.error,
          foregroundColor: colorScheme.onError,
          icon: Icons.delete,
          spacing: 2,
          borderRadius: BorderRadius.zero,
        ),
    ];
    if (actions.isEmpty) return content;
    return Semantics(
      customSemanticsActions: {
        if (remove != null)
          CustomSemanticsAction(label: l10n.pocketRemoveFromPocket): remove,
      },
      child: Slidable(
        key: ValueKey('pocket-member-${expense.id}'),
        endActionPane: ActionPane(
          motion: const ScrollMotion(),
          extentRatio: 0.22 * actions.length,
          children: actions,
        ),
        child: content,
      ),
    );
  }
}

/// Collapsed list of rows the user removed from the Pocket, each with
/// "Add back".
class PocketRemovedSection extends HookWidget {
  const PocketRemovedSection({
    super.key,
    required this.rows,
    required this.pocketCurrency,
    required this.onAddBack,
    this.showCurrencyFlag,
  });

  final List<PocketRemovedRow> rows;
  final String pocketCurrency;
  final ValueChanged<PocketRemovedRow>? onAddBack;
  final bool? showCurrencyFlag;

  @override
  Widget build(BuildContext context) {
    final isExpanded = useState(false);
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : _transitionDuration;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colorScheme.homeCardSurface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colorScheme.homeCardBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: colorScheme.surface.withValues(alpha: 0.0),
              child: InkWell(
                onTap: () => isExpanded.value = !isExpanded.value,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.pocketRemovedCount(rows.length),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                      ),
                      AnimatedRotation(
                        turns: isExpanded.value ? 0.5 : 0,
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: duration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !isExpanded.value
                  ? const SizedBox(width: double.infinity)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final row in rows)
                          _RemovedRowTile(
                            key: ValueKey('pocket-removed-${row.expense.id}'),
                            row: row,
                            pocketCurrency: pocketCurrency,
                            showCurrencyFlag: showCurrencyFlag,
                            onAddBack: onAddBack == null
                                ? null
                                : () => onAddBack!(row),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RemovedRowTile extends StatelessWidget {
  const _RemovedRowTile({
    super.key,
    required this.row,
    required this.pocketCurrency,
    required this.onAddBack,
    this.showCurrencyFlag,
  });

  final PocketRemovedRow row;
  final String pocketCurrency;
  final VoidCallback? onAddBack;
  final bool? showCurrencyFlag;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final expense = row.expense;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 1,
          thickness: 0.5,
          indent: 16,
          color: colorScheme.outline.withValues(alpha: 0.2),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              Expanded(
                child: TransactionListTile(
                  transactionId: expense.id,
                  category: expense.category ?? 'uncategorized',
                  title: getCategoryTranslation(
                    context,
                    expense.category ?? 'uncategorized',
                  ),
                  description: expense.rawText,
                  date: expense.date,
                  amount: expense.amount,
                  currency: expense.currency ?? pocketCurrency,
                  isIncome: false,
                  showPendingChip: row.isPendingDecision,
                  showCurrencyFlag: showCurrencyFlag,
                  merchantId: expense.merchantId,
                  merchantDomain: expense.merchantDomain,
                  merchantLogoUrl: expense.merchantLogoUrl,
                  merchantStructuredName: expense.merchantStructuredName,
                  merchantName: expense.merchant,
                  categoryIconKey: expense.categoryIconKey,
                ),
              ),
              if (onAddBack != null)
                PlainAdaptiveButton(
                  onPressed: onAddBack,
                  child: Text(context.l10n.pocketAddBack),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
