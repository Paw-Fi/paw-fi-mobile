import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/services/widget_service.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/pages/settings_page.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'user@example.com');

  @override
  Future<void> signOut() async => state = const AppUser(uid: '', email: '');
}

class _NoSubscription extends SubscriptionManagementNotifier {
  @override
  Future<SubscriptionDetails?> build() async => null;
}

typedef _Reply = FutureOr<http.Response> Function();

const _unconfirmed =
    "We couldn't confirm whether your account was deleted, so nothing was "
    'removed from this device. Check your connection and try again.';

http.Response _json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {
    'content-type': 'application/json',
    'x-supabase-api-version': '2024-01-01',
  },
);

Map<String, dynamic> _user(String id) => {
  'id': id,
  'aud': 'authenticated',
  'app_metadata': <String, dynamic>{},
  'user_metadata': <String, dynamic>{},
  'created_at': '2026-01-01T00:00:00Z',
};

String _session(String userId) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  return jsonEncode({
    'access_token':
        '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
        '${part({'sub': userId, 'exp': exp})}.${part('signature')}',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh',
    'user': _user(userId),
  });
}

void main() {
  final english = AppLocalizationsEn();
  final deleted = _json({'success': true});
  final refused = _json({
    'success': false,
    'message': 'Failed to delete account',
  });
  http.Response exists() => _json(_user('user_1'));
  http.Response gone() =>
      _json({'code': 'user_not_found', 'message': 'x'}, 403);
  http.Response lost() => throw http.ClientException('socket-secret-detail');

  const pinKey = 'moneko_app_lock:user_1';
  const emailSettingsKey = 'email-import-settings:user_1';
  late _Reply onDelete;
  late _Reply onPresence;
  late int deletions;
  late SharedPreferences preferences;
  late MonekoDatabase database;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://account.test',
      anonKey: 'anon',
      httpClient: MockClient((request) async {
        switch (request.url.path) {
          case '/rest/v1/rpc/delete_user_account':
            deletions++;
            final reply = await onDelete();
            return http.Response.bytes(
              reply.bodyBytes,
              reply.statusCode,
              headers: reply.headers,
              request: request,
            );
          case '/auth/v1/user':
            return await onPresence();
        }
        return http.Response('[]', 200, request: request);
      }),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({pinKey: '{}'});
    SharedPreferences.setMockInitialValues({emailSettingsKey: '{}'});
    preferences = await SharedPreferences.getInstance();
    deletions = 0;
    onPresence = () => fail('presence was not expected');
    await Supabase.instance.client.auth.setInitialSession(_session('user_1'));
    database = MonekoDatabase.inMemory();
    final entry = ExpenseEntry(
      id: 'optimistic-1',
      userId: 'user_1',
      type: 'income',
      amountCents: 14600,
      currency: 'INR',
      date: DateTime(2026, 12, 8),
      createdAt: DateTime.utc(2026, 12, 8),
    );
    await database.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: 'unsynced',
      operation: 'create',
      payload: {
        'functionName': 'save-income',
        'transaction': entry.toJson(),
        'requestBody': {'userId': 'user_1', 'idempotencyKey': 'unsynced'},
      },
    );
  });
  tearDown(() => database.close());

  // The home widgets' and capture's native side.
  late List<Object?> nativeErasures;
  setUp(() {
    nativeErasures = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'moneko/widgets',
      'moneko/notification_capture',
      'moneko/ai_background_execution',
    ]) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'eraseAccountData') {
          nativeErasures.add(call.arguments);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
  });

  Future<void> openDialog(WidgetTester tester, Locale locale) async {
    WidgetService.resetWrites();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(_TestAuth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          subscriptionManagementProvider.overrideWith(_NoSubscription.new),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byIcon(Icons.delete_forever_rounded);
    await tester.scrollUntilVisible(
      tile,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester, String word) async {
    await tester.enterText(find.byType(EditableText), word);
    await tester.pump();
    final button = find.byType(FilledButton);
    if (tester.widget<FilledButton>(button).onPressed != null) {
      await tester.tap(button);
    }
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(SettingsPage)));

  Future<bool> hasPin(WidgetTester tester) async =>
      await containerOf(
        tester,
      ).read(appLockRepositoryProvider).loadConfig('user_1') !=
      null;

  Future<void> expectKept(WidgetTester tester, String message) async {
    expect(await hasPin(tester), isTrue);
    expect(preferences.containsKey(emailSettingsKey), isTrue);
    expect(nativeErasures, isEmpty);
    expect(containerOf(tester).read(authProvider).uid, 'user_1');
    expect(
      (await database.getOutboxMutations()).single.clientMutationId,
      'unsynced',
    );
    expect(find.text(message), findsOneWidget);
    expect(find.textContaining('socket-secret-detail'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  Future<void> expectCleared(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    expect(await hasPin(tester), isFalse);
    expect(preferences.containsKey(emailSettingsKey), isFalse);
    expect(nativeErasures, ['user_1']);
    expect(containerOf(tester).read(authProvider).uid, isEmpty);
    expect(await database.getOutboxMutations(), isEmpty);
    // Erased, not parked for a later sign-in.
    database.restorePendingTransactionsAfterLogin('user_1');
    expect(await database.getOutboxMutations(), isEmpty);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('DELETE deletes the account in $locale', (tester) async {
      onDelete = () => deleted;
      await openDialog(tester, locale);
      final placeholder = tester
          .widget<TextField>(find.byType(TextField))
          .decoration
          ?.hintText;
      await confirm(tester, 'DELETE');
      expect(deletions, 1);
      expect(placeholder, 'DELETE');
      await expectCleared(tester);
    });
  }

  testWidgets('a translated word is not accepted', (tester) async {
    await openDialog(tester, const Locale('de'));
    await confirm(tester, 'LÖSCHEN');
    expect(deletions, 0);
    expect(
      find.text('Geben Sie DELETE ein, um die Löschung zu bestätigen'),
      findsOneWidget,
    );
  });

  final unclearReplies = <String, _Reply>{
    'an empty reply': () => http.Response('', 200),
    'no content': () => http.Response('', 204),
    'a null reply': () => _json(null),
    'a bare true': () => _json(true),
    'a reply without a result': () => _json({'message': 'ok'}),
    'a gateway page': () => http.Response('<html>socket-secret-detail', 200),
    'a refusal': () => refused,
    'a lost reply': lost,
  };
  for (final MapEntry(key: name, value: reply) in unclearReplies.entries) {
    testWidgets('$name keeps everything while the account exists', (
      tester,
    ) async {
      onDelete = reply;
      onPresence = exists;
      await openDialog(tester, const Locale('en'));
      await confirm(tester, 'DELETE');
      // Only a refusal proves it failed: otherwise it may still be running.
      await expectKept(
        tester,
        name == 'a refusal' ? english.failedToDelete : _unconfirmed,
      );
    });

    testWidgets('$name clears once the account is gone', (tester) async {
      onDelete = reply;
      onPresence = gone;
      await openDialog(tester, const Locale('en'));
      await confirm(tester, 'DELETE');
      await expectCleared(tester);
    });
  }

  final unclearPresence = <String, _Reply>{
    'offline': lost,
    'a server error': () => _json({'code': 'user_not_found'}, 500),
    'an ended session': () => _json({'code': 'session_not_found'}, 403),
    'an expired token': () => _json({'code': 'bad_jwt'}, 403),
    'an empty answer': () => http.Response('', 200),
    'another account': () => _json(_user('user_2')),
  };
  for (final MapEntry(key: name, value: presence) in unclearPresence.entries) {
    testWidgets('a lost reply and $name keep everything', (tester) async {
      onDelete = lost;
      onPresence = presence;
      await openDialog(tester, const Locale('en'));
      await confirm(tester, 'DELETE');
      await expectKept(tester, _unconfirmed);
    });
  }

  testWidgets('a session that ended meanwhile still proves the deletion', (
    tester,
  ) async {
    onDelete = () {
      // Drops the session at once, like a refused refresh.
      unawaited(Supabase.instance.client.auth.signOut());
      return lost();
    };
    onPresence = gone;
    await openDialog(tester, const Locale('en'));
    await confirm(tester, 'DELETE');
    await expectCleared(tester);
  });

  testWidgets('requests that never answer end unconfirmed', (tester) async {
    onDelete = () => Completer<http.Response>().future;
    onPresence = () => Completer<http.Response>().future;
    await openDialog(tester, const Locale('en'));
    await confirm(tester, 'DELETE');
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 400));
    await expectKept(tester, _unconfirmed);
  });

  testWidgets("another account's session is never deleted", (tester) async {
    onDelete = () => deleted;
    await Supabase.instance.client.auth.setInitialSession(_session('user_2'));
    await openDialog(tester, const Locale('en'));
    await confirm(tester, 'DELETE');
    expect(deletions, 0);
    await expectKept(tester, english.failedToDelete);
  });
}
