import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_ai_budget_suggestions.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late http.Response Function(http.Request request) reply;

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

  // generate-pocket-month-review refuses with non-2xx statuses, which
  // functions_client raises as FunctionException.
  Future<Object?> refusal(int status, Map<String, dynamic> body) async {
    reply = (request) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = pocketsAiBudgetSuggestionsProvider(
      PocketsAiBudgetSuggestionsRequest(
        scopeParams: PocketsScopeParams(
          scope: PocketsScopeType.personal,
          currency: 'USD',
          periodMonth: DateTime(2026, 9, 1),
        ),
        currency: 'USD',
        locale: 'en-US',
      ),
    );
    container.listen(provider, (_, _) {});
    try {
      await container.read(provider.future);
    } catch (error) {
      return error;
    }
    return null;
  }

  test(
    'a Plus denial keeps its code so the page opens the Plus sheet',
    () async {
      final error = await refusal(403, {
        'success': false,
        'error': 'AI pocket budget suggestions requires Moneko Plus.',
        'code': 'SUBSCRIPTION_REQUIRED',
      });

      expect(
        error,
        isA<PocketsAiBudgetSuggestionsException>().having(
          (error) => error.isPlusDenied,
          'isPlusDenied',
          isTrue,
        ),
      );
    },
  );

  test('a refusal to plan keeps its reason', () async {
    for (final code in ['POCKETS_REQUIRED', 'AI_SUGGESTION_POCKET_LIMIT']) {
      final error = await refusal(409, {
        'success': false,
        'error': 'Refused',
        'code': code,
      });

      expect(
        error,
        isA<PocketsAiBudgetSuggestionsException>().having(
          (error) => error.code,
          'code',
          code,
        ),
      );
    }
  });
}
