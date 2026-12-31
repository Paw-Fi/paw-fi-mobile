import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/currency_flags.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/features/home/presentation/utils/transactions_amounts.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';
import 'package:moneko/features/utils/number_format_utils.dart';

class TransactionListTile extends StatelessWidget {
  final bool useLocalizedAmount;
  final String category;
  final String? categoryIconKey;
  final String title;
  final String? description;
  final String? subtitle;
  final Widget? subtitleWidget;
  final DateTime? date;
  final double amount;
  final String currency;
  final bool isIncome;
  final VoidCallback? onTap;
  final Widget? trailingWidget;
  final bool dense;
  final bool showYouLabel;
  final bool showRecurringChip;
  final bool showPendingChip;
  final bool? showCurrencyFlag;
  final String? accountLabel;
  final String? merchantId;
  final String? merchantDomain;
  final String? merchantLogoUrl;
  final String? merchantStructuredName;
  final String? merchantName;
  final bool useCustomCategoryStyleOverrides;
  final String? transactionId;

  const TransactionListTile({
    super.key,
    required this.category,
    this.categoryIconKey,
    required this.title,
    this.description,
    this.subtitle,
    this.subtitleWidget,
    this.date,
    required this.amount,
    required this.currency,
    required this.isIncome,
    this.onTap,
    this.trailingWidget,
    this.dense = true,
    this.showYouLabel = false,
    this.showRecurringChip = false,
    this.showPendingChip = false,
    this.showCurrencyFlag,
    this.accountLabel,
    this.merchantId,
    this.merchantDomain,
    this.merchantLogoUrl,
    this.merchantStructuredName,
    this.merchantName,
    this.useCustomCategoryStyleOverrides = true,
    this.useLocalizedAmount = false,
    this.transactionId,
  });

  String? _formatDate(
    BuildContext context,
    DateTime date,
    String? preferredTimezone,
  ) {
    final localeName = intlSafeLocaleName(Localizations.localeOf(context));
    final now = effectiveNow(preferredTimezone: preferredTimezone);
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = calendarDay(today, -1);
    final localDate = date.toLocal();
    final dateOnly = DateTime(localDate.year, localDate.month, localDate.day);

    if (dateOnly == today) {
      return '${context.l10n.today}, ${DateFormat.jm(localeName).format(localDate)}';
    }
    if (dateOnly == yesterday) {
      return '${context.l10n.yesterday}, ${DateFormat.jm(localeName).format(localDate)}';
    }
    if (localDate.year == now.year) {
      return DateFormat.MMMd(localeName).format(localDate);
    }
    return DateFormat.yMMMd(localeName).format(localDate);
  }

  @override
  Widget build(BuildContext context) {
    final explicitCurrencyFlag = showCurrencyFlag;
    final id = transactionId;
    final showsDate = date != null && subtitleWidget == null;
    if (explicitCurrencyFlag != null && id == null && !showsDate) {
      return _buildContent(context, explicitCurrencyFlag, null, null);
    }

    return Consumer(
      builder: (context, ref, _) {
        final shouldShowCurrencyFlag =
            explicitCurrencyFlag ??
            ref.watch<bool>(
              homeFilterProvider.select(
                (state) =>
                    (state.normalizedSelectedCurrencies?.length ?? 0) > 1,
              ),
            );
        final syncState = id == null
            ? null
            : ref.watch(
                transactionSyncStatesProvider.select(
                  (states) => states.valueOrNull?[id],
                ),
              );
        // The profile's zone decides which day is today.
        final preferredTimezone = showsDate
            ? ref.watch(appPreferredTimezoneProvider)
            : null;
        return _buildContent(
          context,
          shouldShowCurrencyFlag,
          syncState,
          preferredTimezone,
        );
      },
    );
  }

  Widget _buildContent(
    BuildContext context,
    bool shouldShowCurrencyFlag,
    TransactionSyncState? syncState,
    String? preferredTimezone,
  ) {
    if (!useCustomCategoryStyleOverrides) {
      return _buildStyledContent(
        context,
        shouldShowCurrencyFlag,
        syncState,
        preferredTimezone,
      );
    }
    return ValueListenableBuilder<Map<String, CustomCategoryStyle>>(
      valueListenable: customCategoryStyleOverridesNotifier,
      builder: (context, _, __) => _buildStyledContent(
        context,
        shouldShowCurrencyFlag,
        syncState,
        preferredTimezone,
      ),
    );
  }

  Widget _buildStyledContent(
    BuildContext context,
    bool shouldShowCurrencyFlag,
    TransactionSyncState? syncState,
    String? preferredTimezone,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final sign = isIncome ? '+' : '-';
    final normalizedAmount = double.parse(formatAmount(amount.abs()));
    final localizedNumber = formatLocalizedNumber(context, normalizedAmount);
    final currencySymbol = resolveCurrencySymbol(currency);
    final nativeAmount = isIncome ? amount.abs() : -amount.abs();
    final formattedAmount = useLocalizedAmount
        ? '${isIncome && nativeAmount != 0 ? '+' : ''}${formatTransactionsAmount(context, nativeAmount, currency)}'
        : '$sign$currencySymbol$localizedNumber';
    final trimmedDescription = transferText(
      context.l10n,
      category,
      description?.trim() ?? '',
    );
    final trimmedTitle = transferText(context.l10n, category, title.trim());
    final displayTitle = trimmedDescription.isNotEmpty
        ? trimmedDescription
        : (trimmedTitle.isNotEmpty ? trimmedTitle : category);

    // Build badge chips
    final chips = <Widget>[];
    if (showYouLabel) {
      chips.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            context.l10n.you,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: colorScheme.primary,
              letterSpacing: 0.2,
            ),
          ),
        ),
      );
    }
    if (showRecurringChip) {
      chips.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: colorScheme.tertiary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.repeat, size: 10, color: colorScheme.tertiary),
            ],
          ),
        ),
      );
    }
    if (showPendingChip || syncState == TransactionSyncState.notSynced) {
      final notSynced = syncState == TransactionSyncState.notSynced;
      final label = notSynced
          ? context.l10n.transactionNotSynced
          : context.l10n.pending;
      final foreground = notSynced
          ? colorScheme.destructive
          : colorScheme.warning;
      chips.add(
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: Semantics(
            key: ValueKey(syncState),
            label: label,
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: notSynced
                    ? colorScheme.errorSurface
                    : colorScheme.warningSurface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (syncState != null) ...[
                    Icon(
                      notSynced
                          ? Icons.sync_problem_rounded
                          : Icons.sync_rounded,
                      size: 10,
                      color: foreground,
                    ),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (shouldShowCurrencyFlag) {
      chips.add(TransactionCurrencyFlagBadge(currencyCode: currency));
    }

    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    Widget? subtitleNode;
    if (subtitleWidget != null) {
      subtitleNode = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: subtitleWidget!),
          if (chips.isNotEmpty) ...[
            const SizedBox(width: 6),
            ...chips.expand((chip) => [chip, const SizedBox(width: 4)]).toList()
              ..removeLast(),
          ],
        ],
      );
    } else if (date != null) {
      final base = _formatDate(context, date!, preferredTimezone);
      if (base != null && base.isNotEmpty) {
        if (chips.isNotEmpty) {
          subtitleNode = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  base,
                  maxLines: isLargeText ? 3 : 1,
                  overflow: isLargeText
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ...chips
                  .expand((chip) => [chip, const SizedBox(width: 4)])
                  .toList()
                ..removeLast(),
            ],
          );
        } else {
          subtitleNode = Text(
            base,
            maxLines: isLargeText ? 3 : 1,
            overflow: isLargeText
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: colorScheme.mutedForeground),
          );
        }
      }
    } else if (subtitle != null) {
      subtitleNode = Text(
        subtitle!,
        maxLines: isLargeText ? 3 : 1,
        overflow: isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: colorScheme.mutedForeground),
      );
    }

    final leading = TransactionCategoryAvatar(
      category: category,
      merchantId: merchantId,
      merchantDomain: merchantDomain,
      merchantLogoUrl: merchantLogoUrl,
      merchantStructuredName: merchantStructuredName,
      merchantName: merchantName,
      useCustomCategoryStyleOverrides: useCustomCategoryStyleOverrides,
      categoryIconKey: categoryIconKey,
    );
    final amountNode = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          formattedAmount,
          semanticsLabel: useLocalizedAmount
              ? formatTransactionsAmount(
                  context,
                  nativeAmount,
                  currency,
                  useCurrencyCode: true,
                )
              : null,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: isIncome ? colorScheme.success : colorScheme.foreground,
          ),
        ),
        if (trailingWidget != null) ...[
          const SizedBox(height: 2),
          trailingWidget!,
        ],
      ],
    );
    final defaultTile = ListTile(
      onTap: onTap,
      dense: dense,
      minVerticalPadding: 6,
      contentPadding: EdgeInsets.zero,
      leading: leading,
      title: Text(
        displayTitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: colorScheme.foreground,
        ),
      ),
      subtitle: subtitleNode,
      trailing: amountNode,
    );
    final largeTile = InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayTitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.foreground,
                    ),
                  ),
                  if (subtitleNode != null) ...[
                    const SizedBox(height: 2),
                    subtitleNode,
                  ],
                  if (useLocalizedAmount) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: amountNode,
                    ),
                  ],
                ],
              ),
            ),
            if (!useLocalizedAmount) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: amountNode,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final Widget tile;
    if (useLocalizedAmount) {
      final amountWidth = TextPainter.computeMaxIntrinsicWidth(
        text: TextSpan(
          text: formattedAmount,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      );
      tile = LayoutBuilder(
        builder: (context, constraints) =>
            isLargeText || amountWidth > constraints.maxWidth * .35
            ? largeTile
            : defaultTile,
      );
    } else {
      tile = MonekoTextScale(
        mode: MonekoTextScaling.constrained,
        child: isLargeText ? largeTile : defaultTile,
      );
    }
    return Material(type: MaterialType.transparency, child: tile);
  }
}

class TransactionCurrencyFlagBadge extends StatelessWidget {
  const TransactionCurrencyFlagBadge({super.key, required this.currencyCode});

  final String currencyCode;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final normalizedCurrency = currencyCode.trim().toUpperCase();
    final flagPath = getCurrencyFlagPath(normalizedCurrency);
    final fallbackLabel = normalizedCurrency.isNotEmpty
        ? normalizedCurrency.substring(0, 1)
        : '?';

    return SizedBox(
      width: 15,
      height: 15,
      child: ClipOval(
        child: flagPath != null
            ? Image.asset(flagPath, fit: BoxFit.cover)
            : Center(
                child: Text(
                  fallbackLabel,
                  style: TextStyle(
                    color: colorScheme.foreground,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
      ),
    );
  }
}

Widget buildExpenseTransactionTile({
  required BuildContext context,
  ExpenseEntry? expense,
  String? category,
  String? rawText,
  required DateTime date,
  required double amount,
  required String currency,
  required bool isIncome,
  VoidCallback? onTap,
  Widget? trailingWidget,
  bool dense = true,
  bool showYouLabel = false,
  bool? showRecurringChip,
  bool? showPendingChip,
}) {
  final effectiveCategory = category ?? 'other';
  final title = getCategoryTranslation(context, effectiveCategory);

  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16.0),
    child: TransactionListTile(
      transactionId: expense?.id,
      onTap: onTap,
      category: effectiveCategory,
      categoryIconKey: expense?.categoryIconKey,
      title: title,
      description: rawText,
      date: date,
      amount: amount,
      currency: currency,
      isIncome: isIncome,
      trailingWidget: trailingWidget,
      dense: dense,
      showYouLabel: showYouLabel,
      showRecurringChip:
          showRecurringChip ??
          (expense != null && shouldShowRecurringChipForExpense(expense)),
      showPendingChip: showPendingChip ?? expense?.isProviderPending ?? false,
      merchantId: expense?.merchantId,
      merchantDomain: expense?.merchantDomain,
      merchantLogoUrl: expense?.merchantLogoUrl,
      merchantStructuredName: expense?.merchantStructuredName,
      merchantName: expense?.merchant,
      // A shared transaction's category is shared data. Do not let a viewer's
      // private category-style preference make that same record look different
      // to another household member.
      useCustomCategoryStyleOverrides:
          expense?.householdId?.trim().isEmpty ?? true,
    ),
  );
}
