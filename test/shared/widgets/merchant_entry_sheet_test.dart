import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/merchant_entry_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-anon',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        expect(request.url.path, '/functions/v1/merchant-user-search');
        throw http.ClientException('Network temporarily unavailable');
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  testWidgets(
    'a failed merchant selection reports the error and returns false',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (buildContext) {
                context = buildContext;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      await tester.runAsync(() async {
        final result = expectLater(
          showAnalyzedMerchantCandidateSheet(
            context: context,
            transactionId: 'transaction-1',
            query: 'Local café',
            candidates: const [
              {'name': 'Local Café'},
            ],
          ),
          completion(isFalse),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Local Café'));
        await tester.pumpAndSettle();
        await result.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();

      expect(find.text(context.l10n.anUnexpectedErrorOccurred), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byKey(const Key('toast_dismissible')),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
    },
  );
}
