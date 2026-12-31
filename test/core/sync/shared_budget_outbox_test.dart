import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _user = '11111111-1111-4111-8111-111111111111';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _user, email: 'owner@example.com');
}

String _segment(Object value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

/// A shared budget queued by a build that could create one.
void main() {
  Map<String, dynamic>? stored;
  var isRefused = false;
  final writes = <http.Request>[];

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
      httpClient: MockClient((request) async {
        http.Response answer(Object? body, int status) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
        if (!request.url.path.endsWith('/shared_budgets')) {
          return answer(const [], 200);
        }
        if (request.method == 'GET') {
          return answer([?stored], 200);
        }
        writes.add(request);
        return isRefused
            ? answer({
                'code': '42501',
                'message': 'new row violates row-level security policy',
              }, 403)
            : answer(null, 201);
      }),
    );
    final expiry =
        DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch ~/
        1000;
    final user = {
      'id': _user,
      'aud': 'authenticated',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-01-01T00:00:00Z',
    };
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token':
            '${_segment({'alg': 'HS256', 'typ': 'JWT'})}.'
            '${_segment({'sub': _user, 'exp': expiry})}.signature',
        'token_type': 'bearer',
        'expires_in': 86400,
        'expires_at': expiry,
        'refresh_token': 'refresh',
        'user': user,
      }),
    );
  });

  setUp(() {
    stored = null;
    isRefused = false;
    writes.clear();
  });

  Future<(String, AppMutationErrorEvent?)> drain() async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    await db.enqueueMutation(
      clientMutationId: 'shared-budget-1',
      entityType: 'shared_budget',
      entityId: 'optimistic-shared-budget-1',
      operation: 'save_shared_budget',
      payload: {
        'userId': _user,
        'householdId': 'space',
        'name': '食費',
        'period': 'monthly',
        'currency': 'JPY',
        'amountCents': 4000000,
        'warnThreshold': 0.755,
        'alertThreshold': 1.0,
        'budgetType': 'household',
        'countSplitPortionOnly': false,
      },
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
    return (
      (await db.getOutboxMutations()).single.status,
      container.read(appMutationErrorProvider),
    );
  }

  Map<String, dynamic> row({String name = '食費', int amount = 4000000}) => {
    'id': 'budget',
    'name': name,
    'amount_cents': amount,
    // Rounded by the database.
    'warn_threshold': 0.76,
    'alert_threshold': 1,
    'count_split_portion_only': false,
  };

  test('is created once', () async {
    expect((await drain()).$1, localMutationStatusSynced);
    expect(writes.single.method, 'POST');
  });

  test('saved by an attempt whose reply was lost is not sent again', () async {
    stored = row();
    final (status, error) = await drain();
    expect(status, localMutationStatusSynced);
    expect(error, isNull);
    expect(writes, isEmpty);
  });

  test('never replaces another budget of that currency and period', () async {
    for (final other in [row(name: 'Groceries'), row(amount: 100)]) {
      stored = other;
      final (status, error) = await drain();
      expect(status, localMutationStatusCancelled);
      expect(error?.feature, sharedBudgetErrorFeature);
      expect(error?.code, sharedBudgetExistsCode);
      expect(writes, isEmpty);
    }
  });

  test('refused to a plain member is final and says why', () async {
    isRefused = true;
    final (status, error) = await drain();
    expect(status, localMutationStatusCancelled);
    expect(error?.code, sharedBudgetNotPermittedCode);
    expect(writes, hasLength(1));
  });
}
