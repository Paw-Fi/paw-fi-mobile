import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Learned preferences, legacy remembered descriptions and category rules.
bool isCategoryLearningMutation(LocalMutationOutboxData mutation) =>
    mutation.entityType == localCategoryPreferenceEntityType ||
    mutation.entityType == localRememberedDescriptionEntityType ||
    mutation.entityType == localCategoryRuleEntityType;

/// Sends one queued category learning operation to `manage-user-categories`.
///
/// A rejection the server will repeat (including an action this server does
/// not know yet) is terminal. Transport, auth and server errors stay queued.
Future<void> dispatchCategoryLearningMutation(
  SupabaseClient client,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload,
) async {
  final rule = <String, dynamic>{
    'transactionType': payload['transactionType'],
    'fromCategory': payload['fromCategory'],
  };
  final body = switch (mutation.operation) {
    'save_category_remap' => {
      'action': 'save_rule',
      ...rule,
      'toCategory': payload['toCategory'],
    },
    'delete_category_remap' => {'action': 'delete_rule', ...rule},
    _ => _mapValue(payload['requestBody']) ?? <String, dynamic>{},
  };
  if (body['action'] is! String) {
    throw const NonRetryableLocalMutationException(
      'Category learning mutation has no action',
    );
  }
  if (mutation.operation == 'set_preference') {
    // An edit of a transaction created offline was queued with its local id.
    final expense = await database.getTransactionByIdOrClientRecordId(
      body['expenseId']?.toString() ?? '',
    );
    if (expense != null) body['expenseId'] = expense.id;
  }

  final response = await _invokeCategoryLearningAction(client, body);
  if (mutation.entityType != localCategoryPreferenceEntityType) return;

  final preference = categoryPreferenceFromJson(
    response['preference'],
    userId: payload['userId']?.toString() ?? '',
  );
  if (mutation.operation == 'set_preference' && preference == null) {
    // The server accepted the call but had nothing to anchor a preference to.
    throw const NonRetryableLocalMutationException(
      'set_preference stored no preference',
    );
  }
  await database.applySyncedCategoryPreference(
    mutation: mutation,
    serverPreference: preference,
  );
}

Future<Map<String, dynamic>> _invokeCategoryLearningAction(
  SupabaseClient client,
  Map<String, dynamic> body,
) async {
  final action = body['action'];
  final FunctionResponse response;
  try {
    // A stalled reply must not hold the serialized outbox; these writes are
    // safe to replay and a timeout stays queued as a transient failure.
    response = await client.functions
        .invoke('manage-user-categories', body: body)
        .timeout(const Duration(seconds: 60));
  } on FunctionException catch (error) {
    if (_isTerminalStatus(error.status)) {
      throw NonRetryableLocalMutationException(
        '$action was rejected (${error.status})',
      );
    }
    rethrow;
  }
  final data = _mapValue(response.data);
  if (data == null || data['success'] != true) {
    throw NonRetryableLocalMutationException('$action was rejected');
  }
  return data;
}

bool _isTerminalStatus(int status) =>
    status >= 400 &&
    status < 500 &&
    !const {401, 408, 425, 429}.contains(status);

/// A synced edit is no longer pending; mounted lists re-read SQLite.
void handleSyncedCategoryLearningMutation(
  Ref ref,
  LocalMutationOutboxData mutation,
) {
  if (mutation.entityType == localCategoryRuleEntityType) return;
  ref.read(categoryLearningRefreshSignalProvider.notifier).state++;
}

/// Terminal rejection: restore the last server-confirmed state when this
/// mutation still owns its entity, tell the user, then reconcile with the
/// server. A stale failure only reconciles; it never overwrites a newer edit.
Future<void> handleCancelledCategoryLearningMutation(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
) async {
  final rollback = await database.rollbackCategoryLearningMutation(mutation);
  final payload = _mapValue(jsonDecode(mutation.payloadJson)) ?? const {};
  final userId = payload['userId']?.toString() ?? '';
  final isActor = userId.isNotEmpty && ref.read(authProvider).uid == userId;

  ref.read(categoryLearningRefreshSignalProvider.notifier).state++;
  if (rollback != CategoryLearningRollback.stale && isActor) {
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: categoryLearningErrorFeature,
    );
  }
  if (!isActor) return;

  if (mutation.entityType == localCategoryRuleEntityType) {
    // The rules provider re-reads the server; a cancelled row no longer
    // shadows it.
    ref.invalidate(userCategoryRemapsProvider);
    return;
  }
  final householdId = payload['householdId']?.toString();
  unawaited(() async {
    try {
      await syncCategoryPreferencesFromServer(
        client: ref.read(supabaseClientProvider),
        database: database,
        userId: userId,
        householdId: householdId,
      );
      ref.read(categoryLearningRefreshSignalProvider.notifier).state++;
    } catch (_) {
      // The restored snapshot stays visible until the next sync.
    }
  }());
}

Map<String, dynamic>? _mapValue(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}
