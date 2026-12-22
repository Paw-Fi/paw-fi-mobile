import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_plan_exists_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'actor', email: '');
}

void main() {
  SupabaseClient clientReturning(
    List<Map<String, dynamic>> rows, {
    void Function(Map<String, String> query)? inspect,
  }) {
    final client = SupabaseClient(
      'http://localhost',
      'test-key',
      httpClient: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, endsWith('/budgets'));
        inspect?.call(request.url.queryParameters);
        return http.Response(
          jsonEncode(rows),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);
    return client;
  }

  // 29 Dec 2026 - 28 Jan 2027 is stored under December 2026.
  PocketsScopeParams nextCycle(PocketsScopeType scope) => PocketsScopeParams(
    scope: scope,
    householdId: scope == PocketsScopeType.personal ? null : 'house',
    currency: 'MYR',
    periodMonth: DateTime(2026, 12, 29),
    financialMonthStartDay: 29,
  );

  for (final scope in PocketsScopeType.values) {
    test('reads only saved plans of the next cycle in ${scope.name}', () async {
      final client = clientReturning(
        [
          {
            'total_budget_cents': 605000,
            'budget_envelopes': [
              {'id': 'p1'},
            ],
          },
        ],
        inspect: (query) {
          expect(query['period_month'], 'eq.2026-12-01');
          expect(query['currency'], 'in.("MYR")');
          expect(
            query['household_id'],
            scope == PocketsScopeType.personal ? 'is.null' : 'eq.house',
          );
          expect(
            query['user_id'],
            scope == PocketsScopeType.household ? isNull : 'eq.actor',
          );
        },
      );
      expect(
        await loadPocketPlanExists(
          client: client,
          userId: 'actor',
          params: nextCycle(scope),
        ),
        isTrue,
      );
    });
  }

  test('no stored budget, or an empty one, is no plan', () async {
    expect(
      await loadPocketPlanExists(
        client: clientReturning(const []),
        userId: 'actor',
        params: nextCycle(PocketsScopeType.personal),
      ),
      isFalse,
    );
    expect(
      await loadPocketPlanExists(
        client: clientReturning(const [
          {'total_budget_cents': 0, 'budget_envelopes': <Object>[]},
        ]),
        userId: 'actor',
        params: nextCycle(PocketsScopeType.personal),
      ),
      isFalse,
    );
  });

  test('a failed read is an error, not "no plan"', () async {
    final client = SupabaseClient(
      'http://localhost',
      'test-key',
      httpClient: MockClient(
        (request) async => http.Response(
          '{"message":"unavailable","code":"503"}',
          503,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
    addTearDown(client.dispose);
    await expectLater(
      loadPocketPlanExists(
        client: client,
        userId: 'actor',
        params: nextCycle(PocketsScopeType.personal),
      ),
      throwsA(isA<PostgrestException>()),
    );
  });

  group('pocketPlanExistsProvider', () {
    late MonekoDatabase database;
    late int reads;
    late Object answer;
    final params = nextCycle(PocketsScopeType.personal);

    setUp(() {
      database = MonekoDatabase.inMemory();
      reads = 0;
      answer = true;
    });
    tearDown(() => database.close());

    ProviderContainer start({int tab = 0, Duration? timeout}) {
      final container = ProviderContainer(
        overrides: [
          if (timeout != null)
            pocketPlanExistsTimeoutProvider.overrideWithValue(timeout),
          authProvider.overrideWith(_SignedIn.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          pocketPlanExistsLoaderProvider.overrideWithValue((
            userId,
            params,
          ) async {
            reads++;
            final result = answer;
            if (result is bool) return result;
            if (result is Completer<bool>) return result.future;
            throw result;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.read(mainShellTabIndexProvider.notifier).state = tab;
      container.listen(pocketPlanExistsProvider(params), (_, _) {});
      return container;
    }

    Future<void> settle() async {
      for (var turn = 0; turn < 10; turn++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    AsyncValue<bool> answerOf(ProviderContainer container) => container
        .read(pocketPlanExistsProvider(params))
        .whenData((answer) => answer.exists);

    bool? isSettled(ProviderContainer container) =>
        container.read(pocketPlanExistsProvider(params)).valueOrNull?.isSettled;

    void refresh(ProviderContainer container) =>
        container.read(pocketsRefreshSignalProvider.notifier).state++;

    test('reads the server only while the Pockets tab is visible', () async {
      final container = start();
      await settle();
      expect(reads, 0);
      expect(answerOf(container).hasValue, isFalse);
      refresh(container);
      await settle();
      expect(reads, 0);

      container.read(mainShellTabIndexProvider.notifier).state = 2;
      await settle();
      expect(reads, 1);
      expect(answerOf(container).value, isTrue);
      expect(isSettled(container), isTrue);
      refresh(container);
      await settle();
      expect(reads, 2);

      container.read(mainShellTabIndexProvider.notifier).state = 0;
      await settle();
      refresh(container);
      await settle();
      expect(reads, 2);
      expect(answerOf(container).value, isTrue);

      container.read(mainShellTabIndexProvider.notifier).state = 2;
      await settle();
      expect(reads, 3);
    });

    test(
      'the last known answer survives a restart and offline reads',
      () async {
        final first = start(tab: 2);
        await settle();
        expect(answerOf(first).value, isTrue);
        first.dispose();

        // Hidden after a restart: the saved answer, without a server read.
        final hidden = start();
        await settle();
        expect(answerOf(hidden).value, isTrue);
        // Only the device's last known answer: possibly out of date.
        expect(isSettled(hidden), isFalse);
        expect(reads, 1);
        hidden.dispose();

        // Visible and offline: the saved answer stays.
        answer = const SocketExceptionStub();
        final offline = start(tab: 2);
        await settle();
        expect(reads, 2);
        expect(answerOf(offline).value, isTrue);
        expect(answerOf(offline).hasError, isFalse);
        // The server could not be reached: nothing newer will come.
        expect(isSettled(offline), isTrue);

        // A confirmed answer replaces it.
        answer = false;
        refresh(offline);
        await settle();
        expect(answerOf(offline).value, isFalse);
      },
    );

    test('a server that does not answer in time settles the read', () async {
      // Never answers.
      answer = Completer<bool>();
      final container = start(
        tab: 2,
        timeout: const Duration(milliseconds: 20),
      );
      await settle();
      // No answer known: an error, so a waiting request stops waiting.
      expect(answerOf(container).hasError, isTrue);
      expect(answerOf(container).isLoading, isFalse);
    });

    test('a failed first read is an error, not "no plan"', () async {
      answer = const SocketExceptionStub();
      final container = start(tab: 2);
      await settle();
      expect(answerOf(container).hasError, isTrue);
    });

    test('the answer is kept per user, scope, period and currency', () {
      String key({
        String userId = 'actor',
        PocketsScopeType scope = PocketsScopeType.personal,
        DateTime? period,
        String currency = 'MYR',
      }) => pocketPlanExistsCacheKey(
        userId: userId,
        params: PocketsScopeParams(
          scope: scope,
          householdId: scope == PocketsScopeType.personal ? null : 'house',
          currency: currency,
          periodMonth: period ?? DateTime(2026, 12, 29),
          financialMonthStartDay: 29,
        ),
      );
      final keys = {
        key(),
        key(userId: 'other'),
        key(scope: PocketsScopeType.household),
        key(period: DateTime(2027, 1, 29)),
        key(currency: 'EUR'),
      };
      expect(keys, hasLength(5));
      // Cleared with the user's Pocket months on sign-out.
      expect(key(), startsWith('pockets:month:v2:actor:'));
    });
  });
}

class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}
