import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/profile/data/notification_choices_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final requests = <http.Request>[];
  late http.Response Function() answer;

  final client = SupabaseClient(
    'https://example.test',
    'anon-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      return answer();
    }),
  );
  final repository = NotificationChoicesRepository(client);

  http.Response json(Object? body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: requests.last,
  );

  setUp(requests.clear);
  tearDownAll(client.dispose);

  test('reads the choice of the account', () async {
    for (final enabled in [true, false]) {
      answer = () => json([
        {'logging_reminders_enabled': enabled},
      ]);
      expect(await repository.isEnabled('user-1'), enabled);
    }
    expect(requests.last.url.path, '/rest/v1/user_contacts');
    expect(requests.last.url.queryParameters, {
      'select': 'logging_reminders_enabled',
      'user_id': 'eq.user-1',
    });
  });

  test('reads the choice of the account for one Space', () async {
    for (final enabled in [true, false]) {
      answer = () => json([
        {'notify_transactions': enabled},
      ]);
      expect(
        await repository.isEnabled('user-1', householdId: 'space-1'),
        enabled,
      );
    }
    expect(requests.last.url.path, '/rest/v1/sharing_prefs');
    expect(requests.last.url.queryParameters, {
      'select': 'notify_transactions',
      'user_id': 'eq.user-1',
      'household_id': 'eq.space-1',
    });
  });

  test('everything is on before there is a row', () async {
    answer = () => json(const <Object>[]);
    expect(await repository.isEnabled('user-1'), isTrue);
    expect(
      await repository.isEnabled('user-1', householdId: 'space-1'),
      isTrue,
    );
  });

  test('saves the reminders for whoever is signed in', () async {
    answer = () => json(false);
    await repository.setEnabled('user-1', false);
    expect(
      requests.single.url.path,
      '/rest/v1/rpc/set_logging_reminders_enabled_v1',
    );
    expect(jsonDecode(requests.single.body), {'p_enabled': false});
  });

  test('saves the choice for a Space, also when there is no row yet', () async {
    answer = () => json(null, 201);
    await repository.setEnabled('user-1', false, householdId: 'space-1');
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/rest/v1/sharing_prefs');
    expect(request.url.queryParameters, {
      'on_conflict': 'user_id,household_id',
    });
    expect(request.headers['prefer'], contains('merge-duplicates'));
    expect(jsonDecode(request.body), {
      'user_id': 'user-1',
      'household_id': 'space-1',
      'notify_transactions': false,
    });
  });

  test('says so when the server refuses', () async {
    answer = () =>
        json({'code': '42501', 'message': 'Authentication required'}, 403);
    for (final householdId in [null, 'space-1']) {
      await expectLater(
        repository.setEnabled('user-1', false, householdId: householdId),
        throwsA(isA<PostgrestException>()),
      );
    }
  });
}
