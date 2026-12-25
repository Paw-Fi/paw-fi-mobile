import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/utils/optimistic_split_group_builder.dart';
import 'package:moneko/features/households/presentation/utils/space_default_split.dart';

/// What the changes of an entry that still wait to be sent make of its split.
/// Read from the requests themselves: the stored split knows nothing of them,
/// and after a restart nothing else on this device does.
class QueuedSplit {
  const QueuedSplit._({
    required this.isNew,
    required this.chosen,
    required this.firstChosen,
    required this.payerUserId,
  });

  /// One of them brings the entry into its Space: a split stored before that
  /// does not count.
  final bool isNew;

  /// The split that replaces any other. Null for a new entry whose split
  /// nobody chose: the server gives it the Space's default.
  final Map<String, dynamic>? chosen;

  /// A split for an entry without one: the server ignores it if there is one.
  final Map<String, dynamic>? firstChosen;

  /// Who was named last as the payer.
  final String? payerUserId;

  /// Reads the [requests] of one entry, oldest first. Null when none of them
  /// concerns its split.
  static QueuedSplit? read(Iterable<Map<String, dynamic>> requests) {
    var isNew = false;
    Map<String, dynamic>? chosen;
    Map<String, dynamic>? firstChosen;
    String? payerUserId;
    for (final request in requests) {
      final body = _map(request['requestBody']);
      final sent = body ?? _map(request['extraBody']) ?? const {};
      final updates = _map(request['updates']) ?? const {};
      final original = _map(request['originalEntry']);
      final isCreated = const {
        'save-expense',
        'save-income',
      }.contains(request['functionName']);
      final isMoved =
          updates.containsKey('household_id') &&
          updates['household_id'] != original?['household_id'];
      final customSplits = _chosenSplits(sent['customSplits']);
      if (isCreated || isMoved) {
        isNew = true;
        chosen = customSplits;
        firstChosen = null;
      } else if (body != null) {
        chosen = customSplits ?? chosen;
      } else {
        chosen = _map(sent['splitUpdate']) ?? chosen;
        firstChosen = customSplits ?? firstChosen;
      }
      payerUserId =
          _id(sent['payerUserId']) ??
          _id(updates['payer_user_id']) ??
          (isCreated ? _id(sent['userId']) : payerUserId);
    }
    if (!isNew && chosen == null && firstChosen == null) return null;
    return QueuedSplit._(
      isNew: isNew,
      chosen: chosen,
      firstChosen: firstChosen,
      payerUserId: payerUserId,
    );
  }

  /// The split [entry] has once they are sent, null when it stays unsplit.
  /// A new entry needs its [space] and the [members] for the default split.
  ExpenseSplitGroup? groupFor(
    ExpenseEntry entry, {
    required String payerUserId,
    Household? space,
    List<HouseholdMember> members = const [],
  }) {
    final isSplitByDefault = isNew && (space?.autoSplitEnabled ?? false);
    final splits = chosen ?? (isSplitByDefault ? null : firstChosen);
    return buildOptimisticHouseholdSplitGroup(
      householdId: entry.householdId ?? '',
      expenseId: entry.id,
      payerUserId: payerUserId,
      totalAmount: entry.amount,
      currency: entry.currency ?? '',
      members: members,
      autoSplitEnabled: isSplitByDefault,
      autoSplitConfig: space?.autoSplitConfig,
      rawCustomSplits: splits == null ? null : _forAmount(splits, entry),
      keepSemanticallyEqualCustomSplits: true,
      isIncome: entry.type?.toLowerCase() == 'income',
    );
  }
}

/// A new split as the server reads it: equal amounts are what older versions
/// sent when nobody chose one.
Map<String, dynamic>? _chosenSplits(Object? customSplits) {
  final splits = _map(customSplits);
  if (splits?['splitType'] != 'amount') return splits;
  final amounts = _parts(splits!).map((part) => part['amount']).toSet();
  return amounts.length > 1 ? splits : null;
}

/// A split by amounts follows the amount of its [entry]; others do anyway.
Map<String, dynamic> _forAmount(
  Map<String, dynamic> splits,
  ExpenseEntry entry,
) {
  if (splits['splitType'] != 'amount') return splits;
  final parts = _parts(splits);
  final cents = [
    for (final part in parts) ((part['amount'] as num? ?? 0) * 100).round(),
  ];
  final totalCents = entry.amountCents.abs();
  if (cents.fold(0, (sum, part) => sum + part) == totalCents) return splits;
  final scaled = allocateCentsByWeights(totalCents, [
    for (final part in cents) part.toDouble(),
  ]);
  return {
    ...splits,
    'memberSplits': [
      for (final (index, part) in parts.indexed)
        {...part, 'amount': scaled[index] / 100},
    ],
  };
}

List<Map<String, dynamic>> _parts(Map<String, dynamic> splits) => [
  for (final part in splits['memberSplits'] as List? ?? const []) ?_map(part),
];

Map<String, dynamic>? _map(Object? value) =>
    value is Map ? value.cast<String, dynamic>() : null;

String? _id(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;
