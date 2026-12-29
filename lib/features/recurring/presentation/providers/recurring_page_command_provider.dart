import 'package:hooks_riverpod/hooks_riverpod.dart';

class RecurringPageCommand {
  const RecurringPageCommand({
    required this.recurringId,
    this.recurringType,
    this.scheduledOccurrenceDate,
    this.requestId = 0,
  });

  /// Null shows the list with every kind of series.
  final String? recurringId;
  final String? recurringType;
  final DateTime? scheduledOccurrenceDate;
  final int requestId;
}

final recurringPageCommandProvider =
    StateProvider<RecurringPageCommand?>((ref) => null);
