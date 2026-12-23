import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/widgets/home_header_sliver.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Repository extends Mock implements HouseholdRepository {}

class _Database extends Mock implements MonekoDatabase {}

class _Auth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'export-user', email: 'user@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref);

  @override
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {}
}

void main() {
  for (final failLocally in [true, false]) {
    testWidgets(
        'dismisses export progress and reports a ${failLocally ? 'local' : 'remote'} read failure',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final database = _Database();
      when(() => database.getActiveTransactionTombstoneIds(
          userId: 'export-user',
          includeAllHouseholds: true)).thenAnswer((_) async => {});
      when(() => database.getPendingOwnedTransactions(userId: 'export-user'))
          .thenAnswer((_) async => []);
      var expenseReads = 0;
      final client = SupabaseClient('https://example.test', 'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/expenses')) expenseReads++;
        return http.Response('{"message":"read failed","code":"XX000"}', 500,
            headers: {'content-type': 'application/json'}, request: request);
      }));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(_Repository()),
          supabaseClientProvider.overrideWithValue(client),
          preloadedUserHouseholdsProvider('export-user')
              .overrideWith((_) => []),
          userProfileProvider('export-user').overrideWith((_) async => null),
          selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
          financialMonthStartDayProvider.overrideWithValue(1),
          homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
          mainShellTabIndexProvider.overrideWith((_) => 1),
          localDatabaseProvider.overrideWith((_) async {
            if (failLocally) throw StateError('Local read failed');
            return database;
          }),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: HomeHeaderSliver()),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export transactions'));
      await tester.pumpAndSettle();
      final submit = find.text('Export transactions').last;
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(HomeHeaderSliver));
      expect(find.text(AppLocalizations.of(context)!.anUnexpectedErrorOccurred),
          findsOneWidget);
      expect(find.byType(BlockingProcessingDialog), findsNothing);
      expect(expenseReads, failLocally ? 0 : 1);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a synced bank account shows its currency without choosing it',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdRepositoryProvider.overrideWithValue(_Repository()),
        supabaseClientProvider.overrideWithValue(SupabaseClient(
          'https://example.test',
          'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((request) async =>
              http.Response('{}', 500, request: request)),
        )),
        preloadedUserHouseholdsProvider('export-user').overrideWith((_) => []),
        userProfileProvider('export-user').overrideWith((_) async => null),
        analyticsProvider.overrideWith(_Analytics.new),
        activeCurrencyFilterSpaceProvider.overrideWithValue(null),
        appPreferredCurrencyProvider.overrideWithValue(null),
        mainShellTabIndexProvider.overrideWith((_) => 1),
        localDatabaseProvider.overrideWith((_) async => _Database()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: HomeHeaderSliver()),
      ),
    ));
    await tester.pumpAndSettle();
    container.read(bankSyncResultProvider.notifier).state =
        const BankSyncResult(currencyCode: 'gbp');
    await tester.pumpAndSettle();
    expect(container.read(homeFilterProvider).selectedCurrency, 'GBP');
    expect(container.read(chosenHomeCurrencyProvider), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
