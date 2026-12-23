import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/insights/presentation/widgets/tabs/scenario_planning_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Personal scenario history lists only Personal scenarios; a Space's history
/// lists only that Space's.
void main() {
  final reads = <Uri>[];
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/rest/v1/ai_scenario_history')) {
          reads.add(request.url);
        }
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  setUp(reads.clear);

  test('Personal history excludes Space scenarios', () async {
    await loadScenarioHistoryForTesting('owner', null);

    final query = reads.single.queryParameters;
    expect(query['user_id'], 'eq.owner');
    expect(query['household_id'], 'is.null');
  });

  test('Space history reads only that Space', () async {
    await loadScenarioHistoryForTesting('owner', 'space-1');

    final query = reads.single.queryParameters;
    expect(query['household_id'], 'eq.space-1');
  });
}
