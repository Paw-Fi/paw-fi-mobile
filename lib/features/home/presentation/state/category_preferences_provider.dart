import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The feature name carried by app-level category learning error events.
const String categoryLearningErrorFeature = 'categories';

/// Bumped after every local write, rollback and server reconciliation of
/// learned preferences. [categoryPreferencesProvider] re-reads SQLite on it.
final categoryLearningRefreshSignalProvider = StateProvider<int>((ref) => 0);

/// The Space whose learned preferences apply right now. Null is personal.
final currentCategorySpaceProvider = Provider<String?>(
  (ref) => ref.watch(householdScopeProvider).activeAccountHouseholdId,
);

class CategoryPreferencesState {
  const CategoryPreferencesState({
    this.preferences = const <LocalCategoryPreference>[],
    this.rememberedDescriptions = const <LocalRememberedDescription>[],
  });

  final List<LocalCategoryPreference> preferences;
  final List<LocalRememberedDescription> rememberedDescriptions;
}

/// Learned preferences for one Space, read from SQLite. The server is only
/// awaited when this Space has never been cached, so an unresolved read is
/// never published as an empty list.
final categoryPreferencesProvider =
    FutureProvider.family<CategoryPreferencesState, String?>((
      ref,
      householdId,
    ) async {
      final userId = ref.watch(authProvider.select((user) => user.uid));
      ref.watch(categoryLearningRefreshSignalProvider);
      if (userId.isEmpty) return const CategoryPreferencesState();

      final database = await ref.watch(localDatabaseProvider.future);
      final hasSnapshot = await database.hasCategoryPreferencesSnapshot(
        userId: userId,
        householdId: householdId,
      );
      if (!hasSnapshot) {
        await syncCategoryPreferencesFromServer(
          client: ref.read(supabaseClientProvider),
          database: database,
          userId: userId,
          householdId: householdId,
        );
      }
      return CategoryPreferencesState(
        preferences: await database.getCategoryPreferences(
          userId: userId,
          householdId: householdId,
        ),
        rememberedDescriptions: await database.getRememberedDescriptions(
          userId: userId,
        ),
      );
    });

/// A preference as returned by `manage-user-categories`.
LocalCategoryPreference? categoryPreferenceFromJson(
  Object? json, {
  required String userId,
}) {
  if (json is! Map) return null;
  final id = json['id']?.toString().trim() ?? '';
  final label = json['label']?.toString() ?? '';
  final category = json['category']?.toString() ?? '';
  if (id.isEmpty || label.trim().isEmpty || category.trim().isEmpty) {
    return null;
  }
  final householdId = json['householdId']?.toString().trim();
  return LocalCategoryPreference(
    userId: userId,
    householdId: householdId == null || householdId.isEmpty
        ? null
        : householdId,
    id: id,
    transactionType: json['transactionType']?.toString() ?? '',
    anchorKind: json['anchorKind']?.toString() ?? '',
    anchorKey: json['anchorKey']?.toString(),
    label: label,
    category: category,
    updatedAt:
        DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );
}

/// Reads one Space's learned preferences and the user's legacy remembered
/// descriptions, then reconciles the local cache. Queued edits are kept.
Future<void> syncCategoryPreferencesFromServer({
  required SupabaseClient client,
  required MonekoDatabase database,
  required String userId,
  required String? householdId,
}) async {
  final response = await client.functions.invoke(
    'manage-user-categories',
    body: <String, dynamic>{
      'action': 'list_preferences',
      'householdId': householdId,
    },
  );
  final data = response.data;
  final preferences = data is Map ? data['preferences'] : null;
  // An answer without the list is not an empty list; keep the cache.
  if (data is! Map || data['success'] != true || preferences is! List) {
    throw StateError('list_preferences failed');
  }
  final remembered = data['rememberedDescriptions'];
  await database.replaceCategoryPreferencesFromRemote(
    userId: userId,
    householdId: householdId,
    preferences: preferences
        .map((item) => categoryPreferenceFromJson(item, userId: userId))
        .whereType<LocalCategoryPreference>(),
    rememberedDescriptions: remembered is List
        ? remembered.whereType<Map>().map(
            (item) => LocalRememberedDescription(
              userId: userId,
              transactionType: item['transactionType']?.toString() ?? '',
              matchKey: item['matchKey']?.toString() ?? '',
              category: item['category']?.toString() ?? '',
            ),
          )
        : const <LocalRememberedDescription>[],
  );
}

/// Revalidates one Space in the background. Cached content stays visible; a
/// failure leaves the cache as it is.
Future<void> refreshCategoryPreferences(
  ProviderContainer container, {
  required String? householdId,
}) async {
  final userId = container.read(authProvider).uid;
  if (userId.isEmpty) return;
  try {
    final database = await container.read(localDatabaseProvider.future);
    // With nothing cached, [categoryPreferencesProvider] does the first read.
    final hasSnapshot = await database.hasCategoryPreferencesSnapshot(
      userId: userId,
      householdId: householdId,
    );
    if (!hasSnapshot) return;
    await syncCategoryPreferencesFromServer(
      client: container.read(supabaseClientProvider),
      database: database,
      userId: userId,
      householdId: householdId,
    );
  } catch (_) {
    return;
  }
  if (container.read(authProvider).uid != userId) return;
  container.read(categoryLearningRefreshSignalProvider.notifier).state++;
}

/// Yes on "Remember this category?": remembers [category] for the transaction's merchant, or for its
/// description when it has no merchant. Local first, then the outbox.
Future<bool> rememberCategoryForTransaction(
  ProviderContainer container, {
  required String userId,
  required String? householdId,
  required String expenseId,
  required String transactionType,
  required String? merchant,
  required String? description,
  required String category,
}) {
  final hasMerchant = merchant != null && merchant.trim().isNotEmpty;
  return _runCategoryLearningWrite(
    container,
    userId: userId,
    write: (database) async =>
        await database.rememberCategoryPreference(
          userId: userId,
          householdId: householdId,
          expenseId: expenseId,
          transactionType: transactionType,
          anchorKind: hasMerchant ? 'merchant' : 'description',
          label: (hasMerchant ? merchant : description) ?? '',
          category: category,
        ) !=
        null,
  );
}

Future<bool> updateRememberedCategory(
  ProviderContainer container, {
  required String? householdId,
  required String preferenceId,
  required String category,
}) {
  final userId = container.read(authProvider).uid;
  return _runCategoryLearningWrite(
    container,
    userId: userId,
    write: (database) => database.updateCategoryPreference(
      userId: userId,
      householdId: householdId,
      preferenceId: preferenceId,
      category: category,
    ),
  );
}

Future<bool> removeRememberedCategory(
  ProviderContainer container, {
  required String? householdId,
  required String preferenceId,
}) {
  final userId = container.read(authProvider).uid;
  return _runCategoryLearningWrite(
    container,
    userId: userId,
    write: (database) => database.deleteCategoryPreference(
      userId: userId,
      householdId: householdId,
      preferenceId: preferenceId,
    ),
  );
}

Future<bool> removeRememberedDescription(
  ProviderContainer container, {
  required String transactionType,
  required String matchKey,
}) {
  final userId = container.read(authProvider).uid;
  return _runCategoryLearningWrite(
    container,
    userId: userId,
    write: (database) => database.deleteRememberedDescription(
      userId: userId,
      transactionType: transactionType,
      matchKey: matchKey,
    ),
  );
}

/// Commits the optimistic row and its outbox operation together, publishes
/// it to mounted providers, then lets the outbox reach the server.
Future<bool> _runCategoryLearningWrite(
  ProviderContainer container, {
  required String userId,
  required Future<bool> Function(MonekoDatabase database) write,
}) async {
  if (userId.isEmpty) return false;
  var written = false;
  try {
    final database = await container.read(localDatabaseProvider.future);
    written = await write(database);
  } catch (_) {
    written = false;
  }
  if (!written) {
    container
        .read(appMutationErrorProvider.notifier)
        .state = AppMutationErrorEvent(
      id: 'category-learning-${DateTime.now().microsecondsSinceEpoch}',
      feature: categoryLearningErrorFeature,
    );
    return false;
  }
  container.read(categoryLearningRefreshSignalProvider.notifier).state++;
  scheduleMobileOutboxDrain(container);
  return true;
}
