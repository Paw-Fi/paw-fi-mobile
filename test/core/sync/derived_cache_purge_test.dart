import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/derived_cache_purge.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const household = 'house-1';
  const other = 'house-2';

  Map<String, Object> stored() => {
    'households:settlement-payments:v2:$household:user-1': '[]',
    'households:settlement-payments:v2:$other:user-1': '[]',
    'households:splits:v3:$household:user-1:<all>': '[]',
    'households:summary:v2:$household:user-1:EUR:a:b': '{}',
    'households:members:v1:$household': '[]',
    'unrelated': 'kept',
  };

  test(
    'the full purge removes settlement history with the other caches',
    () async {
      SharedPreferences.setMockInitialValues(stored());
      final preferences = await SharedPreferences.getInstance();

      await purgeTransactionDerivedCaches(preferences);

      expect(preferences.getKeys(), {
        'households:members:v1:$household',
        'unrelated',
      });
    },
  );

  test('the sync of the app drops the views of one Space, or all', () async {
    SharedPreferences.setMockInitialValues(stored());
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [localDatabaseProvider.overrideWith((ref) async => database)],
    );
    addTearDown(container.dispose);
    final sync = await container.read(mobileSyncServiceProvider.future);
    final preferences = await SharedPreferences.getInstance();

    await sync.dropStoredViews(household);
    expect(preferences.getKeys(), {
      'households:settlement-payments:v2:$other:user-1',
      'households:members:v1:$household',
      'unrelated',
    });

    await sync.dropStoredViews(null);
    expect(preferences.getKeys(), {
      'households:members:v1:$household',
      'unrelated',
    });
  });

  test('a Space purge removes only that Space settlement history', () async {
    SharedPreferences.setMockInitialValues(stored());
    final preferences = await SharedPreferences.getInstance();

    await purgeTransactionDerivedCachesForHousehold(preferences, household);

    expect(preferences.getKeys(), {
      'households:settlement-payments:v2:$other:user-1',
      'households:members:v1:$household',
      'unrelated',
    });
  });
}
