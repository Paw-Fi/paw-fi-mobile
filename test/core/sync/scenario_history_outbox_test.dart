import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

/// A queued scenario save replays with the client id the sheet already
/// wrote, so a save whose first answer was lost is not stored twice.
void main() {
  final requests = <http.Request>[];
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
          requests.add(request);
        }
        return http.Response(
          '',
          201,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  Future<void> drainSave(Map<String, dynamic> payload) async {
    requests.clear();
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    await db.enqueueMutation(
      clientMutationId: 'mobile:scenario_save_owner_1',
      entityType: 'scenario_history',
      entityId: 'scenario-1',
      operation: 'save_scenario_history',
      payload: payload,
    );
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async => db),
        authProvider.overrideWith(_FixtureAuth.new),
      ],
    );
    addTearDown(container.dispose);
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  }

  const savePayload = {
    'userId': 'owner',
    'householdId': null,
    'question': '¿Puedo permitirme un viaje a Kioto?',
    'answer': '可以，但要先存钱。',
    'targetDate': '2027-06-01',
    'currency': 'EUR',
    'mode': 'personal',
  };

  test('a queued save writes its client id and ignores a duplicate', () async {
    await drainSave({
      ...savePayload,
      'scenarioId': '6b0f2f7e-5a3c-4c1e-9d55-0d6f0c1f4a11',
    });

    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.queryParameters['on_conflict'], 'id');
    expect(request.headers['Prefer'], contains('resolution=ignore-duplicates'));
    final body = jsonDecode(request.body);
    final row = (body is List ? body.single : body) as Map<String, dynamic>;
    expect(row['id'], '6b0f2f7e-5a3c-4c1e-9d55-0d6f0c1f4a11');
    expect(row['question'], savePayload['question']);
    expect(row['answer'], savePayload['answer']);
  });

  test('a save queued by an older version replays under one id', () async {
    final rows = <Map<String, dynamic>>[];
    for (var replay = 0; replay < 2; replay++) {
      await drainSave(savePayload);
      final request = requests.single;
      expect(
        request.headers['Prefer'],
        contains('resolution=ignore-duplicates'),
      );
      final body = jsonDecode(request.body);
      rows.add((body is List ? body.single : body) as Map<String, dynamic>);
    }

    expect(rows.first['id'], isA<String>());
    expect(rows.last['id'], rows.first['id']);
    expect(rows.first['question'], savePayload['question']);
  });

  test('a delete waits for the queued save of the same scenario', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    Future<void> enqueue(String operation, String scenarioId) =>
        db.enqueueMutation(
          clientMutationId: '$operation:$scenarioId',
          entityType: 'scenario_history',
          entityId: scenarioId,
          operation: operation,
          payload: {...savePayload, 'scenarioId': scenarioId},
        );
    await enqueue('save_scenario_history', 'one');
    await enqueue('delete_scenario_history', 'one');
    await enqueue('delete_scenario_history', 'other');

    Future<bool> waits(String id) => db.mutationWaitsForEarlierWrite(id);
    expect(await waits('delete_scenario_history:one'), isTrue);
    expect(await waits('delete_scenario_history:other'), isFalse);

    await db.markMutationSynced('save_scenario_history:one');
    expect(await waits('delete_scenario_history:one'), isFalse);
  });
}
