import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/insights/presentation/widgets/tabs/scenario_planning_tab.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Plus extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
    id: 'subscription',
    userId: 'owner',
    plan: 'lifetime',
    status: 'active',
    createdAt: DateTime(2026),
  );
}

/// AI answers a scenario question, so it is not sent before the account has
/// said yes to AI.
void main() {
  final strings = AppLocalizationsEn();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });

  for (final isAllowed in [null, true]) {
    testWidgets('a scenario question of an account that '
        '${isAllowed == null ? 'was not asked about AI' : 'allows AI'}', (
      tester,
    ) async {
      final consent = FakeAiConsent(isAllowed);
      final tour = SpotlightTourController(tourId: 'test');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            subscriptionNotifierProvider.overrideWith(_Plus.new),
            aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
            homeFilterProvider.overrideWith(
              (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
            ),
            householdScopeProvider.overrideWith(
              (ref) => const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: <String>{},
              ),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ScenarioPlanningTabContent(
                selectedCurrency: 'EUR',
                spotlightController: tour,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ein Fahrrad kaufen');
      await tester.tap(find.text(strings.pickDate));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final today = DateFormat(
        strings.scenarioDateFormat,
        'en',
      ).format(DateTime.now());
      expect(find.text(today), findsOneWidget);

      final dialog = find.byType(AiProcessingConsentDialog);
      await tester.ensureVisible(find.text(strings.check));
      await tester.tap(find.text(strings.check));
      await tester.pumpAndSettle();
      expect(dialog, isAllowed == null ? findsOneWidget : findsNothing);
      if (isAllowed == null) {
        await tester.ensureVisible(find.text(strings.aiConsentNotNow));
        await tester.tap(find.text(strings.aiConsentNotNow));
        await tester.pumpAndSettle();
        expect(find.textContaining('Analysis failed'), findsNothing);
      } else {
        // It went on to the request, which this test has no session for.
        expect(find.textContaining('Analysis failed'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });
  }
}
