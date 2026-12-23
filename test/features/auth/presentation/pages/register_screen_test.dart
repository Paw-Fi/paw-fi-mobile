import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Answers like Supabase: it makes up a user for an email that already has an
/// account, sends no code and leaves only the identities empty.
class _FakeAuth extends Auth {
  _FakeAuth({required this.emailExists});
  final bool emailExists;
  var requests = 0;

  @override
  AppUser build() => AppUser.empty;

  @override
  Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String fullName,
    String? redirectUrl,
  }) async {
    requests++;
    return AuthResponse(
      user: User(
        id: 'made-up',
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-12-23T10:00:00Z',
        confirmationSentAt: '2026-12-23T10:00:00Z',
        identities: [
          if (!emailExists)
            const UserIdentity(
              id: 'made-up',
              userId: 'made-up',
              identityData: {},
              identityId: 'made-up',
              provider: 'email',
              createdAt: null,
              lastSignInAt: null,
            ),
        ],
      ),
    );
  }
}

void main() {
  testWidgets(
    'the code step offers sign-in, the same way whether or not the email '
    'already has an account',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final shown = <List<String?>>[];

      for (final emailExists in [false, true]) {
        final auth = _FakeAuth(emailExists: emailExists);
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(emailExists),
            overrides: [authProvider.overrideWith(() => auth)],
            child: MaterialApp.router(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              routerConfig: GoRouter(
                initialLocation: '/register',
                routes: [
                  GoRoute(
                    path: '/register',
                    builder: (_, __) => const RegisterScreen(),
                  ),
                  GoRoute(
                    path: '/login',
                    builder: (_, __) => const Text('login page'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final fields = find.byType(EditableText);
        await tester.enterText(fields.at(0), 'Zoë 财务');
        await tester.enterText(fields.at(1), 'zoe@example.test');
        await tester.enterText(fields.at(2), 'Passw0rd');
        await tester.tap(find.text('Create account'));
        await tester.pumpAndSettle();

        expect(find.byType(OTPVerificationView), findsOneWidget);
        expect(find.text('Already have an account?'), findsOneWidget);
        shown.add([
          for (final text in tester.widgetList<Text>(find.byType(Text)))
            text.data,
        ]);
        // Nothing extra is asked either, which could be timed.
        expect(auth.requests, 1);

        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();
        expect(find.text('login page'), findsOneWidget);
      }
      expect(shown.last, shown.first);
    },
  );
}
