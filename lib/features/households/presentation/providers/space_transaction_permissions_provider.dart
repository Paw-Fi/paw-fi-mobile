import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/utils/household_member_permissions.dart';

/// A transaction's Space and the member who recorded it.
typedef SpaceTransactionOwnership = ({
  String? householdId,
  String? transactionUserId,
});

SpaceTransactionOwnership spaceTransactionOwnershipOf(ExpenseEntry entry) =>
    (householdId: entry.householdId, transactionUserId: entry.userId);

/// Whether the signed-in user may edit or delete the transaction (see
/// [canManageSpaceTransaction]); null while the Space role is loading.
final canManageSpaceTransactionProvider = Provider.autoDispose
    .family<bool?, SpaceTransactionOwnership>((ref, ownership) {
      final currentUserId = ref.watch(authProvider.select((user) => user.uid));
      final householdId = ownership.householdId?.trim();
      final needsRole =
          householdId != null &&
          householdId.isNotEmpty &&
          ownership.transactionUserId != null &&
          ownership.transactionUserId != currentUserId;
      return canManageSpaceTransaction(
        currentUserId: currentUserId,
        transactionUserId: ownership.transactionUserId,
        householdId: householdId,
        members: needsRole
            ? ref.watch(householdMembersProvider(householdId)).valueOrNull
            : null,
      );
    });
