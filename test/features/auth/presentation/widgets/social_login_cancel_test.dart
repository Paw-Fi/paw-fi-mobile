import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/presentation/widgets/apple_login_button.dart';
import 'package:moneko/features/auth/presentation/widgets/google_login_button.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Google's sign-in window, which ends with [failure].
class _GoogleWindow extends GoogleSignInPlatform {
  Object? failure;
  @override
  Future<void> init(InitParameters params) async {}
  @override
  bool supportsAuthenticate() => true;
  @override
  Future<AuthenticationResults> authenticate(AuthenticateParameters params) =>
      Future.error(failure!);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final google = _GoogleWindow();
  late PlatformException appleFailure;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleSignInPlatform.instance = google;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.aboutyou.dart_packages.sign_in_with_apple'),
          (call) async {
            if (call.method == 'isAvailable') return true;
            throw appleFailure;
          },
        );
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://social.test',
      anonKey: 'anon',
      httpClient: MockClient((request) async => http.Response('{}', 500)),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  Future<void> show(WidgetTester tester, Widget button) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: button),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Every text on the page after the sign-in window has ended.
  Future<List<String?>> tapAndRead(WidgetTester tester) async {
    await tester.tap(find.byType(Text).first);
    await tester.pumpAndSettle();
    return [
      for (final text in tester.widgetList<Text>(find.byType(Text))) text.data,
    ];
  }

  const failed = 'Could not sign in. Please try again.';

  testWidgets(
    'Google: a failure has plain words, closing the window has none',
    (tester) async {
      await show(tester, const GoogleLoginButton());
      google.failure = const GoogleSignInException(
        code: GoogleSignInExceptionCode.interrupted,
        description: 'During begin sign in, failure response from one tap',
      );
      expect(await tapAndRead(tester), ['Continue with Google', failed]);

      google.failure = const GoogleSignInException(
        code: GoogleSignInExceptionCode.canceled,
        description: 'activity is cancelled by the user.',
      );
      expect(await tapAndRead(tester), ['Continue with Google']);

      // The server's own answer is written for people and stays.
      google.failure = const AuthApiException('User is banned', code: 'x');
      expect(await tapAndRead(tester), [
        'Continue with Google',
        'User is banned',
      ]);
    },
  );

  testWidgets('Apple: a failure has plain words, closing the window has none', (
    tester,
  ) async {
    PlatformException apple(String code, int number) => PlatformException(
      code: 'authorization-error/$code',
      message:
          'The operation couldn’t be completed. (com.apple.'
          'AuthenticationServices.AuthorizationError error $number.)',
    );
    await show(tester, const AppleLoginButton());
    appleFailure = apple('unknown', 1000);
    expect(await tapAndRead(tester), ['Continue with Apple', failed]);

    appleFailure = apple('canceled', 1001);
    expect(await tapAndRead(tester), ['Continue with Apple']);
  });
}
