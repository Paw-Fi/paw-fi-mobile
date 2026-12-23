import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/state/date_range_utils.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/utils/transaction_exporter.dart';
import 'package:moneko/features/home/presentation/utils/converted_transaction_summary.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/utils/member_reminder_refusal.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/grouped_transactions_list.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:collection/collection.dart';

class HouseholdMemberDetailsPage extends HookConsumerWidget {
  final HouseholdMember member;
  final List<ExpenseEntry> transactions;
  final List<ExpenseSplitGroup>? splits;
  final String currency;
  final CurrencyRateTable? currencyRates;
  final String? householdId;
  final DateTime? initialStartDate;
  final DateTime? initialEndDate;

  const HouseholdMemberDetailsPage({
    super.key,
    required this.member,
    required this.transactions,
    this.splits,
    required this.currency,
    this.currencyRates,
    this.householdId,
    this.initialStartDate,
    this.initialEndDate,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final financialMonthStartDay = ref.watch(financialMonthStartDayProvider);

    final range = initialStartDate != null && initialEndDate != null
        ? <String, DateTime>{
            'from': DateTime(
              initialStartDate!.year,
              initialStartDate!.month,
              initialStartDate!.day,
            ),
            'to': DateTime(
              initialEndDate!.year,
              initialEndDate!.month,
              initialEndDate!.day,
            ),
          }
        : getDateRangeFromFilter(
            DateRangeFilter.thisMonth,
            null,
            null,
            financialMonthStartDay: financialMonthStartDay,
          );
    final rangeFrom = range['from']!;
    final rangeTo = range['to']!;

    final currentUserId = Supabase.instance.client.auth.currentUser?.id ?? '';
    final liveProjection = householdId == null || currentUserId.isEmpty
        ? null
        : ref
            .watch(
              householdDashboardProjectionProvider(
                DashboardScopeQuery(
                  userId: currentUserId,
                  householdId: householdId,
                  selectedCurrency: currency,
                  selectedCurrencies: ref.watch(
                    homeFilterProvider.select(
                      (state) => state.normalizedSelectedCurrencies,
                    ),
                  ),
                  startDate: rangeFrom,
                  endDate: rangeTo,
                ),
              ),
            )
            .valueOrNull;
    // The card supplies a coherent navigation snapshot. Once the existing
    // scoped projection resolves, keep the open detail screen in sync with
    // occurrence and split mutations instead of retaining that snapshot.
    final effectiveTransactions =
        liveProjection?.expensesWithRecurring ?? transactions;
    final effectiveSplits = liveProjection?.splits ?? splits;
    // Filter transactions for this member within the selected date range.
    final memberTransactions = _getMemberTransactions(
      rangeFrom,
      rangeTo,
      transactions: effectiveTransactions,
      splits: effectiveSplits,
    );
    final rawTransactionsById = <String, ExpenseEntry>{
      for (final transaction in effectiveTransactions)
        transaction.id: transaction,
    };
    final recurringTransactions = ref
            .watch(recurringTransactionsProvider(householdId))
            .data
            .valueOrNull ??
        const <RecurringTransaction>[];
    final recurringTransactionsById = {
      for (final transaction in recurringTransactions)
        transaction.id: transaction,
    };
    final occurrenceResolution = ref.watch(
      recurringOccurrenceProjectionResolutionProvider(
        RecurringOccurrenceProjectionResolutionQuery(
          userId: currentUserId,
          householdId: householdId,
          startDate: rangeFrom,
          endDate: rangeTo,
        ),
      ),
    );
    Future<void> openTransaction(ExpenseEntry expense) async {
      await showTransactionDetailsSheet(
        context,
        expense: rawTransactionsById[expense.id] ?? expense,
        recurringTransactionsById: recurringTransactionsById,
        recurringOccurrence:
            occurrenceResolution.occurrencesByActualTransactionId[expense.id],
        recurringIdForOccurrence:
            occurrenceResolution.recurringIdsByActualTransactionId[expense.id],
      );
    }

    final renderItems = buildGroupedTransactionRenderItems(
      memberTransactions,
      financialMonthStartDay: financialMonthStartDay,
    );
    final renderItemIndexByKey =
        buildGroupedTransactionRenderItemIndexByKey(renderItems);
    final totalSpentCentsForRange = memberTransactions.fold<int>(
      0,
      (sum, entry) =>
          sum + entry.amountCents.abs() * entry.effectiveSpendingMultiplier,
    );
    final transactionCount = memberTransactions.length;
    final daysInRange = rangeTo.difference(rangeFrom).inDays + 1;
    final avgDailySpendCents =
        daysInRange > 0 ? (totalSpentCentsForRange / daysInRange).round() : 0;
    final categoryTransactions = _groupTransactionsByCategory(
      memberTransactions,
    );
    final categorySummaries = _buildCategorySummaries(categoryTransactions);

    return Scaffold(
      backgroundColor: colorScheme.appBackground,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          _buildAppBar(context, ref, colorScheme, memberTransactions),
          SliverToBoxAdapter(
            child: _buildHeader(
              context,
              colorScheme,
              totalSpentCentsForRange,
            ),
          ),
          SliverToBoxAdapter(
            child: _buildInsightsSection(
              context,
              colorScheme,
              transactionCount: transactionCount,
              avgDailySpendCents: avgDailySpendCents,
              totalSpentCents: totalSpentCentsForRange,
              categorySummaries: categorySummaries,
              categoryTransactions: categoryTransactions,
              rawTransactionsById: rawTransactionsById,
              onTransactionTap: openTransaction,
            ),
          ),
          if (memberTransactions.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildEmptyState(context, colorScheme),
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              sliver: SliverToBoxAdapter(
                child: Text(
                  context.l10n.recentTransactions,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.foreground,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
            ),
            SliverGroupedTransactionsList(
              items: renderItems,
              itemIndexByKey: renderItemIndexByKey,
              preferredTimezone: ref.watch(appPreferredTimezoneProvider),
              currency: currency,
              backgroundColor: colorScheme.appBackground,
              showCurrencyFlag: currencyRates != null,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              useHorizontalPadding: false,
              onTransactionTap: (expense) {
                openTransaction(expense);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAppBar(
    BuildContext context,
    WidgetRef ref,
    ColorScheme colorScheme,
    List<ExpenseEntry> exportTransactions,
  ) {
    return SliverAppBar(
      backgroundColor: colorScheme.appBackground,
      surfaceTintColor: colorScheme.surface.withValues(alpha: 0.0),
      floating: true,
      pinned: true,
      elevation: 0,
      centerTitle: true,
      leading: IconButton(
        icon: Icon(Icons.arrow_back_ios_new_rounded,
            color: colorScheme.foreground),
        onPressed: () => Navigator.of(context).pop(),
      ),
      actions: [
        IconButton(
          icon:
              Icon(Icons.file_download_rounded, color: colorScheme.foreground),
          onPressed: () => exportTransactionsAsExcelSheet(
            context,
            exportTransactions,
            client: ref.read(supabaseClientProvider),
            preferredTimezone: ref.read(appPreferredTimezoneProvider),
            fileNamePrefix: 'member_transactions',
          ),
        ),
      ],
      title: Text(
        member.userName ?? member.userEmail ?? context.l10n.unknownMember,
        style: TextStyle(
          color: colorScheme.foreground,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ColorScheme colorScheme,
    int rangeTotalSpentCents,
  ) {
    final formattedTotal = formatLocalizedNumber(
      context,
      rangeTotalSpentCents / 100.0,
    );
    final symbol = resolveCurrencySymbol(currency);

    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        children: [
          // Avatar
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colorScheme.muted.withValues(alpha: 0.5),
              border: Border.all(
                color: colorScheme.border.withValues(alpha: 0.2),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: colorScheme.shadow.withValues(alpha: 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipOval(
              child: FutureBuilder<String?>(
                future: _getUserAvatarUrl(member.userId),
                builder: (context, snapshot) {
                  final avatarUrl = snapshot.data;
                  if (avatarUrl != null) {
                    return CachedNetworkImage(
                      imageUrl: avatarUrl,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => Icon(
                        Icons.person_rounded,
                        size: 40,
                        color:
                            colorScheme.mutedForeground.withValues(alpha: 0.6),
                      ),
                    );
                  }
                  return Icon(
                    Icons.person_rounded,
                    size: 40,
                    color: colorScheme.mutedForeground.withValues(alpha: 0.6),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Spending Amount
          Text(
            '$symbol$formattedTotal',
            style: WidgetTextStyles.roundedNumber(
              Theme.of(context),
              baseStyle: TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.w700,
                color: colorScheme.foreground,
                letterSpacing: -1.0,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.spentThisMonth,
            style: TextStyle(
              fontSize: 14,
              color: colorScheme.mutedForeground,
              fontWeight: FontWeight.w500,
            ),
          ),

          if (householdId != null &&
              member.userId !=
                  Supabase.instance.client.auth.currentUser?.id) ...[
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _showReminderModal(
                  context,
                  colorScheme,
                  member.userId,
                  member.userName ?? member.userEmail ?? 'Member',
                  householdId!,
                ),
                icon: Icon(Icons.touch_app_outlined,
                    size: 20, color: colorScheme.primaryForeground),
                label: Text(
                  context.l10n.nudge,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.primaryForeground,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.primaryForeground,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInsightsSection(
    BuildContext context,
    ColorScheme colorScheme, {
    required int transactionCount,
    required int avgDailySpendCents,
    required int totalSpentCents,
    required List<_CategorySummary> categorySummaries,
    required Map<String, List<ExpenseEntry>> categoryTransactions,
    required Map<String, ExpenseEntry> rawTransactionsById,
    required Future<void> Function(ExpenseEntry) onTransactionTap,
  }) {
    if (transactionCount == 0) {
      return const SizedBox.shrink();
    }

    final topCategory =
        categorySummaries.isNotEmpty ? categorySummaries.first : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final tileWidth = (constraints.maxWidth - 12) / 2;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: tileWidth,
                    child: _buildMetricTile(
                      context,
                      colorScheme,
                      label: context.l10n.transactions,
                      value: transactionCount.toString(),
                      subtitle: context.l10n.thisMonth,
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _buildMetricTile(
                      context,
                      colorScheme,
                      label: context.l10n.avgDailySpendLabel,
                      value: _formatCurrency(context, avgDailySpendCents),
                      subtitle: context.l10n.thisMonth,
                    ),
                  ),
                ],
              );
            },
          ),
          if (topCategory != null) ...[
            const SizedBox(height: 16),
            _buildTopCategoryCard(
              context,
              colorScheme,
              topCategory,
              totalSpentCents,
              categoryTransactions,
              rawTransactionsById,
              onTransactionTap,
            ),
          ],
          if (categorySummaries.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              context.l10n.category,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: colorScheme.foreground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.categoryTotalsForSelectedRange,
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.mutedForeground,
              ),
            ),
            const SizedBox(height: 12),
            _buildCategoryBreakdown(
              context,
              colorScheme,
              categorySummaries,
              totalSpentCents,
              categoryTransactions,
              rawTransactionsById,
              onTransactionTap,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricTile(
    BuildContext context,
    ColorScheme colorScheme, {
    required String label,
    required String value,
    String? subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colorScheme.homeCardBorder,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: colorScheme.homeCardShadow,
            blurRadius: 10,
            offset: const Offset(0, 4),
            spreadRadius: -2,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colorScheme.mutedForeground,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: colorScheme.foreground,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.mutedForeground.withValues(alpha: 0.8),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTopCategoryCard(
    BuildContext context,
    ColorScheme colorScheme,
    _CategorySummary summary,
    int totalSpentCents,
    Map<String, List<ExpenseEntry>> categoryTransactions,
    Map<String, ExpenseEntry> rawTransactionsById,
    Future<void> Function(ExpenseEntry) onTransactionTap,
  ) {
    final categoryLabel = getCategoryTranslation(context, summary.category);
    final categoryColor = getCategoryColor(summary.category, context);
    final percent =
        totalSpentCents > 0 ? summary.amountCents / totalSpentCents : 0.0;

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => _openCategoryDetails(
        context,
        summary.category,
        categoryTransactions[summary.category] ?? const [],
        rawTransactionsById,
        onTransactionTap,
      ),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: colorScheme.cardSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colorScheme.homeCardBorder,
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: colorScheme.homeCardShadow,
              blurRadius: 12,
              offset: const Offset(0, 4),
              spreadRadius: -2,
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: categoryColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(14),
              ),
              child: buildCategoryIcon(summary.category, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.topCategory,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    categoryLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _formatCurrency(context, summary.amountCents),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '${(percent * 100).round()}%',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colorScheme.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryBreakdown(
    BuildContext context,
    ColorScheme colorScheme,
    List<_CategorySummary> summaries,
    int totalSpentCents,
    Map<String, List<ExpenseEntry>> categoryTransactions,
    Map<String, ExpenseEntry> rawTransactionsById,
    Future<void> Function(ExpenseEntry) onTransactionTap,
  ) {
    final items = summaries.take(5).toList();
    return Column(
      children: items.map((summary) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _buildCategoryRow(
            context,
            colorScheme,
            summary,
            totalSpentCents,
            categoryTransactions,
            rawTransactionsById,
            onTransactionTap,
          ),
        );
      }).toList(),
    );
  }

  Widget _buildCategoryRow(
    BuildContext context,
    ColorScheme colorScheme,
    _CategorySummary summary,
    int totalSpentCents,
    Map<String, List<ExpenseEntry>> categoryTransactions,
    Map<String, ExpenseEntry> rawTransactionsById,
    Future<void> Function(ExpenseEntry) onTransactionTap,
  ) {
    final categoryLabel = getCategoryTranslation(context, summary.category);
    final categoryColor = getCategoryColor(summary.category, context);
    final percent =
        totalSpentCents > 0 ? summary.amountCents / totalSpentCents : 0.0;

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _openCategoryDetails(
        context,
        summary.category,
        categoryTransactions[summary.category] ?? const [],
        rawTransactionsById,
        onTransactionTap,
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: colorScheme.homeCardBorder,
            width: 1,
          ),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: categoryColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: buildCategoryIcon(summary.category, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        categoryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.foreground,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${summary.transactionCount} ${context.l10n.transactions}',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatCurrency(context, summary.amountCents),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.foreground,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: percent.clamp(0.0, 1.0),
                backgroundColor: colorScheme.muted,
                valueColor: AlwaysStoppedAnimation<Color>(categoryColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: colorScheme.muted.withValues(alpha: 0.3),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.receipt_long_outlined,
                size: 40,
                color: colorScheme.mutedForeground.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.noTransactionsFound,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: colorScheme.foreground,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.noTransactionsForPeriod,
              style: TextStyle(
                fontSize: 15,
                color: colorScheme.mutedForeground,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // Helper Methods

  String _formatCurrency(BuildContext context, int amountCents) {
    final symbol = resolveCurrencySymbol(currency);
    final formatted = formatLocalizedNumber(context, amountCents.abs() / 100.0);
    return '$symbol$formatted';
  }

  Map<String, List<ExpenseEntry>> _groupTransactionsByCategory(
    List<ExpenseEntry> transactions,
  ) {
    final grouped = <String, List<ExpenseEntry>>{};
    for (final transaction in transactions) {
      final key = normalizeCategory(transaction.category ?? 'uncategorized');
      grouped.putIfAbsent(key, () => []).add(transaction);
    }
    return grouped;
  }

  List<_CategorySummary> _buildCategorySummaries(
    Map<String, List<ExpenseEntry>> grouped,
  ) {
    final summaries = grouped.entries.map((entry) {
      final total = entry.value.fold<int>(
        0,
        (sum, item) =>
            sum + item.amountCents.abs() * item.effectiveSpendingMultiplier,
      );
      return _CategorySummary(
        category: entry.key,
        amountCents: total,
        transactionCount: entry.value.length,
      );
    }).toList();

    summaries.sort((a, b) => b.amountCents.compareTo(a.amountCents));
    return summaries;
  }

  void _openCategoryDetails(
    BuildContext context,
    String category,
    List<ExpenseEntry> transactions,
    Map<String, ExpenseEntry> rawTransactionsById,
    Future<void> Function(ExpenseEntry) onTransactionTap,
  ) {
    if (transactions.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => HouseholdMemberCategoryDetailsPage(
          member: member,
          currency: currency,
          category: category,
          transactions: transactions,
          rawTransactionsById: rawTransactionsById,
          onTransactionTap: onTransactionTap,
        ),
      ),
    );
  }

  List<ExpenseEntry> _getMemberTransactions(
    DateTime rangeFrom,
    DateTime rangeTo, {
    required List<ExpenseEntry> transactions,
    required List<ExpenseSplitGroup>? splits,
  }) {
    // Use similar logic to the spending card to attribute expenses
    final memberTransactions = <ExpenseEntry>[];

    // Convert date range to include full days
    final startDate = DateTime(rangeFrom.year, rangeFrom.month, rangeFrom.day);
    final endDate = DateTime(rangeTo.year, rangeTo.month, rangeTo.day)
        .add(const Duration(days: 1))
        .subtract(const Duration(milliseconds: 1));

    // Lookup map for split groups
    final byGroupId = splits != null
        ? {for (final g in splits) g.id: g}
        : <String, ExpenseSplitGroup>{};

    for (final t in transactions) {
      if (t.date.isBefore(startDate) || t.date.isAfter(endDate)) continue;

      if (t.effectiveSpendingMultiplier == 0) continue;

      final tCurrency = (t.currency ?? '').trim().toUpperCase();
      if (currencyRates == null &&
          tCurrency.isNotEmpty &&
          tCurrency != currency) {
        continue;
      }
      final displayTransaction = currencyRates == null
          ? t
          : t.copyWith(
              amountCents: convertAmountCentsToCurrency(
                t.amountCents,
                fromCurrency: tCurrency.isEmpty ? currency : tCurrency,
                targetCurrency: currency,
                rates: currencyRates!,
              ),
              currency: currency,
            );

      final splitGroupId = t.splitGroupId;

      // CASE 1: No split - attribute full amount to creator
      if (splitGroupId == null) {
        if (t.userId == member.userId) {
          memberTransactions.add(displayTransaction);
        }
        continue;
      }

      // CASE 2: Has split - check if member has a share > 0
      final group = byGroupId[splitGroupId];
      if (group == null || group.splitLines == null) {
        if (t.userId == member.userId) {
          memberTransactions.add(displayTransaction);
        }
        continue;
      }

      // Check if member is part of this split and has amount > 0
      final memberLine =
          group.splitLines!.firstWhereOrNull((l) => l.userId == member.userId);
      if (memberLine != null && (memberLine.amountCents ?? 0).abs() > 0) {
        // We add the original transaction but maybe we should show the split amount?
        // For the list view, showing the original transaction is cleaner,
        // but showing the split amount would be more accurate.
        // Let's create a copy with the adjusted amount for display purposes.
        final sourceCurrency = group.currency.trim().toUpperCase();
        final memberAmountCents = (memberLine.amountCents ?? 0).abs();
        memberTransactions.add(displayTransaction.copyWith(
          amountCents: currencyRates == null
              ? memberAmountCents
              : convertAmountCentsToCurrency(
                  memberAmountCents,
                  fromCurrency:
                      sourceCurrency.isEmpty ? currency : sourceCurrency,
                  targetCurrency: currency,
                  rates: currencyRates!,
                ),
          currency:
              currencyRates == null ? displayTransaction.currency : currency,
        ));
      }
    }

    // Sort by date descending
    memberTransactions.sort((a, b) => b.date.compareTo(a.date));
    return memberTransactions;
  }

  Future<String?> _getUserAvatarUrl(String userId) async {
    try {
      final supabase = Supabase.instance.client;
      final response = await supabase
          .from('users')
          .select('avatar_url')
          .eq('id', userId)
          .maybeSingle();

      return response?['avatar_url'] as String?;
    } catch (e) {
      return null;
    }
  }

  // Nudge Functionality
  // Future<bool> _canSendReminder(String householdId, String targetUserId) async {
  //   try {
  //     final supabase = Supabase.instance.client;
  //     final currentUserId = supabase.auth.currentUser?.id;

  //     if (currentUserId == null) return false;

  //     // Check for existing reminder in last 24 hours
  //     final twentyFourHoursAgo =
  //         DateTime.now().subtract(const Duration(hours: 24));

  //     final response = await supabase
  //         .from('notification_events')
  //         .select('created_at')
  //         .eq('household_id', householdId)
  //         .eq('user_id', targetUserId)
  //         .eq('event_type', 'member_reminded')
  //         .gte('created_at', twentyFourHoursAgo.toIso8601String())
  //         .order('created_at', ascending: false)
  //         .limit(1)
  //         .maybeSingle();

  //     return response == null; // Can send if no recent reminder found
  //   } catch (e) {
  //     return true; // Allow on error
  //   }
  // }

  void _showReminderModal(
    BuildContext context,
    ColorScheme colorScheme,
    String targetUserId,
    String targetUserName,
    String householdId,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: colorScheme.surface.withValues(alpha: 0.0),
      builder: (modalContext) {
        return _ReminderModalContent(
          colorScheme: colorScheme,
          targetUserId: targetUserId,
          targetUserName: targetUserName,
          householdId: householdId,
          parentContext: context,
        );
      },
    );
  }
}

class _CategorySummary {
  final String category;
  final int amountCents;
  final int transactionCount;

  const _CategorySummary({
    required this.category,
    required this.amountCents,
    required this.transactionCount,
  });
}

class HouseholdMemberCategoryDetailsPage extends StatelessWidget {
  final HouseholdMember member;
  final String currency;
  final String category;
  final List<ExpenseEntry> transactions;
  final Map<String, ExpenseEntry> rawTransactionsById;
  final Future<void> Function(ExpenseEntry) onTransactionTap;

  const HouseholdMemberCategoryDetailsPage({
    super.key,
    required this.member,
    required this.currency,
    required this.category,
    required this.transactions,
    required this.rawTransactionsById,
    required this.onTransactionTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final categoryLabel = getCategoryTranslation(context, category);
    final sortedTransactions = List<ExpenseEntry>.from(transactions)
      ..sort((a, b) => b.date.compareTo(a.date));
    final totalSpentCents = sortedTransactions.fold<int>(
      0,
      (sum, item) =>
          sum + item.amountCents.abs() * item.effectiveSpendingMultiplier,
    );
    final symbol = resolveCurrencySymbol(currency);
    final formattedTotal =
        formatLocalizedNumber(context, totalSpentCents / 100.0);

    return Scaffold(
      backgroundColor: colorScheme.appBackground,
      appBar: AppBar(
        backgroundColor: colorScheme.appBackground,
        elevation: 0,
        centerTitle: true,
        title: Text(
          categoryLabel,
          style: TextStyle(
            color: colorScheme.foreground,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        iconTheme: IconThemeData(color: colorScheme.foreground),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        itemCount:
            sortedTransactions.isEmpty ? 5 : 4 + sortedTransactions.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: colorScheme.cardSurface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: colorScheme.homeCardBorder,
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: colorScheme.homeCardShadow,
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                    spreadRadius: -2,
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: getCategoryColor(category, context)
                          .withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: buildCategoryIcon(category, size: 24),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.totalSpent,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '$symbol$formattedTotal',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.foreground,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${sortedTransactions.length} ${context.l10n.transactions}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          if (index == 1) {
            return const SizedBox(height: 16);
          }
          if (index == 2) {
            return Text(
              context.l10n.recentTransactions,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: colorScheme.foreground,
              ),
            );
          }
          if (index == 3) {
            return const SizedBox(height: 8);
          }
          if (sortedTransactions.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                context.l10n.noTransactionsYet,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.mutedForeground,
                ),
              ),
            );
          }

          final expense = sortedTransactions[index - 4];
          final rawExpense = rawTransactionsById[expense.id] ?? expense;
          return TransactionListTile(
            key: ValueKey('member-category-transaction:${expense.id}'),
            category: expense.category ?? category,
            title: categoryLabel,
            description: expense.rawText,
            date: expense.date,
            amount: expense.amountCents / 100.0,
            currency: expense.currency ?? currency,
            isIncome: false,
            merchantId: rawExpense.merchantId,
            merchantDomain: rawExpense.merchantDomain,
            merchantLogoUrl: rawExpense.merchantLogoUrl,
            merchantStructuredName: rawExpense.merchantStructuredName,
            merchantName: rawExpense.merchant,
            categoryIconKey: rawExpense.categoryIconKey,
            showRecurringChip: shouldShowRecurringChipForExpense(rawExpense),
            showPendingChip: rawExpense.isProviderPending,
            useCustomCategoryStyleOverrides:
                rawExpense.householdId?.trim().isEmpty ?? true,
            onTap: () => onTransactionTap(rawExpense),
          );
        },
      ),
    );
  }
}

class _ReminderModalContent extends StatefulWidget {
  final ColorScheme colorScheme;
  final String targetUserId;
  final String targetUserName;
  final String householdId;
  final BuildContext parentContext;

  const _ReminderModalContent({
    required this.colorScheme,
    required this.targetUserId,
    required this.targetUserName,
    required this.householdId,
    required this.parentContext,
  });

  @override
  State<_ReminderModalContent> createState() => _ReminderModalContentState();
}

class _ReminderModalContentState extends State<_ReminderModalContent> {
  final TextEditingController messageController = TextEditingController();
  bool isLoading = false;

  @override
  void dispose() {
    messageController.dispose();
    super.dispose();
  }

  Future<void> _sendReminder() async {
    if (isLoading) return;

    setState(() {
      isLoading = true;
    });

    final supabase = Supabase.instance.client;

    try {
      // Check cooldown (re-implemented check here to be safe)
      // Note: In a real app this should be in a service/repository
      final twentyFourHoursAgo =
          DateTime.now().subtract(const Duration(hours: 24));
      final checkResponse = await supabase
          .from('notification_events')
          .select('created_at')
          .eq('household_id', widget.householdId)
          .eq('user_id', widget.targetUserId)
          .eq('event_type', 'member_reminded')
          .gte('created_at', twentyFourHoursAgo.toIso8601String())
          .limit(1)
          .maybeSingle();

      if (checkResponse != null) {
        if (mounted) Navigator.of(context).pop();
        if (widget.parentContext.mounted) {
          AppToast.warning(
              widget.parentContext,
              widget.parentContext.l10n
                  .pleaseWait24HoursBeforeSendingAnotherReminder(
                      widget.targetUserName));
        }
        return;
      }

      // Send reminder
      final response = await supabase.functions.invoke(
        'households-remind-member',
        body: {
          'household_id': widget.householdId,
          'target_user_id': widget.targetUserId,
          'message': messageController.text.trim(),
        },
      );

      if (mounted) Navigator.of(context).pop();

      if (response.status == 200) {
        if (widget.parentContext.mounted) {
          AppToast.success(
              widget.parentContext,
              widget.parentContext.l10n
                  .reminderSentToName(widget.targetUserName));
        }
      } else {
        throw Exception('Failed to send reminder');
      }
    } catch (e) {
      if (mounted) Navigator.of(context).pop();
      if (widget.parentContext.mounted) {
        final l10n = widget.parentContext.l10n;
        // The server's 24-hour cooldown is not a failure: say when the next
        // reminder can be sent instead of asking to try again.
        final cooldown = memberReminderCooldownMessage(l10n, e,
            name: widget.targetUserName);
        if (cooldown != null) {
          AppToast.warning(widget.parentContext, cooldown);
        } else {
          AppToast.error(
              widget.parentContext, l10n.failedToSendReminderTryAgain);
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: widget.colorScheme.sheetBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: widget.colorScheme.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.notifications_active,
                      color: widget.colorScheme.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.parentContext.l10n
                              .remindUser(widget.targetUserName),
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: widget.colorScheme.foreground,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget
                              .parentContext.l10n.sendFriendlySpendingReminder,
                          style: TextStyle(
                            fontSize: 14,
                            color: widget.colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),
              Text(widget.parentContext.l10n.addMessageOptional,
                  style: TextStyle(
                      fontSize: 14, color: widget.colorScheme.mutedForeground)),
              const SizedBox(height: 6),

              // Message input
              TextField(
                controller: messageController,
                enabled: !isLoading,
                maxLines: 3,
                maxLength: 100,
                decoration: InputDecoration(
                  hintText: widget.parentContext.l10n.messageHintExample,
                  hintStyle: TextStyle(
                    color: widget.colorScheme.mutedForeground
                        .withValues(alpha: 0.5),
                  ),
                  filled: true,
                  fillColor: widget.colorScheme.muted.withValues(alpha: 0.3),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.all(16),
                ),
                style: TextStyle(
                  fontSize: 14,
                  color: widget.colorScheme.foreground,
                ),
              ),

              const SizedBox(height: 24),

              // Action buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          isLoading ? null : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        side: BorderSide(color: widget.colorScheme.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        widget.parentContext.l10n.cancel,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: widget.colorScheme.foreground,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: isLoading ? null : _sendReminder,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: widget.colorScheme.primary,
                        disabledBackgroundColor: widget.colorScheme.muted,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: isLoading
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Colors.white,
                                ),
                              ),
                            )
                          : Text(
                              widget.parentContext.l10n.sendReminder,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: widget.colorScheme.primaryForeground,
                              ),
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
}
