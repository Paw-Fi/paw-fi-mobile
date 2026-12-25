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
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// What a phone on 6.0.3 stored and queued survives the update.
//
// test/fixtures/mobile_6_0_3_queue.sql is the local database of such a phone
// after working offline: local schema 17 and one waiting change of every
// kind 6.0.3 can queue, written by the 6.0.3 code itself (the generator
// beside it runs on commit fc17abc4). Two changes are stuck as 6.0.3 leaves
// them: a transfer edited, and one deleted, under the local ID after its
// create was stored; and an entry deleted under its local ID.
//
// The file is opened with today's code and sent through today's outbox to a
// server that answers as the real one does. Only the hour the phone was last
// used is moved to yesterday, so the test does not age.

const _owner = 'owner';
String _uuid(String tail) => '00000000-0000-4000-8000-${tail.padLeft(12, '0')}';
final _space = _uuid('f1');
final _walletMain = _uuid('a1');
final _walletSavings = _uuid('a2');

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _owner, email: 'o@x.test');
}

class _IdleAnalytics extends AnalyticsNotifier {
  _IdleAnalytics(super.ref) {
    state = AnalyticsData();
  }

  @override
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {}
}

WalletEntity _wallet(String id, String name) => WalletEntity(
  id: id,
  userId: _owner,
  householdId: null,
  name: name,
  icon: 'wallet',
  color: '#6B7280',
  currency: 'EUR',
  openingBalanceCents: 10000,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 10000,
);

final _wallets = [
  _wallet(_walletMain, 'Main'),
  _wallet(_walletSavings, 'Savings'),
  _wallet(_uuid('a3'), 'Old'),
];

class _Wallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => _wallets;
}

/// An entry as the server returns it.
Map<String, dynamic> _row(
  String id, {
  String type = 'expense',
  int cents = 1250,
  String category = 'groceries',
  String? merchant = 'Corner Shop',
  Map<String, dynamic> more = const {},
}) => {
  'id': id,
  'user_id': _owner,
  'type': type,
  'amount_cents': cents,
  'currency': 'EUR',
  'category': category,
  'merchant': merchant,
  'raw_text': 'Note $id',
  'date': '2026-12-20',
  'created_at': '2026-12-20T09:00:00.000Z',
  'updated_at': DateTime.now().toUtc().toIso8601String(),
  ...more,
};

Map<String, dynamic> _transfer(String id, int cents) => {
  'id': id,
  'from_account_id': _walletMain,
  'to_account_id': _walletSavings,
  'amount_cents': cents,
  'currency': 'EUR',
  'to_amount_cents': cents,
  'to_currency': 'EUR',
  'exchange_rate': '1',
  'fee_amount_cents': 0,
  'date': '2026-12-20',
  'time': '10:00:00',
  'note': null,
  'created_by_user_id': _owner,
  'household_id': null,
  'created_at': '2026-12-20T10:00:00Z',
};

/// A recurring series as the server returns it.
Map<String, dynamic> _series(
  String id,
  String category,
  int cents,
  String anchor,
) => _row(
  id,
  cents: cents,
  category: category,
  more: {
    'is_recurring': true,
    'recurrence_rule': {
      'frequency': 'monthly',
      'interval': 1,
      'anchor_date': anchor,
    },
  },
);

/// A due date of [series] recorded as paid.
Map<String, dynamic> _payment(
  String id,
  String series,
  String scheduled,
  int cents,
) => _row(
  id,
  cents: cents,
  category: 'rent',
  more: {
    'parent_recurring_id': series,
    'scheduled_occurrence_date': scheduled,
    'recurring_confirmed_at': '2026-12-20T09:00:00.000Z',
    'recurring_confirmation_source': 'user',
  },
);

Map<String, dynamic> _preference(String id, String label, String category) => {
  'id': id,
  'transactionType': 'expense',
  'anchorKind': 'merchant',
  'label': label,
  'category': category,
  'updatedAt': '2026-12-01T00:00:00.000Z',
};

/// Today's app on a phone's database.
class _App {
  _App(this.container, this.db, this.live, this.notices);

  final ProviderContainer container;
  final MonekoDatabase db;
  final SyncCoordinator live;

  /// What it told its user.
  final List<AppMutationErrorEvent> notices;

  /// One sync as the clock will stand [later]: past the retry delays until
  /// then.
  Future<int> syncLater(Duration later) => SyncCoordinator(
    database: db,
    now: () => DateTime.now().toUtc().add(later),
    dispatchMutation: live.dispatchMutation,
    onMutationCancelled: live.onMutationCancelled,
    onMutationSynced: live.onMutationSynced,
  ).drainOutbox();

  /// The app's own drain, as often as it finds work, then one after every
  /// retry delay has passed.
  Future<void> sync({Duration later = const Duration(hours: 1)}) async {
    final drainer = container.read(mobileOutboxDrainerProvider);
    var rounds = 0;
    while (await drainer.drain() > 0) {
      expect(++rounds, lessThan(20));
    }
    await syncLater(later);
  }

  Future<void> close() async {
    container.dispose();
    await db.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Every write that reached the server, in order: its function, procedure or
  // table, and its body.
  final sent = <(String, Map<String, dynamic>)>[];
  // What the server was asked without changing anything.
  final reads = <String>[];
  // What the server holds: entries (series and payments too) and transfers
  // by ID, remembered categories by ID.
  final entries = <String, Map<String, dynamic>>{};
  final transfers = <String, Map<String, dynamic>>{};
  final preferences = <String, Map<String, dynamic>>{};
  // Saves by their key: a repeated key returns what was stored.
  final saves = <String, Map<String, dynamic>>{};

  http.Response reply(http.Request request, Object body, [int status = 200]) =>
      http.Response(
        jsonEncode(body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );

  Future<http.Response> serve(http.Request request) async {
    final segments = request.url.pathSegments;
    final name = segments.last;
    final query = request.url.queryParameters;
    if (request.method == 'GET') {
      reads.add('$name?${request.url.query}');
      return switch (name) {
        'account_transfers' => reply(request, [
          for (final row in transfers.values)
            if (query['client_record_id'] == 'eq.${row['client_record_id']}')
              {'id': row['id'], 'fee_expense_id': null},
        ]),
        // The personal series, as the recurring list reads them.
        'expenses' when query['is_recurring'] == 'eq.true' => reply(request, [
          for (final row in entries.values)
            if (row['is_recurring'] == true && row['household_id'] == null) row,
        ]),
        // Nothing else is on the server: no Space budget yet.
        _ => reply(request, const <Object>[]),
      };
    }
    final decoded = request.body.isEmpty ? null : jsonDecode(request.body);
    final body = decoded is Map<String, dynamic>
        ? decoded
        : <String, dynamic>{};
    final isRpc = segments.contains('rpc');
    final isTable = segments.contains('rest') && !isRpc;
    if (name == 'recurring-read') {
      reads.add('recurring-read ${body['operation']} ${body['recurringId']}');
      return reply(request, {
        'success': true,
        'data': _series('${body['recurringId']}', 'reminder', 0, '2026-11-01'),
      });
    }
    if (name == 'manage-user-categories' &&
        body['action'] == 'list_preferences') {
      reads.add('list_preferences');
      return reply(request, {
        'success': true,
        'preferences': preferences.values.toList(),
        'rememberedDescriptions': <Object>[],
      });
    }
    // Every other procedure the phone calls only reads.
    if (isRpc &&
        !const {
          'households_settle_amount_and_notify_v2',
          'save_pockets_month_v1',
          'set_pocket_transaction_assignments_v1',
        }.contains(name)) {
      reads.add('rpc/$name');
      return reply(request, const <Object>[]);
    }
    sent.add((
      isRpc
          ? 'rpc/$name'
          : isTable
          ? '${request.method} $name'
          : name,
      {
        ...body,
        if (isTable && request.method == 'DELETE') '?': request.url.query,
      },
    ));
    if (isTable) return reply(request, const <Object>[], 201);
    switch (name) {
      case 'save-expense' || 'save-income':
        final key = body['idempotencyKey'] as String;
        final stored = saves.putIfAbsent(key, () {
          final id = _uuid('9${saves.length}');
          return entries[id] = _row(
            id,
            type: name == 'save-income' ? 'income' : 'expense',
            cents: ((body['amount'] as num) * 100).round(),
            category: body['category'] as String,
            merchant: body['merchant'] as String?,
            more: {
              'idempotency_key': key,
              'created_at': body['clientCreatedAt'],
              'household_id': body['householdId'],
              'account_id': body['accountId'],
              if (body['isRecurring'] == true) ...{
                'is_recurring': true,
                'recurrence_rule': body['recurrence_rule'],
              },
            },
          );
        });
        return reply(request, {'success': true, 'data': stored});
      case 'update-expense':
        final row = entries[body['expenseId']];
        if (row == null) return reply(request, {'success': false}, 404);
        row.addAll(Map<String, dynamic>.from(body['updates'] as Map));
        return reply(request, {'success': true, 'data': row});
      case 'update-transactions-batch':
        final rows = [
          for (final id in body['transactionIds'] as List) entries[id],
        ];
        if (rows.contains(null)) return reply(request, {'success': false}, 404);
        for (final row in rows) {
          row!.addAll(Map<String, dynamic>.from(body['updates'] as Map));
        }
        return reply(request, {'success': true, 'data': rows});
      case 'delete-expense':
        // As the server does: an ID it does not hold is refused.
        final ids = '${body['expenseIds']}'.split(',');
        if (!ids.every(entries.containsKey)) {
          return reply(request, {
            'success': false,
            'code': 'VALIDATION_ERROR',
            'error': 'Invalid expense ID',
          }, 400);
        }
        ids.forEach(entries.remove);
        return reply(request, {'success': true});
      case 'delete-recurring-template':
        if (entries.remove(body['recurringId']) == null) {
          return reply(request, {'success': false}, 404);
        }
        return reply(request, {'success': true});
      case 'skip-recurring-occurrence':
        final series = entries[body['recurringId']];
        if (series == null) return reply(request, {'success': false}, 404);
        final rule = Map<String, dynamic>.from(
          series['recurrence_rule'] as Map,
        );
        series['recurrence_rule'] = {
          ...rule,
          'excluded_dates': [
            ...rule['excluded_dates'] as List? ?? const <Object>[],
            body['scheduledOccurrenceDate'],
          ],
        };
        return reply(request, {'success': true, 'data': series});
      case 'confirm-recurring-occurrence' ||
          'update-recurring-occurrence' ||
          'unconfirm-recurring-occurrence':
        final paid = entries.values
            .where(
              (row) =>
                  row['parent_recurring_id'] == body['recurringId'] &&
                  row['scheduled_occurrence_date'] ==
                      body['scheduledOccurrenceDate'],
            )
            .firstOrNull;
        if (name.startsWith('unconfirm')) {
          if (paid == null) return reply(request, {'success': false}, 404);
          entries.remove(paid['id']);
          return reply(request, {'success': true});
        }
        if (name.startsWith('update') && paid == null) {
          return reply(request, {'success': false}, 404);
        }
        final cents = ((body['amount'] as num) * 100).round();
        final payment = paid == null
            ? entries[_uuid('c8')] = _payment(
                _uuid('c8'),
                '${body['recurringId']}',
                '${body['scheduledOccurrenceDate']}',
                cents,
              )
            : (paid..['amount_cents'] = cents);
        return reply(request, {
          'success': true,
          'data': {'transaction': payment},
        });
      case 'households_settle_amount_and_notify_v2':
        return reply(request, {
          'status': 'applied',
          'replayed': false,
          'client_mutation_id': body['p_client_mutation_id'],
          'settlement_event_id': _uuid('5f'),
          'requested_amount_cents': body['p_amount_cents'],
          'applied_amount_cents': body['p_amount_cents'],
          'pair_balance_before_cents': 10000,
          'pair_balance_after_cents': 7500,
          'current_net_cents': 7500,
          'cleared_pair_balance': false,
          'result_snapshot_token': 'v1:${'cd' * 32}',
        });
      case 'save-wallet':
        return reply(request, {
          'success': true,
          'data': {'id': _uuid('a9')},
        });
      case 'update-wallet' ||
          'archive-wallet' ||
          'restore-wallet' ||
          'update-wallet-balance':
        return reply(request, {
          'success': true,
          'data': {'id': body['accountId']},
        });
      case 'create-wallet-transfer':
        final id = _uuid('b9');
        return reply(request, {
          'success': true,
          'data': transfers[id] = {
            ..._transfer(id, body['amountCents'] as int),
            'client_record_id': body['clientRecordId'],
          },
        });
      case 'update-wallet-transfer':
        // As the server does: a local ID, or one it does not hold, is refused.
        final stored = transfers[body['transferId']];
        if (stored == null) return reply(request, {'success': false}, 404);
        stored.addAll({
          'amount_cents': body['amountCents'],
          'to_amount_cents': body['amountCents'],
        });
        return reply(request, {'success': true, 'data': stored});
      case 'delete-wallet-transfer':
        final stored = transfers.remove(body['transferId']);
        if (stored == null) return reply(request, {'success': false}, 404);
        return reply(request, {'success': true, 'data': stored});
      case 'save_pockets_month_v1':
        return reply(request, {
          'success': true,
          'budgetId': _uuid('d0'),
          'revision': (body['p_expected_revision'] as int) + 1,
          'canonicalPocketIds': <String, String>{},
        });
      case 'manage-user-categories':
        final id = '${body['preferenceId'] ?? _uuid('73')}';
        switch (body['action']) {
          case 'set_preference':
            preferences[id] = _preference(id, 'Corner Shop', 'groceries');
          case 'update_preference':
            preferences[id]!['category'] = body['category'];
          case 'delete_preference':
            preferences.remove(id);
        }
        return reply(request, {
          'success': true,
          if (preferences[id] case final preference?
              when '${body['action']}'.endsWith('_preference'))
            'preference': preference,
        });
      case 'save-transactions-batch':
        return reply(request, {
          'success': true,
          'results': [
            for (final (index, row)
                in (body['transactions'] as List).cast<Map>().indexed)
              {
                'index': index,
                'success': true,
                'data': entries[_uuid('8$index')] = _row(
                  _uuid('8$index'),
                  cents: ((row['amount'] as num) * 100).round(),
                  category: '${row['category']}',
                  merchant: null,
                ),
              },
          ],
        });
      default:
        return reply(request, {'success': true, 'data': <String, dynamic>{}});
    }
  }

  /// The phone as 6.0.3 left it, in a file of its own.
  Future<(Directory, Database)> phoneFrom603() async {
    final directory = await Directory.systemTemp.createTemp('moneko_6_0_3_');
    addTearDown(() => directory.delete(recursive: true));
    final yesterday = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    final fixture = File(
      'test/fixtures/mobile_6_0_3_queue.sql',
    ).readAsStringSync();
    const mark = '-- written: ';
    final written = const LineSplitter()
        .convert(fixture)
        .firstWhere((line) => line.startsWith(mark))
        .substring(mark.length);
    final raw = sqlite3.open('${directory.path}/moneko.db');
    raw.execute(
      fixture.replaceAll(
        '$written:',
        '${yesterday}T${written.substring(written.length - 2)}:',
      ),
    );
    return (directory, raw);
  }

  // The server as that phone last saw it, plus what it stored of the phone
  // without the phone learning the ID in time: the entry and the transfer
  // that were changed under their local IDs. The other such transfer has
  // been deleted from another device since.
  void serverAsThePhoneLeftIt() {
    final e1 = _uuid('e1'), e2 = _uuid('e2'), e3 = _uuid('e3');
    final e4 = _uuid('e4'), e6 = _uuid('e6');
    final rent = _uuid('c1'), gym = _uuid('c3');
    for (final id in [e1, e2, e3, e4, e6]) {
      entries[id] = _row(id);
    }
    entries[rent] = _series(rent, 'rent', 80000, '2026-11-20');
    entries[gym] = _series(gym, 'gym', 3000, '2026-11-05');
    entries[_uuid('c2')] = _payment(_uuid('c2'), rent, '2026-11-20', 80000);
    entries[_uuid('c4')] = _payment(_uuid('c4'), rent, '2026-10-20', 80000);
    transfers[_uuid('b2')] = {
      ..._transfer(_uuid('b2'), 2500),
      'client_record_id': 'mobile-pending-${_uuid('15')}',
    };
    transfers[_uuid('b3')] = _transfer(_uuid('b3'), 4000);
    preferences[_uuid('71')] = _preference(_uuid('71'), 'Bakery', 'groceries');
    preferences[_uuid('72')] = _preference(_uuid('72'), 'Kiosk', 'groceries');
  }

  /// Today's app on [db]: its real outbox, and what it tells its user.
  Future<_App> appOn(MonekoDatabase db) async {
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
        analyticsProvider.overrideWith(_IdleAnalytics.new),
        walletAuthHeadersProvider.overrideWith(
          (ref) => const {'Authorization': 'Bearer test'},
        ),
        effectiveScopeWalletsProvider.overrideWith((ref) => _wallets),
        archivedScopedAccountsProvider.overrideWith((ref) async => const []),
        scopedWalletsProvider.overrideWith(_Wallets.new),
        walletsScopeQueryProvider.overrideWithValue(
          WalletsScopeQuery(
            userId: _owner,
            householdId: null,
            selectedCurrency: 'EUR',
            currentMonthStart: DateTime(2026, 12),
          ),
        ),
      ],
    );
    final notices = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, event) {
      if (event != null) notices.add(event);
    });
    return _App(
      container,
      db,
      await container.read(mobileOutboxSyncCoordinatorProvider.future),
      notices,
    );
  }

  // How the servers answer a request that does not carry the session of the
  // signed-in user. A function, or the gateway in front of it, answers 401
  // with [notKnown]. The database refuses a token it cannot accept with
  // [badToken] (401); a request with no token at all it treats as a
  // stranger's: it shows no rows, changes none, and refuses a procedure or a
  // new row with "permission denied" (401). A session it does not accept
  // cannot be renewed either.
  Object notKnown = const <String, dynamic>{};
  var badToken = 'PGRST301';
  // What was asked without the session: of the functions or the database
  // ('functions', 'rest'), and with which Authorization.
  final turnedAway = <(String, String?)>[];

  Future<http.Response> answer(http.Request request) async {
    final segments = request.url.pathSegments;
    final authorization = request.headers['authorization'];
    if (segments.first == 'auth') {
      return segments.last == 'token'
          ? reply(request, {
              'code': 400,
              'error_code': 'refresh_token_not_found',
              'msg': 'Invalid Refresh Token: Refresh Token Not Found',
            }, 400)
          : http.Response('', 204, request: request);
    }
    if (authorization == 'Bearer fixture') return serve(request);
    turnedAway.add((segments[0], authorization));
    if (segments.first == 'functions') return reply(request, notKnown, 401);
    Map<String, dynamic> refusal(String code, String message) => {
      'code': code,
      'details': null,
      'hint': null,
      'message': message,
    };
    // Without a session the app sends the database its public key in the
    // place of the token.
    if (authorization != 'Bearer sb_publishable_fixture') {
      return reply(request, refusal(badToken, 'JWT expired'), 401);
    }
    if (segments.contains('rpc')) {
      return reply(
        request,
        refusal('42501', 'permission denied for function ${segments.last}'),
        401,
      );
    }
    return switch (request.method) {
      'GET' => reply(request, const <Object>[]),
      'DELETE' => http.Response('', 204, request: request),
      _ => reply(
        request,
        refusal(
          '42501',
          'new row violates row-level security policy for table '
              '"${segments.last}"',
        ),
        401,
      ),
    };
  }

  Future<void> signIn([String token = 'fixture']) =>
      Supabase.instance.client.auth.recoverSession(
        jsonEncode({
          'access_token': token,
          'refresh_token': 'fixture',
          'token_type': 'bearer',
          'expires_in': 3600,
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          'user': {
            'id': _owner,
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-10-01T00:00:00Z',
          },
        }),
      );

  void forgetServer() {
    for (final held in [entries, transfers, preferences, saves]) {
      held.clear();
    }
    sent.clear();
    reads.clear();
    turnedAway.clear();
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      // The new kind of public key: without a session the app then sends a
      // function no Authorization at all.
      publishableKey: 'sb_publishable_fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient(answer),
    );
  });
  setUp(() {
    forgetServer();
    return signIn();
  });
  tearDownAll(() => Supabase.instance.client.auth.signOut());

  test('every change a 6.0.3 phone had queued is sent once, in order, under '
      'the right IDs; the stuck ones recover or are undone and said', () async {
    final (directory, raw) = await phoneFrom603();
    expect(raw.select('PRAGMA user_version').single.values.single, 17);

    final e1 = _uuid('e1'), e2 = _uuid('e2'), e3 = _uuid('e3');
    final e4 = _uuid('e4'), e6 = _uuid('e6');
    final rent = _uuid('c1'), gym = _uuid('c3');
    serverAsThePhoneLeftIt();

    // The update: today's code opens the same file.
    final db = MonekoDatabase.fromExistingDatabaseForTesting(raw)
      ..bindTransactionSession(_owner);
    expect(raw.select('PRAGMA user_version').single.values.single, 17);
    final queued = await db.getOutboxMutations();
    final payloads = {
      for (final row in queued)
        row.clientMutationId:
            jsonDecode(row.payloadJson) as Map<String, dynamic>,
    };
    expect(queued, hasLength(47));
    expect(
      {
        for (final row in queued)
          row.operation == 'invoke_function'
              ? '${payloads[row.clientMutationId]!['functionName']}'
              : row.operation,
      },
      {
        'create',
        'update_transaction',
        'batch_update_transaction',
        'delete_transaction',
        'save_shared_budget',
        localHouseholdSettlementMutationOperation,
        'save-wallet',
        'update-wallet',
        'archive-wallet',
        'restore-wallet',
        'update-wallet-balance',
        'create-wallet-transfer',
        'update-wallet-transfer',
        'delete-wallet-transfer',
        'save_pockets_month',
        'assign_pocket_category',
        'set_pocket_assignments',
        'skip_recurring_occurrence',
        localRecurringOccurrenceConfirmationMutationOperation,
        'update_recurring_occurrence',
        'unconfirm_recurring_occurrence',
        'delete_recurring_template',
        'recurring-lifecycle',
        'save_scenario_history',
        'delete_scenario_history',
        'save_category_remap',
        'delete_category_remap',
        'set_preference',
        'update_preference',
        'delete_preference',
        'delete_remembered_description',
        importBatchEntityType,
        'analyze_ai_input',
      },
      reason: 'the fixture holds every kind of change 6.0.3 can queue',
    );

    /// The one queued change of [kind] (its operation, or the function it
    /// calls) that [test] picks.
    String the(
      String kind, [
      bool Function(LocalMutationOutboxData row, Map<String, dynamic> payload)?
      test,
    ]) => queued
        .where(
          (row) =>
              (row.operation == kind ||
                  payloads[row.clientMutationId]!['functionName'] == kind) &&
              (test?.call(row, payloads[row.clientMutationId]!) ?? true),
        )
        .single
        .clientMutationId;
    Map<String, dynamic> body(String id) =>
        Map<String, dynamic>.from(payloads[id]!['requestBody'] as Map);
    Map<String, dynamic> keys(String id) => {
      for (final key in [
        'clientRecordId',
        'clientMutationId',
        'idempotencyKey',
      ])
        key: payloads[id]![key],
    };
    String create(String localId) =>
        the('create', (row, _) => row.entityId == localId);
    // Waiting to be sent: not tried yet, tried without a connection, or
    // being sent when the phone was closed.
    bool waits(LocalMutationOutboxData row) => const {
      localMutationStatusQueued,
      localMutationStatusFailed,
      localMutationStatusSyncing,
    }.contains(row.status);

    const stuckTransfer = 'optimistic-transfer-1766500000001015';
    const goneTransfer = 'optimistic-transfer-1766500000001040';
    const storedEntryLocalId = 'optimistic_1766500000001006_6';
    final edit = the('update_transaction');
    final batch = the('batch_update_transaction');
    final delete = the('delete_transaction', (_, p) => p['expenseIds'] == e4);
    final deleteUnderLocalId = the(
      'delete_transaction',
      (_, p) => p['expenseIds'] == storedEntryLocalId,
    );
    final newWallet = the('save-wallet');
    final balance = the('update-wallet-balance');
    final editUnderLocalId = the('update-wallet-transfer');
    final deleteOfGoneTransfer = the(
      'delete-wallet-transfer',
      (row, _) => row.entityId == goneTransfer,
    );
    final month = the('save_pockets_month');
    final seriesDelete = the('delete_recurring_template');
    final waitingCapture = the(
      'analyze_ai_input',
      (row, _) => row.status == 'awaiting_ai',
    );
    final heldSave = create('optimistic_1766500000001031_31');
    // Two had been tried without a connection, one was being sent when the
    // phone was closed.
    expect(
      {
        for (final row in queued)
          if (waits(row) && row.status != localMutationStatusQueued)
            row.clientMutationId: (row.status, row.attemptCount),
      },
      {
        create('optimistic_1766500000001001_1'): (localMutationStatusFailed, 2),
        newWallet: (localMutationStatusFailed, 1),
        edit: (localMutationStatusSyncing, 0),
      },
    );
    // The stuck changes are what 6.0.3 left: under the local ID, their
    // creates stored before.
    expect(body(editUnderLocalId)['transferId'], stuckTransfer);
    expect(body(deleteOfGoneTransfer)['transferId'], goneTransfer);
    for (final stored in [
      create(storedEntryLocalId),
      the('create-wallet-transfer', (row, _) => row.entityId == stuckTransfer),
      the('create-wallet-transfer', (row, _) => row.entityId == goneTransfer),
    ]) {
      expect(
        queued.singleWhere((row) => row.clientMutationId == stored).status,
        localMutationStatusSynced,
      );
    }

    // What the server must receive for each waiting change: the function,
    // procedure or table, and the body.
    final expected = <String, (String, Object)>{
      create('optimistic_1766500000001001_1'): (
        'save-expense',
        body(create('optimistic_1766500000001001_1')),
      ),
      create('optimistic_1766500000001002_2'): (
        'save-income',
        body(create('optimistic_1766500000001002_2')),
      ),
      edit: (
        'update-expense',
        {
          ...keys(edit),
          'userId': _owner,
          'expenseId': e1,
          'updates': {'category': 'dining'},
          'baseline': {'category': 'groceries'},
        },
      ),
      batch: (
        'update-transactions-batch',
        {
          ...keys(batch),
          'transactionIds': [e2, e3],
          'householdId': null,
          'currencies': ['EUR'],
          'updates': {'merchant': 'Bakery'},
          'descriptorsById': {e2: 'corner shop', e3: 'corner shop'},
          'baselinesById': {
            e2: {'merchant': 'Corner Shop'},
            e3: {'merchant': 'Corner Shop'},
          },
        },
      ),
      delete: (
        'delete-expense',
        {...keys(delete), 'userId': _owner, 'expenseIds': e4},
      ),
      // Recovered: under the ID the server stored the entry as.
      deleteUnderLocalId: (
        'delete-expense',
        {...keys(deleteUnderLocalId), 'userId': _owner, 'expenseIds': e6},
      ),
      create('optimistic_1766500000001007_7'): (
        'save-expense',
        allOf(
          equals(body(create('optimistic_1766500000001007_7'))),
          containsPair('householdId', _space),
          containsPair('payerUserId', _owner),
          containsPair('customSplits', {
            'splitType': 'equal',
            'memberSplits': [
              {'userId': _owner},
              {'userId': 'member'},
            ],
          }),
        ),
      ),
      the('save_shared_budget'): (
        'POST shared_budgets',
        {
          'household_id': _space,
          'period': 'monthly',
          'currency': 'EUR',
          'budget_type': 'household',
          'is_active': true,
          'name': 'Groceries',
          'amount_cents': 40000,
          'warn_threshold': 0.8,
          'alert_threshold': 1.0,
          'count_split_portion_only': false,
        },
      ),
      the(localHouseholdSettlementMutationOperation): (
        'rpc/households_settle_amount_and_notify_v2',
        {
          'p_household_id': _space,
          'p_member_user_id': 'member',
          'p_mode': 'to_member',
          'p_amount_cents': 2500,
          'p_currency': 'EUR',
          'p_settlement_note': null,
          'p_expected_snapshot_token': 'v1:${'ab' * 32}',
          'p_client_mutation_id': _uuid('5e'),
        },
      ),
      newWallet: (
        'save-wallet',
        {...body(newWallet), 'clientMutationId': newWallet},
      ),
      the('update-wallet'): ('update-wallet', body(the('update-wallet'))),
      the('archive-wallet'): ('archive-wallet', body(the('archive-wallet'))),
      balance: (
        'update-wallet-balance',
        {...body(balance), 'clientMutationId': balance},
      ),
      the('restore-wallet'): ('restore-wallet', body(the('restore-wallet'))),
      the('create-wallet-transfer', (row, _) => waits(row)): (
        'create-wallet-transfer',
        body(the('create-wallet-transfer', (row, _) => waits(row))),
      ),
      // Recovered: under the ID the server stored the transfer as.
      editUnderLocalId: (
        'update-wallet-transfer',
        {...body(editUnderLocalId), 'transferId': _uuid('b2')},
      ),
      the('delete-wallet-transfer', (row, _) => row.entityId == _uuid('b3')): (
        'delete-wallet-transfer',
        {'transferId': _uuid('b3')},
      ),
      month: (
        'rpc/save_pockets_month_v1',
        {
          'p_user_id': _owner,
          'p_scope': 'personal',
          'p_household_id': null,
          'p_period_month': '2026-12-01',
          'p_currency': 'EUR',
          'p_expected_revision': 4,
          'p_mutation_id': '$month:${payloads[month]!['mutationRevision']}',
          'p_snapshot': payloads[month],
        },
      ),
      the('assign_pocket_category'): (
        'POST envelope_category_links',
        allOf(
          containsPair('envelope_id', _uuid('d1')),
          containsPair('category', 'snacks'),
        ),
      ),
      the('set_pocket_assignments'): (
        'rpc/set_pocket_transaction_assignments_v1',
        {
          'p_user_id': _owner,
          'p_mutation_id':
              payloads[the('set_pocket_assignments')]!['requestMutationId'],
          'p_changes': [
            {'expenseId': e2, 'pocketId': _uuid('d1'), 'state': 'include'},
          ],
        },
      ),
      create('optimistic_1766500000001021_21'): (
        'save-expense',
        allOf(
          equals(body(create('optimistic_1766500000001021_21'))),
          containsPair('isRecurring', true),
        ),
      ),
      for (final kind in [
        'skip_recurring_occurrence',
        localRecurringOccurrenceConfirmationMutationOperation,
        'update_recurring_occurrence',
        'unconfirm_recurring_occurrence',
      ])
        the(kind): (
          switch (kind) {
            'skip_recurring_occurrence' => 'skip-recurring-occurrence',
            'update_recurring_occurrence' => 'update-recurring-occurrence',
            'unconfirm_recurring_occurrence' =>
              'unconfirm-recurring-occurrence',
            _ => 'confirm-recurring-occurrence',
          },
          body(the(kind)),
        ),
      seriesDelete: (
        'delete-recurring-template',
        {...keys(seriesDelete), 'userId': _owner, 'recurringId': gym},
      ),
      for (final series in [_uuid('c5'), _uuid('c6'), _uuid('c7')])
        the('recurring-lifecycle', (row, _) => row.entityId == series): (
          'recurring-lifecycle',
          body(the('recurring-lifecycle', (row, _) => row.entityId == series)),
        ),
      the('save_scenario_history'): (
        'POST ai_scenario_history',
        {
          'id': _uuid('51'),
          'user_id': _owner,
          'household_id': null,
          'question': 'Can I afford a new bike?',
          'answer': 'Yes, in March.',
          'target_date': '2027-03-01',
          'currency': 'EUR',
          'mode': 'personal',
        },
      ),
      the('delete_scenario_history'): (
        'DELETE ai_scenario_history',
        {'?': 'id=eq.${_uuid('52')}'},
      ),
      the('save_category_remap', (row, _) => waits(row)): (
        'manage-user-categories',
        {
          'action': 'save_rule',
          'transactionType': 'expense',
          'fromCategory': 'coffee',
          'toCategory': 'dining',
        },
      ),
      the('delete_category_remap'): (
        'manage-user-categories',
        {
          'action': 'delete_rule',
          'transactionType': 'expense',
          'fromCategory': 'taxi',
        },
      ),
      the('set_preference'): (
        'manage-user-categories',
        {'action': 'set_preference', 'expenseId': e3, 'category': 'groceries'},
      ),
      the('update_preference'): (
        'manage-user-categories',
        {
          'action': 'update_preference',
          'preferenceId': _uuid('71'),
          'category': 'dining',
        },
      ),
      the('delete_preference'): (
        'manage-user-categories',
        {'action': 'delete_preference', 'preferenceId': _uuid('72')},
      ),
      the('delete_remembered_description'): (
        'manage-user-categories',
        {
          'action': 'delete_remembered_description',
          'transactionType': 'expense',
          'matchKey': 'flat white',
        },
      ),
      the(importBatchEntityType): (
        'save-transactions-batch',
        body(the(importBatchEntityType)),
      ),
      create('optimistic_1766500000001033_33'): (
        'save-expense',
        body(create('optimistic_1766500000001033_33')),
      ),
    };
    // Every waiting change is accounted for: sent, or one of these three.
    final notSent = {deleteOfGoneTransfer, waitingCapture, heldSave};
    expect(
      {
        for (final row in queued)
          if (row.status != localMutationStatusSynced) row.clientMutationId,
      },
      {...expected.keys, ...notSent},
    );

    final app = await appOn(db);
    addTearDown(app.close);
    final notices = app.notices;
    final sync = app.sync;

    await sync();

    // Sent once each, in the order they were queued.
    final order = [
      for (final row in queued)
        if (expected.containsKey(row.clientMutationId)) row.clientMutationId,
    ];
    expect(
      [for (final (name, _) in sent) name],
      [for (final id in order) expected[id]!.$1],
    );
    for (final (index, id) in order.indexed) {
      expect(
        // The phone's time zone is not part of what was queued.
        {...sent[index].$2}..remove('clientTimezoneOffsetMinutes'),
        expected[id]!.$2,
        reason: '${expected[id]!.$1} for $id',
      );
    }
    // The two transfers changed under a local ID were looked up once each,
    // by the key their creates were sent with.
    expect(
      [
        for (final read in reads)
          if (read.startsWith('account_transfers'))
            Uri.splitQueryString(read.split('?').last)['client_record_id'],
      ],
      ['eq.mobile-pending-${_uuid('15')}', 'eq.mobile-pending-${_uuid('40')}'],
    );

    // Nothing is left to send, and a later sync sends nothing again.
    final after = {
      for (final row in await db.getOutboxMutations())
        row.clientMutationId: row,
    };
    expect(after.keys, [for (final row in queued) row.clientMutationId]);
    expect(
      {
        for (final row in after.values)
          if (row.status != localMutationStatusSynced)
            row.clientMutationId: row.status,
      },
      {
        // Its transfer is gone from the server: undone, and said below.
        deleteOfGoneTransfer: localMutationStatusCancelled,
        // Not the queue's to send: they wait for their user, unchanged.
        waitingCapture: 'awaiting_ai',
        heldSave: localMutationStatusNeedsReview,
      },
    );
    for (final id in [waitingCapture, heldSave]) {
      expect(jsonDecode(after[id]!.payloadJson), payloads[id]);
    }
    expect(after[heldSave]!.lastError, spaceAccessRevokedCode);
    // Both are still offered to their user.
    expect(
      [
        for (final row in await db.getReviewedTransactionCreates(_owner))
          row.clientMutationId,
      ],
      [heldSave],
    );
    expect(
      [
        for (final capture in await AiInputCaptureRepository(
          db,
          directory: () async => directory,
        ).pending(_owner))
          capture.mutation.clientMutationId,
      ],
      [waitingCapture],
    );
    final sentBefore = sent.length;
    await sync();
    expect(sent, hasLength(sentBefore));

    // What the user is told: the settlement went through, and the delete of
    // the transfer that is gone was undone.
    expect(
      [
        for (final notice in notices)
          (
            notice.feature,
            notice.id,
            notice.ownerId,
            '${notice.originalError}',
          ),
      ],
      [
        (householdSettlementCompletedFeature, _uuid('5e'), _owner, 'null'),
        (
          transferChangeErrorFeature,
          deleteOfGoneTransfer,
          _owner,
          localWalletTransferNotStoredCode,
        ),
      ],
    );

    // The server holds each change once.
    expect(entries.keys.toSet(), {
      e1,
      e2,
      e3,
      rent,
      _uuid('c2'),
      // The five saves, the payment confirmed and the imported row.
      for (var n = 0; n < 5; n++) _uuid('9$n'),
      _uuid('c8'),
      _uuid('80'),
    });
    expect(entries[e1]!['category'], 'dining');
    expect(
      [entries[e2]!['merchant'], entries[e3]!['merchant']],
      ['Bakery', 'Bakery'],
    );
    expect(entries[_uuid('c2')]!['amount_cents'], 81000);
    expect((entries[rent]!['recurrence_rule'] as Map)['excluded_dates'], [
      '2027-01-20',
    ]);
    expect(
      {for (final row in transfers.values) row['id']: row['amount_cents']},
      {_uuid('b2'): 3000, _uuid('b9'): 1500},
    );
    expect(preferences.keys.toSet(), {_uuid('71'), _uuid('73')});
    expect(preferences[_uuid('71')]!['category'], 'dining');

    // The phone shows the same: every entry under the server's ID, nothing
    // twice, nothing under a local ID but the save still held for review.
    final shown = {
      for (final row in raw.select(
        'SELECT id, sync_status, amount_cents FROM local_transactions',
      ))
        row['id'] as String: (row['sync_status'], row['amount_cents']),
    };
    expect(
      {
        for (final id in shown.keys)
          if (!id.startsWith('transfer:')) id,
      },
      {...entries.keys, 'optimistic_1766500000001031_31'},
    );
    expect(shown.keys.where((id) => id.startsWith('transfer:')).toSet(), {
      for (final id in [
        _uuid('b2'),
        _uuid('b9'),
        // Deleted elsewhere: its delete from here was undone, so it stays
        // until the next read of the server.
        _uuid('b4'),
      ])
        for (final leg in ['in', 'out']) 'transfer:$id:$leg',
    });
    expect(shown['transfer:${_uuid('b2')}:out'], ('synced', 3000));
    expect(
      {
        for (final MapEntry(:key, :value) in shown.entries)
          if (value.$1 != 'synced') key,
      },
      {'optimistic_1766500000001031_31'},
    );
  });

  // K-11. A change can go out while the app holds no session, or one the
  // server no longer accepts; with the new public key a request without a
  // session reaches a function with no Authorization at all. What the server
  // answers to that says nothing about the change. Each waiting change of the
  // 6.0.3 phone, alone in its queue, must stay as it is through such answers,
  // and go out as if nothing had happened once the session is back.
  group('a waiting change that goes out without a session the server '
      'accepts', () {
    const waits = {
      localMutationStatusQueued,
      localMutationStatusFailed,
      localMutationStatusSyncing,
    };

    /// Everything the phone holds besides its queue, by table.
    Map<String, String> held(Database raw) => {
      for (final table in raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%' AND name != 'local_mutation_outbox'",
      ))
        '${table['name']}': jsonEncode(
          raw
              .select('SELECT * FROM "${table['name']}" ORDER BY rowid')
              .toList(),
          toEncodable: (value) => '$value',
        ),
    };

    // How each change ends when nothing disturbs it, by its queue ID.
    final undisturbedRuns = <int, String>{};

    /// [value] without the clock times the stand-in server stamps its rows
    /// with.
    Object? timeless(Object? value) => switch (value) {
      Map() => {
        for (final MapEntry(:key, :value) in value.entries)
          if (key != 'updated_at') key: timeless(value),
      },
      List() => [for (final item in value) timeless(item)],
      _ => value,
    };

    /// A phone whose queue holds only the waiting change [id], synced with
    /// its session after [first]: how the change ends, what the server
    /// received and holds, and what the user was told.
    Future<String> run(
      int id, {
      Future<void> Function(_App app, Database raw)? first,
    }) async {
      forgetServer();
      serverAsThePhoneLeftIt();
      final (_, raw) = await phoneFrom603();
      raw.execute(
        'DELETE FROM local_mutation_outbox WHERE id != ? AND status != ?',
        [id, localMutationStatusSynced],
      );
      final db = MonekoDatabase.fromExistingDatabaseForTesting(raw)
        ..bindTransactionSession(_owner);
      final app = await appOn(db);
      await first?.call(app, raw);
      await signIn();
      // The app syncs by itself as soon as the session is back.
      await pumpEventQueue();
      await app.sync(later: const Duration(days: 1));
      final outcome = jsonEncode(
        timeless({
          'status': (await db.getOutboxMutations())
              .singleWhere((row) => row.id == id)
              .status,
          'sent': [
            // The phone stamps a Pocket's category with the time it sends it.
            for (final (name, body) in sent)
              [
                name,
                name.endsWith('envelope_category_links')
                    ? ({...body}..remove('created_at'))
                    : body,
              ],
          ],
          'server': [entries, transfers, preferences],
          'told': [
            for (final notice in app.notices)
              [notice.feature, '${notice.originalError}'],
          ],
        }),
        toEncodable: (value) => '$value',
      );
      await app.close();
      return outcome;
    }

    for (final (answered, staleToken, reply, databaseReply) in const [
      (
        'the gateway finds no Authorization header',
        null,
        {
          'code': 'UNAUTHORIZED_NO_AUTH_HEADER',
          'message': 'Missing authorization header',
        },
        '',
      ),
      (
        'the function itself finds no signed-in user',
        null,
        {'success': false, 'error': 'Unauthorized', 'code': 'UNAUTHORIZED'},
        '',
      ),
      (
        'the gateway refuses the token, in its older words',
        'stale',
        {'code': 401, 'message': 'Invalid JWT'},
        'PGRST301',
      ),
      (
        'the gateway refuses the token',
        'stale',
        {'code': 'UNAUTHORIZED_INVALID_JWT_FORMAT', 'message': 'Invalid JWT'},
        'PGRST303',
      ),
    ]) {
      test('$answered: it stays as it is, and goes out once the session is '
          'back', () async {
        final (_, fixture) = await phoneFrom603();
        final changes = [
          for (final row in fixture.select(
            'SELECT id, operation, status, payload_json '
            'FROM local_mutation_outbox WHERE status != ? ORDER BY id',
            [localMutationStatusSynced],
          ))
            (
              id: row['id'] as int,
              status: row['status'] as String,
              kind: switch (jsonDecode(row['payload_json'] as String)) {
                {'functionName': final String function} =>
                  '${row['operation']} $function',
                _ => '${row['operation']}',
              },
              // The delete queued under a local ID: sending it starts by
              // taking the stored copy off the phone, as its user asked.
              takesEntryOffThePhone: (row['payload_json'] as String).contains(
                '"expenseIds":"optimistic_',
              ),
            ),
        ];
        fixture.dispose();
        expect(changes, hasLength(42));

        final lost = <String>[];
        for (final change in changes) {
          final label = '#${change.id} ${change.kind}';
          final undisturbed = undisturbedRuns[change.id] ??= await run(
            change.id,
          );
          notKnown = reply;
          badToken = databaseReply;
          final disturbed = await run(
            change.id,
            first: (app, raw) async {
              staleToken == null
                  ? await Supabase.instance.client.auth.signOut()
                  : await signIn(staleToken);
              final before = held(raw);
              // The app's own sync, then five more, each an hour later:
              // fewer than the attempts a change with a bounded number of
              // them may use (a balance change, see isDurableWalletWrite).
              await app.container.read(mobileOutboxDrainerProvider).drain();
              for (var hours = 1; hours <= 5; hours++) {
                await app.syncLater(Duration(hours: hours));
              }
              final now = (await app.db.getOutboxMutations()).singleWhere(
                (row) => row.id == change.id,
              );
              if (waits.contains(change.status)
                  ? !waits.contains(now.status) ||
                        now.status == localMutationStatusSyncing
                  : now.status != change.status) {
                lost.add(
                  '$label: was ${change.status}, is ${now.status} '
                  '(${now.lastError})',
                );
              }
              if (sent.isNotEmpty) {
                lost.add('$label: accepted without the session');
              }
              final after = held(raw);
              final changed = [
                for (final table in before.keys)
                  if (before[table] != after[table]) table,
              ];
              if (changed.isNotEmpty && !change.takesEntryOffThePhone) {
                lost.add('$label: the phone no longer holds the same $changed');
              }
              if (app.notices.isNotEmpty) {
                lost.add(
                  '$label: told ${[for (final n in app.notices) n.feature]}',
                );
              }
              // How the requests went out. Without a session: to a function
              // without any Authorization, to the database with the public
              // key in its place. With a session: with its token first.
              final withoutSession = {
                'functions': null,
                'rest': 'Bearer sb_publishable_fixture',
              };
              final first = <String, String?>{};
              for (final (server, authorization) in turnedAway) {
                first.putIfAbsent(server, () => authorization);
                if (authorization != withoutSession[server] &&
                    authorization != 'Bearer $staleToken') {
                  lost.add('$label: asked $server with $authorization');
                }
              }
              for (final MapEntry(key: server, value: authorization)
                  in first.entries) {
                if (authorization !=
                    (staleToken == null
                        ? withoutSession[server]
                        : 'Bearer $staleToken')) {
                  lost.add('$label: first asked $server with $authorization');
                }
              }
            },
          );
          if (disturbed != undisturbed) {
            lost.add(
              '$label: with the session back it ends as\n  $disturbed\n'
              'instead of\n  $undisturbed',
            );
          }
        }
        expect(lost, isEmpty, reason: lost.join('\n'));
      }, timeout: const Timeout(Duration(minutes: 3)));
    }
  });
}
