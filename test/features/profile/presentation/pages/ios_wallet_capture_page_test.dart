import 'dart:convert';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/profile/presentation/pages/ios_wallet_capture_page.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';

const _userId = '11111111-1111-4111-8111-111111111111';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: 'capture@example.test');
}

class _PlusSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
    id: 'plus',
    userId: _userId,
    plan: 'lifetime',
    status: 'active',
    createdAt: DateTime(2026),
  );
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// What the server was told about capture.
  late List<Object?> saves;
  late FakeAiConsent ai;

  setUp(() async {
    saves = [];
    ai = FakeAiConsent();
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(
      fileInput:
          'SUPABASE_URL=https://capture.test\nSUPABASE_ANON_KEY=test-anon',
    );
    await Supabase.initialize(
      url: 'https://capture.test',
      anonKey: 'test-anon',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final isSetting = request.url.path.endsWith(
          '/update-wallet-capture-setting',
        );
        if (isSetting) {
          saves.add((jsonDecode(request.body) as Map)['enabled']);
        }
        return http.Response(
          isSetting ? '{"contactId":"contact"}' : '[]',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDown(() => Supabase.instance.dispose());

  // The functions client decodes JSON on a real isolate.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
  }

  final captureSwitch = find.byType(AdaptiveSwitch);

  Future<void> turnOn(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          subscriptionNotifierProvider.overrideWith(_PlusSubscription.new),
          aiProcessingConsentRepositoryProvider.overrideWithValue(ai),
          userHouseholdsProvider(_userId).overrideWith(
            (ref) => UserHouseholdsNotifier(
              _HouseholdRepository(),
              _userId,
              ref,
              initialHouseholds: [],
            ),
          ),
          shortcutDestinationWalletsByHouseholdIdProvider.overrideWith(
            (ref, _) async => [],
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: IosWalletCapturePage(),
        ),
      ),
    );
    await settle(tester);
    await tester.ensureVisible(captureSwitch);
    await tester.pumpAndSettle();
    await tester.tap(captureSwitch);
    await settle(tester);
  }

  for (final (answer, isAllowed) in [
    ('Allow AI processing', true),
    ("Don't allow", false),
  ]) {
    testWidgets('an account that was never asked decides about AI, and card '
        'payments are captured after "$answer"', (tester) async {
      await turnOn(tester);
      expect(find.byType(AiProcessingConsentDialog), findsOneWidget);
      expect(saves, isEmpty);

      await tester.ensureVisible(find.text(answer));
      await tester.tap(find.text(answer));
      await settle(tester);
      expect(ai.saves, [isAllowed]);
      expect(saves, [true]);
      expect(tester.widget<AdaptiveSwitch>(captureSwitch).value, isTrue);
    });

    testWidgets('an account that has decided $isAllowed is not asked again', (
      tester,
    ) async {
      ai.decide(isAllowed);
      await turnOn(tester);
      expect(find.byType(AiProcessingConsentDialog), findsNothing);
      expect(ai.saves, isEmpty);
      expect(saves, [true]);
      expect(tester.widget<AdaptiveSwitch>(captureSwitch).value, isTrue);
    });
  }
}
