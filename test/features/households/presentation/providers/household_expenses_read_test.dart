import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/counting_backend.dart';

const _spaceId = '00000000-0000-0000-0000-000000000001';
const _params = HouseholdExpensesParams(householdId: _spaceId);
const _crashlytics = MethodChannel('plugins.flutter.io/firebase_crashlytics');

class _FirebaseApp extends MockFirebaseApp {
  @override
  Future<List<CoreInitializeResponse>> initializeCore() async {
    final apps = await super.initializeCore();
    apps.single.pluginConstants = {
      _crashlytics.name: {'isCrashlyticsCollectionEnabled': true},
    };
    return apps;
  }
}

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: 'user@example.com');
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(_crashlytics, (_) async => null);
    TestFirebaseCoreHostApi.setUp(_FirebaseApp());
    await Firebase.initializeApp();
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer containerFor(SupabaseClient client) {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        supabaseClientProvider.overrideWithValue(client),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        householdDeletedExpenseIdsProvider.overrideWith((ref, id) async => {}),
      ],
    );
    addTearDown(client.dispose);
    addTearDown(container.dispose);
    container.listen(householdExpensesProvider(_params), (_, _) {});
    return container;
  }

  test('one request brings the entries of a Space with their shop and what '
      'they confirm', () async {
    final backend = CountingBackend(
      (request) => request.url.pathSegments.last != 'expenses'
          ? null
          : [
              {
                'id': 'entry',
                'user_id': 'user',
                'household_id': _spaceId,
                'date': '2026-01-05',
                'amount_cents': 1250,
                'currency': 'EUR',
                'category': 'groceries',
                'merchant_id': 'shop',
                'type': 'expense',
                'is_recurring': false,
                'scheduled_occurrence_date': '2026-01-03',
                'created_at': '2026-01-05T10:00:00Z',
                'merchants': {
                  'domain': 'shop.example',
                  'logo_identifier': 'shop-logo',
                },
              },
            ],
    );

    final entries = await containerFor(
      backend.client,
    ).read(householdExpensesProvider(_params).future);

    final asked = backend.to('expenses').single.url.queryParameters['select']!;
    expect(asked, contains('scheduled_occurrence_date'));
    expect(asked, contains('merchants(domain,logo_identifier)'));
    expect(entries.single.merchantDomain, 'shop.example');
    expect(entries.single.merchantLogoUrl, 'shop-logo');
    expect(entries.single.scheduledOccurrenceDate, DateTime(2026, 1, 3));
  });

  test('what the server refuses is not asked again with less', () async {
    var reads = 0;
    final client = SupabaseClient(
      'https://example.test',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        reads++;
        return http.Response(
          jsonEncode({'code': '42703', 'message': 'column does not exist'}),
          400,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );

    await expectLater(
      containerFor(client).read(householdExpensesProvider(_params).future),
      throwsA(isA<PostgrestException>()),
    );
    expect(reads, 1);
  });
}
