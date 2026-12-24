import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/settings/presentation/widgets/telegram_verification_modal.dart';
import 'package:moneko/features/settings/presentation/widgets/whatsapp_verification_modal.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late http.Response Function(http.Request request) reply;
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        // No deep-link listener: app_links has no plugin in tests.
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async => reply(request)),
    );
  });

  // The verify functions answer a wrong or expired code with 400, which
  // functions_client raises as FunctionException.
  Future<void> verify(
    WidgetTester tester,
    Widget modal,
    int status,
    String error,
    String expected,
  ) async {
    reply = (request) => http.Response(
      jsonEncode({'error': error}),
      status,
      headers: {'content-type': 'application/json'},
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SingleChildScrollView(child: modal)),
      ),
    );
    // A link only fills in the code; the user sends it.
    await tester.tap(find.text(l10n.verify));
    final message = find.text(expected);
    // The JSON reply is decoded on a background isolate, which needs real
    // time between frames.
    for (var i = 0; i < 200 && message.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(message, findsOneWidget);
  }

  const reason = 'Invalid or expired verification code';
  final modals = {
    'Telegram': () => const TelegramVerificationModal(otpFromUrl: '123456'),
    'WhatsApp': () => const WhatsAppVerificationModal(otpFromUrl: '123456'),
  };
  for (final MapEntry(key: name, value: modal) in modals.entries) {
    testWidgets('$name shows why a code was refused', (tester) async {
      await verify(tester, modal(), 400, reason, reason);
    });

    testWidgets('$name keeps the generic message for a server failure', (
      tester,
    ) async {
      await verify(
        tester,
        modal(),
        500,
        'Internal server error',
        l10n.failedToVerifyCodePleaseTryAgain,
      );
    });
  }
}
