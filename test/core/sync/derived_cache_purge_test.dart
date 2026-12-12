import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/sync/derived_cache_purge.dart';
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
