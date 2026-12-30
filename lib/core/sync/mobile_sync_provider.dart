import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/sync/derived_cache_purge.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pulls server changes into the local store and verifies each Space.
final mobileSyncServiceProvider = FutureProvider<MobileSyncService>((
  ref,
) async {
  final database = await ref.watch(localDatabaseProvider.future);
  return MobileSyncService(
    database: database,
    fetchPage: supabaseMobileSyncPullFetcher,
    fetchIndex: supabaseMobileSyncIndexFetcher,
    fetchRows: supabaseMobileSyncRowsFetcher,
    dropStoredViews: (householdId) async {
      final preferences = await SharedPreferences.getInstance();
      await (householdId == null
          ? purgeTransactionDerivedCaches(preferences)
          : purgeTransactionDerivedCachesForHousehold(
              preferences,
              householdId,
            ));
    },
  );
});
