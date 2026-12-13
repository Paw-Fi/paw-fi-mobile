import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/services/support_ticket_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  Future<void> submit(int status, Map<String, dynamic> body) async {
    final client = SupabaseClient(
      'https://example.test',
      'anon-key',
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
    addTearDown(client.dispose);
    await SupportTicketService(
      client,
    ).submitTicket(type: SupportTicketType.bug, message: 'Too short');
  }

  // support-ticket-create refuses with 400 and a reason, which
  // functions_client raises as FunctionException.
  test('a refused ticket reports the server reason', () async {
    await expectLater(
      submit(400, {'error': 'Message must be at least 10 characters'}),
      throwsA(
        isA<SupportTicketException>().having(
          (error) => error.message,
          'message',
          'Message must be at least 10 characters',
        ),
      ),
    );
  });

  test('a server failure keeps the generic message path', () async {
    await expectLater(
      submit(500, {'error': 'Failed to submit ticket'}),
      throwsA(isA<FunctionException>()),
    );
  });
}
