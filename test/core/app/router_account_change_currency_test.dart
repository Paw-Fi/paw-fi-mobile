import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart'
    show sharedPreferencesProvider;
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'first', email: 'first@example.com');

  void become(AppUser user) => state = user;
}

class _Initialization extends AppInitializationV2 {
  @override
  AppInitializationState build() =>
      const AppInitializationState(state: AppInitState.initialized);

  @override
  Future<void> onLogout({void Function()? guard}) async {}

  @override
  void reset() {}
}

final _routerNotifierProvider = Provider((ref) => RouterNotifier(ref));

const _nobody = AppUser(uid: '', email: '');
const _second = AppUser(uid: 'second', email: 'second@example.com');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final (name, steps) in [
    ('signs out and another one signs in', [_nobody, _second]),
    ('is replaced at once', [_second]),
  ]) {
    test('no currency of an account stays when it $name', () async {
      SharedPreferences.setMockInitialValues({
        'selected_currency': 'EUR',
        'selected_currencies': ['EUR', 'THB'],
        'currency_order': 'THB,EUR',
        'currency_filter_v1:first:personal': ['EUR', 'THB'],
      });
      final preferences = await SharedPreferences.getInstance();
      final service = CurrencyPreferenceService(preferences: preferences);
      expect(await service.getSelectedCurrency(), 'EUR');
      expect(await service.getSelectedCurrencies(), ['EUR', 'THB']);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          appInitializationV2Provider.overrideWith(_Initialization.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          currencyPreferenceServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);
      container.read(_routerNotifierProvider);

      final auth = container.read(authProvider.notifier) as _Auth;
      for (final user in steps) {
        auth.become(user);
      }
      await pumpEventQueue();

      expect(await service.getSelectedCurrency(), isNull);
      expect(await service.getSelectedCurrencies(), isNull);
      expect(await service.getCurrencyOrder(), isNull);
      // The first account finds its own choice for the Space again.
      expect(service.getSpaceSelection('first', null), ['EUR', 'THB']);
    });
  }

  test(
    'the same account keeps its currencies when its session renews',
    () async {
      SharedPreferences.setMockInitialValues({'selected_currency': 'EUR'});
      final preferences = await SharedPreferences.getInstance();
      final service = CurrencyPreferenceService(preferences: preferences);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          appInitializationV2Provider.overrideWith(_Initialization.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          currencyPreferenceServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);
      container.read(_routerNotifierProvider);

      (container.read(authProvider.notifier) as _Auth).become(
        const AppUser(
          uid: 'first',
          email: 'first@example.com',
          displayName: 'First',
        ),
      );
      await pumpEventQueue();

      expect(await service.getSelectedCurrency(), 'EUR');
    },
  );
}
