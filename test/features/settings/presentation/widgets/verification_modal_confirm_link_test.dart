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

// A bot gives a code to whoever writes to it, and a verification link carries
// that code. So the sheet must never link by itself: it shows which number or
// chat the code belongs to and links only after the user agrees.
void main() {
  late http.Response Function(Map<String, dynamic> body) reply;
  final sent = <Map<String, dynamic>>[];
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
      httpClient: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sent.add({'function': request.url.pathSegments.last, ...body});
        return reply(body);
      }),
    );
  });

  setUp(() {
    sent.clear();
    reply = (_) => json({'error': 'Invalid or expired verification code'}, 400);
  });

  Future<void> open(WidgetTester tester, Widget modal, {Locale? locale}) =>
      tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: modal)),
        ),
      );

  // The JSON reply is decoded on a background isolate, which needs real time
  // between frames.
  Future<void> wait(WidgetTester tester, {Finder? until}) async {
    for (var i = 0; i < 200 && (until?.evaluate().isEmpty ?? i < 10); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  final modals = {
    'Telegram': (
      function: 'verify-telegram-binding',
      build: ({String? otp}) => TelegramVerificationModal(otpFromUrl: otp),
      preview: {'preview': true, 'chatName': 'Ada Lovelace'},
      question: l10n.telegramLinkConfirmChat('Ada Lovelace'),
      linked: l10n.yourTelegramIsSuccessfullyLinked,
    ),
    'WhatsApp': (
      function: 'verify-whatsapp-binding',
      build: ({String? otp}) => WhatsAppVerificationModal(otpFromUrl: otp),
      preview: {'preview': true, 'phoneLastDigits': '4321'},
      question: l10n.whatsappLinkConfirmNumber('4321'),
      linked: l10n.yourWhatsAppNumberIsSuccessfullyLinked,
    ),
  };

  for (final MapEntry(key: name, value: modal) in modals.entries) {
    testWidgets('$name opened from a link sends nothing by itself', (
      tester,
    ) async {
      await open(tester, modal.build(otp: '123456'));
      await wait(tester);

      expect(sent, isEmpty);
      expect(find.text(l10n.verify), findsOneWidget);
    });

    testWidgets('$name sends a typed code only when Verify is tapped', (
      tester,
    ) async {
      await open(tester, modal.build());
      await tester.enterText(find.byType(TextField), '123456');
      await wait(tester);

      expect(sent, isEmpty);

      await tester.tap(find.text(l10n.verify));
      await wait(
        tester,
        until: find.text('Invalid or expired verification code'),
      );

      expect(sent, [
        {'function': modal.function, 'code': '123456', 'preview': true},
      ]);
    });

    testWidgets('$name shows what the code links and links after Confirm', (
      tester,
    ) async {
      reply = (body) => body['preview'] == true
          ? json(modal.preview, 200)
          : json({'success': true}, 200);
      await open(tester, modal.build(otp: '123456'));

      await tester.tap(find.text(l10n.verify));
      await wait(tester, until: find.text(modal.question));

      // The first tap only asked what the code belongs to.
      expect(find.text(modal.question), findsOneWidget);
      expect(find.text(modal.linked), findsNothing);
      expect(sent, [
        {'function': modal.function, 'code': '123456', 'preview': true},
      ]);
      await wait(tester);
      expect(sent, hasLength(1));

      await tester.tap(find.text(l10n.confirm));
      await wait(tester, until: find.text(modal.linked));

      expect(find.text(modal.linked), findsOneWidget);
      expect(sent.last, {'function': modal.function, 'code': '123456'});
      expect(sent, hasLength(2));
    });

    testWidgets('$name returns to the code when the link is refused', (
      tester,
    ) async {
      reply = (body) => body['preview'] == true
          ? json(modal.preview, 200)
          : json({'error': 'Invalid or expired verification code'}, 400);
      await open(tester, modal.build(otp: '123456'));

      await tester.tap(find.text(l10n.verify));
      await wait(tester, until: find.text(modal.question));
      await tester.tap(find.text(l10n.confirm));
      await wait(
        tester,
        until: find.text('Invalid or expired verification code'),
      );

      expect(find.text(modal.question), findsNothing);
      expect(find.text(modal.linked), findsNothing);
      expect(find.text(l10n.verify), findsOneWidget);
    });

    testWidgets('$name tells a user with too many wrong codes, in their '
        'language', (tester) async {
      const german = Locale('de');
      final de = lookupAppLocalizations(german);
      reply = (_) => json({
        'error': 'Too many attempts. Try again shortly.',
        'code': 'TOO_MANY_ATTEMPTS',
        'retryAfterSeconds': 600,
      }, 429);
      await open(tester, modal.build(otp: '123456'), locale: german);

      await tester.tap(find.text(de.verify));
      await wait(tester, until: find.text(de.tooManyAttemptsTryAgainShortly));

      expect(find.text(de.tooManyAttemptsTryAgainShortly), findsOneWidget);
      expect(find.text('Too many attempts. Try again shortly.'), findsNothing);
    });
  }
}

http.Response json(Map<String, dynamic> body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);
