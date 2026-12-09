part of 'moneko_database.dart';

const String localCategoryPreferenceEntityType = 'category_preference';
const String localRememberedDescriptionEntityType = 'remembered_description';
const String localCategoryRuleEntityType = 'category_remap';

/// Outbox states in which a mutation can still reach the server. Anything
/// else (synced, cancelled) must never shadow server state.
const String _activeMutationStatusSql =
    "'$localMutationStatusQueued', "
    "'$localMutationStatusFailed', '$localMutationStatusSyncing', "
    "'$localMutationStatusNeedsReview'";

const String _pendingPreferenceIdPrefix = 'pending-';

int _categoryLearningSequence = 0;

String _nextCategoryLearningRevision() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_categoryLearningSequence++}';

/// The outcome of undoing a rejected category learning mutation.
enum CategoryLearningRollback {
  /// The exact last server-confirmed state is visible again.
  restored,

  /// The mutation owned the entity but carried no snapshot; read the server.
  needsServerState,

  /// A newer edit owns the entity. Nothing local was changed.
  stale,
}

/// "For this merchant or description, use this category", in one Space.
class LocalCategoryPreference {
  const LocalCategoryPreference({
    required this.userId,
    required this.householdId,
    required this.id,
    required this.transactionType,
    required this.anchorKind,
    required this.label,
    required this.category,
    required this.updatedAt,
    this.anchorKey,
    this.isPending = false,
  });

  final String userId;

  /// The Space. Null is the personal Space.
  final String? householdId;
  final String id;
  final String transactionType;

  /// 'merchant' or 'description'.
  final String anchorKind;
  final String label;
  final String category;

  /// The server's match key, when the server provides one.
  final String? anchorKey;
  final DateTime updatedAt;

  /// A queued edit has not been confirmed by the server yet.
  final bool isPending;

  /// The server has not assigned an id yet, so it cannot be edited or removed.
  bool get isAwaitingCreation => id.startsWith(_pendingPreferenceIdPrefix);
}

/// A description remembered by an older version, for the user in every Space.
class LocalRememberedDescription {
  const LocalRememberedDescription({
    required this.userId,
    required this.transactionType,
    required this.matchKey,
    required this.category,
  });

  final String userId;
  final String transactionType;
  final String matchKey;
  final String category;
}

String _spaceKey(String? householdId) => householdId?.trim() ?? '';

String _preferenceEntityId(String userId, String spaceKey, String id) =>
    '$userId|$spaceKey|$id';

String _preferenceMutationId(String userId, String spaceKey, String id) =>
    'mobile:$localCategoryPreferenceEntityType:'
    '${_preferenceEntityId(userId, spaceKey, id)}';

String _rememberedDescriptionEntityId(
  String userId,
  String transactionType,
  String matchKey,
) => '$userId|$transactionType|$matchKey';

String _preferenceSyncScope(String userId, String spaceKey) =>
    '$userId|$spaceKey';

bool _isTransactionType(String value) =>
    value == 'expense' || value == 'income';

bool _isAnchorKind(String value) =>
    value == 'merchant' || value == 'description';

/// The only client-side comparison: the same text after trimming, lower-casing
/// and collapsing whitespace runs to one space. It is deliberately stricter
/// than the server's key (which needs Unicode NFKC): it can miss a match but
/// can never invent one, and it never drops combining marks.
String _labelIdentity(String label) {
  final buffer = StringBuffer();
  var needsSpace = false;
  for (final rune in label.runes) {
    final character = String.fromCharCode(rune);
    if (character.trim().isEmpty) {
      needsSpace = buffer.isNotEmpty;
      continue;
    }
    if (needsSpace) buffer.write(' ');
    needsSpace = false;
    buffer.write(character);
  }
  return buffer.toString().toLowerCase();
}

extension CategoryLearningDatabase on MonekoDatabase {
  /// Queues "always use [category] for this transaction's merchant or
  /// description" and shows it immediately.
  Future<LocalCategoryPreference?> rememberCategoryPreference({
    required String userId,
    required String? householdId,
    required String expenseId,
    required String transactionType,
    required String anchorKind,
    required String label,
    required String category,
  }) async {
    final user = userId.trim();
    final space = _spaceKey(householdId);
    final expense = expenseId.trim();
    final type = transactionType.trim().toLowerCase();
    final kind = anchorKind.trim().toLowerCase();
    final cleanLabel = label.trim();
    final cleanCategory = category.trim().toLowerCase();
    if (user.isEmpty ||
        expense.isEmpty ||
        cleanLabel.isEmpty ||
        cleanCategory.isEmpty ||
        !_isTransactionType(type) ||
        !_isAnchorKind(kind)) {
      return null;
    }

    late String id;
    _runInTransaction(() {
      final identity = _labelIdentity(cleanLabel);
      final existing = _db
          .select(
            '''
        SELECT preference_id, label FROM local_category_preferences
        WHERE user_id = ? AND space_key = ? AND transaction_type = ?
          AND anchor_kind = ?
        ''',
            [user, space, type, kind],
          )
          .where((row) => _labelIdentity(row['label'] as String) == identity);
      id = existing.isEmpty
          ? '$_pendingPreferenceIdPrefix${_nextCategoryLearningRevision()}'
          : existing.first['preference_id'] as String;
      final mutationId = _preferenceMutationId(user, space, id);
      final rollback = _rollbackFields(
        clientMutationId: mutationId,
        current: () => _preferenceSnapshot(user, space, id),
      );
      _upsertPreferenceRow(
        userId: user,
        spaceKey: space,
        id: id,
        transactionType: type,
        anchorKind: kind,
        label: existing.isEmpty
            ? cleanLabel
            : existing.first['label'] as String,
        category: cleanCategory,
        anchorKey: null,
        keepAnchorKey: true,
        updatedAt: DateTime.now().toUtc(),
      );
      _enqueueMutationRow(
        clientMutationId: mutationId,
        entityType: localCategoryPreferenceEntityType,
        entityId: _preferenceEntityId(user, space, id),
        operation: 'set_preference',
        payload: {
          'userId': user,
          'householdId': householdId?.trim(),
          'preferenceId': id,
          'requestBody': {
            'action': 'set_preference',
            'expenseId': expense,
            'category': cleanCategory,
          },
          ...rollback,
        },
      );
    });
    return _readPreference(user, space, id);
  }

  /// Queues a category change for a preference the server already knows.
  Future<bool> updateCategoryPreference({
    required String userId,
    required String? householdId,
    required String preferenceId,
    required String category,
  }) async {
    final user = userId.trim();
    final space = _spaceKey(householdId);
    final id = preferenceId.trim();
    final cleanCategory = category.trim().toLowerCase();
    if (user.isEmpty || cleanCategory.isEmpty || !_canEditPreference(id)) {
      return false;
    }

    var changed = false;
    _runInTransaction(() {
      final current = _preferenceSnapshot(user, space, id);
      if (current == null) return;
      final mutationId = _preferenceMutationId(user, space, id);
      final rollback = _rollbackFields(
        clientMutationId: mutationId,
        current: () => current,
      );
      _db.execute(
        '''
        UPDATE local_category_preferences
        SET category_name = ?, updated_at = ?
        WHERE user_id = ? AND space_key = ? AND preference_id = ?
        ''',
        [cleanCategory, _instant(DateTime.now()), user, space, id],
      );
      _enqueueMutationRow(
        clientMutationId: mutationId,
        entityType: localCategoryPreferenceEntityType,
        entityId: _preferenceEntityId(user, space, id),
        operation: 'update_preference',
        payload: {
          'userId': user,
          'householdId': householdId?.trim(),
          'preferenceId': id,
          'requestBody': {
            'action': 'update_preference',
            'preferenceId': id,
            'category': cleanCategory,
          },
          ...rollback,
        },
      );
      changed = true;
    });
    return changed;
  }

  /// Queues removal of a preference the server already knows.
  Future<bool> deleteCategoryPreference({
    required String userId,
    required String? householdId,
    required String preferenceId,
  }) async {
    final user = userId.trim();
    final space = _spaceKey(householdId);
    final id = preferenceId.trim();
    if (user.isEmpty || !_canEditPreference(id)) return false;

    var changed = false;
    _runInTransaction(() {
      final current = _preferenceSnapshot(user, space, id);
      if (current == null) return;
      final mutationId = _preferenceMutationId(user, space, id);
      final rollback = _rollbackFields(
        clientMutationId: mutationId,
        current: () => current,
      );
      _deletePreferenceRow(user, space, id);
      _enqueueMutationRow(
        clientMutationId: mutationId,
        entityType: localCategoryPreferenceEntityType,
        entityId: _preferenceEntityId(user, space, id),
        operation: 'delete_preference',
        payload: {
          'userId': user,
          'householdId': householdId?.trim(),
          'preferenceId': id,
          'requestBody': {'action': 'delete_preference', 'preferenceId': id},
          ...rollback,
        },
      );
      changed = true;
    });
    return changed;
  }

  /// Queues removal of a description remembered by an older version.
  Future<bool> deleteRememberedDescription({
    required String userId,
    required String transactionType,
    required String matchKey,
  }) async {
    final user = userId.trim();
    final type = transactionType.trim().toLowerCase();
    if (user.isEmpty || matchKey.isEmpty || !_isTransactionType(type)) {
      return false;
    }

    var changed = false;
    _runInTransaction(() {
      final current = _rememberedDescriptionSnapshot(user, type, matchKey);
      if (current == null) return;
      final entityId = _rememberedDescriptionEntityId(user, type, matchKey);
      final mutationId =
          'mobile:$localRememberedDescriptionEntityType:$entityId';
      final rollback = _rollbackFields(
        clientMutationId: mutationId,
        current: () => current,
      );
      _db.execute(
        '''
        DELETE FROM local_remembered_descriptions
        WHERE user_id = ? AND transaction_type = ? AND match_key = ?
        ''',
        [user, type, matchKey],
      );
      _enqueueMutationRow(
        clientMutationId: mutationId,
        entityType: localRememberedDescriptionEntityType,
        entityId: entityId,
        operation: 'delete_remembered_description',
        payload: {
          'userId': user,
          'requestBody': {
            'action': 'delete_remembered_description',
            'transactionType': type,
            'matchKey': matchKey,
          },
          ...rollback,
        },
      );
      changed = true;
    });
    return changed;
  }

  /// Queues activation of a rule the server is holding.
  Future<bool> activateCategoryRemapPreference({
    required String userId,
    required String fromCategory,
    required String transactionType,
    required String clientMutationId,
  }) async {
    final user = userId.trim();
    final from = _normalizeCategoryRemapValue(fromCategory);
    final type = _normalizeCategoryRemapValue(transactionType);
    if (user.isEmpty || from.isEmpty || !_isTransactionType(type)) return false;

    var changed = false;
    _runInTransaction(() {
      if (_categoryRuleSnapshot(user, type, from) == null) return;
      final rollback = _categoryRuleRollbackFields(
        clientMutationId: clientMutationId,
        userId: user,
        transactionType: type,
        fromCategory: from,
      );
      _db.execute(
        '''
        UPDATE local_category_remaps SET held = 0, updated_at = ?
        WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
        ''',
        [_instant(DateTime.now()), user, type, from],
      );
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: localCategoryRuleEntityType,
        entityId: _categoryRemapEntityId(user, type, from),
        operation: 'activate_category_remap',
        payload: {
          'userId': user,
          'fromCategory': from,
          'transactionType': type,
          ...rollback,
        },
      );
      changed = true;
    });
    return changed;
  }

  /// Replaces one Space's cache with the server's list. An entity with a
  /// queued edit keeps its optimistic value; nothing else can hide the server.
  Future<void> replaceCategoryPreferencesFromRemote({
    required String userId,
    required String? householdId,
    required Iterable<LocalCategoryPreference> preferences,
    required Iterable<LocalRememberedDescription> rememberedDescriptions,
  }) async {
    final user = userId.trim();
    final space = _spaceKey(householdId);
    if (user.isEmpty) return;

    _runInTransaction(() {
      final pendingPreferences = _activeEntityIds(
        localCategoryPreferenceEntityType,
      );
      final existing = _db.select(
        '''
        SELECT preference_id FROM local_category_preferences
        WHERE user_id = ? AND space_key = ?
        ''',
        [user, space],
      );
      for (final row in existing) {
        final id = row['preference_id'] as String;
        if (pendingPreferences.contains(_preferenceEntityId(user, space, id))) {
          continue;
        }
        _deletePreferenceRow(user, space, id);
      }
      for (final preference in preferences) {
        if (preference.userId.trim() != user ||
            _spaceKey(preference.householdId) != space ||
            !_isValidPreference(preference)) {
          continue;
        }
        final id = preference.id.trim();
        if (pendingPreferences.contains(_preferenceEntityId(user, space, id))) {
          continue;
        }
        _upsertPreferenceRow(
          userId: user,
          spaceKey: space,
          id: id,
          transactionType: preference.transactionType,
          anchorKind: preference.anchorKind,
          label: preference.label.trim(),
          category: preference.category.trim().toLowerCase(),
          anchorKey: preference.anchorKey,
          updatedAt: preference.updatedAt,
        );
      }

      final pendingDescriptions = _activeEntityIds(
        localRememberedDescriptionEntityType,
      );
      _db.execute(
        'DELETE FROM local_remembered_descriptions WHERE user_id = ?',
        [user],
      );
      for (final description in rememberedDescriptions) {
        final type = description.transactionType.trim().toLowerCase();
        final category = description.category.trim().toLowerCase();
        if (description.userId.trim() != user ||
            description.matchKey.isEmpty ||
            category.isEmpty ||
            !_isTransactionType(type) ||
            pendingDescriptions.contains(
              _rememberedDescriptionEntityId(user, type, description.matchKey),
            )) {
          continue;
        }
        _insertRememberedDescription(
          user,
          type,
          description.matchKey,
          category,
        );
      }
    });
    await setSyncCursor(
      entityName: localCategoryPreferenceEntityType,
      scopeKey: _preferenceSyncScope(user, space),
      cursor: DateTime.now(),
    );
  }

  /// False until this Space has been read from the server at least once, so
  /// an empty cache is never mistaken for "nothing remembered".
  Future<bool> hasCategoryPreferencesSnapshot({
    required String userId,
    required String? householdId,
  }) async {
    final user = userId.trim();
    if (user.isEmpty) return false;
    final cursor = await getSyncCursor(
      entityName: localCategoryPreferenceEntityType,
      scopeKey: _preferenceSyncScope(user, _spaceKey(householdId)),
    );
    return cursor != null;
  }

  Future<List<LocalCategoryPreference>> getCategoryPreferences({
    required String userId,
    required String? householdId,
  }) async {
    final user = userId.trim();
    final space = _spaceKey(householdId);
    if (user.isEmpty) return const <LocalCategoryPreference>[];
    final pending = _activeEntityIds(localCategoryPreferenceEntityType);
    final rows = _db.select(
      '''
      SELECT * FROM local_category_preferences
      WHERE user_id = ? AND space_key = ?
      ORDER BY label COLLATE NOCASE, preference_id
      ''',
      [user, space],
    );
    return rows
        .map(
          (row) => _preferenceFromRow(
            row,
            isPending: pending.contains(
              _preferenceEntityId(user, space, row['preference_id'] as String),
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<List<LocalRememberedDescription>> getRememberedDescriptions({
    required String userId,
  }) async {
    final user = userId.trim();
    if (user.isEmpty) return const <LocalRememberedDescription>[];
    final rows = _db.select(
      '''
      SELECT * FROM local_remembered_descriptions
      WHERE user_id = ?
      ORDER BY match_key
      ''',
      [user],
    );
    return rows
        .map(
          (row) => LocalRememberedDescription(
            userId: user,
            transactionType: row['transaction_type'] as String,
            matchKey: row['match_key'] as String,
            category: row['category_name'] as String,
          ),
        )
        .toList(growable: false);
  }

  /// A learned preference in this Space whose label is exactly this text.
  ///
  /// The entry's merchant (or its description when it has no merchant) is
  /// compared to the cached label with [_labelIdentity] on both sides, for the
  /// same anchor kind and transaction type. The server's own key is cached
  /// but never reproduced here.
  Future<LocalCategoryPreference?> matchCategoryPreference({
    required String userId,
    required String? householdId,
    required String transactionType,
    required String? merchant,
    required String? description,
  }) async {
    final hasMerchant = merchant != null && merchant.trim().isNotEmpty;
    final text = hasMerchant ? merchant : description;
    if (text == null || text.trim().isEmpty) return null;
    final identity = _labelIdentity(text);
    final kind = hasMerchant ? 'merchant' : 'description';
    final type = transactionType.trim().toLowerCase();
    final preferences = await getCategoryPreferences(
      userId: userId,
      householdId: householdId,
    );
    for (final preference in preferences) {
      if (preference.transactionType != type || preference.anchorKind != kind) {
        continue;
      }
      if (_labelIdentity(preference.label) == identity) return preference;
    }
    return null;
  }

  /// Applies the server's answer for a preference mutation, unless a newer
  /// edit has replaced it in the meantime.
  Future<void> applySyncedCategoryPreference({
    required LocalMutationOutboxData mutation,
    required LocalCategoryPreference? serverPreference,
  }) async {
    final payload = _tryDecodeJsonObject(mutation.payloadJson);
    final user = payload?['userId']?.toString() ?? '';
    final id = payload?['preferenceId']?.toString() ?? '';
    if (user.isEmpty || id.isEmpty) return;
    final space = _spaceKey(payload?['householdId']?.toString());

    _runInTransaction(() {
      if (!_ownsOutboxSlot(mutation, const [
        localMutationStatusSyncing,
        localMutationStatusSynced,
      ])) {
        return;
      }
      if (serverPreference == null || !_isValidPreference(serverPreference)) {
        return;
      }
      _deletePreferenceRow(user, space, id);
      _upsertPreferenceRow(
        userId: user,
        spaceKey: _spaceKey(serverPreference.householdId),
        id: serverPreference.id.trim(),
        transactionType: serverPreference.transactionType,
        anchorKind: serverPreference.anchorKind,
        label: serverPreference.label.trim(),
        category: serverPreference.category.trim().toLowerCase(),
        anchorKey: serverPreference.anchorKey,
        updatedAt: serverPreference.updatedAt,
      );
    });
  }

  /// Undoes a rejected category learning mutation. Only the mutation that
  /// still owns its entity may restore; an older failure never overwrites a
  /// newer edit.
  Future<CategoryLearningRollback> rollbackCategoryLearningMutation(
    LocalMutationOutboxData mutation,
  ) async {
    var result = CategoryLearningRollback.stale;
    _runInTransaction(() {
      if (!_ownsOutboxSlot(mutation, const [localMutationStatusCancelled])) {
        return;
      }
      final payload = _tryDecodeJsonObject(mutation.payloadJson);
      if (payload == null || !payload.containsKey('previous')) {
        result = CategoryLearningRollback.needsServerState;
        return;
      }
      final rawPrevious = payload['previous'];
      final previous = rawPrevious is Map
          ? Map<String, dynamic>.from(rawPrevious)
          : null;
      final user = payload['userId']?.toString() ?? '';
      switch (mutation.entityType) {
        case localCategoryPreferenceEntityType:
          final space = _spaceKey(payload['householdId']?.toString());
          _deletePreferenceRow(
            user,
            space,
            payload['preferenceId']?.toString() ?? '',
          );
          if (previous != null) _restorePreferenceSnapshot(previous);
        case localRememberedDescriptionEntityType:
          if (previous != null) {
            _insertRememberedDescription(
              previous['userId'] as String,
              previous['transactionType'] as String,
              previous['matchKey'] as String,
              previous['category'] as String,
            );
          }
        case localCategoryRuleEntityType:
          _db.execute(
            '''
            DELETE FROM local_category_remaps
            WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
            ''',
            [
              user,
              payload['transactionType']?.toString() ?? '',
              payload['fromCategory']?.toString() ?? '',
            ],
          );
          if (previous != null) _restoreCategoryRuleSnapshot(previous);
        default:
          return;
      }
      result = CategoryLearningRollback.restored;
    });
    return result;
  }

  bool _canEditPreference(String id) =>
      id.isNotEmpty && !id.startsWith(_pendingPreferenceIdPrefix);

  bool _isValidPreference(LocalCategoryPreference preference) =>
      preference.id.trim().isNotEmpty &&
      preference.label.trim().isNotEmpty &&
      preference.category.trim().isNotEmpty &&
      _isTransactionType(preference.transactionType) &&
      _isAnchorKind(preference.anchorKind);

  Set<String> _activeEntityIds(String entityType) => _db
      .select(
        '''
        SELECT entity_id FROM local_mutation_outbox
        WHERE entity_type = ? AND status IN ($_activeMutationStatusSql)
        ''',
        [entityType],
      )
      .map((row) => row['entity_id'] as String)
      .toSet();

  bool _ownsOutboxSlot(
    LocalMutationOutboxData mutation,
    List<String> statuses,
  ) {
    final rows = _db.select(
      '''
      SELECT status FROM local_mutation_outbox
      WHERE client_mutation_id = ? AND payload_json = ?
      ''',
      [mutation.clientMutationId, mutation.payloadJson],
    );
    return rows.isNotEmpty && statuses.contains(rows.first['status']);
  }

  /// Rollback always targets the last state the server confirmed. A queued
  /// edit that is replaced by a newer one hands its snapshot on unchanged.
  Map<String, dynamic> _rollbackFields({
    required String clientMutationId,
    required Map<String, dynamic>? Function() current,
  }) {
    final active = _db.select(
      '''
      SELECT payload_json FROM local_mutation_outbox
      WHERE client_mutation_id = ? AND status IN ($_activeMutationStatusSql)
      ''',
      [clientMutationId],
    );
    final revision = {'mutationRevision': _nextCategoryLearningRevision()};
    if (active.isEmpty) return {...revision, 'previous': current()};
    final payload = _tryDecodeJsonObject(
      active.first['payload_json'] as String,
    );
    // A queued row from an older version has no snapshot to hand on.
    if (payload == null || !payload.containsKey('previous')) return revision;
    return {...revision, 'previous': payload['previous']};
  }

  Map<String, dynamic> _categoryRuleRollbackFields({
    required String clientMutationId,
    required String userId,
    required String transactionType,
    required String fromCategory,
  }) => _rollbackFields(
    clientMutationId: clientMutationId,
    current: () => _categoryRuleSnapshot(userId, transactionType, fromCategory),
  );

  Map<String, dynamic>? _categoryRuleSnapshot(
    String userId,
    String transactionType,
    String fromCategory,
  ) {
    final rows = _db.select(
      '''
      SELECT * FROM local_category_remaps
      WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
      ''',
      [userId, transactionType, fromCategory],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return {
      'userId': userId,
      'transactionType': transactionType,
      'fromCategory': fromCategory,
      'toCategory': row['to_category_name'],
      'useCount': row['use_count'],
      'lastUsedAt': row['last_used_at'],
      'held': row['held'] == 1,
    };
  }

  void _restoreCategoryRuleSnapshot(Map<String, dynamic> snapshot) {
    _db.execute(
      '''
      INSERT OR REPLACE INTO local_category_remaps (
        user_id, transaction_type, from_category_name, to_category_name,
        use_count, last_used_at, updated_at, held
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        snapshot['userId'],
        snapshot['transactionType'],
        snapshot['fromCategory'],
        snapshot['toCategory'],
        snapshot['useCount'],
        snapshot['lastUsedAt'],
        _instant(DateTime.now()),
        snapshot['held'] == true ? 1 : 0,
      ],
    );
  }

  Map<String, dynamic>? _preferenceSnapshot(
    String userId,
    String spaceKey,
    String id,
  ) {
    final rows = _db.select(
      '''
      SELECT * FROM local_category_preferences
      WHERE user_id = ? AND space_key = ? AND preference_id = ?
      ''',
      [userId, spaceKey, id],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return {
      'userId': userId,
      'spaceKey': spaceKey,
      'id': id,
      'transactionType': row['transaction_type'],
      'anchorKind': row['anchor_kind'],
      'label': row['label'],
      'category': row['category_name'],
      'anchorKey': row['anchor_key'],
      'updatedAt': row['updated_at'],
    };
  }

  void _restorePreferenceSnapshot(Map<String, dynamic> snapshot) {
    _upsertPreferenceRow(
      userId: snapshot['userId'] as String,
      spaceKey: snapshot['spaceKey'] as String,
      id: snapshot['id'] as String,
      transactionType: snapshot['transactionType'] as String,
      anchorKind: snapshot['anchorKind'] as String,
      label: snapshot['label'] as String,
      category: snapshot['category'] as String,
      anchorKey: snapshot['anchorKey'] as String?,
      updatedAt: DateTime.parse(snapshot['updatedAt'] as String),
    );
  }

  Map<String, dynamic>? _rememberedDescriptionSnapshot(
    String userId,
    String transactionType,
    String matchKey,
  ) {
    final rows = _db.select(
      '''
      SELECT category_name FROM local_remembered_descriptions
      WHERE user_id = ? AND transaction_type = ? AND match_key = ?
      ''',
      [userId, transactionType, matchKey],
    );
    if (rows.isEmpty) return null;
    return {
      'userId': userId,
      'transactionType': transactionType,
      'matchKey': matchKey,
      'category': rows.first['category_name'],
    };
  }

  void _insertRememberedDescription(
    String userId,
    String transactionType,
    String matchKey,
    String category,
  ) {
    _db.execute(
      '''
      INSERT OR REPLACE INTO local_remembered_descriptions (
        user_id, transaction_type, match_key, category_name
      ) VALUES (?, ?, ?, ?)
      ''',
      [userId, transactionType, matchKey, category],
    );
  }

  void _deletePreferenceRow(String userId, String spaceKey, String id) {
    _db.execute(
      '''
      DELETE FROM local_category_preferences
      WHERE user_id = ? AND space_key = ? AND preference_id = ?
      ''',
      [userId, spaceKey, id],
    );
  }

  void _upsertPreferenceRow({
    required String userId,
    required String spaceKey,
    required String id,
    required String transactionType,
    required String anchorKind,
    required String label,
    required String category,
    required String? anchorKey,
    required DateTime updatedAt,
    bool keepAnchorKey = false,
  }) {
    _db.execute(
      '''
      INSERT INTO local_category_preferences (
        user_id, space_key, preference_id, transaction_type, anchor_kind,
        label, category_name, anchor_key, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(user_id, space_key, preference_id) DO UPDATE SET
        transaction_type = excluded.transaction_type,
        anchor_kind = excluded.anchor_kind,
        label = excluded.label,
        category_name = excluded.category_name,
        anchor_key = ${keepAnchorKey ? 'anchor_key' : 'excluded.anchor_key'},
        updated_at = excluded.updated_at
      ''',
      [
        userId,
        spaceKey,
        id,
        transactionType,
        anchorKind,
        label,
        category,
        anchorKey,
        _instant(updatedAt),
      ],
    );
  }

  LocalCategoryPreference? _readPreference(
    String userId,
    String spaceKey,
    String id,
  ) {
    final rows = _db.select(
      '''
      SELECT * FROM local_category_preferences
      WHERE user_id = ? AND space_key = ? AND preference_id = ?
      ''',
      [userId, spaceKey, id],
    );
    if (rows.isEmpty) return null;
    return _preferenceFromRow(rows.first, isPending: true);
  }

  LocalCategoryPreference _preferenceFromRow(
    Row row, {
    required bool isPending,
  }) {
    final spaceKey = row['space_key'] as String;
    return LocalCategoryPreference(
      userId: row['user_id'] as String,
      householdId: spaceKey.isEmpty ? null : spaceKey,
      id: row['preference_id'] as String,
      transactionType: row['transaction_type'] as String,
      anchorKind: row['anchor_kind'] as String,
      label: row['label'] as String,
      category: row['category_name'] as String,
      anchorKey: row['anchor_key'] as String?,
      updatedAt:
          _parseNullableDate(row['updated_at'] as String?) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      isPending: isPending,
    );
  }
}
