import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/app/app.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/navigation/shell_questions.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'counting_backend.dart';
import 'session_json.dart';

const appUserId = '11111111-1111-4111-8111-111111111111';
const appSpaceId = '55555555-5555-4555-8555-555555555555';
const _memberId = '22222222-2222-4222-8222-222222222222';
const _walletId = '77777777-7777-4777-8777-777777777777';

/// The real app, with all its providers and its database on disk, over a
/// server that answers after 200 ms. It remembers what the app asks for.
///
/// A test is a debug build, in which Riverpod creates every provider that
/// another one invalidates. That can send requests a release build does not.
class WholeApp {
  WholeApp(this.tester, this.directory, {this.withSpace = false});

  final WidgetTester tester;

  /// Where the phone keeps its files.
  final Directory directory;
  final bool withSpace;

  late final server = AppServer(withSpace: withSpace);
  late ProviderContainer container;

  /// What left the app since [forget].
  final requests = <AppRequest>[];
  void Function(AppRequest request)? onRequest;
  DateTime _since = DateTime(0);

  /// The height of the screen; a tall one shows all of Home at once.
  double height = 874;

  /// How far the clock goes at once in [pass].
  Duration step = const Duration(milliseconds: 50);

  var _isOnline = true;
  final _online = StreamController<bool>.broadcast();

  late final _backend = CountingBackend((request) async {
    final sent = AppRequest(_now, request, StackTrace.current);
    requests.add(sent);
    onRequest?.call(sent);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    sent.answeredAt = _now;
    return server.answer(request);
  });

  int get _now => tester.binding.clock.now().difference(_since).inMilliseconds;

  /// How often each table, database function and Edge Function was asked for.
  Map<String, int> get asked {
    final counts = <String, int>{};
    for (final request in requests) {
      counts[request.target] = (counts[request.target] ?? 0) + 1;
    }
    return counts;
  }

  /// Forgets the requests so far. Times count from here.
  void forget() {
    requests.clear();
    _since = tester.binding.clock.now();
  }

  /// Runs [body] on a phone on which someone has just signed in, or that has
  /// [stored] these preferences.
  Future<void> run(
    Future<void> Function() body, {
    Map<String, Object>? stored,
  }) async {
    tester.view.physicalSize = Size(1206, height * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger
      ..allMessagesHandler = (channel, handler, message) =>
          handler?.call(message) ??
          Future.value(_answerPlugin(channel, message, directory.path));
    addTearDown(() => messenger.allMessagesHandler = null);
    SharedPreferences.setMockInitialValues(
      stored ??
          {
            'sb-example-auth-token': jsonEncode(sessionJson(appUserId)),
            'onboarding_completed:$appUserId': true,
            'notifications_prompted:$appUserId': true,
            if (withSpace) 'moneko_view_mode': 'household',
            if (withSpace) 'selected_household_id:$appUserId': appSpaceId,
          },
    );
    TestFirebaseCoreHostApi.setUp(_FirebaseApp());
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    dotenv.testLoad(
      fileInput:
          'SUPABASE_URL=https://example.supabase.co\nSUPABASE_ANON_KEY=anon',
    );
    // The test font is wider than the real one.
    final report = FlutterError.onError!;
    FlutterError.onError = (details) {
      if (!'${details.exception}'.contains('overflowed by')) report(details);
    };
    forget();
    try {
      await http.runWithClient(body, () => _backend);
    } finally {
      FlutterError.onError = report;
    }
  }

  Future<void> open() async {
    var isReady = false;
    unawaited(
      Supabase.initialize(
        url: 'https://example.supabase.co',
        anonKey: 'anon',
        httpClient: _backend,
      ).then((_) => isReady = true),
    );
    while (!isReady) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          shellQuestionsProvider.overrideWithValue(
            ShellQuestions(now: tester.binding.clock.now),
          ),
          networkReachabilityProvider.overrideWith((ref) async* {
            yield _isOnline;
            yield* _online.stream;
          }),
          currencyPreferenceServiceProvider.overrideWithValue(
            CurrencyPreferenceService(preferences: preferences),
          ),
          themeModeProvider.overrideWith(
            (ref) => ThemeModeNotifier(preferences: preferences),
          ),
        ],
        child: const App(),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.byType(App)));
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    var isClosed = false;
    unawaited(Supabase.instance.dispose().then((_) => isClosed = true));
    for (var turn = 0; !isClosed && turn < 200; turn++) {
      await pass(step);
    }
    await tester.pump(const Duration(seconds: 30));
  }

  /// Lets [time] go by. The database answers in real time, so that gets some.
  Future<void> pass(Duration time) async {
    for (var passed = Duration.zero; passed < time; passed += step) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(step);
    }
  }

  /// The stored session has run out, as after a night.
  Future<void> expireSession() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      'sb-example-auth-token',
      jsonEncode(sessionJson(appUserId, token: 'old', valid: Duration.zero)),
    );
  }

  void goOnline(bool isOnline) {
    _isOnline = isOnline;
    _online.add(isOnline);
  }

  void showTab(int index) =>
      container.read(mainShellTabIndexProvider.notifier).state = index;

  /// The app is left for [away] and opened again. Counts from the return.
  Future<void> comeBack({Duration away = const Duration(seconds: 3)}) async {
    await _become([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    await tester.pump(away);
    forget();
    await _become([
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
  }

  Future<void> _become(List<AppLifecycleState> states) async {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
  }
}

/// A request that left the app, with its times in milliseconds.
class AppRequest {
  AppRequest(this.sentAt, this.request, this.sender);

  final int sentAt;
  int? answeredAt;
  final http.Request request;
  final StackTrace sender;

  String get target => request.url.pathSegments.last;
}

/// One person with a wallet, a budget and 20 entries, and on request a Space
/// with a second person.
class AppServer {
  AppServer({required this.withSpace});

  final bool withSpace;

  /// Targets that answer with an error.
  final failing = <String>{};

  /// Nothing reaches the server.
  bool isUnreachable = false;

  /// The entries, own and shared.
  late final rows = <Map<String, dynamic>>[
    for (var n = 0; n < 20; n++) entry(n),
    if (withSpace)
      for (var n = 100; n < 106; n++)
        {
          ...entry(n - 100, id: n),
          'household_id': appSpaceId,
          'user_id': n.isEven ? appUserId : _memberId,
          'account_id': null,
        },
  ];

  final _today = DateTime.now().toUtc();
  int _tokens = 1;

  /// The [n]th entry, two for each day back from today.
  Map<String, dynamic> entry(int n, {int? id}) {
    final day = _today
        .subtract(Duration(days: n ~/ 2))
        .toIso8601String()
        .substring(0, 10);
    return {
      'id': '${_hex((id ?? n) + 1)}-0000-4000-8000-000000000000',
      'user_id': appUserId,
      'household_id': null,
      'date': day,
      'amount_cents': 1000 + n,
      'currency': 'EUR',
      'category': 'groceries',
      'type': 'expense',
      'merchant': 'Bakery $n',
      'raw_text': 'Bakery $n',
      'account_id': _walletId,
      'created_at': '${day}T08:00:00Z',
      'updated_at': '${day}T08:00:00Z',
      'sync_revision': 100 + (id ?? n),
    };
  }

  /// Someone saves an entry on another device, on request in the Space.
  void addEntry([String? space]) => rows.add({
    ...entry(0, id: 1000 + rows.length),
    'merchant': 'Elsewhere',
    'household_id': space,
    if (space != null) 'account_id': null,
  });

  /// Personal wallets added on another device.
  final _newWallets = <Map<String, dynamic>>[];

  Map<String, dynamic> addWallet(String name) {
    _newWallets.add({
      ..._wallet(null),
      'id':
          '${_walletId.substring(0, 24)}'
          '${'${_newWallets.length + 1}'.padLeft(12, '0')}',
      'name': name,
      'is_default': false,
    });
    return _newWallets.last;
  }

  static String _hex(int n) => n.toRadixString(16).padLeft(8, '0');

  int get _horizon =>
      rows.fold(0, (last, row) => (row['sync_revision'] as int) + 1);

  Object? answer(http.Request request) {
    final target = request.url.pathSegments.last;
    if (isUnreachable) throw const SocketException('No connection');
    if (failing.contains(target)) return {'success': false, 'error': 'down'};
    final isSingle = '${request.headers}'.contains('vnd.pgrst.object');
    final body = switch (request.body) {
      '' => const <String, dynamic>{},
      final text => switch (jsonDecode(text)) {
        final Map<String, dynamic> map => map,
        _ => const <String, dynamic>{},
      },
    };
    Object? page(List<Object?> items) => {
      'success': true,
      'data': {'items': items, 'has_more': false, 'next_cursor': null},
    };
    return switch (target) {
      'token' => sessionJson(appUserId, token: 'renewed-${++_tokens}'),
      'initialize_app_v2' => {
        'user_contact': _contact,
        'subscription': _subscription,
        'whatsapp_binding': {
          'is_bound': true,
          'phone_e164': null,
          'verified': false,
          'user_id': appUserId,
        },
        'households': [if (withSpace) _space],
        'metadata': {'version': '2.1', 'user_id': appUserId},
      },
      'mobile_sync_pull_v1' => _changes(body),
      'mobile_sync_rows_v1' => {
        'rows': [
          for (final row in rows)
            if ((body['p_ids'] as List).contains(row['id'])) row,
        ],
      },
      'get_user_transactions_page_v6' => {
        'items': [
          for (final row in rows)
            if (body['p_currency'] != 'USD' &&
                body['p_household_id'] == row['household_id'])
              row,
        ],
        'has_more': false,
        'next_cursor': null,
      },
      'expenses' when request.url.queryParameters['select'] == 'id' => [
        {'id': rows.first['id']},
      ],
      'subscriptions' => [_subscription],
      'get-subscription' => {
        'subscription': _subscription,
        'features': <Object?>[],
        'invoices': <Object?>[],
      },
      'user_contacts' => isSingle ? _contact : [_contact],
      'users' => isSingle ? _profile : [_profile],
      'get_user_profile_snapshot_v1' => {
        'contact': _contact,
        'budgets': <Object?>[],
      },
      'read_pocket_months_v1' => [
        for (final ask in (body['p_months'] as List).cast<Map>())
          {
            'tag': '${ask['budget_month']} ${ask['currency']}',
            if (ask['known'] == null)
              'month': _pocketMonth(ask['budget_month'], ask['currency']),
          },
      ],
      'get_pockets_month_v4' => _pocketMonth(
        body['p_budget_month'],
        body['p_currency'],
      ),
      'list-wallets' => {
        'success': true,
        'data': switch (body['householdIds']) {
          final List<dynamic> spaces => [
            for (final space in spaces)
              {
                'householdId': space,
                'status': 200,
                'success': true,
                'data': [_wallet(space), if (space == null) ..._newWallets],
              },
          ],
          _ => [
            _wallet(body['householdId']),
            if (body['householdId'] == null) ..._newWallets,
          ],
        },
      },
      'save-wallet' => {
        'success': true,
        'data': addWallet(body['name'] as String),
      },
      'recurring-read' when body['operation'] == 'badge' => {
        'success': true,
        'data': false,
      },
      'recurring-read' || 'list-recurring-occurrences' => page([]),
      'currency-rates' => {
        'baseCurrency': 'USD',
        'rates': {'USD': 1, 'EUR': 0.85},
        'fetchedAt': _today.toIso8601String(),
        'source': 'live',
        'isStale': false,
      },
      'manage-user-categories' => {
        'success': true,
        'preferences': <Object?>[],
        'rememberedDescriptions': <Object?>[],
      },
      'email-import-settings' => {
        'success': true,
        'data': {'enabled': false, 'whitelist': <Object?>[]},
      },
      'household_members' => [
        if (withSpace)
          {
            'household_id': appSpaceId,
            'households': _space,
            'user_id': appUserId,
          },
      ],
      'get_household_home_members_v1' => [
        _member(appUserId, 'Mia', 'admin'),
        _member(_memberId, 'Ana', 'member'),
      ],
      'households-register-device' ||
      'update-preferred-language' ||
      'update-preferred-timezone' ||
      'update-preferred-platform' ||
      'record_daily_app_activity' ||
      'register_pocket_client_capability_v1' => {'success': true},
      _ => null,
    };
  }

  /// One page of the changes since `p_cursor`, oldest first.
  Map<String, dynamic> _changes(Map<String, dynamic> body) {
    int revision(Map<String, dynamic> row) => row['sync_revision'] as int;
    final from =
        (body['p_after_revision'] as int?) ?? (body['p_cursor'] as int) - 1;
    final waiting = [
      for (final row in rows)
        if (revision(row) > from) row,
    ]..sort((a, b) => revision(a).compareTo(revision(b)));
    final page = waiting.take(body['p_limit'] as int).toList();
    final hasMore = waiting.length > page.length;
    return {
      'horizon': _horizon,
      'epoch': 1,
      'access': 'access-1',
      'households': [if (withSpace) appSpaceId],
      'transactions': page,
      'removedTransactionIds': <Object?>[],
      'transfers': <Object?>[],
      'removedTransferIds': <Object?>[],
      'hasMore': hasMore,
      if (hasMore)
        'next': {'revision': revision(page.last), 'id': page.last['id']},
      if (!hasMore && body['p_verify'] == true)
        'manifest': {
          'transactions': [
            for (final space in [null, if (withSpace) appSpaceId])
              _digest(space),
          ],
          'transfers': <Object?>[],
        },
    };
  }

  Map<String, dynamic> _digest(String? space) {
    var count = 0, ids = 0, revisions = 0;
    for (final row in rows.where((row) => row['household_id'] == space)) {
      count++;
      ids += int.parse((row['id'] as String).substring(0, 8), radix: 16);
      revisions += row['sync_revision'] as int;
    }
    return {
      'householdId': space,
      'count': count,
      'idChecksum': ids,
      'revisionChecksum': revisions,
    };
  }

  static const _stamps = {
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
  };

  static const _contact = {
    'id': '88888888-8888-4888-8888-888888888888',
    'user_id': appUserId,
    'phone_e164': null,
    'verified': false,
    'preferred_currency': 'EUR',
    'preferred_timezone': 'UTC',
    'preferred_language': 'en',
    'financial_month_start_day': 1,
    ..._stamps,
  };

  static const _profile = {
    'id': appUserId,
    'full_name': 'Mia',
    'avatar_url': null,
    'is_creator': false,
  };

  static const _space = {
    'id': appSpaceId,
    'name': 'Home',
    'owner_id': appUserId,
    'cover_image_url': null,
    'theme_color': null,
    'currency': 'EUR',
    'is_portfolio': false,
    ..._stamps,
  };

  late final _subscription = {
    'id': '66666666-6666-4666-8666-666666666666',
    'user_id': appUserId,
    'plan': 'plus',
    'status': 'active',
    'provider': 'app_store',
    'current_period_end': _today
        .add(const Duration(days: 20))
        .toIso8601String(),
    'cancel_at_period_end': false,
    ..._stamps,
  };

  static Map<String, dynamic> _member(String id, String name, String role) => {
    'id': '9${id.substring(1)}',
    'household_id': appSpaceId,
    'user_id': id,
    'role': role,
    'joined_at': '2026-01-01T00:00:00Z',
    ..._stamps,
    'users': {
      'id': id,
      'email': '$name@example.com',
      'full_name': name,
      'avatar_url': null,
    },
  };

  static Map<String, dynamic> _wallet(Object? space) => {
    'id': space == null ? _walletId : '${_walletId.substring(0, 35)}9',
    'user_id': appUserId,
    'household_id': space,
    'name': 'Checking',
    'icon': 'wallet',
    'color': '#6B7280',
    'currency': 'EUR',
    'opening_balance_cents': 100000,
    'current_balance_cents': 90000,
    'is_default': true,
  };

  static Map<String, dynamic> _pocketMonth(Object? month, Object? currency) => {
    'selected_currency': currency,
    'budget': {
      'id': 'budget $month $currency',
      'currency': currency,
      'total_budget_cents': 100000,
    },
    'envelopes': [
      {
        'id': 'pocket $month $currency',
        'name': 'Food',
        'currency': currency,
        'budget_amount_cents': 50000,
        'logo_url': null,
      },
    ],
    'allocations': <Object?>[],
    'category_links': <Object?>[],
    'total_spend_cents': 0,
    'server_revision': 1,
  };
}

class _FirebaseApp extends MockFirebaseApp {
  @override
  Future<List<CoreInitializeResponse>> initializeCore() async {
    final apps = await super.initializeCore();
    apps.single.pluginConstants = {
      'plugins.flutter.io/firebase_crashlytics': {
        'isCrashlyticsCollectionEnabled': true,
      },
    };
    return apps;
  }
}

ByteData? _answerPlugin(String channel, ByteData? message, String directory) {
  const codec = StandardMethodCodec();
  final answer = switch (channel) {
    'plugins.flutter.io/path_provider' => directory,
    'plugins.flutter.io/firebase_messaging' => switch (codec
        .decodeMethodCall(message)
        .method) {
      'Messaging#getToken' => {'token': 'push-token'},
      'Messaging#requestPermission' || 'Messaging#getNotificationSettings' => {
        'authorizationStatus': 1,
        for (final setting in [
          'alert',
          'announcement',
          'badge',
          'carPlay',
          'criticalAlert',
          'lockScreen',
          'notificationCenter',
          'showPreviews',
          'sound',
          'timeSensitive',
        ])
          setting: 1,
        'providesAppNotificationSettings': 0,
      },
      _ => null,
    },
    'dev.fluttercommunity.plus/package_info' => {
      'appName': 'Moneko',
      'packageName': 'app',
      'version': '6.0.5',
      'buildNumber': '1',
    },
    _ => null,
  };
  return channel.startsWith('flutter/')
      ? null
      : codec.encodeSuccessEnvelope(answer);
}
