import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';

const _user = 'user-a';
const _household = '11111111-1111-4111-8111-111111111111';
const _expense = '22222222-2222-4222-8222-222222222222';

LocalCategoryPreference _server({
  String id = 'pref-1',
  String userId = _user,
  String? householdId,
  String type = 'expense',
  String kind = 'merchant',
  String label = 'Blue Bottle',
  String category = 'coffee',
  String? anchorKey = 'blue bottle',
}) => LocalCategoryPreference(
  userId: userId,
  householdId: householdId,
  id: id,
  transactionType: type,
  anchorKind: kind,
  label: label,
  category: category,
  anchorKey: anchorKey,
  updatedAt: DateTime.utc(2026, 12, 1),
);

Future<void> _seed(
  MonekoDatabase database, {
  String userId = _user,
  String? householdId,
  List<LocalCategoryPreference>? preferences,
  List<LocalRememberedDescription> remembered = const [],
}) => database.replaceCategoryPreferencesFromRemote(
  userId: userId,
  householdId: householdId,
  preferences:
      preferences ?? [_server(userId: userId, householdId: householdId)],
  rememberedDescriptions: remembered,
);

Future<LocalMutationOutboxData> _onlyMutation(MonekoDatabase database) async =>
    (await database.getOutboxMutations()).single;

/// What the sync coordinator does when the server rejects a mutation for good.
Future<CategoryLearningRollback> _reject(
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
) async {
  await database.markMutationCancelledIfPayloadMatches(
    clientMutationId: mutation.clientMutationId,
    expectedPayloadJson: mutation.payloadJson,
    error: 'rejected',
  );
  return database.rollbackCategoryLearningMutation(mutation);
}

void main() {
  late MonekoDatabase database;

  setUp(() => database = MonekoDatabase.inMemory());
  tearDown(() => database.close());

  group('learned preferences cache', () {
    test('an unread Space is unknown, never an empty list', () async {
      expect(
        await database.hasCategoryPreferencesSnapshot(
          userId: _user,
          householdId: null,
        ),
        isFalse,
      );
      await _seed(database, preferences: const []);
      expect(
        await database.hasCategoryPreferencesSnapshot(
          userId: _user,
          householdId: null,
        ),
        isTrue,
      );
      expect(
        await database.hasCategoryPreferencesSnapshot(
          userId: _user,
          householdId: _household,
        ),
        isFalse,
      );
    });

    test('"Always" is visible at once and queues set_preference', () async {
      await _seed(database, preferences: const []);
      final saved = await database.rememberCategoryPreference(
        userId: _user,
        householdId: null,
        expenseId: _expense,
        transactionType: 'expense',
        anchorKind: 'merchant',
        label: 'Blue Bottle',
        category: 'coffee',
      );

      final rows = await database.getCategoryPreferences(
        userId: _user,
        householdId: null,
      );
      expect(rows.single.label, 'Blue Bottle');
      expect(rows.single.category, 'coffee');
      expect(rows.single.isPending, isTrue);
      expect(rows.single.isAwaitingCreation, isTrue);
      expect(saved!.id, rows.single.id);

      final mutation = await _onlyMutation(database);
      expect(mutation.entityType, localCategoryPreferenceEntityType);
      expect(mutation.operation, 'set_preference');
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      expect(payload['requestBody'], {
        'action': 'set_preference',
        'expenseId': _expense,
        'category': 'coffee',
      });
      expect(payload['previous'], isNull);
      expect(
        mutation.payloadJson,
        isNot(contains('confirmCategoryPreference')),
      );
    });

    test(
      'the server result replaces the optimistic row and caches its key',
      () async {
        await _seed(database, preferences: const []);
        await database.rememberCategoryPreference(
          userId: _user,
          householdId: null,
          expenseId: _expense,
          transactionType: 'expense',
          anchorKind: 'merchant',
          label: 'Blue Bottle',
          category: 'coffee',
        );
        final mutation = await _onlyMutation(database);
        await database.markMutationSyncing(mutation.clientMutationId);
        await database.applySyncedCategoryPreference(
          mutation: mutation,
          serverPreference: _server(id: 'server-id'),
        );
        await database.markMutationSynced(mutation.clientMutationId);

        final rows = await database.getCategoryPreferences(
          userId: _user,
          householdId: null,
        );
        expect(rows.single.id, 'server-id');
        expect(rows.single.anchorKey, 'blue bottle');
        expect(rows.single.isPending, isFalse);
        expect(rows.single.isAwaitingCreation, isFalse);
      },
    );

    test('change and remove are optimistic and queue their actions', () async {
      await _seed(database);
      expect(
        await database.updateCategoryPreference(
          userId: _user,
          householdId: null,
          preferenceId: 'pref-1',
          category: 'groceries',
        ),
        isTrue,
      );
      var rows = await database.getCategoryPreferences(
        userId: _user,
        householdId: null,
      );
      expect(rows.single.category, 'groceries');
      expect(rows.single.isPending, isTrue);
      var mutation = await _onlyMutation(database);
      expect(mutation.operation, 'update_preference');
      expect((jsonDecode(mutation.payloadJson) as Map)['requestBody'], {
        'action': 'update_preference',
        'preferenceId': 'pref-1',
        'category': 'groceries',
      });

      expect(
        await database.deleteCategoryPreference(
          userId: _user,
          householdId: null,
          preferenceId: 'pref-1',
        ),
        isTrue,
      );
      rows = await database.getCategoryPreferences(
        userId: _user,
        householdId: null,
      );
      expect(rows, isEmpty);
      // One slot per preference: the newer edit replaces the queued one.
      mutation = await _onlyMutation(database);
      expect(mutation.operation, 'delete_preference');
      expect((jsonDecode(mutation.payloadJson) as Map)['requestBody'], {
        'action': 'delete_preference',
        'preferenceId': 'pref-1',
      });
    });

    test('a preference the server has not created cannot be edited', () async {
      await _seed(database, preferences: const []);
      final pending = await database.rememberCategoryPreference(
        userId: _user,
        householdId: null,
        expenseId: _expense,
        transactionType: 'expense',
        anchorKind: 'merchant',
        label: 'Blue Bottle',
        category: 'coffee',
      );
      expect(
        await database.deleteCategoryPreference(
          userId: _user,
          householdId: null,
          preferenceId: pending!.id,
        ),
        isFalse,
      );
      expect((await _onlyMutation(database)).operation, 'set_preference');
    });

    test(
      'a refresh keeps a queued edit and still applies everything else',
      () async {
        await _seed(
          database,
          preferences: [
            _server(),
            _server(id: 'pref-2', label: 'Corner Shop', category: 'groceries'),
          ],
        );
        await database.updateCategoryPreference(
          userId: _user,
          householdId: null,
          preferenceId: 'pref-1',
          category: 'restaurants',
        );
        await _seed(
          database,
          preferences: [
            _server(),
            _server(id: 'pref-3', label: 'Bakery', category: 'groceries'),
          ],
        );

        final rows = await database.getCategoryPreferences(
          userId: _user,
          householdId: null,
        );
        expect(
          {for (final row in rows) row.id: row.category},
          {'pref-1': 'restaurants', 'pref-3': 'groceries'},
        );
      },
    );

    test(
      'a terminal rejection restores the exact previous preference',
      () async {
        await _seed(database);
        await database.updateCategoryPreference(
          userId: _user,
          householdId: null,
          preferenceId: 'pref-1',
          category: 'groceries',
        );
        expect(
          await _reject(database, await _onlyMutation(database)),
          CategoryLearningRollback.restored,
        );
        final row = (await database.getCategoryPreferences(
          userId: _user,
          householdId: null,
        )).single;
        expect(row.category, 'coffee');
        expect(row.label, 'Blue Bottle');
        expect(row.anchorKey, 'blue bottle');
        expect(row.updatedAt, DateTime.utc(2026, 12, 1));
        expect(row.isPending, isFalse);
      },
    );

    test('a rejected "Always" and a rejected remove are both undone', () async {
      await _seed(database, preferences: const []);
      await database.rememberCategoryPreference(
        userId: _user,
        householdId: null,
        expenseId: _expense,
        transactionType: 'expense',
        anchorKind: 'description',
        label: 'weekly shop',
        category: 'groceries',
      );
      await _reject(database, await _onlyMutation(database));
      expect(
        await database.getCategoryPreferences(userId: _user, householdId: null),
        isEmpty,
      );

      await _seed(database);
      await database.deleteCategoryPreference(
        userId: _user,
        householdId: null,
        preferenceId: 'pref-1',
      );
      final removal = (await database.getOutboxMutations()).singleWhere(
        (item) => item.operation == 'delete_preference',
      );
      await _reject(database, removal);
      expect(
        (await database.getCategoryPreferences(
          userId: _user,
          householdId: null,
        )).single.category,
        'coffee',
      );
    });

    test('an older failed request never overwrites a newer edit', () async {
      await _seed(database);
      await database.updateCategoryPreference(
        userId: _user,
        householdId: null,
        preferenceId: 'pref-1',
        category: 'groceries',
      );
      final older = await _onlyMutation(database);
      await database.markMutationSyncing(older.clientMutationId);
      await database.updateCategoryPreference(
        userId: _user,
        householdId: null,
        preferenceId: 'pref-1',
        category: 'restaurants',
      );

      // The older request fails after the newer edit took its slot.
      final cancelled = await database.markMutationCancelledIfPayloadMatches(
        clientMutationId: older.clientMutationId,
        expectedPayloadJson: older.payloadJson,
        error: 'rejected',
      );
      expect(cancelled, isFalse);
      expect(
        await database.rollbackCategoryLearningMutation(older),
        CategoryLearningRollback.stale,
      );
      // Nor may its late success replace the newer optimistic value.
      await database.applySyncedCategoryPreference(
        mutation: older,
        serverPreference: _server(category: 'groceries'),
      );

      final row = (await database.getCategoryPreferences(
        userId: _user,
        householdId: null,
      )).single;
      expect(row.category, 'restaurants');
      expect(row.isPending, isTrue);
      final newer = await _onlyMutation(database);
      expect(newer.status, localMutationStatusQueued);
      // The newer edit still rolls back to the last confirmed state.
      expect(await _reject(database, newer), CategoryLearningRollback.restored);
      expect(
        (await database.getCategoryPreferences(
          userId: _user,
          householdId: null,
        )).single.category,
        'coffee',
      );
    });

    test('a cancelled row does not hide server state', () async {
      await _seed(database);
      await database.deleteCategoryPreference(
        userId: _user,
        householdId: null,
        preferenceId: 'pref-1',
      );
      final mutation = await _onlyMutation(database);
      await database.markMutationCancelledIfPayloadMatches(
        clientMutationId: mutation.clientMutationId,
        expectedPayloadJson: mutation.payloadJson,
        error: 'rejected',
      );
      await _seed(database);
      expect(
        (await database.getCategoryPreferences(
          userId: _user,
          householdId: null,
        )).single.id,
        'pref-1',
      );
    });

    test('"Always" waits for the transaction\'s own queued edit', () async {
      await _seed(database, preferences: const []);
      await database.enqueueMutation(
        clientMutationId: 'edit-1',
        entityType: 'transaction',
        entityId: _expense,
        operation: 'update_transaction',
        payload: const {'expenseId': _expense},
        createdAt: DateTime.utc(2026, 12, 1),
      );
      await database.markMutationFailed(
        clientMutationId: 'edit-1',
        error: 'offline',
        retryAfter: DateTime.now().add(const Duration(minutes: 5)),
      );
      await database.rememberCategoryPreference(
        userId: _user,
        householdId: null,
        expenseId: _expense,
        transactionType: 'expense',
        anchorKind: 'merchant',
        label: 'Blue Bottle',
        category: 'coffee',
      );

      expect(await database.nextRetryableMutation(DateTime.now()), isNull);
      await database.markMutationSynced('edit-1');
      expect(
        (await database.nextRetryableMutation(DateTime.now()))!.operation,
        'set_preference',
      );
    });
  });

  group('isolation', () {
    test('a Space never shows, matches or pre-fills another Space', () async {
      await _seed(database, householdId: _household);

      expect(
        await database.getCategoryPreferences(userId: _user, householdId: null),
        isEmpty,
      );
      expect(
        await database.matchCategoryPreference(
          userId: _user,
          householdId: null,
          transactionType: 'expense',
          merchant: 'Blue Bottle',
          description: null,
        ),
        isNull,
      );
      expect(
        (await database.matchCategoryPreference(
          userId: _user,
          householdId: _household,
          transactionType: 'expense',
          merchant: 'Blue Bottle',
          description: null,
        ))!.category,
        'coffee',
      );
      // Refreshing the personal Space leaves the household's cache alone.
      await _seed(database, preferences: const []);
      expect(
        await database.getCategoryPreferences(
          userId: _user,
          householdId: _household,
        ),
        hasLength(1),
      );
    });

    test('one user never sees another user\'s preferences', () async {
      await _seed(
        database,
        remembered: const [
          LocalRememberedDescription(
            userId: _user,
            transactionType: 'expense',
            matchKey: 'weekly shop',
            category: 'groceries',
          ),
        ],
      );

      expect(
        await database.getCategoryPreferences(
          userId: 'user-b',
          householdId: null,
        ),
        isEmpty,
      );
      expect(
        await database.getRememberedDescriptions(userId: 'user-b'),
        isEmpty,
      );
      expect(
        await database.matchCategoryPreference(
          userId: 'user-b',
          householdId: null,
          transactionType: 'expense',
          merchant: 'Blue Bottle',
          description: null,
        ),
        isNull,
      );
      expect(
        await database.hasCategoryPreferencesSnapshot(
          userId: 'user-b',
          householdId: null,
        ),
        isFalse,
      );
      // A server row for someone else is never stored under this user.
      await _seed(database, preferences: [_server(userId: 'user-b')]);
      expect(
        await database.getCategoryPreferences(userId: _user, householdId: null),
        isEmpty,
      );
    });
  });

  group('pre-fill matching', () {
    Future<String?> match({
      String? merchant,
      String? description,
      String type = 'expense',
    }) async => (await database.matchCategoryPreference(
      userId: _user,
      householdId: null,
      transactionType: type,
      merchant: merchant,
      description: description,
    ))?.category;

    test('ignores only case, outer whitespace and whitespace runs', () async {
      await _seed(database, preferences: [_server(label: 'Blue  Bottle')]);
      expect(await match(merchant: '  blue\tBOTTLE '), 'coffee');
      expect(await match(merchant: 'Blue Bottle Coffee'), isNull);
      expect(await match(merchant: 'Blue-Bottle'), isNull);
      expect(await match(merchant: 'BlueBottle'), isNull);
    });

    test('never matches on the server key', () async {
      await _seed(
        database,
        preferences: [_server(label: 'Blue Bottle!', anchorKey: 'blue bottle')],
      );
      expect(await match(merchant: 'blue bottle'), isNull);
      expect(await match(merchant: 'blue bottle!'), 'coffee');
    });

    test(
      'uses the merchant, or the description when there is no merchant',
      () async {
        await _seed(
          database,
          preferences: [
            _server(),
            _server(
              id: 'pref-2',
              kind: 'description',
              label: 'weekly shop',
              category: 'groceries',
            ),
          ],
        );
        expect(await match(description: 'Weekly Shop'), 'groceries');
        expect(
          await match(merchant: ' ', description: 'Weekly Shop'),
          'groceries',
        );
        // A merchant entry is never matched through its description.
        expect(
          await match(merchant: 'Other Place', description: 'weekly shop'),
          isNull,
        );
        // Nor a description entry through a merchant preference.
        expect(await match(description: 'Blue Bottle'), isNull);
        expect(await match(merchant: 'Blue Bottle', type: 'income'), isNull);
        expect(await match(), isNull);
      },
    );

    test('words that differ only by a combining mark do not match', () async {
      await _seed(database, preferences: [_server(label: 'दिन')]);
      expect(await match(merchant: 'दान'), isNull);
      expect(await match(merchant: 'दन'), isNull);
      expect(await match(merchant: 'दिन'), 'coffee');
    });

    test('non-Latin labels and categories round-trip unchanged', () async {
      const labels = {
        'セブンイレブン': '食料品',
        'كارفور': 'بقالة',
        'बिग बाज़ार': 'किराना',
      };
      await _seed(
        database,
        preferences: [
          for (final entry in labels.entries)
            _server(
              id: 'pref-${entry.key}',
              label: entry.key,
              category: entry.value,
              anchorKey: entry.key,
            ),
        ],
      );
      final rows = await database.getCategoryPreferences(
        userId: _user,
        householdId: null,
      );
      expect({for (final row in rows) row.label: row.category}, labels);
      for (final entry in labels.entries) {
        expect(await match(merchant: ' ${entry.key} '), entry.value);
      }

      await database.rememberCategoryPreference(
        userId: _user,
        householdId: null,
        expenseId: _expense,
        transactionType: 'expense',
        anchorKind: 'merchant',
        label: 'スターバックス',
        category: 'カフェ',
      );
      final queued = (await database.getOutboxMutations()).single;
      expect(
        (jsonDecode(queued.payloadJson) as Map)['requestBody']['category'],
        'カフェ',
      );
      expect(await match(merchant: 'スターバックス'), 'カフェ');
    });
  });

  group('legacy remembered descriptions', () {
    const remembered = LocalRememberedDescription(
      userId: _user,
      transactionType: 'expense',
      matchKey: 'weekly shop',
      category: 'groceries',
    );

    test('remove is optimistic, queued, and undone on rejection', () async {
      await _seed(database, preferences: const [], remembered: [remembered]);
      expect(
        await database.deleteRememberedDescription(
          userId: _user,
          transactionType: 'expense',
          matchKey: 'weekly shop',
        ),
        isTrue,
      );
      expect(await database.getRememberedDescriptions(userId: _user), isEmpty);
      final mutation = await _onlyMutation(database);
      expect(mutation.entityType, localRememberedDescriptionEntityType);
      expect((jsonDecode(mutation.payloadJson) as Map)['requestBody'], {
        'action': 'delete_remembered_description',
        'transactionType': 'expense',
        'matchKey': 'weekly shop',
      });

      // A refresh while the removal is queued keeps it removed.
      await _seed(database, preferences: const [], remembered: [remembered]);
      expect(await database.getRememberedDescriptions(userId: _user), isEmpty);

      expect(
        await _reject(database, mutation),
        CategoryLearningRollback.restored,
      );
      expect(
        (await database.getRememberedDescriptions(
          userId: _user,
        )).single.category,
        'groceries',
      );
    });
  });

  group('category rules', () {
    LocalCategoryRemapPreference rule({
      String to = 'groceries',
      bool held = false,
    }) => LocalCategoryRemapPreference(
      userId: _user,
      transactionType: 'expense',
      fromCategory: 'restaurants',
      toCategory: to,
      useCount: 3,
      lastUsedAt: DateTime.utc(2026, 11, 1),
      held: held,
    );

    Future<LocalCategoryRemapPreference?> stored() async =>
        (await database.getCategoryRemapPreferences(userId: _user)).firstOrNull;

    test('a held rule is listed but never applied until activated', () async {
      await database.replaceCategoryRemapsFromRemote(
        userId: _user,
        remaps: [rule(held: true)],
      );
      expect((await stored())!.held, isTrue);
      expect(
        await database.resolveCategoryRemap(
          userId: _user,
          category: 'restaurants',
          transactionType: 'expense',
        ),
        isNull,
      );

      expect(
        await database.activateCategoryRemapPreference(
          userId: _user,
          fromCategory: 'restaurants',
          transactionType: 'expense',
          clientMutationId: 'rule-slot',
        ),
        isTrue,
      );
      expect((await stored())!.held, isFalse);
      final mutation = await _onlyMutation(database);
      expect(mutation.operation, 'activate_category_remap');

      expect(
        await _reject(database, mutation),
        CategoryLearningRollback.restored,
      );
      expect((await stored())!.held, isTrue);
    });

    test('a cancelled save or delete no longer hides server state', () async {
      await database.replaceCategoryRemapsFromRemote(
        userId: _user,
        remaps: [rule()],
      );
      await database.saveCategoryRemapPreference(
        userId: _user,
        fromCategory: 'restaurants',
        toCategory: 'coffee',
        transactionType: 'expense',
        clientMutationId: 'rule-slot',
      );
      var mutation = await _onlyMutation(database);
      await database.markMutationCancelledIfPayloadMatches(
        clientMutationId: mutation.clientMutationId,
        expectedPayloadJson: mutation.payloadJson,
        error: 'rejected',
      );
      // The local row is newer than the server's, and its outbox row is
      // cancelled: the server still wins.
      await database.replaceCategoryRemapsFromRemote(
        userId: _user,
        remaps: [rule()],
      );
      expect((await stored())!.toCategory, 'groceries');

      await database.deleteCategoryRemapPreference(
        userId: _user,
        fromCategory: 'restaurants',
        transactionType: 'expense',
        clientMutationId: 'rule-slot',
      );
      mutation = await _onlyMutation(database);
      await database.markMutationCancelledIfPayloadMatches(
        clientMutationId: mutation.clientMutationId,
        expectedPayloadJson: mutation.payloadJson,
        error: 'rejected',
      );
      await database.replaceCategoryRemapsFromRemote(
        userId: _user,
        remaps: [rule()],
      );
      expect((await stored())!.toCategory, 'groceries');
    });

    test('a rejected save restores the exact previous rule', () async {
      await database.replaceCategoryRemapsFromRemote(
        userId: _user,
        remaps: [rule()],
      );
      await database.saveCategoryRemapPreference(
        userId: _user,
        fromCategory: 'restaurants',
        toCategory: 'coffee',
        transactionType: 'expense',
        clientMutationId: 'rule-slot',
      );
      expect((await stored())!.toCategory, 'coffee');
      expect(
        await _reject(database, await _onlyMutation(database)),
        CategoryLearningRollback.restored,
      );
      final restored = (await stored())!;
      expect(restored.toCategory, 'groceries');
      expect(restored.useCount, 3);
      expect(restored.lastUsedAt, DateTime.utc(2026, 11, 1));

      // A brand new rule that is rejected disappears again.
      await database.saveCategoryRemapPreference(
        userId: _user,
        fromCategory: 'coffee',
        toCategory: 'groceries',
        transactionType: 'expense',
        clientMutationId: 'rule-slot-2',
      );
      final created = (await database.getOutboxMutations()).singleWhere(
        (item) => item.clientMutationId == 'rule-slot-2',
      );
      await _reject(database, created);
      expect(
        (await database.getCategoryRemapPreferences(
          userId: _user,
        )).map((item) => item.fromCategory),
        ['restaurants'],
      );
    });

    test('a queued rule from an older version asks for server state', () async {
      await database.enqueueMutation(
        clientMutationId: 'legacy-rule',
        entityType: localCategoryRuleEntityType,
        entityId: '$_user:expense:restaurants',
        operation: 'save_category_remap',
        payload: const {
          'userId': _user,
          'fromCategory': 'restaurants',
          'toCategory': 'coffee',
          'transactionType': 'expense',
        },
      );
      expect(
        await _reject(database, await _onlyMutation(database)),
        CategoryLearningRollback.needsServerState,
      );
    });
  });
}
