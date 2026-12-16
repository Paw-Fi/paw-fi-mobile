import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/utils/household_member_permissions.dart';

void main() {
  group('canManageSpaceTransaction', () {
    final members = [
      _member('owner', HouseholdRole.owner),
      _member('admin', HouseholdRole.admin),
      _member('member', HouseholdRole.member),
      _member('other', HouseholdRole.member),
    ];
    bool? check(String user, String? creator, {String? space = 'space_1'}) =>
        canManageSpaceTransaction(
          currentUserId: user,
          transactionUserId: creator,
          householdId: space,
          members: members,
        );

    test('the creator, the Space owner and admins may manage it', () {
      expect(check('member', 'member'), isTrue);
      expect(check('owner', 'other'), isTrue);
      expect(check('admin', 'other'), isTrue);
    });

    test('an ordinary member may not manage another member\'s expense', () {
      expect(check('member', 'other'), isFalse);
      expect(check('member', 'owner'), isFalse);
    });

    test('personal transactions are always the user\'s own', () {
      expect(check('member', 'other', space: null), isTrue);
      expect(check('member', 'other', space: ' '), isTrue);
    });

    test('an unknown role or creator is left to the server', () {
      expect(
        canManageSpaceTransaction(
          currentUserId: 'member',
          transactionUserId: 'other',
          householdId: 'space_1',
          members: null,
        ),
        isNull,
      );
      expect(check('member', null), isNull);
      expect(check('stranger', 'other'), isNull);
    });
  });

  test('only owners and admins can manage members and create invitations', () {
    expect(
      canManageHouseholdMembers(
        currentUserId: 'owner',
        currentUserMember: _member('owner', HouseholdRole.owner),
      ),
      isTrue,
    );
    expect(
      canManageHouseholdMembers(
        currentUserId: 'admin',
        currentUserMember: _member('admin', HouseholdRole.admin),
      ),
      isTrue,
    );
    expect(
      canManageHouseholdMembers(
        currentUserId: 'member',
        currentUserMember: _member('member', HouseholdRole.member),
      ),
      isFalse,
    );
  });

  test('admin can manage members but cannot manage owner or another admin', () {
    expect(
      canManageHouseholdMember(
        currentUserRole: HouseholdRole.admin,
        currentUserId: 'admin_1',
        member: _member('member', HouseholdRole.member),
      ),
      isTrue,
    );
    expect(
      canManageHouseholdMember(
        currentUserRole: HouseholdRole.admin,
        currentUserId: 'admin_1',
        member: _member('admin_2', HouseholdRole.admin),
      ),
      isFalse,
    );
    expect(
      canManageHouseholdMember(
        currentUserRole: HouseholdRole.admin,
        currentUserId: 'admin_1',
        member: _member('owner', HouseholdRole.owner),
      ),
      isFalse,
    );
  });

  test('only the owner can remove members', () {
    expect(
      canRemoveHouseholdMember(
        currentUserRole: HouseholdRole.owner,
        currentUserId: 'owner',
        member: _member('member', HouseholdRole.member),
      ),
      isTrue,
    );
    expect(
      canRemoveHouseholdMember(
        currentUserRole: HouseholdRole.owner,
        currentUserId: 'owner',
        member: _member('admin', HouseholdRole.admin),
      ),
      isTrue,
    );
    // The database refuses an admin's delete without an error.
    expect(
      canRemoveHouseholdMember(
        currentUserRole: HouseholdRole.admin,
        currentUserId: 'admin',
        member: _member('member', HouseholdRole.member),
      ),
      isFalse,
    );
    expect(
      canRemoveHouseholdMember(
        currentUserRole: HouseholdRole.owner,
        currentUserId: 'owner',
        member: _member('owner', HouseholdRole.owner),
      ),
      isFalse,
    );
  });

  test('an invite can be revoked by an admin or the original inviter', () {
    final invite = _invite(inviterId: 'inviter');

    expect(
      canRevokeHouseholdInvite(
        canManageMembers: true,
        invite: invite,
        currentUserId: 'admin',
      ),
      isTrue,
    );
    expect(
      canRevokeHouseholdInvite(
        canManageMembers: false,
        invite: invite,
        currentUserId: 'inviter',
      ),
      isTrue,
    );
    expect(
      canRevokeHouseholdInvite(
        canManageMembers: false,
        invite: invite,
        currentUserId: 'member',
      ),
      isFalse,
    );
  });
}

HouseholdMember _member(String userId, HouseholdRole role) {
  final now = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: 'member_$userId',
    householdId: 'household_1',
    userId: userId,
    role: role,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

HouseholdInvite _invite({required String inviterId}) {
  final now = DateTime(2026, 1, 1);
  return HouseholdInvite(
    id: 'invite_1',
    token: 'token',
    householdId: 'household_1',
    inviterId: inviterId,
    status: InviteStatus.pending,
    createdAt: now,
    updatedAt: now,
  );
}
