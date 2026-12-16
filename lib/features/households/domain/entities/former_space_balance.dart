/// A balance the signed-in user still has with one person in a Space they no
/// longer belong to (households_get_former_space_balances_v1). Only that
/// pair's historical balance is readable and settleable; nothing else of the
/// Space is.
class FormerSpaceBalance {
  const FormerSpaceBalance({
    required this.householdId,
    required this.householdName,
    required this.otherUserId,
    required this.otherDisplayName,
    required this.currency,
    required this.netCents,
    required this.snapshotToken,
  });

  final String householdId;
  final String? householdName;
  final String otherUserId;
  final String? otherDisplayName;
  final String currency;

  /// Positive: the user owes [otherUserId]; negative: they owe the user.
  final int netCents;

  /// Binds a settlement to the balance the user confirmed.
  final String snapshotToken;

  bool get userOwes => netCents > 0;
  int get amountCents => netCents.abs();
  String get key => '$householdId:$otherUserId:$currency';

  static FormerSpaceBalance? tryParse(Object? row) {
    if (row is! Map) return null;
    final householdId = row['household_id']?.toString().trim() ?? '';
    final otherUserId = row['other_user_id']?.toString().trim() ?? '';
    final currency = row['currency']?.toString().trim().toUpperCase() ?? '';
    final token = row['snapshot_token']?.toString().trim() ?? '';
    final net = switch (row['net_cents']) {
      final int value => value,
      final num value => value.toInt(),
      final String value => int.tryParse(value),
      _ => null,
    };
    if (householdId.isEmpty ||
        otherUserId.isEmpty ||
        currency.length != 3 ||
        token.isEmpty ||
        net == null ||
        net == 0) {
      return null;
    }
    String? text(Object? value) {
      final trimmed = value?.toString().trim();
      return trimmed == null || trimmed.isEmpty ? null : trimmed;
    }

    return FormerSpaceBalance(
      householdId: householdId,
      householdName: text(row['household_name']),
      otherUserId: otherUserId,
      otherDisplayName: text(row['other_display_name']),
      currency: currency,
      netCents: net,
      snapshotToken: token,
    );
  }
}

List<FormerSpaceBalance> parseFormerSpaceBalances(Object? rows) {
  if (rows is! List) {
    throw const FormatException('Former Space balances must be a list');
  }
  return rows
      .map(FormerSpaceBalance.tryParse)
      .whereType<FormerSpaceBalance>()
      .toList(growable: false);
}
