import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/recurring/domain/models/recurring_suggestion.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_suggestions_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _owner = '6f1c2a9e-4b7d-4c3a-9e2f-8a1b3c4d5e6f';
const _personal = (userId: _owner, householdId: null);
const _space = (userId: _owner, householdId: 'space_1');

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _owner, email: 'o@x.test');
}

/// Reads and queued commands of a series are only sent with a session.
String _session() => jsonEncode({
  'access_token':
      'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': _owner, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600}))).replaceAll('=', '')}.signature',
  'refresh_token': 'refresh',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {
    'id': _owner,
    'aud': 'authenticated',
    'app_metadata': const <String, dynamic>{},
    'user_metadata': const <String, dynamic>{},
    'created_at': '2026-10-01T00:00:00Z',
  },
});

/// The suggestion cards' data: what the server suggests, less what the user
/// answered here, until the server settles the answer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sent = <({String function, Map<String, dynamic> body})>[];
  var online = true;
  // What the server suggests, by Space; its answer to an accept or a dismissal.
  late Map<String?, List<Map<String, dynamic>>> suggested;
  (int, Map<String, dynamic>)? answer;
  Completer<void>? listGate;

  Map<String, dynamic> item(
    String merchant,
    List<String> payments, {
    Map<String, dynamic> more = const {},
  }) => {
    'id': payments.first,
    'transaction_ids': payments,
    'type': 'expense',
    'currency': 'EUR',
    'merchant': merchant,
    'amount_cents': 1299,
    'min_amount_cents': 1299,
    'max_amount_cents': 1299,
    'amount_varies': false,
    'frequency': 'monthly',
    'interval': 1,
    'next_date': '2027-01-14',
    ...more,
  };

  http.Response reply(http.Request request, int status, Object body) =>
      http.Response(
        jsonEncode(body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        final function = request.url.pathSegments.last;
        final decoded = request.body.isEmpty ? null : jsonDecode(request.body);
        final body = decoded is Map
            ? Map<String, dynamic>.from(decoded)
            : <String, dynamic>{};
        sent.add((function: function, body: body));
        if (!online) throw http.ClientException('offline', request.url);
        if (function == 'recurring-read' &&
            body['operation'] == 'listSuggestions') {
          final items = [...?suggested[body['householdId']]];
          await listGate?.future;
          return reply(request, 200, {
            'success': true,
            'data': {'items': items},
          });
        }
        if (function == 'recurring-lifecycle') {
          final (status, result) =
              answer ??
              (
                200,
                {
                  'success': true,
                  'data': {'status': 'accepted', 'recurring_id': 'series_1'},
                },
              );
          if (status == 200) {
            final settled = body['transactionIds'] as List;
            suggested[body['householdId']]?.removeWhere(
              (item) => (item['transaction_ids'] as List).any(settled.contains),
            );
          }
          return reply(request, status, result);
        }
        return reply(request, 503, {'error': 'unavailable'});
      }),
    );
    await Supabase.instance.client.auth.recoverSession(_session());
  });

  late MonekoDatabase db;
  late ProviderContainer container;

  ProviderContainer open() {
    final opened = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
        networkReachabilityProvider.overrideWith((_) => Stream.value(true)),
      ],
    );
    for (final scope in [_personal, _space]) {
      opened.listen(recurringSuggestionsProvider(scope), (_, _) {});
    }
    return opened;
  }

  Future<void> settle() async {
    for (var turn = 0; turn < 30; turn++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  setUp(() async {
    sent.clear();
    online = true;
    answer = null;
    listGate = null;
    suggested = {
      null: [
        item('Netflix', ['n1', 'n2', 'n3']),
        item('Gym', ['g1', 'g2', 'g3']),
      ],
      'space_1': [
        item('Rent', ['r1', 'r2', 'r3']),
      ],
    };
    db = MonekoDatabase.inMemory();
    container = open();
    await container.read(networkReachabilityProvider.future);
    await settle();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  RecurringSuggestionsNotifier notifier([
    RecurringSuggestionScope scope = _personal,
  ]) => container.read(recurringSuggestionsProvider(scope).notifier);
  List<RecurringSuggestion> shown([
    RecurringSuggestionScope scope = _personal,
  ]) =>
      container.read(recurringSuggestionsProvider(scope)).valueOrNull ??
      const [];
  List<String> names([RecurringSuggestionScope scope = _personal]) => [
    for (final suggestion in shown(scope))
      '${suggestion.merchant}${suggestion.isPending ? ' (pending)' : ''}',
  ];
  RecurringSuggestion called(
    String merchant, [
    RecurringSuggestionScope scope = _personal,
  ]) => shown(scope).singleWhere((item) => item.merchant == merchant);
  List<Map<String, dynamic>> answers() => [
    for (final call in sent)
      if (call.function == 'recurring-lifecycle') call.body,
  ];
  AppMutationErrorEvent? notice() => container.read(appMutationErrorProvider);

  /// A drain as if [later] had passed.
  Future<void> drain({Duration later = Duration.zero}) async {
    final live = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await SyncCoordinator(
      database: db,
      dispatchMutation: live.dispatchMutation,
      onMutationSynced: live.onMutationSynced,
      onMutationCancelledWithStack: live.onMutationCancelledWithStack,
      onMutationSyncDelayed: live.onMutationSyncDelayed,
      now: () => DateTime.now().add(later),
    ).drainOutbox();
    await settle();
  }

  Future<void> restart() async {
    container.dispose();
    container = open();
    await container.read(networkReachabilityProvider.future);
    await settle();
  }

  group('accept', () {
    test('is pending until the server made the series', () async {
      expect(names(), ['Netflix', 'Gym']);
      online = false;
      await notifier().accept(called('Netflix'));
      await settle();
      // No series is shown before the server has checked the payments again.
      expect(names(), ['Netflix (pending)', 'Gym']);

      online = true;
      final refreshes = container.read(recurringReadRefreshSignalProvider);
      await drain(later: const Duration(hours: 1));

      expect(answers().last, {
        'operation': 'acceptSuggestion',
        'transactionIds': ['n1', 'n2', 'n3'],
      });
      expect(names(), ['Gym']);
      expect(
        container.read(recurringReadRefreshSignalProvider),
        greaterThan(refreshes),
      );
      expect(notice(), isNull);
    });

    test('brings the linked payments with the next rows of the sync', () async {
      sent.clear();
      await notifier().accept(called('Netflix'));
      await settle();
      final accepted = sent.indexWhere(
        (call) => call.function == 'recurring-lifecycle',
      );
      expect(accepted, isNonNegative);
      expect(
        sent.skip(accepted).map((call) => call.function),
        anyElement(startsWith('mobile_sync')),
      );
    });

    test('survives a restart offline and is sent once', () async {
      online = false;
      await notifier().accept(called('Netflix'));
      await settle();
      await restart();
      expect(names(), ['Netflix (pending)', 'Gym']);

      online = true;
      sent.clear();
      await drain(later: const Duration(hours: 1));
      await drain(later: const Duration(hours: 2));
      expect(answers(), hasLength(1));
      expect(names(), ['Gym']);
    });

    test('that has nothing left to accept says so and goes', () async {
      answer = (
        400,
        {
          'success': false,
          'code': 'OCCURRENCE_SUGGESTION_UNAVAILABLE',
          'error': 'gone',
        },
      );
      final netflix = called('Netflix');
      suggested[null]!.removeAt(0);
      await notifier().accept(netflix);
      await settle();
      expect(names(), ['Gym']);
      expect(notice()?.feature, recurringSuggestionGoneFeature);
      expect((await db.getActiveOutboxMutations()), isEmpty);
    });

    test('keeps waiting while the server cannot answer', () async {
      answer = (503, {'success': false, 'error': 'unavailable'});
      await notifier().accept(called('Netflix'));
      await settle();
      expect(names(), ['Netflix (pending)', 'Gym']);
      expect((await db.getActiveOutboxMutations()), hasLength(1));

      answer = null;
      await drain(later: const Duration(hours: 1));
      expect(names(), ['Gym']);
    });

    test('in a Space names the Space', () async {
      expect(names(_space), ['Rent']);
      await notifier(_space).accept(called('Rent', _space));
      await settle();
      expect(answers().single, {
        'operation': 'acceptSuggestion',
        'householdId': 'space_1',
        'transactionIds': ['r1', 'r2', 'r3'],
      });
      expect(names(_space), isEmpty);
      expect(names(), ['Netflix', 'Gym']);
    });
  });

  group('dismiss', () {
    test('hides at once and waits for Undo before it is sent', () async {
      final netflix = called('Netflix');
      // A double tap is one answer.
      await Future.wait([
        notifier().dismiss(netflix),
        notifier().dismiss(netflix),
      ]);
      await settle();
      expect(names(), ['Gym']);
      await drain();
      expect(answers(), isEmpty);

      await notifier().undoDismissal(netflix);
      await settle();
      expect(names(), ['Netflix', 'Gym']);
      await drain(later: const Duration(hours: 1));
      expect(answers(), isEmpty);

      // Changed their mind again.
      await notifier().dismiss(netflix);
      await drain(later: recurringSuggestionUndoWindow);
      expect(names(), ['Gym']);
      expect(answers(), hasLength(1));
    });

    test('is sent after the time for Undo, also by itself', () async {
      await notifier().dismiss(called('Netflix'));
      await settle();
      final waiting = (await db.getActiveOutboxMutations()).single;
      expect(
        resolveNextMobileOutboxRetryDelay([
          waiting,
        ], now: waiting.createdAt)!.inSeconds,
        closeTo(recurringSuggestionUndoWindow.inSeconds, 1),
      );

      await drain(later: recurringSuggestionUndoWindow);
      expect(answers(), [
        {
          'operation': 'dismissSuggestion',
          'transactionIds': ['n1', 'n2', 'n3'],
        },
      ]);
      expect(names(), ['Gym']);
    });

    test('that was sent cannot be taken back', () async {
      final netflix = called('Netflix');
      await notifier().dismiss(netflix);
      await drain(later: recurringSuggestionUndoWindow);
      await notifier().undoDismissal(netflix);
      await settle();
      expect(names(), ['Gym']);
      expect(answers(), hasLength(1));
    });

    test('holds offline, after a restart and with a new payment', () async {
      online = false;
      await notifier().dismiss(called('Netflix'));
      await drain(later: recurringSuggestionUndoWindow);
      await restart();
      expect(names(), ['Gym']);

      // The server has not seen the dismissal and found one more payment.
      online = true;
      suggested[null] = [
        item('Netflix', ['n0', 'n1', 'n2', 'n3', 'n4']),
        item('Gym', ['g1', 'g2', 'g3']),
      ];
      container.read(recurringReadRefreshSignalProvider.notifier).state++;
      await settle();
      expect(names(), ['Gym']);
      await drain(later: const Duration(hours: 1));
      expect(names(), ['Gym']);
      expect(suggested[null], hasLength(1));
    });

    test('refused by the server stays silent', () async {
      answer = (
        400,
        {
          'success': false,
          'code': 'OCCURRENCE_SUGGESTION_UNAVAILABLE',
          'error': 'gone',
        },
      );
      suggested[null] = [
        item('Gym', ['g1', 'g2', 'g3']),
      ];
      await notifier().dismiss(called('Netflix'));
      await drain(later: recurringSuggestionUndoWindow);
      expect(names(), ['Gym']);
      expect(notice(), isNull);
    });
  });

  test('two answers in a row each keep to their own card', () async {
    online = false;
    await notifier().accept(called('Netflix'));
    await notifier().dismiss(called('Gym'));
    await settle();
    expect(names(), ['Netflix (pending)']);
    online = true;
    sent.clear();
    await drain(later: const Duration(hours: 1));
    expect(names(), isEmpty);
    expect(answers().map((body) => body['operation']), [
      'acceptSuggestion',
      'dismissSuggestion',
    ]);
  });

  test('an answer settled while the list was read stays settled', () async {
    // The server answers this read as it was before the accept.
    listGate = Completer<void>();
    unawaited(notifier().refresh());
    await settle();
    await notifier().accept(called('Netflix'));
    await settle();
    expect(answers(), hasLength(1));
    expect(names(), ['Gym']);
    final stale = listGate!;
    listGate = null;
    stale.complete();
    await settle();
    expect(names(), ['Gym']);
  });

  test('a burst of refresh signals reads the list once more', () async {
    listGate = Completer<void>();
    unawaited(notifier().refresh());
    await settle();
    sent.clear();
    for (var signal = 0; signal < 5; signal++) {
      unawaited(notifier().refresh());
    }
    final gate = listGate!;
    listGate = null;
    gate.complete();
    await settle();
    expect(
      sent.where((call) => call.body['operation'] == 'listSuggestions'),
      hasLength(1),
    );
  });

  test('without a connection the last list stays, or nothing', () async {
    online = false;
    await restart();
    expect(names(), ['Netflix', 'Gym']);

    await db.close();
    db = MonekoDatabase.inMemory();
    await restart();
    expect(shown(), isEmpty);
  });

  test('reads every field of a suggestion', () async {
    suggested[null] = [
      item(
        'Stadtwerke',
        ['s1', 's2', 's3', 's4'],
        more: {
          'type': 'income',
          'amount_cents': 8000,
          'min_amount_cents': 6400,
          'max_amount_cents': 9150,
          'amount_varies': true,
          'frequency': 'yearly',
          'interval': 2,
          'next_date': null,
          'category': 'utilities',
          'category_icon_key': 'bolt',
          'merchant_id': 'm_1',
          'merchant_domain': 'stadtwerke.example',
          'merchant_structured_name': 'Stadtwerke AG',
          'merchant_logo_url': 'https://logo.example/s.png',
        },
      ),
    ];
    await notifier().refresh();
    final read = shown().single;
    expect(read.id, 's1');
    expect(read.transactionIds, ['s1', 's2', 's3', 's4']);
    expect(read.isIncome, isTrue);
    expect(read.amountCents, 8000);
    expect((read.minAmountCents, read.maxAmountCents), (6400, 9150));
    expect((read.frequency, read.interval), ('yearly', 2));
    expect(read.nextDate, isNull);
    expect((read.category, read.categoryIconKey), ('utilities', 'bolt'));
    expect(
      (read.merchantId, read.merchantDomain),
      ('m_1', 'stadtwerke.example'),
    );
    expect(
      (read.merchantStructuredName, read.merchantLogoUrl),
      ('Stadtwerke AG', 'https://logo.example/s.png'),
    );
    expect(called('Stadtwerke').asPending().transactionIds, hasLength(4));

    suggested[null] = [
      item('Netflix', ['n1', 'n2', 'n3']),
    ];
    await notifier().refresh();
    final steady = shown().single;
    expect((steady.minAmountCents, steady.maxAmountCents), (null, null));
    expect(steady.nextDate, DateTime(2027, 1, 14));
  });
}
