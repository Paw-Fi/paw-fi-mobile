import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';

class RecurringPageCommand {
  const RecurringPageCommand({
    required this.recurringId,
    this.recurringType,
    this.scheduledOccurrenceDate,
    this.classification = RecurringClassification.all,
    this.requestId = 0,
  });

  /// Null shows the list of [classification].
  final String? recurringId;
  final String? recurringType;
  final DateTime? scheduledOccurrenceDate;
  final RecurringClassification classification;
  final int requestId;
}

final recurringPageCommandProvider = StateProvider<RecurringPageCommand?>(
  (ref) => null,
);

/// A push about several late payments, which can be in any currency.
class RecurringPushVisit {
  const RecurringPushVisit({
    required this.householdId,
    required this.currencies,
  });

  /// The Space whose list was opened; null for Personal.
  final String? householdId;
  final List<String> currencies;
}

/// While set, the list shows the open payments in these currencies too, and
/// the user's own selection stays as it is. Ends when they leave the tab or
/// select currencies themselves.
final recurringPushVisitProvider = StateProvider<RecurringPushVisit?>((ref) {
  ref.watch(mainShellTabIndexProvider);
  return null;
});
