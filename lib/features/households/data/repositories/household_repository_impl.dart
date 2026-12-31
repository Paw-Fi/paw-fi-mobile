import '../../domain/repositories/household_repository.dart';
import '../../domain/entities/household.dart';
import '../../domain/entities/expense_split.dart';
import '../../domain/entities/shared_budget.dart';
import '../services/household_service.dart';

/// Implementation of household repository using Supabase
class HouseholdRepositoryImpl implements HouseholdRepository {
  final HouseholdService _service;

  HouseholdRepositoryImpl(this._service);

  @override
  Future<List<Household>> getUserHouseholds(String userId) async {
    final data = await _service.getUserHouseholds(userId);
    return data.map((json) => Household.fromJson(json)).toList();
  }

  @override
  Future<Household?> getHousehold(String householdId) async {
    final data = await _service.getHousehold(householdId);
    return data != null ? Household.fromJson(data) : null;
  }

  @override
  Future<Household> createHousehold({
    required String name,
    required String currency,
    String? coverImageUrl,
    String? themeColor,
    bool isPortfolio = false,
    bool? autoSplitEnabled,
  }) async {
    final data = await _service.createHousehold(
      name: name,
      currency: currency,
      coverImageUrl: coverImageUrl,
      themeColor: themeColor,
      isPortfolio: isPortfolio,
      autoSplitEnabled: autoSplitEnabled,
    );
    return Household.fromJson(data);
  }

  @override
  Future<Household> updateHousehold({
    required String householdId,
    String? name,
    String? coverImageUrl,
    String? themeColor,
    bool? isPortfolio,
    bool? autoSplitEnabled,
    Map<String, dynamic>? autoSplitConfig,
    bool updateAutoSplitConfig = false,
  }) async {
    final data = await _service.updateHousehold(
      householdId: householdId,
      name: name,
      coverImageUrl: coverImageUrl,
      themeColor: themeColor,
      isPortfolio: isPortfolio,
      autoSplitEnabled: autoSplitEnabled,
      autoSplitConfig: autoSplitConfig,
      updateAutoSplitConfig: updateAutoSplitConfig,
    );
    return Household.fromJson(data);
  }

  @override
  Future<void> deleteHousehold(String householdId) async {
    await _service.deleteHousehold(householdId);
  }

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async {
    final data = await _service.getHouseholdMembers(householdId);
    return data.map((json) => HouseholdMember.fromJson(json)).toList();
  }

  @override
  Future<void> removeMember(String memberId) async {
    await _service.removeMember(memberId);
  }

  @override
  Future<void> updateMemberRole(String memberId, HouseholdRole role) async {
    await _service.updateMemberRole(memberId, role.name);
  }

  @override
  Future<void> leaveHousehold(String householdId) async {
    await _service.leaveHousehold(householdId);
  }

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async {
    final data = await _service.getHouseholdInvites(householdId);
    return data.map((json) => HouseholdInvite.fromJson(json)).toList();
  }

  @override
  Future<String> createInvite({
    required String householdId,
    String? invitedEmail,
    String? personalMessage,
    String? inviterName,
    String? householdName,
    int expiresInDays = 7,
    bool isReusable = false,
    HouseholdRole invitedRole = HouseholdRole.admin,
    void Function()? onEmailNotSent,
  }) async {
    return await _service.createInvite(
      householdId: householdId,
      invitedEmail: invitedEmail,
      personalMessage: personalMessage,
      inviterName: inviterName,
      householdName: householdName,
      expiresInDays: expiresInDays,
      isReusable: isReusable,
      invitedRole: invitedRole,
      onEmailNotSent: onEmailNotSent,
    );
  }

  @override
  Future<Map<String, dynamic>> validateInvite(String token) async {
    return await _service.validateInvite(token);
  }

  @override
  Future<Map<String, dynamic>> acceptInvite(String token) async {
    return await _service.acceptInvite(token);
  }

  @override
  Future<void> revokeInvite({String? inviteId, String? token}) async {
    await _service.revokeInvite(inviteId: inviteId, token: token);
  }

  @override
  Future<List<ExpenseSplitGroup>> getHouseholdSplits({
    required String householdId,
    String? startDate,
    String? endDate,
  }) async {
    final data = await _service.getHouseholdSplits(
      householdId: householdId,
      startDate: startDate,
      endDate: endDate,
    );
    return data.map((json) => ExpenseSplitGroup.fromJson(json)).toList();
  }

  @override
  Future<List<SharedBudget>> getHouseholdBudgets(String householdId) async {
    final data = await _service.getHouseholdBudgets(householdId);
    return data.map((json) => SharedBudget.fromJson(json)).toList();
  }
}
