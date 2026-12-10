import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';

/// Calls an RPC by name with named parameters (injectable for tests).
typedef PocketPeriodMembersRpc =
    Future<Object?> Function(String function, Map<String, dynamic> params);

/// Result of reading one Pocket's members for one period.
class PocketPeriodMembersRead {
  const PocketPeriodMembersRead({required this.members, required this.source});

  /// Null when neither the server nor a previous read is available.
  final PocketPeriodMembers? members;
  final PocketDetailMembershipSource source;
}

/// Reads `get_pocket_period_members_v1` and keeps the last good response per
/// period in memory, so an offline or failed read keeps showing the previous
/// server membership (stale-while-revalidate) instead of guessing.
class PocketPeriodMembersService {
  PocketPeriodMembersService(this._rpc, {this.maxEntries = 24});

  final PocketPeriodMembersRpc _rpc;
  final int maxEntries;
  final Map<String, PocketPeriodMembers> _lastGood = {};

  static String periodKey({
    required String userId,
    required String scope,
    required String? householdId,
    required String budgetMonth,
    required String pocketId,
    required bool includeProjectedRecurring,
  }) =>
      '$userId|$scope|${householdId ?? ''}|$budgetMonth|$pocketId|'
      '$includeProjectedRecurring';

  Future<PocketPeriodMembersRead> read({
    required String userId,
    required String scope,
    required String? householdId,
    required DateTime periodMonth,
    required String pocketId,
    required bool includeProjectedRecurring,
  }) async {
    final budgetMonth = DateTime(
      periodMonth.year,
      periodMonth.month,
      1,
    ).toIso8601String().substring(0, 10);
    final key = periodKey(
      userId: userId,
      scope: scope,
      householdId: householdId,
      budgetMonth: budgetMonth,
      pocketId: pocketId,
      includeProjectedRecurring: includeProjectedRecurring,
    );
    try {
      final response = await _rpc('get_pocket_period_members_v1', {
        'p_user_id': userId,
        'p_scope': scope,
        'p_household_id': householdId,
        'p_budget_month': budgetMonth,
        'p_pocket_id': pocketId,
        'p_include_projected_recurring': includeProjectedRecurring,
      });
      if (response is! Map) throw const FormatException('members');
      final members = PocketPeriodMembers.fromJson(
        Map<String, dynamic>.from(response),
      );
      _lastGood.remove(key);
      _lastGood[key] = members;
      while (_lastGood.length > maxEntries) {
        _lastGood.remove(_lastGood.keys.first);
      }
      return PocketPeriodMembersRead(
        members: members,
        source: PocketDetailMembershipSource.server,
      );
    } catch (_) {
      final cached = _lastGood[key];
      return PocketPeriodMembersRead(
        members: cached,
        source: cached == null
            ? PocketDetailMembershipSource.local
            : PocketDetailMembershipSource.cached,
      );
    }
  }

  void clear() => _lastGood.clear();
}
