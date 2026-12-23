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

  // A saved USD would look like a choice and be used for documents that name
  // no currency.
  for (final (stored, isSaved) in [(null, false), ('EUR', true)]) {
    test('start-up saves a missing preferred currency only when its user chose '
        'one (chosen: $stored)', () async {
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
      final checked = Completer<void>();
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
          } else if (path.endsWith('/user_contacts')) {
            if (!checked.isCompleted) checked.complete();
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

      container.listen(appInitializationV2Provider, (_, _) {});
      await checked.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(saved, isSaved ? [stored] : isEmpty);
      expect(await CurrencyPreferenceService().getSelectedCurrency(), stored);
      // Screens still show the fallback.
      expect(
        container.read(homeFilterProvider).selectedCurrency,
        stored ?? 'USD',
      );
    });
  }
}
