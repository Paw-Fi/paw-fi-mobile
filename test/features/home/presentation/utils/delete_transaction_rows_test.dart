import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/utils/delete_transaction_rows.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _userId = '00000000-0000-4000-8000-000000000001';
const _transferId = '00000000-0000-4000-8000-000000000002';
const _feeId = '00000000-0000-4000-8000-000000000003';
const _expenseId = '00000000-0000-4000-8000-000000000004';
const _out = 'transfer:$_transferId:out';
const _in = 'transfer:$_transferId:in';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: 'me@example.com');
}

void main() {
  final l10n = AppLocalizationsEn();
  final requests = <({String name, Map<String, dynamic> body})>[];
  final answers = <String, (int, Map<String, dynamic>)>{};
  var offline = false;
  late SharedPreferences prefs;
  late MonekoDatabase database;
  late ProviderContainer app;
  late Map<String, ExpenseEntry> rows;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final name = request.url.pathSegments.last;
        final isDelete = name.startsWith('delete-');
        if (offline || !isDelete) {
          throw http.ClientException('offline', request.url);
        }
        requests.add((
          name: name,
          body: jsonDecode(request.body) as Map<String, dynamic>,
        ));
        final (status, body) = answers[name] ?? (200, {'success': true});
        return http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    requests.clear();
    answers.clear();
    offline = false;
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final date = DateTime(2026, 12, 1);
    ExpenseEntry expense(String id, {String? feeOf}) => ExpenseEntry(
      id: id,
      userId: _userId,
      date: date,
      createdAt: date,
      amountCents: 300,
      currency: 'EUR',
      type: 'expense',
      category: feeOf == null ? 'groceries' : 'bank fees',
      transferFeeTransferId: feeOf,
      walletId: feeOf == null ? null : 'from',
    );
    rows = {
      for (final row in [
        ...buildWalletTransferFeedEntries(
          transferJson: {
            'id': _transferId,
            'from_account_id': 'from',
            'to_account_id': 'to',
            'amount_cents': 1000,
            'currency': 'EUR',
            'date': '2026-12-01',
            'created_by_user_id': _userId,
            'created_at': '2026-12-01T10:00:00Z',
          },
          fallbackUserId: _userId,
        ),
        expense(_feeId, feeOf: _transferId),
        expense(_expenseId),
      ])
        row.id: row,
    };
    await database.upsertTransactions(rows.values.toList());
    app = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        walletAuthHeadersProvider.overrideWith(
          (ref) => const {'Authorization': 'Bearer test'},
        ),
        walletScopeHouseholdIdProvider.overrideWithValue(null),
        effectiveScopeWalletsProvider.overrideWithValue(const <WalletEntity>[]),
      ],
    );
    addTearDown(app.dispose);
  });

  Future<({List<ExpenseEntry> kept, String? error})> delete(List<String> ids) =>
      deleteTransactionRows(app, l10n, [for (final id in ids) rows[id]!]);

  Future<Set<String>> stored() async => {
    for (final id in rows.keys)
      if (await database.getTransactionByIdOrClientRecordId(id) != null) id,
  };

  for (final leg in [_out, _in]) {
    test(
      'deleting $leg deletes the transfer, with its other leg and its fee', //
      () async {
        final result = await delete([leg]);

        expect(result.error, isNull);
        expect(result.kept, isEmpty);
        expect(requests.map((request) => request.name), [
          'delete-wallet-transfer',
        ]);
        expect(requests.single.body['transferId'], _transferId);
        expect(await stored(), {_expenseId});
      },
    );
  }

  test('both legs, the fee and an expense chosen together are one transfer '
      'delete and one expense delete', () async {
    final result = await delete([_out, _in, _feeId, _expenseId]);

    expect(result.error, isNull);
    expect(requests.map((request) => request.name), hasLength(2));
    expect(
      requests
          .singleWhere((request) => request.name == 'delete-wallet-transfer')
          .body['transferId'],
      _transferId,
    );
    expect(
      requests
          .singleWhere((request) => request.name == 'delete-expense')
          .body['expenseIds'],
      _expenseId,
    );
    expect(await stored(), isEmpty);
  });

  for (final (reason, status, code, message) in [
    (
      'settled fee',
      422,
      'SETTLED_EXPENSE_LOCKED',
      l10n.walletTransferFeeSettled,
    ),
    (
      'another member\'s transfer',
      403,
      'UNAUTHORIZED',
      'You don\'t have permission to do that.',
    ),
  ]) {
    test('a refused transfer comes back with the reason ($reason); the expense '
        'chosen with it is deleted', () async {
      answers['delete-wallet-transfer'] = (
        status,
        {'success': false, 'code': code, 'error': 'refused'},
      );
      // What a list reads again once the refusal is known.
      Set<String>? shown;
      app.listen(transactionsFeedRefreshSignalProvider, (_, _) async {
        shown = await stored();
      });

      final result = await delete([_out, _expenseId]);
      await pumpEventQueue();

      expect(result.error, message);
      expect(result.kept.map((row) => row.id), [_out]);
      expect(await stored(), {_out, _in, _feeId});
      expect(shown, {_out, _in, _feeId});
    });
  }

  test('without a connection the transfer delete waits in the queue', () async {
    offline = true;

    final result = await delete([_in]);

    expect(result.error, isNull);
    expect(await stored(), {_expenseId});
    final queued = await database.getOutboxMutations();
    expect(
      queued.map(
        (mutation) => (jsonDecode(mutation.payloadJson) as Map)['functionName'],
      ),
      ['delete-wallet-transfer'],
    );
  });

  test('the whole transfer leaves the list at once', () {
    expect(transactionRowIdsDeletedWith([rows[_in]!], list: rows.values), {
      _out,
      _in,
      _feeId,
    });
    expect(transactionRowIdsDeletedWith([rows[_feeId]!], list: rows.values), {
      _feeId,
    });
  });
}
