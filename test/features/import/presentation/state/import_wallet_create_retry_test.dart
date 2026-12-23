import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@test.com');
}

/// save-wallet stores one wallet per clientMutationId, so every try of one
/// create must carry the same id and a new create a new one.
void main() {
  final sentIds = <Object?>[];
  late Future<http.Response> Function(http.Request) answer;

  http.Response saved(http.Request request) => http.Response(
    jsonEncode({
      'success': true,
      'data': {'id': 'wallet-1'},
    }),
    200,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentIds.add(body['clientMutationId']);
        return answer(request);
      }),
    );
  });

  Future<ImportWizardNotifier> wizard() async {
    sentIds.clear();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        authProvider.overrideWith(_TestAuth.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(importWizardProvider, (_, _) {});
    return container.read(importWizardProvider.notifier);
  }

  Future<String?> create(
    ImportWizardNotifier notifier, {
    String name = 'Trip',
  }) => notifier.createWalletForTarget(
    name: name,
    icon: 'wallet',
    color: '#6B7280',
    currency: 'USD',
    openingBalanceCents: 0,
    goalAmountCents: null,
    isDefault: false,
  );

  test('a retry after a lost reply resends the same id', () async {
    final notifier = await wizard();
    answer = (_) async => throw const SocketException('reply lost');
    await expectLater(create(notifier), throwsA(anything));
    answer = (request) async => saved(request);
    expect(await create(notifier), 'wallet-1');

    expect(sentIds.first, isA<String>());
    expect(sentIds, [sentIds.first, sentIds.first]);
  });

  test('a retry keeps its id after another wallet failed too', () async {
    final notifier = await wizard();
    answer = (_) async => throw const SocketException('reply lost');
    for (final name in ['Trip', 'Home', 'Trip']) {
      await expectLater(create(notifier, name: name), throwsA(anything));
    }

    expect(sentIds.toSet(), hasLength(2));
    expect(sentIds.last, sentIds.first);
  });

  test('a double submit sends one id', () async {
    final notifier = await wizard();
    final reply = Completer<void>();
    answer = (request) async {
      await reply.future;
      return saved(request);
    };
    final both = [create(notifier), create(notifier)];
    reply.complete();
    await Future.wait(both);

    expect(sentIds.first, isA<String>());
    expect(sentIds.toSet(), hasLength(1));
  });

  test(
    'another wallet, or the same one after a success, is a new create',
    () async {
      final notifier = await wizard();
      answer = (request) async => saved(request);
      await create(notifier);
      await create(notifier);
      await create(notifier, name: 'Home');

      expect(sentIds.whereType<String>().toSet(), hasLength(3));
    },
  );
}
