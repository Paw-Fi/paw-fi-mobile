import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/sync/mobile_delta_sync_service.dart';
import 'package:moneko/core/sync/mobile_scope_sync_service.dart';

final mobileDeltaSyncServiceProvider =
    FutureProvider<MobileDeltaSyncService>((ref) async {
  final database = await ref.watch(localDatabaseProvider.future);
  return MobileDeltaSyncService(
    database: database,
    fetchDelta: mobileDeltaFetcherWithFallback(
      preferred:
          supabaseMobileDeltaFetcher(rpcName: mobileDeltaPreferredRpcName),
      fallback: supabaseMobileDeltaFetcher(),
    ),
    overlap: const Duration(minutes: 2),
    fetchTransferDelta:
        supabaseMobileDeltaFetcher(rpcName: mobileTransferDeltaRpcName),
  );
});

/// Compares each Space's local copy with the server after a delta pull.
final mobileScopeSyncServiceProvider =
    FutureProvider<MobileScopeSyncService>((ref) async {
  final database = await ref.watch(localDatabaseProvider.future);
  final delta = await ref.watch(mobileDeltaSyncServiceProvider.future);
  return MobileScopeSyncService(
    database: database,
    fetchManifest: supabaseMobileSyncManifestFetcher,
    fetchScopeIds: supabaseMobileSyncScopeIdsFetcher,
    fetchTransactions: supabaseMobileSyncTransactionsFetcher,
    pullAllTransfers: ({required userId}) =>
        delta.pullAllTransfers(userId: userId),
  );
});
