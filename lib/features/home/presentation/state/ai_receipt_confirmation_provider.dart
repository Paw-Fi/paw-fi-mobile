import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';

/// Pockets the server confirmed for saves made with an explicit Pocket, by
/// the save's local (optimistic) id. Kept in memory: only the receipt shown
/// right after logging reads it.
final confirmedSavePocketsProvider = StateProvider<Map<String, String>>(
  (ref) => const {},
);

const _maxConfirmedSavePockets = 50;

/// The Pocket a save response confirms the expense was added to: only an
/// inclusion in the Pocket the request asked for.
String? confirmedSavePocketId(
  Map<String, dynamic> response,
  Object? requestedPocketId,
) {
  final assignment = response['pocketAssignment'];
  if (requestedPocketId is! String ||
      requestedPocketId.isEmpty ||
      assignment is! Map) {
    return null;
  }
  return assignment['pocketId'] == requestedPocketId &&
          assignment['state'] == 'include'
      ? requestedPocketId
      : null;
}

void recordConfirmedSavePocket(
  Ref ref, {
  required String localId,
  required String pocketId,
}) {
  ref.read(confirmedSavePocketsProvider.notifier).update((current) {
    final next = <String, String>{...current}..remove(localId);
    while (next.length >= _maxConfirmedSavePockets) {
      next.remove(next.keys.first);
    }
    return {...next, localId: pocketId};
  });
}

/// What the server saved for a logged item: its wallet, and the Pocket it
/// confirmed. Null while the save is still pending.
typedef AiReceiptConfirmation = ({String? walletId, String? pocketId});

final aiReceiptConfirmationProvider = FutureProvider.autoDispose
    .family<AiReceiptConfirmation?, String>((ref, localId) async {
      ref.watch(localTransactionRevisionProvider);
      final pocketId = ref.watch(
        confirmedSavePocketsProvider.select((pockets) => pockets[localId]),
      );
      final database = await ref.watch(localDatabaseProvider.future);
      final row = await database.getTransactionByIdOrClientRecordId(
        localId,
        visibleOnly: true,
      );
      // Reconciled: the local row was replaced by the server's.
      if (row == null || row.id == localId) return null;
      return (walletId: row.walletId, pocketId: pocketId);
    });
