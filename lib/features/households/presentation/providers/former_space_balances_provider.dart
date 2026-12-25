import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/data/services/household_service.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';

/// Balances the user still has in Spaces they left or were removed from.
/// A refresh keeps the previous list visible.
final formerSpaceBalancesProvider =
    FutureProvider.autoDispose<List<FormerSpaceBalance>>((ref) async {
      final userId = ref.watch(authProvider.select((user) => user.uid));
      if (userId.isEmpty) return const <FormerSpaceBalance>[];
      final rows = await ref
          .read(supabaseClientProvider)
          .rpc('households_get_former_space_balances_v1');
      return parseFormerSpaceBalances(rows);
    });

/// The user's payments, in any Space, that the server has not answered yet and
/// those held because it did not record them.
final openSettlementsProvider =
    FutureProvider.autoDispose<List<LocalMutationOutboxData>>((ref) async {
      final userId = ref.watch(authProvider.select((user) => user.uid));
      if (userId.isEmpty) return const <LocalMutationOutboxData>[];
      final database = await ref.watch(localDatabaseProvider.future);
      return database.getOpenSettlements(userId);
    });

/// Payments an earlier build stored on this device, which nobody can be
/// proven to have recorded.
final settlementsWithoutOwnerProvider =
    FutureProvider.autoDispose<List<SettlementWithoutOwner>>((ref) async {
      final userId = ref.watch(authProvider.select((user) => user.uid));
      if (userId.isEmpty) return const <SettlementWithoutOwner>[];
      final database = await ref.watch(localDatabaseProvider.future);
      return database.getSettlementsWithoutOwner(userId);
    });

/// Records that the whole balance was paid, bound to the confirmed snapshot.
/// The server is the authority: a changed balance answers snapshotConflict
/// and nothing is recorded; a replay with the same [clientMutationId]
/// returns the first answer.
Future<SettlementWriteStatusV2> settleFormerSpaceBalance(
  HouseholdService service,
  FormerSpaceBalance balance, {
  required String clientMutationId,
}) async {
  final result = await service.settleAmountAndNotifyV2(
    householdId: balance.householdId,
    memberUserId: balance.otherUserId,
    mode: 'both',
    amountCents: balance.amountCents,
    currency: balance.currency,
    expectedSnapshotToken: balance.snapshotToken,
    clientMutationId: clientMutationId,
  );
  return SettlementWriteResultV2.fromJson(result).status;
}
