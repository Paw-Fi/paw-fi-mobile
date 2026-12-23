import 'dart:math';

import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

final RegExp _projectedRecurringExpenseIdPattern = RegExp(
  r'^recurring_(.+)_([0-9]{8})$',
);

String _dateKey(DateTime d) {
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y$m$day';
}

String buildProjectedRecurringExpenseId(
  String recurringTransactionId,
  DateTime occurrenceDate,
) {
  return 'recurring_${recurringTransactionId}_${_dateKey(occurrenceDate)}';
}

String? extractRecurringTransactionIdFromProjectedExpenseId(String expenseId) {
  final match = _projectedRecurringExpenseIdPattern.firstMatch(expenseId);
  return match?.group(1);
}

bool shouldShowRecurringChipForExpense(ExpenseEntry expense) =>
    expense.isRecurring ||
    expense.providerRecurring ||
    expense.parentRecurringId != null ||
    expense.scheduledOccurrenceDate != null ||
    extractRecurringTransactionIdFromProjectedExpenseId(expense.id) != null;

/// Period aggregates classify a materialized recurring occurrence by the
/// scheduled date it replaces. Its paid date remains [ExpenseEntry.date] for
/// row display and editing.
DateTime recurringOccurrenceReportingDate(ExpenseEntry expense) {
  final recurringId = expense.parentRecurringId?.trim();
  if (recurringId != null && recurringId.isNotEmpty) {
    return expense.scheduledOccurrenceDate ?? expense.date;
  }
  return expense.date;
}

int _clampDayOfMonth({
  required int year,
  required int month,
  required int day,
}) {
  final lastDay = DateTime(year, month + 1, 0).day;
  return day <= lastDay ? day : lastDay;
}

DateTime _buildDatePreservingTime({
  required DateTime anchor,
  required int year,
  required int month,
  required int day,
}) {
  return DateTime(
    year,
    month,
    day,
    anchor.hour,
    anchor.minute,
    anchor.second,
    anchor.millisecond,
    anchor.microsecond,
  );
}

DateTime _addMonthsFromAnchor(DateTime anchor, int monthsToAdd) {
  final newMonth = anchor.month + monthsToAdd;
  final newYear = anchor.year + (newMonth - 1) ~/ 12;
  final adjustedMonth = ((newMonth - 1) % 12) + 1;
  final newDay = _clampDayOfMonth(
    year: newYear,
    month: adjustedMonth,
    day: anchor.day,
  );
  return _buildDatePreservingTime(
    anchor: anchor,
    year: newYear,
    month: adjustedMonth,
    day: newDay,
  );
}

DateTime _addYearsFromAnchor(DateTime anchor, int yearsToAdd) {
  final newYear = anchor.year + yearsToAdd;
  final newDay = _clampDayOfMonth(
    year: newYear,
    month: anchor.month,
    day: anchor.day,
  );
  return _buildDatePreservingTime(
    anchor: anchor,
    year: newYear,
    month: anchor.month,
    day: newDay,
  );
}

DateTime _minDate(DateTime a, DateTime? b) {
  if (b == null) return a;
  return a.isBefore(b) ? a : b;
}

DateTime _firstOnOrAfterDayStep({
  required DateTime anchor,
  required DateTime rangeStart,
  required int stepDays,
}) {
  if (stepDays <= 0) return anchor;

  if (!rangeStart.isAfter(anchor)) return anchor;

  final anchorDate = _dateOnly(anchor);
  final startDate = _dateOnly(rangeStart);
  final diffDays = calendarDaysBetween(anchorDate, startDate);
  final offsetDays = diffDays % stepDays;
  final k = offsetDays == 0 ? diffDays : diffDays + (stepDays - offsetDays);
  return addCalendarDays(anchor, k);
}

/// Expands recurring transactions into synthetic [ExpenseEntry] occurrences
/// within [rangeStart, rangeEnd], inclusive.
///
/// Important: The returned entries have `isRecurring=false` so that callers can
/// safely filter out template rows (`ExpenseEntry.isRecurring==true`) while
/// still counting projected recurring occurrences.
List<ExpenseEntry> projectRecurringTransactionsAsExpenseEntries({
  required List<RecurringTransaction> recurringTransactions,
  required DateTime rangeStart,
  required DateTime rangeEnd,
  String? selectedCurrency,
  List<String>? selectedCurrencies,
  bool includeUnconfirmedOccurrences = false,
}) {
  if (!includeUnconfirmedOccurrences) return const <ExpenseEntry>[];
  if (rangeEnd.isBefore(rangeStart)) return const <ExpenseEntry>[];

  final currencyFilters =
      _normalizeCurrencySet(selectedCurrencies) ??
      _normalizeCurrencySet(
        selectedCurrency == null ? null : <String>[selectedCurrency],
      );
  final startDay = _dateOnly(rangeStart);
  final endDay = _dateOnly(rangeEnd);

  final result = <ExpenseEntry>[];
  final now = DateTime.now();

  void projectSegment(
    RecurringTransaction r,
    RecurrenceRule? rule,
    DateTime startDay,
    DateTime endDay, {
    RecurringEffectiveTerms? terms,
  }) {
    final currency = terms?.currency ?? r.currency;
    if (currencyFilters != null && currencyFilters.isNotEmpty) {
      if (!currencyFilters.contains(currency.trim().toUpperCase())) return;
    }

    if (rule?.projectionEnabled == false || rule?.isReminder == true) return;
    final anchor = (rule?.anchorDate ?? r.date).toLocal();
    final endLocal = rule?.endDate?.toLocal();
    if (endLocal != null && endLocal.isBefore(startDay)) return;

    final effectiveEnd = _dateOnly(_minDate(endDay, endLocal));
    if (_dateOnly(anchor).isAfter(effectiveEnd)) return;

    Iterable<DateTime> occurrences() sync* {
      if (rule == null) {
        final d = _dateOnly(r.date.toLocal());
        if (!d.isBefore(startDay) && !d.isAfter(effectiveEnd)) {
          yield d;
        }
        return;
      }

      final freq = rule.frequency.toLowerCase();
      final interval = rule.interval ?? 1;

      switch (freq) {
        case 'daily':
          final stepDays = max(1, interval);
          var current = _firstOnOrAfterDayStep(
            anchor: anchor,
            rangeStart: startDay,
            stepDays: stepDays,
          );
          while (!_dateOnly(current).isAfter(effectiveEnd)) {
            yield _dateOnly(current);
            current = addCalendarDays(current, stepDays);
          }
          return;

        case 'weekly':
          final stepDays = max(1, interval) * 7;
          var current = _firstOnOrAfterDayStep(
            anchor: anchor,
            rangeStart: startDay,
            stepDays: stepDays,
          );
          while (!_dateOnly(current).isAfter(effectiveEnd)) {
            yield _dateOnly(current);
            current = addCalendarDays(current, stepDays);
          }
          return;

        case 'biweekly':
          const stepDays = 14;
          var current = _firstOnOrAfterDayStep(
            anchor: anchor,
            rangeStart: startDay,
            stepDays: stepDays,
          );
          while (!_dateOnly(current).isAfter(effectiveEnd)) {
            yield _dateOnly(current);
            current = addCalendarDays(current, stepDays);
          }
          return;

        case 'monthly':
          final stepMonths = max(1, interval);
          final monthsBetween =
              (startDay.year - anchor.year) * 12 +
              (startDay.month - anchor.month);
          var n = monthsBetween <= 0 ? 0 : (monthsBetween ~/ stepMonths);
          var current = _addMonthsFromAnchor(anchor, n * stepMonths);
          while (_dateOnly(current).isBefore(startDay)) {
            n += 1;
            current = _addMonthsFromAnchor(anchor, n * stepMonths);
          }
          while (!_dateOnly(current).isAfter(effectiveEnd)) {
            yield _dateOnly(current);
            n += 1;
            current = _addMonthsFromAnchor(anchor, n * stepMonths);
          }
          return;

        case 'yearly':
          final stepYears = max(1, interval);
          final yearsBetween = startDay.year - anchor.year;
          var n = yearsBetween <= 0 ? 0 : (yearsBetween ~/ stepYears);
          var current = _addYearsFromAnchor(anchor, n * stepYears);
          while (_dateOnly(current).isBefore(startDay)) {
            n += 1;
            current = _addYearsFromAnchor(anchor, n * stepYears);
          }
          while (!_dateOnly(current).isAfter(effectiveEnd)) {
            yield _dateOnly(current);
            n += 1;
            current = _addYearsFromAnchor(anchor, n * stepYears);
          }
          return;

        default:
          final d = _dateOnly(anchor);
          if (!d.isBefore(startDay) && !d.isAfter(effectiveEnd)) {
            yield d;
          }
          return;
      }
    }

    final amountCents = terms?.amountCents ?? (r.amount * 100).round();
    if (amountCents == 0) return;

    // Build excluded date keys set for fast lookup
    final excludedKeys = {
      ...?rule?.excludedDates.map(_dateKey),
      ...?r.recurrenceRule?.excludedDates.map(_dateKey),
    };

    for (final day in occurrences()) {
      // Skip excluded dates
      if (excludedKeys.contains(_dateKey(day))) continue;
      final ownerUserId = (r.userId != null && r.userId!.isNotEmpty)
          ? r.userId
          : r.payerUserId;

      result.add(
        ExpenseEntry(
          id: buildProjectedRecurringExpenseId(r.id, day),
          householdId: r.householdId,
          userId: ownerUserId,
          date: day,
          amountCents: amountCents,
          currency: currency,
          category: terms == null ? r.category : terms.category,
          createdAt: now,
          rawText: terms == null ? r.description : terms.description,
          type: r.type,
          splitGroupId: r.splitGroupId,
          walletId: terms == null ? r.accountId : terms.accountId,
          analyticsClass: terms == null
              ? r.analyticsClass
              : terms.analyticsClass,
          analyticsIsFinal: terms == null
              ? r.analyticsIsFinal
              : terms.analyticsIsFinal != false,
          analyticsSpendingMultiplier: terms == null
              ? r.analyticsSpendingMultiplier
              : terms.analyticsSpendingMultiplier,
          analyticsCountsTowardIncome: terms == null
              ? r.analyticsCountsTowardIncome
              : terms.analyticsCountsTowardIncome,
          parentRecurringId: r.id,
          scheduledOccurrenceDate: day,
          isRecurring: false,
        ),
      );
    }
  }

  final today = _dateOnly(now);
  for (final series in recurringTransactions) {
    final currentRule = series.recurrenceRule;
    var segmentStart = startDay;
    // Historical terms not loaded yet (cached or optimistic row): forecast
    // only slots that cannot predate a conversion boundary.
    if (currentRule?.hasDatedTerms == true &&
        currentRule!.effectiveTerms.isEmpty &&
        !today.isBefore(segmentStart)) {
      segmentStart = DateTime(today.year, today.month, today.day + 1);
    }
    for (final terms
        in currentRule?.effectiveTerms ?? const <RecurringEffectiveTerms>[]) {
      final segmentEnd = _minDate(
        _minDate(endDay, currentRule?.endDate),
        terms.throughDate,
      );
      if (!segmentEnd.isBefore(segmentStart)) {
        projectSegment(
          series,
          terms.rule,
          segmentStart,
          segmentEnd,
          terms: terms,
        );
      }
      if (!terms.throughDate.isBefore(segmentStart)) {
        final through = terms.throughDate;
        segmentStart = DateTime(through.year, through.month, through.day + 1);
      }
    }
    if (!endDay.isBefore(segmentStart)) {
      projectSegment(series, currentRule, segmentStart, endDay);
    }
  }

  return result;
}

List<ExpenseEntry> projectUpcomingRecurringTransactionsAsExpenseEntries({
  required List<RecurringTransaction> recurringTransactions,
  required DateTime monthStart,
  required DateTime now,
  int financialMonthStartDay = 1,
  String? selectedCurrency,
  List<String>? selectedCurrencies,
}) {
  final normalizedStartDay = normalizeFinancialMonthStartDay(
    financialMonthStartDay,
  );
  final currentCycleStart = financialCycleStartForDate(
    now,
    startDay: normalizedStartDay,
  );
  final targetMonthStart = financialCycleStartForMonth(
    monthStart,
    startDay: normalizedStartDay,
  );

  if (currentCycleStart != targetMonthStart) {
    return const <ExpenseEntry>[];
  }

  final monthEnd = nextFinancialCycleStart(
    targetMonthStart,
    startDay: normalizedStartDay,
  ).subtract(const Duration(days: 1));
  final rangeStart = targetMonthStart;

  return projectRecurringTransactionsAsExpenseEntries(
    recurringTransactions: recurringTransactions
        .where((transaction) => transaction.type.toLowerCase() == 'expense')
        .toList(growable: false),
    rangeStart: rangeStart,
    rangeEnd: monthEnd,
    selectedCurrency: selectedCurrency,
    selectedCurrencies: selectedCurrencies,
    includeUnconfirmedOccurrences: true,
  );
}

List<ExpenseEntry> dedupeProjectedRecurringExpenseEntries({
  required List<ExpenseEntry> projectedExpenses,
  required List<ExpenseEntry> actualExpenses,
}) {
  if (projectedExpenses.isEmpty || actualExpenses.isEmpty) {
    return projectedExpenses;
  }

  final linkedActualOccurrences = actualExpenses
      .where((expense) => expense.parentRecurringId?.trim().isNotEmpty == true)
      .map(_linkedActualOccurrenceKey)
      .toSet();
  // A payment linked to no series hides one identical slot, not the slots of
  // every identical series.
  final unlinkedPayments = <String, Set<String>>{};
  for (final expense in actualExpenses) {
    if (expense.parentRecurringId?.trim().isNotEmpty == true) continue;
    (unlinkedPayments[_projectedExpenseComparisonKey(expense)] ??= {}).add(
      expense.id,
    );
  }

  final openSlots = projectedExpenses
      .where(
        (slot) =>
            !linkedActualOccurrences.contains(_projectedOccurrenceKey(slot)),
      )
      .toList(growable: false);
  // The same slot as the server (get_projected_scoped_recurring_expenses_v1):
  // identical open slots are taken in series id order.
  final hiddenSlotIds = <String>{};
  for (final slot in [...openSlots]..sort(_compareSlotSeries)) {
    final payments = unlinkedPayments[_projectedExpenseComparisonKey(slot)];
    if (payments == null || payments.isEmpty) continue;
    payments.remove(payments.first);
    hiddenSlotIds.add(slot.id);
  }
  return openSlots
      .where((slot) => !hiddenSlotIds.contains(slot.id))
      .toList(growable: false);
}

int _compareSlotSeries(ExpenseEntry left, ExpenseEntry right) =>
    (_projectedOccurrenceKey(left) ?? left.id).compareTo(
      _projectedOccurrenceKey(right) ?? right.id,
    );

List<ExpenseEntry> buildConfirmedOccurrenceSuppressionEntries({
  required String recurringId,
  required Iterable<DateTime> confirmedScheduledDates,
}) => confirmedScheduledDates
    .map(
      (scheduledDate) => ExpenseEntry(
        id: 'occurrence-suppression:$recurringId:${_dateKey(scheduledDate)}',
        date: scheduledDate,
        createdAt: scheduledDate,
        amountCents: 0,
        parentRecurringId: recurringId,
        scheduledOccurrenceDate: scheduledDate,
      ),
    )
    .toList(growable: false);

List<ExpenseEntry> mergeActualExpensesWithProjectedRecurring({
  required List<ExpenseEntry> actualExpenses,
  required List<RecurringTransaction> recurringTransactions,
  required DateTime rangeStart,
  required DateTime rangeEnd,
  Iterable<ExpenseEntry> confirmedOccurrenceSuppressionEntries =
      const <ExpenseEntry>[],
  String? selectedCurrency,
  List<String>? selectedCurrencies,
  bool includeFutureOccurrences = true,
  bool includeUnconfirmedOccurrences = false,
  DateTime? now,
}) {
  final normalizedStart = _dateOnly(rangeStart);
  final normalizedEnd = _dateOnly(rangeEnd);
  final today = _dateOnly(now ?? DateTime.now());
  final projectionEnd = includeFutureOccurrences
      ? normalizedEnd
      : _minDate(normalizedEnd, today);
  final currencyFilters =
      _normalizeCurrencySet(selectedCurrencies) ??
      _normalizeCurrencySet(
        selectedCurrency == null ? null : <String>[selectedCurrency],
      );
  final scopedActualExpenses = actualExpenses
      .where((expense) {
        if (currencyFilters == null || currencyFilters.isEmpty) {
          return true;
        }
        final expenseCurrency = expense.currency?.trim().toUpperCase() ?? '';
        return expenseCurrency.isEmpty ||
            currencyFilters.contains(expenseCurrency);
      })
      .toList(growable: false);
  final filteredActualExpenses = scopedActualExpenses
      .where((expense) {
        final expenseDay = _dateOnly(recurringOccurrenceReportingDate(expense));
        return !expenseDay.isBefore(normalizedStart) &&
            !expenseDay.isAfter(projectionEnd);
      })
      .toList(growable: false);

  if (recurringTransactions.isEmpty) {
    return filteredActualExpenses;
  }

  if (projectionEnd.isBefore(normalizedStart)) {
    return filteredActualExpenses;
  }

  final projectedExpenses = projectRecurringTransactionsAsExpenseEntries(
    recurringTransactions: recurringTransactions,
    rangeStart: normalizedStart,
    rangeEnd: projectionEnd,
    selectedCurrency: selectedCurrency,
    selectedCurrencies: selectedCurrencies,
    includeUnconfirmedOccurrences: includeUnconfirmedOccurrences,
  );
  final dedupedProjectedExpenses = dedupeProjectedRecurringExpenseEntries(
    projectedExpenses: projectedExpenses,
    actualExpenses: <ExpenseEntry>[
      ...scopedActualExpenses,
      ...confirmedOccurrenceSuppressionEntries,
    ],
  );
  if (dedupedProjectedExpenses.isEmpty) {
    return filteredActualExpenses;
  }

  return <ExpenseEntry>[...filteredActualExpenses, ...dedupedProjectedExpenses];
}

Set<String>? _normalizeCurrencySet(Iterable<String>? currencies) {
  final normalized = currencies
      ?.map((currency) => currency.trim().toUpperCase())
      .where((currency) => currency.isNotEmpty)
      .toSet();
  if (normalized == null || normalized.isEmpty) return null;
  return normalized;
}

String _projectedExpenseComparisonKey(ExpenseEntry expense) {
  final currency = expense.currency?.trim().toUpperCase() ?? '';
  final category = expense.category?.trim().toLowerCase() ?? '';
  final householdId = expense.householdId?.trim() ?? '';
  final userId = expense.userId?.trim() ?? '';
  final walletId = expense.walletId?.trim() ?? '';
  final splitGroupId = expense.splitGroupId?.trim() ?? '';
  final description = expense.rawText?.trim().toLowerCase() ?? '';
  final type = expense.type?.trim().toLowerCase() ?? 'expense';
  return '${_dateKey(_dateOnly(expense.date))}|$type|$currency|$category|${expense.amountCents.abs()}|$householdId|$userId|$walletId|$splitGroupId|$description';
}

String _linkedActualOccurrenceKey(ExpenseEntry expense) {
  final occurrenceDate = expense.scheduledOccurrenceDate ?? expense.date;
  return '${expense.parentRecurringId!.trim()}|${_dateKey(_dateOnly(occurrenceDate))}';
}

String? _projectedOccurrenceKey(ExpenseEntry expense) {
  final recurringId = expense.parentRecurringId?.trim().isNotEmpty == true
      ? expense.parentRecurringId!.trim()
      : extractRecurringTransactionIdFromProjectedExpenseId(expense.id);
  if (recurringId == null) return null;
  final occurrenceDate = expense.scheduledOccurrenceDate ?? expense.date;
  return '$recurringId|${_dateKey(_dateOnly(occurrenceDate))}';
}
