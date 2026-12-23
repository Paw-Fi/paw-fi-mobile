import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'viewer', email: 'viewer@example.com');
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

Household _space(String id, String currency, {bool isPrivate = false}) =>
    Household(
      id: id,
      name: id,
      ownerId: 'viewer',
      currency: currency,
      isPortfolio: isPrivate,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  test('home filter keeps primary currency separate from selected currencies',
      () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(homeFilterProvider.notifier);

    notifier.setSelectedCurrency('USD');
    notifier.setSelectedCurrencies(['usd', 'EUR', 'usd', '']);

    final state = container.read(homeFilterProvider);
    expect(state.selectedCurrency, 'USD');
    expect(state.selectedCurrencies, ['USD', 'EUR']);
    expect(state.allowsCurrency('EUR'), isTrue);
    expect(state.allowsCurrency('JPY'), isFalse);
  });

  test('a currency the app shows by itself never replaces the one picked', () {
    final container = ProviderContainer(overrides: [
      appPreferredCurrencyProvider.overrideWithValue('JPY'),
      activeCurrencyFilterSpaceProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final notifier = container.read(homeFilterProvider.notifier)
      ..setAccountDefaults(
        HomeFilterState(selectedCurrency: 'EUR', hasExplicitCurrency: true),
      )
      // As after a bank sync.
      ..bootstrapSelectedCurrency('GBP');
    expect(container.read(homeFilterProvider).selectedCurrency, 'GBP');
    expect(container.read(chosenHomeCurrencyProvider), 'EUR');
    // An account-wide pick counts at once, though GBP is still shown.
    notifier.setAccountDefaults(
      HomeFilterState(selectedCurrency: 'JPY', hasExplicitCurrency: true),
    );
    expect(container.read(homeFilterProvider).selectedCurrency, 'GBP');
    expect(container.read(chosenHomeCurrencyProvider), 'JPY');
    notifier.setSelectedCurrency('CAD');
    expect(container.read(chosenHomeCurrencyProvider), 'CAD');
  });

  test('a manual entry starts in the chosen currency, or in a marked USD', () {
    ({String code, bool isFallback}) entry(String? preferred) {
      final container = ProviderContainer(overrides: [
        appPreferredCurrencyProvider.overrideWithValue(preferred),
        activeCurrencyFilterSpaceProvider.overrideWithValue(null),
      ]);
      addTearDown(container.dispose);
      container
          .read(homeFilterProvider.notifier)
          .setAccountDefaults(HomeFilterState(selectedCurrency: 'USD'));
      // Its wallets are those of the currency it starts in.
      expect(
        container
            .read(newEntryCurrencyFilterProvider)
            .allowsCurrency(preferred ?? 'USD'),
        isTrue,
      );
      return container.read(newEntryCurrencyProvider);
    }

    expect(entry(null), (code: 'USD', isFallback: true));
    expect(entry('EUR'), (code: 'EUR', isFallback: false));
    expect(entry('USD'), (code: 'USD', isFallback: false));
  });

  test('a currency counts as chosen only when its user or the Space set it',
      () {
    String? chosen({
      HomeFilterState? account,
      String? preferred,
      String? spaceCurrency,
    }) {
      final container = ProviderContainer(overrides: [
        appPreferredCurrencyProvider.overrideWithValue(preferred),
        activeCurrencyFilterSpaceProvider.overrideWithValue(
          spaceCurrency == null
              ? null
              : (
                  scope: (userId: 'viewer', spaceId: 'space'),
                  defaultCurrency: spaceCurrency,
                ),
        ),
      ]);
      addTearDown(container.dispose);
      if (account != null) {
        container.read(homeFilterProvider.notifier).setAccountDefaults(account);
      }
      return container.read(chosenHomeCurrencyProvider);
    }

    expect(chosen(), isNull);
    // The start-up fallback when nothing is saved anywhere.
    expect(
      chosen(account: HomeFilterState(selectedCurrency: 'USD')),
      isNull,
    );
    expect(
      chosen(
        account: HomeFilterState(
          selectedCurrency: 'usd',
          hasExplicitCurrency: true,
        ),
      ),
      'USD',
    );
    expect(chosen(preferred: 'JPY'), 'JPY');
    // The profile got its currency after start-up; the fallback is no choice.
    expect(
      chosen(
        account: HomeFilterState(selectedCurrency: 'USD'),
        preferred: 'EUR',
      ),
      'EUR',
    );
    expect(
      chosen(
        account: HomeFilterState(selectedCurrency: 'JPY'),
        preferred: 'JPY',
      ),
      'JPY',
    );
    expect(
      chosen(
        account: HomeFilterState(selectedCurrency: 'CAD'),
        spaceCurrency: 'CAD',
      ),
      'CAD',
    );
  });

  test('restores Personal and individual Space filters on switch and restart',
      () async {
    SharedPreferences.setMockInitialValues({'moneko_view_mode': 'personal'});
    final prefs = await SharedPreferences.getInstance();
    final spaces = [
      _space('travel', 'JPY', isPrivate: true),
      _space('family', 'USD'),
      _space('friends', 'CAD'),
    ];

    ProviderContainer openApp() => ProviderContainer(overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          currencyPreferenceServiceProvider.overrideWithValue(
            CurrencyPreferenceService(preferences: prefs),
          ),
          householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
          preloadedUserHouseholdsProvider('viewer')
              .overrideWith((ref) => spaces),
        ]);

    final app = openApp();
    addTearDown(app.dispose);
    final filter = app.read(homeFilterProvider.notifier);
    final mode = app.read(viewModeProvider.notifier);
    final selection = app.read(selectedHouseholdProvider.notifier);
    filter.setAccountDefaults(HomeFilterState(
      selectedCurrency: 'EUR',
      selectedCurrencies: ['EUR', 'GBP'],
      hasExplicitCurrency: true,
    ));

    Future<void> save(String primary, List<String> currencies) =>
        filter.saveSpaceSelection(
          app.read(activeCurrencyFilterSpaceProvider)?.scope,
          primary,
          currencies,
        );

    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies,
        ['EUR', 'GBP']);
    await save('EUR', ['EUR', 'CHF']);

    await selection.selectHousehold('travel');
    mode.setMode(ViewMode.household);
    expect(app.read(homeFilterProvider).selectedCurrency, 'JPY');
    await save('SGD', ['JPY', 'SGD']);

    await selection.selectHousehold('family');
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies, ['USD']);
    await save('USD', ['USD', 'MXN']);

    await selection.selectHousehold('friends');
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies, ['CAD']);
    await save('AUD', ['AUD']);

    await selection.selectHousehold('family');
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies,
        ['USD', 'MXN']);
    filter.restrictToPrimaryCurrency(true);
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies, ['USD']);

    await selection.selectHousehold('travel');
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies, ['SGD']);
    filter.restrictToPrimaryCurrency(false);
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies,
        ['SGD', 'JPY']);

    mode.setPersonalMode();
    expect(app.read(homeFilterProvider).normalizedSelectedCurrencies,
        ['EUR', 'CHF']);

    final restarted = openApp();
    addTearDown(restarted.dispose);
    expect(restarted.read(homeFilterProvider).normalizedSelectedCurrencies,
        ['EUR', 'CHF']);
    restarted.read(viewModeProvider.notifier).setMode(ViewMode.household);
    expect(restarted.read(homeFilterProvider).normalizedSelectedCurrencies,
        ['SGD', 'JPY']);
    await restarted.read(selectedHouseholdProvider.notifier).selectHousehold(
          'friends',
        );
    expect(restarted.read(homeFilterProvider).selectedCurrency, 'AUD');
  });
}
