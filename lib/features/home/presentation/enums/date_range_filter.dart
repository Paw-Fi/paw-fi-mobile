import 'package:flutter/widgets.dart';
import 'package:moneko/core/l10n/l10n.dart';

/// Date range filter options
enum DateRangeFilter {
  today,
  yesterday,
  thisWeek,
  lastWeek,
  last7Days,
  thisMonth,
  lastMonth,
  last3Months,
  last30Days,
  thisYear,
  allTime,
  custom,
}

extension DateRangeFilterExtension on DateRangeFilter {
  String getLabel(BuildContext context) {
    final l10n = context.l10n;
    switch (this) {
      case DateRangeFilter.today:
        return l10n.today;
      case DateRangeFilter.yesterday:
        return l10n.yesterday;
      case DateRangeFilter.thisWeek:
        return l10n.thisWeek;
      case DateRangeFilter.lastWeek:
        return l10n.lastWeek;
      case DateRangeFilter.last7Days:
        return l10n.last7Days;
      case DateRangeFilter.thisMonth:
        return l10n.thisMonth;
      case DateRangeFilter.lastMonth:
        return l10n.lastMonth;
      case DateRangeFilter.last3Months:
        return l10n.last3Months;
      case DateRangeFilter.last30Days:
        return l10n.last30Days;
      case DateRangeFilter.thisYear:
        return l10n.thisYear;
      case DateRangeFilter.allTime:
        return l10n.allTime;
      case DateRangeFilter.custom:
        return l10n.customRange;
    }
  }
}

/// The periods to choose from above a list of transactions, in this order.
const dateFilterChips = <DateRangeFilter>[
  DateRangeFilter.last7Days,
  DateRangeFilter.today,
  DateRangeFilter.yesterday,
  DateRangeFilter.thisWeek,
  DateRangeFilter.lastWeek,
  DateRangeFilter.thisMonth,
  DateRangeFilter.lastMonth,
  DateRangeFilter.last3Months,
  DateRangeFilter.last30Days,
  DateRangeFilter.thisYear,
  DateRangeFilter.allTime,
  DateRangeFilter.custom,
];
