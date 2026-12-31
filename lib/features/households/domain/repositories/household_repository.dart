import '../entities/household.dart';
import '../entities/expense_split.dart';
import '../entities/shared_budget.dart';

/// Repository interface for household operations
abstract class HouseholdRepository {
  // Household CRUD
  Future<List<Household>> getUserHouseholds(String userId);
  Future<Household?> getHousehold(String householdId);
  Future<Household> createHousehold({
    required String name,
    required String currency,
    String? coverImageUrl,
    String? themeColor,
    bool isPortfolio = false,
    bool? autoSplitEnabled,
  });
  Future<Household> updateHousehold({
    required String householdId,
    String? name,
    String? coverImageUrl,
    String? themeColor,
    bool? isPortfolio,
    bool? autoSplitEnabled,
    Map<String, dynamic>? autoSplitConfig,
    bool updateAutoSplitConfig = false,
  });
  Future<void> deleteHousehold(String householdId);

  // Members
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId);
  Future<void> removeMember(String memberId);
  Future<void> updateMemberRole(String memberId, HouseholdRole role);
  Future<void> leaveHousehold(String householdId);

  // Invites
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId);
  Future<String> createInvite({
    required String householdId,
    String? invitedEmail,
    String? personalMessage,
    String? inviterName,
    String? householdName,
    int expiresInDays,
    bool isReusable = false,
    HouseholdRole invitedRole = HouseholdRole.admin,
    void Function()? onEmailNotSent,
  });
  Future<Map<String, dynamic>> validateInvite(String token);
  Future<Map<String, dynamic>> acceptInvite(String token);
  Future<void> revokeInvite({String? inviteId, String? token});

  // Splits
  Future<List<ExpenseSplitGroup>> getHouseholdSplits({
    required String householdId,
    String? startDate,
    String? endDate,
  });
  // Budgets
  Future<List<SharedBudget>> getHouseholdBudgets(String householdId);
}
