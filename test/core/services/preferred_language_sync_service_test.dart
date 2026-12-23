import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/services/preferred_language_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a pushed device zone refreshes the loaded profile, once', () async {
    SharedPreferences.setMockInitialValues({
      'preferred_language_synced:user_1': 'en',
      'preferred_platform_checked:user_1': true,
    });
    var accepted = false;
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode({'ok': accepted}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(Supabase.instance.dispose);
    final refreshed = <String>[];
    final service = PreferredLanguageSyncService(
      onTimezoneSynced: refreshed.add,
    );
    await service.syncForUserSafely(userId: 'user_1');
    expect(refreshed, isEmpty, reason: 'the server did not store it');
    accepted = true;
    await service.syncForUserSafely(userId: 'user_1');
    await service.syncForUserSafely(userId: 'user_1');
    expect(refreshed, ['user_1']);
  });

  group('shouldSyncPreferredTimezone', () {
    test('syncs when no timezone has been cached', () {
      expect(
        shouldSyncPreferredTimezone(
          cachedTimezone: null,
          currentTimezone: 'Europe/London',
        ),
        isTrue,
      );
    });

    test('does nothing when the current timezone matches the cache', () {
      expect(
        shouldSyncPreferredTimezone(
          cachedTimezone: 'Europe/London',
          currentTimezone: 'Europe/London',
        ),
        isFalse,
      );
    });

    test('syncs when the device timezone changes', () {
      expect(
        shouldSyncPreferredTimezone(
          cachedTimezone: 'America/New_York',
          currentTimezone: 'Europe/London',
        ),
        isTrue,
      );
    });
  });
}
