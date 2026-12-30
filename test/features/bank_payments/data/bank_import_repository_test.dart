import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/bank_payments/data/bank_import_repository.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Reads get_mobile_bank_connection_sync_snapshot as the server sends it.
void main() {
  late List<Map<String, dynamic>> rows;
  final requests = <List<Object?>>[];
  final repository = BankImportRepository(
    SupabaseClient(
      'http://localhost',
      'fixture',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        requests.add([request.url.pathSegments.last, jsonDecode(request.body)]);
        return http.Response(
          jsonEncode(rows),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    ),
  );

  setUp(requests.clear);

  Map<String, dynamic> snapshot({
    String status = 'active',
    String itemStatus = 'active',
    String relinkState = 'none',
    String? syncedAt = '2026-12-29T10:00:00Z',
    Object? isHistoryComplete = true,
  }) => {
    'status': status,
    'item_status': itemStatus,
    'relink_state': relinkState,
    'last_successful_sync_at': syncedAt,
    'metadata': {
      if (isHistoryComplete != null)
        'plaid_sync_status': {
          'initial_update_complete': true,
          'historical_update_complete': isHistoryComplete,
        },
    },
  };

  for (final (name, row, stage) in [
    ('everything is here', snapshot(), BankImportStage.done),
    (
      'older payments follow',
      snapshot(isHistoryComplete: false),
      BankImportStage.history,
    ),
    (
      'the bank has not said how far it is',
      snapshot(isHistoryComplete: null),
      BankImportStage.history,
    ),
    (
      'nothing was read yet',
      snapshot(itemStatus: 'newly_connected', syncedAt: null),
      BankImportStage.running,
    ),
    (
      'a bank connected again was read before, not since',
      snapshot(itemStatus: 'reconnected'),
      BankImportStage.running,
    ),
    (
      'the last sync failed',
      snapshot(itemStatus: 'degraded_unhealthy'),
      BankImportStage.running,
    ),
    (
      'the bank wants a new sign-in',
      snapshot(status: 'needs_reauth'),
      BankImportStage.needsReconnect,
    ),
    (
      'the bank wants it soon',
      snapshot(itemStatus: 'pending_relink'),
      BankImportStage.needsReconnect,
    ),
  ]) {
    test(name, () async {
      rows = [row];
      expect(await repository.readStage('bank_1'), stage);
      expect(requests, [
        [
          'get_mobile_bank_connection_sync_snapshot',
          {'p_connection_id': 'bank_1'},
        ],
      ]);
    });
  }

  test('the connection is gone', () async {
    rows = [];
    expect(await repository.readStage('bank_1'), BankImportStage.gone);
  });

  test('asks for the payments of this connection', () async {
    rows = [];
    await repository.sync('bank_1');
    expect(requests, [
      [
        'plaid-sync-transactions',
        {'connectionId': 'bank_1'},
      ],
    ]);
  });
}
