import 'package:moneko/features/households/domain/entities/expense_split.dart';

/// One member's part of a split, as the server stores it.
typedef SpaceSplitLine = ({
  String userId,
  int amountCents,
  double? percentage,
  int? shares,
});

/// The split the server saves for an entry of a shared Space when nobody chose
/// one: the Space's saved default for its current [memberIds], or equal parts.
/// Same rule as `household-auto-split.ts` (`resolveEffectiveSplit` and
/// `reconcileCustomSplitsForMembers`), to the cent. Null when the saved default
/// cannot be read; the server then refuses the entry.
({SplitType type, List<SpaceSplitLine> lines})? resolveSpaceDefaultSplit({
  required Iterable<String> memberIds,
  required Map<String, dynamic>? config,
  required int totalCents,
}) {
  final ids =
      memberIds
          .map((id) => id.trim())
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  if (ids.isEmpty) return null;

  ({SplitType type, List<SpaceSplitLine> lines}) equal() {
    final cents = equalSplitCents(totalCents, ids.length);
    return (
      type: SplitType.equal,
      lines: [
        for (final (index, id) in ids.indexed)
          (
            userId: id,
            amountCents: cents[index],
            percentage: null,
            shares: null,
          ),
      ],
    );
  }

  if (config == null) return equal();
  final type = switch (config['splitType']?.toString().trim().toLowerCase()) {
    'equal' => SplitType.equal,
    'amount' => SplitType.amount,
    'percentage' => SplitType.percentage,
    'shares' => SplitType.shares,
    _ => null,
  };
  if (type == null) return null;
  if (type == SplitType.equal) return equal();

  final stored = <String, double?>{};
  final values = <double?>[];
  if (config['memberSplits'] case final List splits) {
    for (final split in splits.whereType<Map>()) {
      final id = split['userId']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      final value = split[type.name];
      values.add(stored[id] = value is num ? value.toDouble() : null);
    }
  }
  if (stored.isEmpty) return null;
  // The same value for everyone in it, also for members who left since.
  if (values.length == 1 ||
      values.every(
        (value) =>
            value != null &&
            values.first != null &&
            (value - values.first!).abs() <= 0.000001,
      )) {
    return equal();
  }

  var weights = [
    for (final id in ids)
      switch (type) {
        SplitType.percentage => (stored[id] ?? 0).clamp(0, 100).toDouble(),
        SplitType.shares =>
          (stored[id] ?? 0).clamp(0, double.infinity).truncateToDouble(),
        _ => (stored[id] ?? 0).clamp(0, double.infinity).toDouble(),
      },
  ];
  if (weights.every((weight) => weight <= 0)) return equal();
  if (type == SplitType.percentage) weights = _percentagesOfHundred(weights);
  final cents = allocateCentsByWeights(totalCents, weights);
  return (
    type: type,
    lines: [
      for (final (index, id) in ids.indexed)
        (
          userId: id,
          amountCents: cents[index],
          percentage: type == SplitType.percentage ? weights[index] : null,
          shares: type == SplitType.shares && weights[index] > 0
              ? weights[index].toInt()
              : null,
        ),
    ],
  );
}

/// Who paid an entry moved into a shared Space when nobody was picked, as the
/// server decides it: who paid its previous split, else its creator, if they
/// are in the Space; else whoever moves it.
String resolveMovedEntryPayer({
  required String? previousPayerUserId,
  required String? creatorUserId,
  required String editorUserId,
  required Iterable<String> memberIds,
}) {
  for (final id in [previousPayerUserId, creatorUserId]) {
    if (id != null && memberIds.contains(id)) return id;
  }
  return editorUserId;
}

/// Equal parts for members in the order of their IDs: the first takes every
/// cent that is left.
List<int> equalSplitCents(int totalCents, int memberCount) {
  final each = totalCents ~/ memberCount;
  return [
    for (var index = 0; index < memberCount; index++)
      each + (index == 0 ? totalCents - each * memberCount : 0),
  ];
}

/// Whether percentages with this [total] make 100, as the server counts them:
/// at most 0.01 away. Compared in whole numbers: as doubles, 33.33 three times
/// is more than 0.01 away.
bool percentagesTotalHundred(num total) =>
    ((total - 100).abs() * 1000000).round() <= 10000;

/// [totalCents] by [weights]: the cents left go to the largest fractions, the
/// first of equal ones first, like the server.
List<int> allocateCentsByWeights(int totalCents, List<double> weights) {
  final normalized = weights
      .map((weight) => weight > 0 ? weight : 0.0)
      .toList();
  final totalWeight = normalized.fold<double>(0, (sum, weight) => sum + weight);
  if (totalWeight <= 0) return List.filled(weights.length, 0);
  final raw = normalized
      .map((weight) => totalCents * weight / totalWeight)
      .toList();
  final cents = raw.map((value) => value.floor()).toList();
  final order = List.generate(weights.length, (index) => index)
    ..sort((left, right) {
      final byFraction = (raw[right] - cents[right]).compareTo(
        raw[left] - cents[left],
      );
      return byFraction != 0 ? byFraction : left.compareTo(right);
    });
  final remainder =
      totalCents - cents.fold<int>(0, (sum, value) => sum + value);
  for (var index = 0; index < remainder; index++) {
    cents[order[index % order.length]] += 1;
  }
  return cents;
}

/// Two decimals that make 100; the last member takes the difference.
List<double> _percentagesOfHundred(List<double> weights) {
  double rounded(double value) => (value * 100).round() / 100;
  final total = weights.fold<double>(0, (sum, weight) => sum + weight);
  final values = [for (final weight in weights) rounded(weight * 100 / total)];
  final difference = 100 - values.fold<double>(0, (sum, value) => sum + value);
  if (difference.abs() >= 0.01) values.last = rounded(values.last + difference);
  return values;
}
