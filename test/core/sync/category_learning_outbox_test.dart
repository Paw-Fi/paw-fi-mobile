import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _user = 'user-a';
const _expense = '22222222-2222-4222-8222-222222222222';
const _serverId = '33333333-3333-4333-8333-333333333333';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _user, email: 'a@example.test');
}

class _Client extends Mock implements SupabaseClient {}

class _Functions extends Mock implements FunctionsClient {}

typedef _Responder =
    FutureOr<FunctionResponse> Function(Map<String, dynamic> body);

FunctionResponse _ok([Map<String, dynamic> data = const {}]) =>
    FunctionResponse(status: 200, data: {'success': true, ...data});

Map<String, dynamic> _serverPreference({
  String id = _serverId,
  String category = 'coffee',
}) => {
  'id': id,
  'householdId': null,
  'transactionType': 'expense',
  'anchorKind': 'merchant',
  'anchorKey': 'blue bottle',
  'label': 'Blue Bottle',
  'category': category,
  'updatedAt': '2026-12-09T10:00:00.000Z',
};

void main() {
  late MonekoDatabase database;
  late ProviderContainer container;
  late List<Map<String, dynamic>> requests;
  late _Responder respond;
  late List<AppMutationErrorEvent> errors;

  setUp(() {
    database = MonekoDatabase.inMemory();
    requests = [];
    errors = [];
    respond = (_) => _ok();
    final client = _Client();
    final functions = _Functions();
    when(() => client.functions).thenReturn(functions);
    when(
      () =>
          functions.invoke('manage-user-categories', body: any(named: 'body')),
    ).thenAnswer((invocation) async {
      final body = Map<String, dynamic>.from(
        invocation.namedArguments[#body] as Map,
      );
      requests.add(body);
      return respond(body);
    });
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxSupabaseClientProvider.overrideWithValue(client),
        supabaseClientProvider.overrideWithValue(client),
      ],
    );
    container.listen<AppMutationErrorEvent?>(appMutationErrorProvider, (
      _,
      next,
    ) {
      if (next != null) errors.add(next);
    });
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<int> drain() async {
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    final synced = await coordinator.drainOutbox();
    // Let the post-rollback reconciliation settle.
    await Future<void>.delayed(Duration.zero);
    return synced;
  }

  Future<List<LocalCategoryPreference>> rows() =>
      database.getCategoryPreferences(userId: _user, householdId: null);

  Future<void> seed([List<Map<String, dynamic>>? preferences]) =>
      database.replaceCategoryPreferencesFromRemote(
        userId: _user,
        householdId: null,
        preferences: (preferences ?? [_serverPreference()]).map(
          (item) => categoryPreferenceFromJson(item, userId: _user)!,
        ),
        rememberedDescriptions: const [],
      );

  Future<void> always({String expenseId = _expense}) =>
      database.rememberCategoryPreference(
        userId: _user,
        householdId: null,
        expenseId: expenseId,
        transactionType: 'expense',
        anchorKind: 'merchant',
        label: 'Blue Bottle',
        category: 'coffee',
      );

  List<Map<String, dynamic>> actions(String action) =>
      requests.where((body) => body['action'] == action).toList();

  test(
    '"Always" syncs as set_preference and reconciles the server row',
    () async {
      await seed(const []);
      respond = (_) => _ok({'preference': _serverPreference()});
      final signal = container.read(categoryLearningRefreshSignalProvider);
      await always();

      expect(await drain(), 1);
      expect(requests.single, {
        'action': 'set_preference',
        'expenseId': _expense,
        'category': 'coffee',
      });
      final row = (await rows()).single;
      expect(row.id, _serverId);
      expect(row.anchorKey, 'blue bottle');
      expect(row.isPending, isFalse);
      expect(errors, isEmpty);
      expect(
        container.read(categoryLearningRefreshSignalProvider),
        greaterThan(signal),
      );
    },
  );

  test(
    'an edit of a transaction created offline is sent with its server id',
    () async {
      await seed(const []);
      final date = DateTime.utc(2026, 12, 9);
      await database.upsertTransactions([
        ExpenseEntry(
          id: _expense,
          userId: _user,
          amountCents: 500,
          currency: 'USD',
          category: 'coffee',
          date: date,
          createdAt: date,
          type: 'expense',
          clientRecordId: 'optimistic_1',
        ),
      ]);
      respond = (_) => _ok({'preference': _serverPreference()});
      await always(expenseId: 'optimistic_1');

      await drain();
      expect(requests.single['expenseId'], _expense);
    },
  );

  test('a retryable failure stays queued and visibly pending', () async {
    await seed(const []);
    respond = (_) => throw const FunctionException(status: 503);
    await always();
    final mutation = (await database.getOutboxMutations()).single;

    // More attempts than the coordinator's cancellation limit.
    for (var attempt = 0; attempt < 10; attempt++) {
      expect(await drain(), 0);
      await database.deferMutation(mutation.clientMutationId);
    }

    expect(requests, hasLength(10));
    final queued = (await database.getOutboxMutations()).single;
    expect(queued.status, localMutationStatusQueued);
    expect(queued.attemptCount, 10);
    final row = (await rows()).single;
    expect(row.label, 'Blue Bottle');
    expect(row.isPending, isTrue);
    expect(errors, isEmpty);

    // It completes once the server is reachable again.
    respond = (_) => _ok({'preference': _serverPreference()});
    expect(await drain(), 1);
    expect((await rows()).single.isPending, isFalse);
  });

  test('a server that does not know the action is a terminal error: rolled '
      'back, notified, and the queue keeps moving', () async {
    await seed();
    respond = (body) => switch (body['action']) {
      // Exactly what the currently deployed function answers.
      'update_preference' => throw const FunctionException(
        status: 400,
        details: {'success': false, 'error': 'Unsupported action'},
      ),
      'list_preferences' => _ok({
        'preferences': [_serverPreference()],
        'rememberedDescriptions': const [],
      }),
      _ => _ok(),
    };
    await database.updateCategoryPreference(
      userId: _user,
      householdId: null,
      preferenceId: _serverId,
      category: 'groceries',
    );
    await database.saveCategoryRemapPreference(
      userId: _user,
      fromCategory: 'restaurants',
      toCategory: 'groceries',
      transactionType: 'expense',
      clientMutationId: 'rule-slot',
    );
    expect((await rows()).single.category, 'groceries');

    expect(await drain(), 1);
    final outbox = await database.getOutboxMutations();
    expect(
      {for (final item in outbox) item.operation: item.status},
      {
        'update_preference': localMutationStatusCancelled,
        'save_category_remap': localMutationStatusSynced,
      },
    );
    final row = (await rows()).single;
    expect(row.category, 'coffee');
    expect(row.isPending, isFalse);
    expect(errors.single.feature, categoryLearningErrorFeature);
    // The rollback is followed by an authoritative read.
    expect(actions('list_preferences'), hasLength(1));
    expect(actions('save_rule').single, {
      'action': 'save_rule',
      'transactionType': 'expense',
      'fromCategory': 'restaurants',
      'toCategory': 'groceries',
    });
  });

  test('"Always" that stores no preference is undone and reported', () async {
    await seed(const []);
    respond = (body) => body['action'] == 'list_preferences'
        ? _ok({'preferences': const [], 'rememberedDescriptions': const []})
        : _ok({'preference': null});
    await always();

    await drain();
    expect(await rows(), isEmpty);
    expect(errors.single.feature, categoryLearningErrorFeature);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
  });

  test('an older rejected request cannot overwrite a newer edit', () async {
    await seed();
    final firstResponse = Completer<FunctionResponse>();
    var updates = 0;
    respond = (body) {
      if (body['action'] != 'update_preference') return _ok();
      updates += 1;
      return updates == 1
          ? firstResponse.future
          : _ok({'preference': _serverPreference(category: 'restaurants')});
    };
    await database.updateCategoryPreference(
      userId: _user,
      householdId: null,
      preferenceId: _serverId,
      category: 'groceries',
    );
    final inFlight = drain();
    await Future<void>.delayed(Duration.zero);
    expect(requests.single['category'], 'groceries');

    await database.updateCategoryPreference(
      userId: _user,
      householdId: null,
      preferenceId: _serverId,
      category: 'restaurants',
    );
    firstResponse.completeError(const FunctionException(status: 400));
    await inFlight;

    expect(errors, isEmpty);
    final row = (await rows()).single;
    expect(row.category, 'restaurants');
    expect(row.isPending, isFalse);
    expect(actions('update_preference').last['category'], 'restaurants');
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  test(
    'change, remove and legacy remove use the contract action names',
    () async {
      await seed([
        _serverPreference(),
        _serverPreference(id: '44444444-4444-4444-8444-444444444444')
          ..['label'] = 'Corner Shop',
      ]);
      await database.replaceCategoryPreferencesFromRemote(
        userId: _user,
        householdId: null,
        preferences: (await rows()),
        rememberedDescriptions: const [
          LocalRememberedDescription(
            userId: _user,
            transactionType: 'expense',
            matchKey: 'weekly shop',
            category: 'groceries',
          ),
        ],
      );
      respond = (body) => body['action'] == 'update_preference'
          ? _ok({'preference': _serverPreference(category: 'groceries')})
          : _ok();
      await database.updateCategoryPreference(
        userId: _user,
        householdId: null,
        preferenceId: _serverId,
        category: 'groceries',
      );
      await database.deleteCategoryPreference(
        userId: _user,
        householdId: null,
        preferenceId: '44444444-4444-4444-8444-444444444444',
      );
      await database.deleteRememberedDescription(
        userId: _user,
        transactionType: 'expense',
        matchKey: 'weekly shop',
      );

      expect(await drain(), 3);
      expect(requests, [
        {
          'action': 'update_preference',
          'preferenceId': _serverId,
          'category': 'groceries',
        },
        {
          'action': 'delete_preference',
          'preferenceId': '44444444-4444-4444-8444-444444444444',
        },
        {
          'action': 'delete_remembered_description',
          'transactionType': 'expense',
          'matchKey': 'weekly shop',
        },
      ]);
      expect((await rows()).single.category, 'groceries');
      expect(await database.getRememberedDescriptions(userId: _user), isEmpty);
    },
  );

  test(
    'rules are written through save_rule, delete_rule and activate_rule',
    () async {
      final lastUsed = DateTime.utc(2026, 11, 1);
      await database.replaceCategoryRemapsFromRemote(
        userId: _user,
        remaps: [
          LocalCategoryRemapPreference(
            userId: _user,
            transactionType: 'expense',
            fromCategory: 'restaurants',
            toCategory: 'groceries',
            useCount: 1,
            lastUsedAt: lastUsed,
            held: true,
          ),
          LocalCategoryRemapPreference(
            userId: _user,
            transactionType: 'income',
            fromCategory: 'gift',
            toCategory: 'income',
            useCount: 1,
            lastUsedAt: lastUsed,
          ),
        ],
      );
      await database.activateCategoryRemapPreference(
        userId: _user,
        fromCategory: 'restaurants',
        transactionType: 'expense',
        clientMutationId: 'rule-a',
      );
      await database.deleteCategoryRemapPreference(
        userId: _user,
        fromCategory: 'gift',
        transactionType: 'income',
        clientMutationId: 'rule-b',
      );
      await database.saveCategoryRemapPreference(
        userId: _user,
        fromCategory: 'カフェ',
        toCategory: '食料品',
        transactionType: 'expense',
        clientMutationId: 'rule-c',
      );

      expect(await drain(), 3);
      expect(requests, [
        {
          'action': 'activate_rule',
          'transactionType': 'expense',
          'fromCategory': 'restaurants',
        },
        {
          'action': 'delete_rule',
          'transactionType': 'income',
          'fromCategory': 'gift',
        },
        {
          'action': 'save_rule',
          'transactionType': 'expense',
          'fromCategory': 'カフェ',
          'toCategory': '食料品',
        },
      ]);
      expect(
        jsonEncode(requests),
        isNot(contains('confirmCategoryPreference')),
      );
    },
  );

  test('a rejected rule is rolled back and reported', () async {
    final lastUsed = DateTime.utc(2026, 11, 1);
    await database.replaceCategoryRemapsFromRemote(
      userId: _user,
      remaps: [
        LocalCategoryRemapPreference(
          userId: _user,
          transactionType: 'expense',
          fromCategory: 'restaurants',
          toCategory: 'groceries',
          useCount: 2,
          lastUsedAt: lastUsed,
        ),
      ],
    );
    respond = (_) => throw const FunctionException(
      status: 400,
      details: {'success': false, 'error': 'Target category is hidden'},
    );
    await database.saveCategoryRemapPreference(
      userId: _user,
      fromCategory: 'restaurants',
      toCategory: 'coffee',
      transactionType: 'expense',
      clientMutationId: 'rule-slot',
    );

    await drain();
    final rule = (await database.getCategoryRemapPreferences(
      userId: _user,
    )).single;
    expect(rule.toCategory, 'groceries');
    expect(rule.useCount, 2);
    expect(errors.single.feature, categoryLearningErrorFeature);
  });
}
