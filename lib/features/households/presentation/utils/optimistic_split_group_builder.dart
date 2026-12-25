import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/utils/space_default_split.dart';

final _canonicalSplitGroupIdPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89ab][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
);

/// Optimistic split IDs are process-local bridges. Only a backend UUID can be
/// stored as the durable relationship on a synced transaction.
bool isCanonicalHouseholdSplitGroupId(String? value) =>
    _canonicalSplitGroupIdPattern.hasMatch(value?.trim() ?? '');

ExpenseSplitGroup? buildOptimisticHouseholdSplitGroup({
  required String householdId,
  required String expenseId,
  required String payerUserId,
  required double totalAmount,
  required String currency,
  required List<HouseholdMember> members,
  required bool autoSplitEnabled,
  required Map<String, dynamic>? autoSplitConfig,
  Object? rawCustomSplits,
  String? description,
  String? splitGroupId,
  DateTime? createdAt,
  bool keepSemanticallyEqualCustomSplits = false,
  bool isIncome = false,
}) {
  final totalCents = (totalAmount.abs() * 100).round();
  if (householdId.trim().isEmpty ||
      expenseId.trim().isEmpty ||
      payerUserId.trim().isEmpty ||
      totalCents <= 0) {
    return null;
  }

  final explicit = _buildLinesFromCustomSplits(
    rawCustomSplits,
    totalCents: totalCents,
    fallbackMembers: members,
    keepSemanticallyEqual: keepSemanticallyEqualCustomSplits,
  );
  final resolved = explicit ??
      _buildLinesFromAutoSplitConfig(
        members: members,
        totalCents: totalCents,
        autoSplitEnabled: autoSplitEnabled,
        autoSplitConfig: autoSplitConfig,
      );
  if (resolved == null || resolved.lineInputs.isEmpty) return null;

  final now = createdAt ?? DateTime.now();
  final normalizedGroupId = (splitGroupId?.trim().isNotEmpty == true)
      ? splitGroupId!.trim()
      : 'optimistic_split_$expenseId';

  final lines = <ExpenseSplitLine>[];
  for (var index = 0; index < resolved.lineInputs.length; index++) {
    final input = resolved.lineInputs[index];
    if (input.amountCents <= 0) continue;
    lines.add(
      ExpenseSplitLine(
        id: '${normalizedGroupId}_line_$index',
        splitGroupId: normalizedGroupId,
        userId: input.userId,
        amountCents: input.amountCents,
        percentage: input.percentage,
        shares: input.shares,
        isSettled: false,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }
  if (lines.isEmpty) return null;

  return ExpenseSplitGroup(
    id: normalizedGroupId,
    householdId: householdId,
    expenseId: expenseId,
    payerUserId: payerUserId,
    splitType: resolved.splitType,
    currency: currency,
    totalAmountCents: totalCents,
    description: description,
    createdAt: now,
    updatedAt: now,
    splitLines: lines,
    isIncome: isIncome,
  );
}

/// [split] after an edit of its entry that changed neither a part nor the
/// payer, as the server keeps it: a new total is divided in the stored
/// proportions, also among those who left the Space since.
ExpenseSplitGroup preservedSplitGroup(
  ExpenseSplitGroup split, {
  required int totalCents,
  required String currency,
  required String? description,
}) {
  // Odd cents go to the earlier lines, as on the server.
  final lines = [...?split.splitLines]..sort((a, b) {
      final byAge = a.createdAt.compareTo(b.createdAt);
      return byAge != 0 ? byAge : a.userId.compareTo(b.userId);
    });
  var weights = [
    for (final line in lines)
      switch (split.splitType) {
        SplitType.equal => 1.0,
        SplitType.percentage when (line.percentage ?? 0) > 0 =>
          line.percentage!,
        SplitType.shares when (line.shares ?? 0) > 0 => line.shares!.toDouble(),
        _ => (line.amountCents ?? 0).toDouble(),
      },
  ];
  if (weights.every((weight) => weight <= 0)) {
    weights = List.filled(lines.length, 1.0);
  }
  final cents = totalCents == split.totalAmountCents
      ? [for (final line in lines) line.amountCents]
      : allocateCentsByWeights(totalCents, weights);
  return ExpenseSplitGroup.fromJson({
    ...split.toJson(),
    'currency': currency,
    'description': description,
    'total_amount_cents': totalCents,
    'split_lines': [
      for (final (index, line) in lines.indexed)
        {...line.toJson(), 'amount_cents': cents[index]},
    ],
  });
}

_ResolvedSplitLines? _buildLinesFromCustomSplits(
  Object? rawCustomSplits, {
  required int totalCents,
  required List<HouseholdMember> fallbackMembers,
  required bool keepSemanticallyEqual,
}) {
  if (rawCustomSplits is! Map) return null;
  final customSplits = Map<String, dynamic>.from(rawCustomSplits);
  final splitType = _parseSplitType(customSplits['splitType']);
  if (splitType == null) return null;

  final rawMemberSplits = customSplits['memberSplits'];
  final rawMaps = rawMemberSplits is List
      ? rawMemberSplits
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .where(
            (entry) => entry['userId']?.toString().trim().isNotEmpty == true,
          )
          .toList(growable: false)
      : const <Map<String, dynamic>>[];
  if (rawMaps.isNotEmpty) {
    rawMaps.sort((left, right) => left['userId']
        .toString()
        .trim()
        .compareTo(right['userId'].toString().trim()));
  }
  if (!keepSemanticallyEqual &&
      _isSemanticallyEqualCustomSplit(splitType, rawMaps)) {
    return null;
  }

  final userIds = rawMaps.isNotEmpty
      ? rawMaps.map((entry) => entry['userId'].toString().trim()).toList()
      : fallbackMembers.map((member) => member.userId).toList();
  if (userIds.isEmpty) return null;

  if (splitType == SplitType.equal) {
    return _ResolvedSplitLines(
      splitType: SplitType.equal,
      lineInputs: _equalLineInputs(
        userIds: userIds,
        totalCents: totalCents,
      ),
    );
  }

  int amountCentsFor(Map<String, dynamic> entry) {
    switch (splitType) {
      case SplitType.amount:
        return ((_parseAmountValue(entry['amount']) ?? 0).abs() * 100).round();
      case SplitType.percentage:
        final percentage = _parseAmountValue(entry['percentage']) ?? 0;
        return ((totalCents * percentage) / 100).round();
      case SplitType.shares:
        final totalShares = rawMaps.fold<int>(
          0,
          (sum, item) => sum + (_parsePositiveInt(item['shares']) ?? 0),
        );
        if (totalShares <= 0) return 0;
        final shares = _parsePositiveInt(entry['shares']) ?? 0;
        return ((totalCents * shares) / totalShares).round();
      case SplitType.equal:
        return 0;
    }
  }

  final lineInputs = _lineInputsFromRawMaps(
    rawMaps,
    splitType: splitType,
    totalCents: totalCents,
    amountCentsFor: amountCentsFor,
  );
  if (lineInputs.isEmpty) return null;
  return _ResolvedSplitLines(splitType: splitType, lineInputs: lineInputs);
}

bool _isSemanticallyEqualCustomSplit(
  SplitType splitType,
  List<Map<String, dynamic>> rawMaps,
) {
  if (rawMaps.length <= 1) return true;

  final values = switch (splitType) {
    SplitType.amount =>
      rawMaps.map((entry) => _parseAmountValue(entry['amount'])).toList(),
    SplitType.percentage =>
      rawMaps.map((entry) => _parseAmountValue(entry['percentage'])).toList(),
    SplitType.shares => rawMaps
        .map((entry) => _parsePositiveInt(entry['shares'])?.toDouble())
        .toList(),
    SplitType.equal => const <double?>[],
  };
  if (splitType == SplitType.equal) return true;
  if (values.any((value) => value == null)) return false;

  final baseline = values.first!;
  return values.every(
    (value) => ((value ?? 0) - baseline).abs() <= 0.000001,
  );
}

_ResolvedSplitLines? _buildLinesFromAutoSplitConfig({
  required List<HouseholdMember> members,
  required int totalCents,
  required bool autoSplitEnabled,
  required Map<String, dynamic>? autoSplitConfig,
}) {
  if (!autoSplitEnabled) return null;
  final split = resolveSpaceDefaultSplit(
    memberIds: members.map((member) => member.userId),
    config: autoSplitConfig,
    totalCents: totalCents,
  );
  if (split == null) return null;
  return _ResolvedSplitLines(
    splitType: split.type,
    lineInputs: [
      for (final line in split.lines)
        _SplitLineInput(
          userId: line.userId,
          amountCents: line.amountCents,
          percentage: line.percentage,
          shares: line.shares,
        ),
    ],
  );
}

List<_SplitLineInput> _lineInputsFromRawMaps(
  List<Map<String, dynamic>> rawMaps, {
  required SplitType splitType,
  required int totalCents,
  required int Function(Map<String, dynamic> entry) amountCentsFor,
}) {
  if (rawMaps.isEmpty) return const <_SplitLineInput>[];
  final weighted =
      splitType == SplitType.percentage || splitType == SplitType.shares;
  final cents = weighted
      ? allocateCentsByWeights(totalCents, [
          for (final entry in rawMaps)
            splitType == SplitType.percentage
                ? (_parseAmountValue(entry['percentage']) ?? 0)
                : (_parsePositiveInt(entry['shares']) ?? 0).toDouble(),
        ])
      : rawMaps.map(amountCentsFor).toList(growable: true);
  if (!weighted) _applyRemainderToLastPositive(cents, totalCents);
  return [
    for (var index = 0; index < rawMaps.length; index++)
      _SplitLineInput(
        userId: rawMaps[index]['userId'].toString().trim(),
        amountCents: cents[index],
        percentage: _parseAmountValue(rawMaps[index]['percentage']),
        shares: _parsePositiveInt(rawMaps[index]['shares']),
      ),
  ];
}

List<_SplitLineInput> _equalLineInputs({
  required List<String> userIds,
  required int totalCents,
}) {
  final normalizedUserIds = userIds
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toList(growable: false)
    ..sort();
  if (normalizedUserIds.isEmpty) return const <_SplitLineInput>[];
  final cents = equalSplitCents(totalCents, normalizedUserIds.length);
  return [
    for (final (index, userId) in normalizedUserIds.indexed)
      _SplitLineInput(userId: userId, amountCents: cents[index]),
  ];
}

void _applyRemainderToLastPositive(List<int> cents, int totalCents) {
  if (cents.isEmpty) return;
  final current = cents.fold<int>(0, (sum, value) => sum + value);
  final diff = totalCents - current;
  if (diff == 0) return;
  final index = cents.lastIndexWhere((value) => value > 0);
  cents[index >= 0 ? index : cents.length - 1] += diff;
}

SplitType? _parseSplitType(Object? rawSplitType) {
  final value = rawSplitType?.toString().trim().toLowerCase();
  if (value == null || value.isEmpty) return null;
  try {
    return SplitType.fromJson(value);
  } catch (_) {
    return null;
  }
}

double? _parseAmountValue(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

int? _parsePositiveInt(Object? value) {
  if (value is num) {
    final parsed = value.toInt();
    return parsed > 0 ? parsed : null;
  }
  if (value is String) {
    final parsed = int.tryParse(value.trim());
    return parsed != null && parsed > 0 ? parsed : null;
  }
  return null;
}

class _ResolvedSplitLines {
  final SplitType splitType;
  final List<_SplitLineInput> lineInputs;

  const _ResolvedSplitLines({
    required this.splitType,
    required this.lineInputs,
  });
}

class _SplitLineInput {
  final String userId;
  final int amountCents;
  final double? percentage;
  final int? shares;

  const _SplitLineInput({
    required this.userId,
    required this.amountCents,
    this.percentage,
    this.shares,
  });
}
