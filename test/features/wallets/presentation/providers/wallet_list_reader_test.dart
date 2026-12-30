import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_list_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _userId = '00000000-0000-4000-8000-0000000000aa';
const _family = '00000000-0000-4000-8000-0000000000b1';
const _travel = '00000000-0000-4000-8000-0000000000b2';
const _left = '00000000-0000-4000-8000-0000000000b3';

void main() {
  late List<Map<String, dynamic>> requests;
  late bool knowsSeveral;
  late int balanceCents;
  Completer<void>? onTheWay;

  /// What list-wallets answers for one Space: status and body.
  (int, Map<String, dynamic>) answer(String? householdId) =>
      householdId == _left
      ? (
          403,
          {
            'success': false,
            'error': 'Forbidden scope',
            'code': 'UNAUTHORIZED',
          },
        )
      : (
          200,
          {
            'success': true,
            'data': [
              for (final currency in ['EUR', 'USD'])
                {
                  'id': '${householdId ?? 'personal'}-$currency',
                  'user_id': _userId,
                  'household_id': householdId,
                  'name': currency,
                  'icon': 'wallet',
                  'color': '#6B7280',
                  'currency': currency,
                  'opening_balance_cents': 0,
                  'is_default': false,
                  'is_system': false,
                  'is_archived': false,
                  'current_balance_cents': balanceCents,
                },
            ],
          },
        );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        final spaces = knowsSeveral ? body['householdIds'] as List? : null;
        final (status, reply) = spaces == null
            ? answer(body['householdId'] as String?)
            : (
                200,
                {
                  'success': true,
                  'data': [
                    for (final space in spaces)
                      {
                        'householdId': space,
                        'status': answer(space as String?).$1,
                        ...answer(space).$2,
                      },
                  ],
                },
              );
        await onTheWay?.future;
        return http.Response(
          jsonEncode(reply),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    final claims = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'sub': _userId,
              'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            }),
          ),
        )
        .replaceAll('=', '');
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token': 'header.$claims.signature',
        'refresh_token': 'refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': _userId,
          'app_metadata': {},
          'user_metadata': {},
          'aud': 'authenticated',
          'created_at': '2026-12-12T00:00:00Z',
        },
      }),
    );
  });

  setUp(() {
    requests = [];
    knowsSeveral = true;
    balanceCents = 100;
    onTheWay = null;
  });

  /// The ids read, or the status of the failure.
  Future<Object> read(WalletListReader reader, String? householdId) async {
    try {
      final wallets = await reader.read(
        userId: _userId,
        householdId: householdId,
      );
      return [for (final wallet in wallets) wallet.id];
    } on FunctionException catch (error) {
      return (error.status, (error.details as Map)['code']);
    }
  }

  const everySpace = [
    ['personal-EUR', 'personal-USD'],
    ['$_family-EUR', '$_family-USD'],
    (403, 'UNAUTHORIZED'),
    ['$_travel-EUR', '$_travel-USD'],
    ['$_family-EUR', '$_family-USD'],
  ];

  test('lists asked for at once come with one request, and a Space that '
      'cannot be read fails alone', () async {
    final reader = WalletListReader();
    final lists = await Future.wait([
      for (final space in [null, _family, _left, _travel, _family])
        read(reader, space),
    ]);
    expect(lists, everySpace);
    expect(requests, [
      {
        'householdIds': [null, _family, _left, _travel],
      },
    ]);
  });

  test('a list asked for while another request is on its way is read anew, so '
      'it holds what has changed since', () async {
    final reader = WalletListReader();
    onTheWay = Completer();
    final first = reader.read(userId: _userId, householdId: null);
    while (requests.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    balanceCents = 900;
    final second = reader.read(userId: _userId, householdId: '');
    onTheWay!.complete();
    expect((await first).first.currentBalanceCents, 100);
    expect((await second).first.currentBalanceCents, 900);
    // A Space alone is asked for as always.
    expect(requests, [<String, dynamic>{}, <String, dynamic>{}]);
    await read(reader, _family);
    expect(requests.last, {'householdId': _family});
  });

  test('a server that knows one Space per request is asked for each', () async {
    knowsSeveral = false;
    final reader = WalletListReader();
    final lists = await Future.wait([
      for (final space in [null, _family, _left, _travel, _family])
        read(reader, space),
    ]);
    expect(lists, everySpace);
    expect(requests, hasLength(5));
  });

  test('another account signed in meanwhile gets no list of the first one, '
      'and many Spaces travel in groups the server accepts', () async {
    final reader = WalletListReader();
    final other = expectLater(
      reader.read(userId: 'someone-else', householdId: null),
      throwsA(isA<AuthException>()),
    );
    final lists = await Future.wait([
      for (var space = 0; space < 60; space++) read(reader, 'space-$space'),
    ]);
    await other;
    expect(lists.last, ['space-59-EUR', 'space-59-USD']);
    expect(
      [
        for (final request in requests)
          (request['householdIds'] as List).length,
      ],
      [50, 10],
    );
  });

  test('a filtered list holds the selected currencies, or the one on show', () {
    List<String> shown(String currency, List<String>? selected) => [
      for (final wallet in walletsInCurrencies(
        [
          for (final row in answer(null).$2['data'] as List)
            WalletEntity.fromJson(row as Map<String, dynamic>),
        ],
        selectedCurrency: currency,
        selectedCurrencies: selected,
      ))
        wallet.currency,
    ];
    expect(shown('EUR', null), ['EUR']);
    expect(shown('eur ', const []), ['EUR']);
    expect(shown('EUR', const ['USD']), ['USD']);
    expect(shown('EUR', const ['EUR', 'USD']), ['EUR', 'USD']);
    expect(shown('GBP', null), isEmpty);
    expect(shown('', null), ['EUR', 'USD']);
  });
}
