import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _actor = '6f1c2a9e-4b7d-4c3a-9e2f-8a1b3c4d5e6f';
const _series = 'a3b9c8d7-e6f5-4a1b-8c2d-3e4f5a6b7c8d';
const _slot = '2026-12-01';
const _issuedAt = '1765500000000000';

/// The receipt ID 5.1.0 queued: 'reminder:<occurrence key>:<micros>'.
const _legacyKey =
    'reminder:recurring-occurrence:v1:$_actor:$_series:$_slot:$_issuedAt';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _actor, email: 'owner@example.com');
}

Map<String, dynamic> _session() => {
  'access_token':
      'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': _actor, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600}))).replaceAll('=', '')}.signature',
  'refresh_token': 'refresh',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {
    'id': _actor,
    'aud': 'authenticated',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'created_at': '2026-10-01T00:00:00Z',
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sent = <Map<String, dynamic>>[];
  // Receipts per request ID, as recurring_reminder_receipts keeps them.
  final receipts = <String, Map<String, dynamic>>{};
  var loseNextReply = false;
  http.Response reply(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      // recurring-lifecycle: IDs over 128 characters are rejected before
      // anything is recorded; a known ID replays its receipt; another ID for
      // a completed slot conflicts.
      httpClient: MockClient((request) async {
        if (!request.url.path.endsWith('/recurring-lifecycle')) {
          return reply(200, []);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sent.add(body);
        // Another member's Space series the actor may not stop.
        if (body['operation'] == 'stop') {
          return reply(403, {
            'success': false,
            'code': 'OCCURRENCE_SPACE_ROLE_REQUIRED',
            'error': 'refused',
          });
        }
        final key = body['idempotencyKey'] as String;
        if (key.length > 128) {
          return reply(400, {
            'success': false,
            'code': 'VALIDATION_ERROR',
            'error': 'Invalid recurring lifecycle request',
          });
        }
        final recorded = receipts[key];
        if (recorded != null) {
          return reply(200, {
            'success': true,
            'data': {...recorded, 'duplicate': true},
          });
        }
        if (receipts.isNotEmpty) {
          return reply(409, {'success': false, 'code': 'OCCURRENCE_CONFLICT'});
        }
        final outcome = {
          'occurrence': {
            'recurring_id': _series,
            'scheduled_occurrence_date': _slot,
            'status': 'completed_no_transaction',
          },
        };
        receipts[key] = outcome;
        if (loseNextReply) {
          loseNextReply = false;
          throw const SocketException('Connection reset by peer');
        }
        return reply(200, {
          'success': true,
          'data': {...outcome, 'duplicate': false},
        });
      }),
    );
    await Supabase.instance.client.auth.recoverSession(jsonEncode(_session()));
  });

  test(
    'a reminder completion queued by 5.1.0 syncs after the upgrade',
    () async {
      final db = MonekoDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_Auth.new),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      Future<LocalMutationOutboxData> complete(String requestId) =>
          db.enqueueReminderCompletion(
            actorId: _actor,
            seriesId: _series,
            scheduledDate: _slot,
            completionDate: '2026-12-02',
            notes: 'Paid at the counter',
            requestId: requestId,
          );
      final legacy = await complete(_legacyKey);
      expect(_legacyKey.length, 134);
      // Completing again after the upgrade attaches to the queued row.
      final again = await complete('reminder:$_series:$_slot:1765600000000000');
      expect(again.clientMutationId, legacy.clientMutationId);

      var now = DateTime.now().toUtc();
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final coordinator = SyncCoordinator(
        database: db,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
        now: () => now,
      );

      // The server records the completion, but the reply is lost.
      loseNextReply = true;
      await coordinator.drainOutbox(maxMutations: 1);
      final pending = (await db.getOutboxMutations()).single;
      expect(
        pending.status,
        localMutationStatusFailed,
        reason: pending.lastError,
      );
      now = pending.retryAfter!.add(const Duration(seconds: 1));
      await coordinator.drainOutbox(maxMutations: 1);

      final synced = (await db.getOutboxMutations()).single;
      expect(
        synced.status,
        localMutationStatusSynced,
        reason: synced.lastError,
      );
      expect(synced.clientMutationId, _legacyKey);
      // Both attempts used one short ID, so the retry replayed the receipt.
      expect(sent.map((body) => body['idempotencyKey']), [
        'reminder:$_series:$_slot:$_issuedAt',
        'reminder:$_series:$_slot:$_issuedAt',
      ]);
      expect(receipts.keys, ['reminder:$_series:$_slot:$_issuedAt']);
      expect(sent.first['operation'], 'completeReminder');
      expect(sent.first['notes'], 'Paid at the counter');
    },
  );

  test("a queued stop of another member's Space series is final and says "
      'who may change it', () async {
    final db = MonekoDatabase.inMemory();
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async => db),
        authProvider.overrideWith(_Auth.new),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    sent.clear();
    await db.enqueueMutation(
      clientMutationId: 'series:$_series:1',
      entityType: 'recurring_occurrence',
      entityId: _series,
      operation: 'invoke_function',
      payload: {
        'userId': _actor,
        'householdId': 'space-1',
        'functionName': 'recurring-lifecycle',
        'requestBody': {'recurringId': _series, 'operation': 'stop'},
      },
    );
    final live = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await SyncCoordinator(
      database: db,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelled: live.onMutationCancelled,
    ).drainOutbox(maxMutations: 1);

    expect(sent.map((body) => body['operation']), ['stop']);
    final stop = (await db.getOutboxMutations()).single;
    expect(
      stop.status,
      localMutationStatusCancelled,
      reason: 'final at once, not after the retry budget',
    );
    final event = container.read(appMutationErrorProvider);
    expect(event?.feature, 'recurring');
    expect(event?.code, recurringSpaceRoleRequiredCode);
  });

  test('only receipt IDs the server can never have accepted change', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final row = await db.enqueueReminderCompletion(
      actorId: _actor,
      seriesId: _series,
      scheduledDate: _slot,
      completionDate: '2026-12-02',
      notes: '',
      requestId: _legacyKey,
    );
    Map<String, dynamic> body(String operation, String key) => {
      'operation': operation,
      'recurringId': _series,
      'scheduledOccurrenceDate': _slot,
      'idempotencyKey': key,
    };

    final rewritten = reminderCompletionWithinReceiptLimit(
      body('completeReminder', _legacyKey),
      row,
    );
    expect(rewritten?['idempotencyKey'], 'reminder:$_series:$_slot:$_issuedAt');
    expect(
      reminderCompletionWithinReceiptLimit(
        body('completeReminder', _legacyKey),
        row,
      ),
      rewritten,
    );
    // An ID within the limit may already be on the server: never changed.
    for (final key in [
      'reminder:$_series:$_slot:$_issuedAt',
      'reminder:recurring-occurrence:v1:owner:series:$_slot:$_issuedAt',
    ]) {
      expect(
        reminderCompletionWithinReceiptLimit(
          body('completeReminder', key),
          row,
        ),
        body('completeReminder', key),
      );
    }
    expect(
      reminderCompletionWithinReceiptLimit(
        body('undoReminder', _legacyKey),
        row,
      ),
      body('undoReminder', _legacyKey),
    );
  });
}
