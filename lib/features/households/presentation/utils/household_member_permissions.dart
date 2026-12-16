import '../../domain/entities/household.dart';

bool canManageHouseholdMembers({
  required String? currentUserId,
  required HouseholdMember? currentUserMember,
}) {
  if (currentUserId == null) return false;

  return currentUserMember?.role == HouseholdRole.owner ||
      currentUserMember?.role == HouseholdRole.admin;
}

bool canManageHouseholdMember({
  required HouseholdRole currentUserRole,
  required HouseholdMember member,
  required String? currentUserId,
}) {
  if (member.userId == currentUserId || member.role == HouseholdRole.owner) {
    return false;
  }

  return currentUserRole == HouseholdRole.owner ||
      (currentUserRole == HouseholdRole.admin &&
          member.role == HouseholdRole.member);
}

/// Only the Space owner may remove members, as the database allows. Admins
/// may change roles but not remove anyone.
bool canRemoveHouseholdMember({
  required HouseholdRole currentUserRole,
  required HouseholdMember member,
  required String? currentUserId,
}) {
  return currentUserRole == HouseholdRole.owner &&
      member.userId != currentUserId &&
      member.role != HouseholdRole.owner;
}

bool canRevokeHouseholdInvite({
  required bool canManageMembers,
  required HouseholdInvite invite,
  required String? currentUserId,
}) {
  return canManageMembers || invite.inviterId == currentUserId;
}

/// Whether the signed-in user may edit or delete a transaction: anyone on
/// their own or personal transactions; on another member's Space transaction
/// only the Space owner or an admin (the server enforces the same rule).
/// Null while that cannot be known yet; the server then decides.
bool? canManageSpaceTransaction({
  required String? currentUserId,
  required String? transactionUserId,
  required String? householdId,
  required List<HouseholdMember>? members,
}) {
  if (householdId == null || householdId.trim().isEmpty) return true;
  if (currentUserId == null ||
      currentUserId.isEmpty ||
      transactionUserId == null ||
      transactionUserId.isEmpty) {
    return null;
  }
  if (transactionUserId == currentUserId) return true;
  if (members == null) return null;
  for (final member in members) {
    if (member.userId == currentUserId) {
      return member.role == HouseholdRole.owner ||
          member.role == HouseholdRole.admin;
    }
  }
  return null;
}
