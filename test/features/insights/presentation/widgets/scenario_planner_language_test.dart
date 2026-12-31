import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/insights/presentation/widgets/tabs/scenario_planning_tab.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_controller.dart';
import 'package:moneko/shared/widgets/subtle_adaptive_button.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';
import '../../../../helpers/signed_in_session.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Plus extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
    id: 'sub',
    userId: 'owner',
    plan: 'plus',
    status: 'active',
    currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
    createdAt: DateTime.now(),
  );
}

void main() {
  testWidgets('the planner is asked in the script the app shows', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    dotenv.testLoad(
      fileInput: 'SUPABASE_URL=http://localhost\nSUPABASE_ANON_KEY=fixture',
    );
    await tester.runAsync(() async {
      await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'fixture',
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
          detectSessionInUri: false,
        ),
        httpClient: MockClient(
          (request) async => http.Response('[]', 200, request: request),
        ),
      );
      await signInForTest('owner');
    });
    final sent = <Map<String, dynamic>>[];

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              authProvider.overrideWith(_Auth.new),
              subscriptionNotifierProvider.overrideWith(_Plus.new),
              aiProcessingConsentRepositoryProvider.overrideWithValue(
                FakeAiConsent(true),
              ),
              householdScopeProvider.overrideWithValue(
                const HouseholdScope(
                  viewMode: ViewMode.personal,
                  selected: SelectedHouseholdState(),
                  portfolioHouseholdIds: <String>{},
                ),
              ),
            ],
            child: MaterialApp(
              locale: const Locale('zh', 'TW'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: ScenarioPlanningTabContent(
                  selectedCurrency: 'TWD',
                  spotlightController: SpotlightTourController(tourId: 'test'),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.enterText(find.byType(TextField).first, '買筆電');
        await tester.tap(find.byType(SubtleAdaptiveButton).first);
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(
          find.text(
            MaterialLocalizations.of(
              tester.element(find.byType(DatePickerDialog)),
            ).okButtonLabel,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byType(PrimaryAdaptiveButton).first);
        for (var i = 0; i < 10 && sent.isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      },
      () => MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"code":"INTERNAL_ERROR"}', 500);
      }),
    );

    expect(sent.single['language'], 'zh-TW');
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
