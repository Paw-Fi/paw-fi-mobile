import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_heard_about.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_heard_about_page.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

void main() {
  late List<Map<String, Object?>> sent;
  late bool isOffline;
  late ProviderContainer container;
  late OnboardingHeardAbout heardAbout;

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'onboarding_account_new:u1': true});
    final prefs = await SharedPreferences.getInstance();
    sent = [];
    isOffline = false;
    heardAbout = OnboardingHeardAbout(prefs, 'u1');
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_TestAuth.new),
        heardAboutSenderProvider.overrideWithValue((row) async {
          if (isOffline) throw Exception('offline');
          sent.add(row);
        }),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: onboardingHeardAboutLocation,
      routes: [
        GoRoute(
          path: '/onboarding',
          builder: (_, state) =>
              state.uri.queryParameters['stage'] == 'heard_about'
              ? const OnboardingHeardAboutPage()
              : Scaffold(body: Text('${state.uri}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Directionality(textDirection: direction, child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('one tap answers and goes on', (tester) async {
    await pump(tester);
    // It has to be answered, also by someone who does not know.
    expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
    expect(find.text('Continue'), findsNothing);
    expect(find.text("I don't remember"), findsOneWidget);
    await tester.tap(find.text('TikTok'));
    await tester.pumpAndSettle();
    expect(find.text(onboardingPostLocation), findsOneWidget);
    expect(sent.single['source'], 'tiktok');
    expect(heardAbout.unsent, isNull);
    expect(heardAbout.isAnswered, isTrue);
  });

  testWidgets('Other asks where', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(heardAbout.isAnswered, isFalse);
    await tester.enterText(find.byType(EditableText), ' a podcast ');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(sent.single['source'], 'other');
    expect(sent.single['other_text'], 'a podcast');
  });

  testWidgets('an answer given offline is sent later, as the same record', (
    tester,
  ) async {
    await pump(tester);
    isOffline = true;
    await tester.tap(find.text('Reddit'));
    await tester.pumpAndSettle();
    expect(find.text(onboardingPostLocation), findsOneWidget);
    final id = heardAbout.unsent!['id'];
    isOffline = false;
    await sendHeardAbout(container);
    await sendHeardAbout(container);
    expect(sent.single['id'], id);
  });

  testWidgets('fits a small phone, large type and right-to-left', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(320, 568),
      textScale: 2,
      direction: TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
  });
}
