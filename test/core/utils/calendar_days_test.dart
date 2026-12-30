import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/state/date_range_utils.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';

/// Every day of four years, in the time zone of this machine: the days on which
/// it changes its clocks are the ones that matter (23 or 25 hours). A machine
/// without such days proves nothing here; run it with
/// `TZ=Europe/Berlin flutter test test/core/utils/calendar_days_test.dart`.
final _days = [for (var i = 0; i < 4 * 365; i++) DateTime(2026, 1, 1 + i)];

const _startDays = [1, 15, 26, 27, 29, 30, 31];

/// The calendar date [offset] days from [day], counted where no clock changes.
DateTime _expected(DateTime day, int offset) {
  final moved = DateTime.utc(day.year, day.month, day.day + offset);
  return DateTime(moved.year, moved.month, moved.day);
}

void main() {
  test('days are counted by the calendar on every day of the year', () {
    for (final day in _days) {
      for (final offset in [-30, -7, -1, 0, 1, 7, 30]) {
        final moved = _expected(day, offset);
        expect(calendarDay(day, offset), moved, reason: '$day $offset');
        expect(calendarDaysBetween(day, moved), offset, reason: '$day $offset');
      }
      final evening = DateTime(day.year, day.month, day.day, 21, 5);
      expect(addCalendarDays(evening, 1).hour, 21, reason: '$day');
      expect(calendarDay(evening, 1), _expected(day, 1), reason: '$day');
    }
  });

  test('a financial month ends the day before the next one starts', () {
    for (final startDay in _startDays) {
      for (final day in _days) {
        final period = financialCycleForDate(day, startDay: startDay);
        final next = nextFinancialCycleStart(period.start, startDay: startDay);
        final previous = previousFinancialCycleForDate(day, startDay: startDay);
        final reason = 'start day $startDay, $day';
        expect(period.end, _expected(next, -1), reason: reason);
        expect(period.endExclusive, next, reason: reason);
        expect(previous.end, _expected(period.start, -1), reason: reason);
        expect(
          financialCycleForMonth(period.start, startDay: startDay).end,
          period.end,
          reason: reason,
        );
        final elapsed = DateTime.utc(day.year, day.month, day.day)
            .difference(
              DateTime.utc(
                period.start.year,
                period.start.month,
                period.start.day,
              ),
            )
            .inDays;
        final matching = matchingElapsedDateInPreviousFinancialCycle(
          day,
          startDay: startDay,
        );
        final candidate = _expected(previous.start, elapsed);
        expect(
          matching,
          candidate.isAfter(previous.end) ? previous.end : candidate,
          reason: reason,
        );
      }
    }
  });

  test('report periods leave no day out and count none twice', () {
    for (final startDay in _startDays) {
      for (final day in _days) {
        for (final range in MonthlyReportRange.values) {
          final period = resolveMonthlyReportPeriod(
            MonthlyReportQuery(
              monthStart: financialCycleStartForDate(day, startDay: startDay),
              financialMonthStartDay: startDay,
              range: range,
              weekDate: range == MonthlyReportRange.week ? day : null,
            ),
            now: day,
          );
          final reason = '$range, start day $startDay, $day';
          if (range == MonthlyReportRange.week) {
            expect(
              period.previousStart,
              _expected(period.start, -7),
              reason: reason,
            );
            expect(
              period.previousEnd,
              _expected(period.end, -7),
              reason: reason,
            );
          } else {
            expect(
              period.previousEnd,
              _expected(period.start, -1),
              reason: reason,
            );
            expect(
              period.end,
              financialCycleForDate(day, startDay: startDay).end,
              reason: reason,
            );
          }
        }
      }
    }
  });

  test('yesterday, the last weeks and the last days are whole days', () {
    for (final day in _days) {
      final now = DateTime(day.year, day.month, day.day, 9);
      void expectRange(DateRangeFilter filter, int from, int to) {
        final range = getDateRangeFromFilter(filter, null, null, now: now);
        expect(range['from'], _expected(day, from), reason: '$filter $day');
        expect(range['to'], _expected(day, to), reason: '$filter $day');
      }

      expectRange(DateRangeFilter.yesterday, -1, -1);
      expectRange(DateRangeFilter.last7Days, -6, 0);
      expectRange(DateRangeFilter.last30Days, -29, 0);
      expectRange(DateRangeFilter.thisWeek, 1 - day.weekday, 0);
      expectRange(DateRangeFilter.lastWeek, -day.weekday - 6, -day.weekday);
      expect(
        homePeriodItems(
          mode: HomePeriodMode.daily,
          selectedDate: day,
          now: now,
          financialMonthStartDay: 1,
        ),
        [for (var offset = -5; offset <= 1; offset++) _expected(day, offset)],
        reason: '$day',
      );
    }
  });

  test('a weekly series has one payment in every week', () {
    for (final day in _days) {
      final series = RecurringTransaction(
        id: 'weekly',
        date: day,
        category: 'food',
        amount: 10,
        currency: 'EUR',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(frequency: 'weekly', anchorDate: day),
        type: 'expense',
        attachments: const [],
        createdAt: day,
      );
      for (final weeks in [1, 2, 30]) {
        final payments = projectRecurringTransactionsAsExpenseEntries(
          recurringTransactions: [series],
          rangeStart: _expected(day, weeks * 7),
          rangeEnd: _expected(day, weeks * 7 + 6),
          includeUnconfirmedOccurrences: true,
        );
        expect(payments.map((payment) => payment.date), [
          _expected(day, weeks * 7),
        ], reason: '$day, week $weeks');
      }
    }
  });
}
