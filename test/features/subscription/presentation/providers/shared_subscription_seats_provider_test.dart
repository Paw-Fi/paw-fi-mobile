import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/subscription/presentation/providers/shared_subscription_seats_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'reads seat availability only for the matching signed-in account',
    () async {
      const actor = 'test-owner';
      final started = Completer<http.Request>();
      final response = Completer<http.Response>();
      final client = SupabaseClient(
        'https://example.test',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          if (request.url.path == '/auth/v1/token') {
            return http.Response(
              jsonEncode({
                'access_token': 'test-token',
                'token_type': 'bearer',
                'user': {'id': actor},
              }),
              200,
            );
          }
          started.complete(request);
          return response.future;
        }),
      );
      final container = ProviderContainer(
        overrides: [supabaseClientProvider.overrideWithValue(client)],
      );
      addTearDown(client.dispose);
      addTearDown(container.dispose);
      await client.auth.signInWithPassword(
        email: 'owner@example.test',
        password: 'test-password',
      );

      await expectLater(
        container.read(sharedSubscriptionSeatsProvider('other-actor').future),
        throwsStateError,
      );
      expect(started.isCompleted, isFalse);

      final result = container.read(
        sharedSubscriptionSeatsProvider(actor).future,
      );
      final request = await started.future;
      response.complete(
        http.Response(
          '{"seat_limit":5,"remaining_seats":2}',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      );
      final seats = await result;
      expect(
        request.url.path,
        '/rest/v1/rpc/get_shared_subscription_seat_availability',
      );
      expect(request.url.queryParameters, isEmpty);
      expect(jsonDecode(request.body), isEmpty);
      expect(request.headers['authorization'], 'Bearer test-token');
      expect(seats.limit, 5);
      expect(seats.remaining, 2);
    },
  );

  test('keeps no sharing pool, zero remaining, and invalid data distinct', () {
    expect(
      SharedSubscriptionSeats.fromJson({
        'seat_limit': 5,
        'remaining_seats': null,
      }).remaining,
      isNull,
    );
    expect(
      SharedSubscriptionSeats.fromJson({
        'seat_limit': 5,
        'remaining_seats': 0,
      }).remaining,
      0,
    );
    for (final payload in [
      {'seat_limit': 5},
      {'seat_limit': 5, 'remaining_seats': 6},
      {'seat_limit': 5, 'remaining_seats': '0'},
      {'seat_limit': 0, 'remaining_seats': 0},
    ]) {
      expect(
        () => SharedSubscriptionSeats.fromJson(payload),
        throwsFormatException,
      );
    }
  });
}
