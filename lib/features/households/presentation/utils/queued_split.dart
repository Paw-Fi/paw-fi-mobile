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
    required this.getsDefault,
    required this.payerUserId,
    required this.storedGroupId,
  });

  /// One of them brings the entry into its Space: a split stored before that
  /// does not count.
  final bool isNew;

  /// The split that replaces any other.
  final Map<String, dynamic>? chosen;

  /// The first split chosen for an entry without one. The server ignores it
  /// if there is one by then.
  final Map<String, dynamic>? firstChosen;

  /// Before that, one of them makes the server give an entry without a split
  /// the default of its Space, if it has one.
  final bool getsDefault;

  /// Who was named last as the payer.
  final String? payerUserId;

  /// The split the entry had before them, as far as they know.
  final String? storedGroupId;

  /// Reads the [requests] of one entry, oldest first, as the server will.
  /// Null when none of them concerns its split.
  static QueuedSplit? read(Iterable<Map<String, dynamic>> requests) {
    var isNew = false;
    Map<String, dynamic>? chosen;
    var isChosen = false;
    Map<String, dynamic>? firstChosen;
    var getsDefault = false;
    String? payerUserId;
    String? storedGroupId;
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
      if (isCreated || isMoved) {
        isNew = true;
        chosen = firstChosen = null;
        isChosen = getsDefault = false;
      } else {
        storedGroupId = _id(original?['split_group_id']) ?? storedGroupId;
      }

      if (body != null && !isCreated) {
        // A payment is split as it says, never by default.
        chosen = _map(sent['customSplits']) ?? chosen;
        isChosen = chosen != null;
      } else {
        // The server splits an entry with any request that names its Space,
        // but no reminder.
        final namesSpace =
            isCreated ||
            updates.containsKey('household_id') ||
            _id(sent['householdId']) != null;
        final isReminder =
            _isReminder(updates) ?? _isReminder(sent) ?? _isReminder(original);
        if (namesSpace && isReminder != true && firstChosen == null) {
          firstChosen = _chosenSplits(sent['customSplits']);
          getsDefault = getsDefault || firstChosen == null;
        }
        // One that only follows a new amount is ignored by the server, which
        // keeps the parts it has: those shown here, unless changed before.
        final isReSplit =
            sent['reSplitRequested'] as bool? ??
            !updates.containsKey('amount_cents');
        if (_map(sent['splitUpdate']) case final splits?
            when isReSplit || !isNew && !isChosen) {
          chosen = splits;
          isChosen = isReSplit;
        }
      }
      payerUserId =
          _id(sent['payerUserId']) ??
          _id(updates['payer_user_id']) ??
          (isCreated ? _id(sent['userId']) : payerUserId);
    }
    if (!isNew &&
        !getsDefault &&
        chosen == null &&
        firstChosen == null &&
        payerUserId == null) {
      return null;
    }
    return QueuedSplit._(
      isNew: isNew,
      chosen: chosen,
      firstChosen: firstChosen,
      getsDefault: getsDefault,
      payerUserId: payerUserId,
      storedGroupId: isNew ? null : storedGroupId,
    );
  }

  /// The split [entry] has once they are sent, null when it stays unsplit.
  /// Without a [stored] one it can be the default of the [space], for its
  /// [members].
  ExpenseSplitGroup? groupFor(
    ExpenseEntry entry, {
    required String payerUserId,
    ExpenseSplitGroup? stored,
    Household? space,
    List<HouseholdMember> members = const [],
  }) {
    if (stored != null && chosen == null) {
      return stored.payerUserId == payerUserId
          ? stored
          : ExpenseSplitGroup.fromJson({
              ...stored.toJson(),
              'payer_user_id': payerUserId,
            });
    }
    final isSplitByDefault = getsDefault && (space?.autoSplitEnabled ?? false);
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

/// Whether [fields] make or call the entry a reminder, null if they do not say.
bool? _isReminder(Map<String, dynamic>? fields) {
  final isReminder = _map(fields?['recurrence_rule'])?['is_reminder'];
  return isReminder is bool ? isReminder : null;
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
