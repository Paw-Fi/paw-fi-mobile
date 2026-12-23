import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/services/init_cache_manager.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'user@example.com');
}

class _Repository implements HouseholdRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Only its user picking one saves a preferred currency: the fallback is no
  // choice, and the one kept on this device may be another account's.
  for (final stored in [null, 'EUR']) {
    test('start-up never saves a preferred currency by itself (on this device: '
        '$stored)', () async {
      SharedPreferences.setMockInitialValues({'selected_currency': ?stored});
      PackageInfo.setMockInitialValues(
        appName: 'Moneko',
        packageName: 'moneko',
        version: '1',
        buildNumber: '1',
        buildSignature: 'test',
      );
      InitCacheManagerProvider.reset();
      final preferences = await SharedPreferences.getInstance();
      final saved = <Object?>[];
      await Supabase.initialize(
        url: 'https://example.test',
        anonKey: 'test-key',
        httpClient: MockClient((request) async {
          final path = request.url.path;
          Object? reply = <Object?>[];
          if (path.endsWith('/initialize_app_v2')) {
            reply = {
              'user_contact': {'id': 'contact', 'user_id': 'u1'},
              'households': <Object?>[],
            };
          } else if (path.endsWith('/update-preferred-currency')) {
            saved.add((jsonDecode(request.body) as Map)['currency']);
            reply = {'ok': true};
          }
          return http.Response(
            jsonEncode(reply),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          householdRepositoryProvider.overrideWithValue(_Repository()),
          preloadedUserHouseholdsProvider('u1').overrideWith((ref) => const []),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await Supabase.instance.dispose();
        InitCacheManagerProvider.reset();
      });

      final loaded = Completer<void>();
      container.listen(appInitializationV2Provider, (_, next) {
        if (next.data != null && !loaded.isCompleted) loaded.complete();
      });
      await loaded.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(saved, isEmpty);
      expect(await CurrencyPreferenceService().getSelectedCurrency(), stored);
      // Screens still show the fallback.
      expect(
        container.read(homeFilterProvider).selectedCurrency,
        stored ?? 'USD',
      );
    });
  }
}
