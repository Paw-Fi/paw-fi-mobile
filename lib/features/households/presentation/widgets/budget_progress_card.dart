import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/utils/currency.dart';
import '../../domain/entities/shared_budget.dart';
import '../../../../../core/l10n/l10n.dart';
import '../providers/household_derived_providers.dart';
import '../providers/household_providers.dart';

class BudgetProgressCard extends ConsumerWidget {
  final SharedBudget budget;
  final String householdId;

  const BudgetProgressCard({
    super.key,
    required this.budget,
    required this.householdId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final financialMonthStartDay = ref.watch(financialMonthStartDayProvider);

    // Calculate date range based on budget period
    final now = DateTime.now();
    DateTime startDate;
    DateTime endDate;

    switch (budget.period) {
      case BudgetPeriod.daily:
        startDate = DateTime(now.year, now.month, now.day);
        endDate = DateTime(now.year, now.month, now.day, 23, 59, 59);
        break;
      case BudgetPeriod.weekly:
        final weekDay = now.weekday;
        startDate = calendarDay(now, 1 - weekDay); // Monday
        startDate = DateTime(startDate.year, startDate.month, startDate.day);
        endDate = DateTime(
            startDate.year, startDate.month, startDate.day + 6, 23, 59, 59);
        break;
      case BudgetPeriod.monthly:
        final period = financialCycleForDate(
          now,
          startDay: financialMonthStartDay,
        );
        startDate = period.start;
        endDate = DateTime(
          period.end.year,
          period.end.month,
          period.end.day,
          23,
          59,
          59,
        );
        break;
      case BudgetPeriod.yearly:
        startDate = DateTime(now.year, 1, 1);
        endDate = DateTime(now.year, 12, 31, 23, 59, 59);
        break;
    }

    // Get summary to calculate actual spending
    final summaryAsync = ref.watch(householdDerivedSummaryProvider(
      HouseholdSummaryParams(
        householdId: householdId,
        currency: budget.currency,
        startDate: startDate.toIso8601String(),
        endDate: endDate.toIso8601String(),
      ),
    ));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    budget.name,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: colorScheme.foreground,
                    ),
                  ),
                ),
                Text(
                  _formatPeriod(budget.period, context),
                  style: TextStyle(
                    fontSize: 14,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            summaryAsync.when(
              data: (summary) {
                final spentCents = summary?.totals.totalExpensesCents ?? 0;
                final percentageUsed = budget.amountCents > 0
                    ? (spentCents / budget.amountCents).clamp(0.0, 1.0)
                    : 0.0;

                Color progressColor = colorScheme.primary;
                if (percentageUsed >= budget.alertThreshold) {
                  progressColor = colorScheme.destructive;
                } else if (percentageUsed >= budget.warnThreshold) {
                  progressColor = colorScheme.warning;
                }

                return Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${_formatMoney(spentCents)} / ${_formatMoney(budget.amountCents)}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.foreground,
                          ),
                        ),
                        Text(
                          '${(percentageUsed * 100).toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: progressColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: percentageUsed,
                      backgroundColor: colorScheme.muted,
                      valueColor: AlwaysStoppedAnimation(progressColor),
                    ),
                  ],
                );
              },
              loading: () => const LinearProgressIndicator(),
              error: (_, __) => Text(context.l10n.errorLoadingData,
                  style: TextStyle(color: colorScheme.destructive)),
            ),
          ],
        ),
      ),
    );
  }

  String _formatPeriod(BudgetPeriod period, BuildContext context) {
    switch (period) {
      case BudgetPeriod.daily:
        return context.l10n.daily;
      case BudgetPeriod.weekly:
        return context.l10n.weekly;
      case BudgetPeriod.monthly:
        return context.l10n.monthly;
      case BudgetPeriod.yearly:
        return context.l10n.yearly;
    }
  }

  String _formatMoney(int cents) {
    final amount = cents / 100;
    return '${budget.currency} ${formatAmount(amount)}';
  }
}
