import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class UserCategoryLists {
  const UserCategoryLists({
    required this.expenseCategories,
    required this.incomeCategories,
  });

  final List<String> expenseCategories;
  final List<String> incomeCategories;
}

class UserCustomCategory {
  const UserCustomCategory({
    required this.name,
    required this.transactionType,
    required this.colorArgb,
    required this.iconKey,
  });

  final String name;

  /// 'expense' | 'income'
  final String transactionType;

  /// Optional persisted style overrides (ARGB int, Material icon key)
  final int? colorArgb;
  final String? iconKey;
}

class UserCategoryRemapPreference {
  const UserCategoryRemapPreference({
    required this.transactionType,
    required this.fromCategory,
    required this.toCategory,
    required this.useCount,
    required this.lastUsedAt,
    this.held = false,
  });

  final String transactionType;
  final String fromCategory;
  final String toCategory;
  final int useCount;
  final DateTime? lastUsedAt;

  /// Stored by an older app version and not applied until activated.
  final bool held;
}

class UserCategoryConfig {
  const UserCategoryConfig({
    required this.visibleExpenseCategories,
    required this.visibleIncomeCategories,
    required this.hiddenExpenseCategories,
    required this.hiddenIncomeCategories,
    required this.customCategories,
  });

  final List<String> visibleExpenseCategories;
  final List<String> visibleIncomeCategories;
  final Set<String> hiddenExpenseCategories;
  final Set<String> hiddenIncomeCategories;
  final List<UserCustomCategory> customCategories;

  String? iconForTransaction(String category, {required bool isIncome}) {
    final name = _normalizeCategoryName(category);
    final type = isIncome ? 'income' : 'expense';
    for (final item in customCategories) {
      if (item.name == name && item.transactionType == type) {
        return item.iconKey;
      }
    }
    return null;
  }
}

String userCustomCategoryNamesPreferenceKey(String userId) =>
    'user_custom_category_names_v1_$userId';

bool _sameNames(Iterable<String> a, Iterable<String> b) {
  final left = {for (final name in a) name.trim().toLowerCase()};
  final right = {for (final name in b) name.trim().toLowerCase()};
  return left.length == right.length && left.containsAll(right);
}

String _normalizeCategoryName(String raw) {
  return raw.trim().toLowerCase();
}

bool _isUnhidableCategory(String normalized) {
  return normalized == 'other' || normalized == 'uncategorized';
}

void _refreshCategoryDependentState({
  required ProviderContainer container,
  required String userId,
  bool refreshTransactions = true,
}) {
  if (container.read(authProvider).uid != userId) return;
  container.invalidate(userCategoryConfigProvider);
  container.invalidate(userCategoryListsProvider);

  if (!refreshTransactions) {
    return;
  }

  container.read(analyticsProvider.notifier).refresh(userId);
  container.read(pocketsRefreshSignalProvider.notifier).state++;
  container.invalidate(recurringTransactionsProvider);
  container.invalidate(recurringExpensesProvider);
  container.invalidate(recurringIncomesProvider);

  container.read(cacheInvalidatorProvider).invalidateAll();
  container.invalidate(userHouseholdsProvider(userId));
  container.invalidate(householdExpensesProvider);
  container.invalidate(cachedHouseholdExpensesProvider);
  container.invalidate(householdSplitsProvider);
  container.invalidate(cachedHouseholdSplitsProvider);
  container.invalidate(householdBudgetsProvider);
  container.invalidate(householdMembersProvider);
}

final userCategoryConfigProvider =
    FutureProvider<UserCategoryConfig>((ref) async {
  final user = ref.watch(authProvider);

  final baseExpense = getExpenseCategories();
  final baseIncome = getIncomeCategories();

  if (user.uid.isEmpty) {
    setUserCustomCategoryNames(const <String>[]);
    setCustomCategoryStyleOverrides(<String, CustomCategoryStyle>{});
    return UserCategoryConfig(
      visibleExpenseCategories: baseExpense,
      visibleIncomeCategories: baseIncome,
      hiddenExpenseCategories: <String>{},
      hiddenIncomeCategories: <String>{},
      customCategories: const <UserCustomCategory>[],
    );
  }

  // This account's own category names apply before the network read, so a
  // slow or offline start never shows them as built-in look-alikes, and the
  // previous account's names stop applying at once.
  final customNamesKey = userCustomCategoryNamesPreferenceKey(user.uid);
  SharedPreferences? preferences;
  try {
    preferences = ref.read(sharedPreferencesProvider);
  } catch (_) {}
  final cachedCustomNames =
      preferences?.getStringList(customNamesKey) ?? const <String>[];
  setUserCustomCategoryNames(cachedCustomNames);

  final rowsFuture = supabase
      .from('user_transaction_categories')
      .select('name,transaction_type,color_argb,icon_key')
      .eq('user_id', user.uid)
      .order('updated_at', ascending: false);

  final hiddenFuture = supabase
      .from('user_hidden_transaction_categories')
      .select('category_name,transaction_type')
      .eq('user_id', user.uid)
      .order('updated_at', ascending: false);

  final results = await Future.wait([rowsFuture, hiddenFuture]);
  final rows = results[0] as List;
  final hiddenRows = results[1] as List;

  final expenseSet = <String>{...baseExpense};
  final incomeSet = <String>{...baseIncome};

  final customCategories = <UserCustomCategory>[];
  final styleOverrides = <String, CustomCategoryStyle>{};

  for (final row in rows.cast<Map<String, dynamic>>()) {
    final name = _normalizeCategoryName(row['name'] as String? ?? '');
    if (name.isEmpty || name == 'other') continue;

    final type =
        _normalizeCategoryName(row['transaction_type'] as String? ?? '');
    final transactionType = switch (type) {
      'income' || 'expense' => type,
      _ => 'expense',
    };

    final colorArgbRaw = row['color_argb'];
    final iconKeyRaw = row['icon_key'];
    final int? colorArgb = colorArgbRaw is num ? colorArgbRaw.toInt() : null;
    final String? iconKey = iconKeyRaw is String && iconKeyRaw.trim().isNotEmpty
        ? iconKeyRaw.trim()
        : null;

    if (colorArgb != null || iconKey != null) {
      styleOverrides[name] = CustomCategoryStyle(
        colorArgb: colorArgb,
        iconKey: iconKey,
      );
    }

    customCategories.add(
      UserCustomCategory(
        name: name,
        transactionType: transactionType,
        colorArgb: colorArgb,
        iconKey: iconKey,
      ),
    );

    switch (transactionType) {
      case 'income':
        incomeSet.add(name);
        break;
      case 'expense':
      default:
        expenseSet.add(name);
        break;
    }
  }

  final hiddenExpense = <String>{};
  final hiddenIncome = <String>{};

  for (final row in hiddenRows.cast<Map<String, dynamic>>()) {
    final name = _normalizeCategoryName(row['category_name'] as String? ?? '');
    if (name.isEmpty || _isUnhidableCategory(name)) continue;

    final type =
        _normalizeCategoryName(row['transaction_type'] as String? ?? '');
    final transactionType = switch (type) {
      'income' || 'expense' => type,
      _ => 'expense',
    };

    switch (transactionType) {
      case 'expense':
        hiddenExpense.add(name);
        break;
      case 'income':
        hiddenIncome.add(name);
        break;
      default:
        // Safety fallback: treat unknown as expense-only
        hiddenExpense.add(name);
        break;
    }
  }

  expenseSet.removeWhere((c) => hiddenExpense.contains(c));
  incomeSet.removeWhere((c) => hiddenIncome.contains(c));

  // Always keep safe fallbacks.
  expenseSet.add('other');
  expenseSet.add('uncategorized');

  final visibleExpense = expenseSet.toList()..sort((a, b) => a.compareTo(b));
  final visibleIncome = incomeSet.toList()..sort((a, b) => a.compareTo(b));

  final customNames = customCategories.map((c) => c.name).toList();
  setUserCustomCategoryNames(customNames);
  unawaited(
    preferences?.setStringList(customNamesKey, customNames) ?? Future.value(),
  );
  if (!_sameNames(cachedCustomNames, customNames)) {
    // Totals and groups already computed with the previous names regroup.
    Future.microtask(() {
      if (ref.read(authProvider).uid != user.uid) return;
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
    });
  }
  setCustomCategoryStyleOverrides(styleOverrides);

  return UserCategoryConfig(
    visibleExpenseCategories: visibleExpense,
    visibleIncomeCategories: visibleIncome,
    hiddenExpenseCategories: hiddenExpense,
    hiddenIncomeCategories: hiddenIncome,
    customCategories: customCategories,
  );
});

final userCategoryListsProvider =
    FutureProvider<UserCategoryLists>((ref) async {
  final config = await ref.watch(userCategoryConfigProvider.future);
  return UserCategoryLists(
    expenseCategories: config.visibleExpenseCategories,
    incomeCategories: config.visibleIncomeCategories,
  );
});

final userCategoryRemapsProvider =
    FutureProvider<List<UserCategoryRemapPreference>>((ref) async {
  final user = ref.watch(authProvider);
  if (user.uid.isEmpty) return const <UserCategoryRemapPreference>[];

  try {
    final remoteRemaps = await _fetchUserCategoryRemapsFromSupabase(user.uid);
    final database = await ref.read(localDatabaseProvider.future);
    await database.replaceCategoryRemapsFromRemote(
      userId: user.uid,
      remaps: remoteRemaps.map(
        (remap) => _toLocalCategoryRemapPreference(user.uid, remap),
      ),
    );
    final localRemaps = await database.getCategoryRemapPreferences(
      userId: user.uid,
    );
    return localRemaps.map(_fromLocalCategoryRemapPreference).toList(
          growable: false,
        );
  } catch (_) {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      final localRemaps = await database.getCategoryRemapPreferences(
        userId: user.uid,
      );
      return localRemaps.map(_fromLocalCategoryRemapPreference).toList(
            growable: false,
          );
    } catch (_) {
      return _fetchUserCategoryRemapsFromSupabase(user.uid);
    }
  }
});

Future<List<UserCategoryRemapPreference>> _fetchUserCategoryRemapsFromSupabase(
  String userId,
) async {
  final rows = await _selectUserCategoryRemapRows(userId);
  return rows
      .map(_userCategoryRemapFromRow)
      .whereType<UserCategoryRemapPreference>()
      .toList(growable: false);
}

const _categoryRemapColumns =
    'transaction_type,from_category_name,to_category_name,use_count,last_used_at';

/// Reads the user's rules including `held`. A server that predates the
/// `held` column rejects it as an undefined column; every rule is then
/// active, exactly as that server treats it.
Future<List<Map<String, dynamic>>> _selectUserCategoryRemapRows(
  String userId,
) async {
  Future<List<Map<String, dynamic>>> select(String columns) async {
    final rows = await supabase
        .from('user_category_remaps')
        .select(columns)
        .eq('user_id', userId)
        .order('use_count', ascending: false)
        .order('last_used_at', ascending: false);
    return rows.cast<Map<String, dynamic>>();
  }

  try {
    return await select('$_categoryRemapColumns,held');
  } on PostgrestException catch (error) {
    if (error.code != '42703') rethrow;
    return select(_categoryRemapColumns);
  }
}

UserCategoryRemapPreference? _userCategoryRemapFromRow(
  Map<String, dynamic> row,
) {
  final transactionType = _normalizeCategoryName(
    row['transaction_type']?.toString() ?? '',
  );
  final fromCategory = _normalizeCategoryName(
    row['from_category_name']?.toString() ?? '',
  );
  final toCategory = _normalizeCategoryName(
    row['to_category_name']?.toString() ?? '',
  );
  if (!canSaveCategoryRemap(
    fromCategory: fromCategory,
    toCategory: toCategory,
    transactionType: transactionType,
  )) {
    return null;
  }

  final useCountRaw = row['use_count'];
  return UserCategoryRemapPreference(
    transactionType: transactionType,
    fromCategory: fromCategory,
    toCategory: toCategory,
    useCount: useCountRaw is num ? useCountRaw.toInt() : 1,
    lastUsedAt: DateTime.tryParse(row['last_used_at']?.toString() ?? ''),
    held: row['held'] == true,
  );
}

LocalCategoryRemapPreference _toLocalCategoryRemapPreference(
  String userId,
  UserCategoryRemapPreference remap,
) {
  return LocalCategoryRemapPreference(
    userId: userId,
    transactionType: remap.transactionType,
    fromCategory: remap.fromCategory,
    toCategory: remap.toCategory,
    useCount: remap.useCount,
    lastUsedAt:
        remap.lastUsedAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    held: remap.held,
  );
}

UserCategoryRemapPreference _fromLocalCategoryRemapPreference(
  LocalCategoryRemapPreference remap,
) {
  return UserCategoryRemapPreference(
    transactionType: remap.transactionType,
    fromCategory: remap.fromCategory,
    toCategory: remap.toCategory,
    useCount: remap.useCount,
    lastUsedAt: remap.lastUsedAt,
    held: remap.held,
  );
}

bool _isValidCategoryName(String name) {
  if (name.isEmpty) return false;
  if (name.length > 96) return false;
  if (name.contains('`')) return false;
  final hasControlChars = RegExp(r'[\x00-\x1F\x7F]').hasMatch(name);
  if (hasControlChars) return false;
  return true;
}

Future<String?> createUserCustomCategory({
  required WidgetRef ref,
  required String name,
  required bool isIncome,
  int? colorArgb,
  String? iconKey,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final user = container.read(authProvider);
  final trimmed = _normalizeCategoryName(name);
  if (user.uid.isEmpty || !_isValidCategoryName(trimmed)) return null;

  final transactionType = isIncome ? 'income' : 'expense';

  try {
    final response =
        await container.read(supabaseClientProvider).functions.invoke(
      'manage-user-categories',
      body: <String, dynamic>{
        'action': 'upsert',
        'name': trimmed,
        'transactionType': transactionType,
        'colorArgb': colorArgb ?? computeFallbackCategoryColorArgb(trimmed),
        'iconKey': (iconKey != null && iconKey.trim().isNotEmpty)
            ? iconKey.trim()
            : 'tag',
      },
    );
    final data = response.data;
    if (data is Map && data['success'] != true) return null;
  } catch (error) {
    return null;
  }

  _refreshCategoryDependentState(container: container, userId: user.uid);
  return trimmed;
}

Future<bool> setUserCategoryHidden({
  required WidgetRef ref,
  required String categoryName,
  required String transactionType,
  required bool hidden,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final user = container.read(authProvider);
  if (user.uid.isEmpty) return false;

  final name = _normalizeCategoryName(categoryName);
  final type = _normalizeCategoryName(transactionType);
  if (name.isEmpty || _isUnhidableCategory(name)) return false;
  if (type != 'expense' && type != 'income') return false;
  if (!_isValidCategoryName(name)) return false;

  try {
    final response =
        await container.read(supabaseClientProvider).functions.invoke(
      'manage-user-categories',
      body: <String, dynamic>{
        'action': 'hide',
        'name': name,
        'transactionType': type,
        'hidden': hidden,
      },
    );
    final data = response.data;
    if (data is Map && data['success'] != true) return false;
  } catch (error) {
    return false;
  }

  _refreshCategoryDependentState(container: container, userId: user.uid);
  return true;
}

Future<bool> deleteUserCustomCategory({
  required WidgetRef ref,
  required String name,
  required String transactionType,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final user = container.read(authProvider);
  if (user.uid.isEmpty) return false;

  final normalized = _normalizeCategoryName(name);
  final type = _normalizeCategoryName(transactionType);
  if (!_isValidCategoryName(normalized)) return false;

  try {
    final response =
        await container.read(supabaseClientProvider).functions.invoke(
      'manage-user-categories',
      body: <String, dynamic>{
        'action': 'delete',
        'name': normalized,
        'transactionType': type,
        'fallbackCategory': 'other',
      },
    );
    final data = response.data;
    if (data is Map && data['success'] != true) return false;
  } catch (error) {
    return false;
  }

  _refreshCategoryDependentState(container: container, userId: user.uid);
  _refreshCategoryLearning(container: container, userId: user.uid);
  return true;
}

/// The server removes or renames rules, remembered descriptions and learned
/// preferences together with their category, so both lists are read again.
void _refreshCategoryLearning({
  required ProviderContainer container,
  required String userId,
}) {
  if (container.read(authProvider).uid != userId) return;
  container.invalidate(userCategoryRemapsProvider);
  unawaited(refreshCategoryPreferences(
    container,
    householdId: container.read(currentCategorySpaceProvider),
  ));
}

Future<bool> upsertUserCustomCategory({
  required WidgetRef ref,
  required String name,
  required String transactionType,
  int? colorArgb,
  String? iconKey,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final user = container.read(authProvider);
  if (user.uid.isEmpty) return false;

  final normalized = _normalizeCategoryName(name);
  final type = _normalizeCategoryName(transactionType);
  if (!_isValidCategoryName(normalized)) return false;
  if (type != 'expense' && type != 'income') return false;
  if (normalized == 'other') return false;

  try {
    final response =
        await container.read(supabaseClientProvider).functions.invoke(
      'manage-user-categories',
      body: <String, dynamic>{
        'action': 'upsert',
        'name': normalized,
        'transactionType': type,
        'colorArgb': colorArgb ?? computeFallbackCategoryColorArgb(normalized),
        'iconKey': (iconKey != null && iconKey.trim().isNotEmpty)
            ? iconKey.trim()
            : 'tag',
      },
    );
    final data = response.data;
    if (data is Map && data['success'] != true) return false;
  } catch (error) {
    return false;
  }

  _refreshCategoryDependentState(container: container, userId: user.uid);
  return true;
}

Future<bool> setUserCustomCategoryStyle({
  required WidgetRef ref,
  required String name,
  required String transactionType,
  required int colorArgb,
  required String iconKey,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final user = container.read(authProvider);
  if (user.uid.isEmpty) return false;

  final normalized = _normalizeCategoryName(name);
  final type = _normalizeCategoryName(transactionType);
  if (!_isValidCategoryName(normalized)) return false;
  if (type != 'expense' && type != 'income') return false;
  if (normalized == 'other') return false;
  if (iconKey.trim().isEmpty) return false;

  try {
    final response =
        await container.read(supabaseClientProvider).functions.invoke(
      'manage-user-categories',
      body: <String, dynamic>{
        'action': 'style',
        'name': normalized,
        'transactionType': type,
        'colorArgb': colorArgb,
        'iconKey': iconKey.trim(),
      },
    );
    final data = response.data;
    if (data is Map && data['success'] != true) return false;
  } catch (error) {
    return false;
  }

  if (container.read(authProvider).uid != user.uid) return true;
  final currentOverrides = getCustomCategoryStyleOverrides();
  final nextOverrides = <String, CustomCategoryStyle>{
    ...currentOverrides,
    normalized: CustomCategoryStyle(
      colorArgb: colorArgb,
      iconKey: iconKey.trim(),
    ),
  };
  setCustomCategoryStyleOverrides(nextOverrides);

  _refreshCategoryDependentState(
    container: container,
    userId: user.uid,
    refreshTransactions: false,
  );
  return true;
}

Future<bool> renameUserCustomCategory({
  required WidgetRef ref,
  required String oldName,
  required String oldTransactionType,
  required String newName,
  required String newTransactionType,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final user = container.read(authProvider);
  if (user.uid.isEmpty) return false;

  final oldNormalized = _normalizeCategoryName(oldName);
  final newNormalized = _normalizeCategoryName(newName);
  final oldType = _normalizeCategoryName(oldTransactionType);
  final newType = _normalizeCategoryName(newTransactionType);

  if (!_isValidCategoryName(oldNormalized) ||
      !_isValidCategoryName(newNormalized)) {
    return false;
  }
  if (oldType != 'expense' && oldType != 'income') {
    return false;
  }
  if (newType != 'expense' && newType != 'income') {
    return false;
  }

  try {
    final response =
        await container.read(supabaseClientProvider).functions.invoke(
      'manage-user-categories',
      body: <String, dynamic>{
        'action': 'rename',
        'oldName': oldNormalized,
        'oldTransactionType': oldType,
        'newName': newNormalized,
        'newTransactionType': newType,
      },
    );
    final data = response.data;
    if (data is Map && data['success'] != true) {
      return false;
    }
  } catch (error) {
    return false;
  }

  _refreshCategoryDependentState(container: container, userId: user.uid);
  _refreshCategoryLearning(container: container, userId: user.uid);
  return true;
}

/// Saves a rule locally and queues `save_rule`. The server validates it; a
/// rejection restores the previous rule and raises the app-level error.
Future<bool> saveUserCategoryRemapPreference({
  required WidgetRef ref,
  required String fromCategory,
  required String toCategory,
  required String transactionType,
}) {
  final fromNormalized = _normalizeCategoryName(fromCategory);
  final toNormalized = _normalizeCategoryName(toCategory);
  final typeNormalized = _normalizeCategoryName(transactionType);
  if (!canSaveCategoryRemap(
    fromCategory: fromNormalized,
    toCategory: toNormalized,
    transactionType: typeNormalized,
  )) {
    return Future.value(false);
  }
  return _queueCategoryRuleWrite(
    ref: ref,
    fromCategory: fromNormalized,
    transactionType: typeNormalized,
    write: (database, userId, clientMutationId) async {
      await database.saveCategoryRemapPreference(
        userId: userId,
        fromCategory: fromNormalized,
        toCategory: toNormalized,
        transactionType: typeNormalized,
        clientMutationId: clientMutationId,
      );
      return true;
    },
  );
}

/// Removes a rule locally and queues `delete_rule`.
Future<bool> deleteUserCategoryRemapPreference({
  required WidgetRef ref,
  required String fromCategory,
  required String transactionType,
}) {
  final fromNormalized = _normalizeCategoryName(fromCategory);
  final typeNormalized = _normalizeCategoryName(transactionType);
  if (!_isValidCategoryName(fromNormalized) ||
      (typeNormalized != 'expense' && typeNormalized != 'income')) {
    return Future.value(false);
  }
  return _queueCategoryRuleWrite(
    ref: ref,
    fromCategory: fromNormalized,
    transactionType: typeNormalized,
    write: (database, userId, clientMutationId) async {
      await database.deleteCategoryRemapPreference(
        userId: userId,
        fromCategory: fromNormalized,
        transactionType: typeNormalized,
        clientMutationId: clientMutationId,
      );
      return true;
    },
  );
}

Future<bool> _queueCategoryRuleWrite({
  required WidgetRef ref,
  required String fromCategory,
  required String transactionType,
  required Future<bool> Function(
    MonekoDatabase database,
    String userId,
    String clientMutationId,
  ) write,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final userId = container.read(authProvider).uid;
  if (userId.isEmpty) return false;
  try {
    final database = await container.read(localDatabaseProvider.future);
    final written = await write(
      database,
      userId,
      _categoryRemapClientMutationId(
        userId: userId,
        transactionType: transactionType,
        fromCategory: fromCategory,
      ),
    );
    if (!written) return false;
  } catch (_) {
    return false;
  }
  if (container.read(authProvider).uid != userId) return true;
  container.invalidate(userCategoryRemapsProvider);
  scheduleMobileOutboxDrain(container);
  return true;
}

String _categoryRemapClientMutationId({
  required String userId,
  required String transactionType,
  required String fromCategory,
}) {
  final entity = [userId, transactionType, fromCategory]
      .join('_')
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
  return 'mobile:category_remap_$entity';
}

bool canSaveCategoryRemap({
  required String fromCategory,
  required String toCategory,
  required String transactionType,
}) {
  if (transactionType != 'expense' && transactionType != 'income') return false;
  if (!_isValidCategoryName(fromCategory) ||
      !_isValidCategoryName(toCategory)) {
    return false;
  }
  if (fromCategory == toCategory) return false;
  if (_isUnhidableCategory(fromCategory)) return false;
  if (toCategory == 'other') return false;
  return true;
}

Future<void> syncUserCategoryRemapsFromSupabase(
  WidgetRef ref, {
  required String userId,
}) async {
  final normalizedUserId = userId.trim();
  if (normalizedUserId.isEmpty) return;

  final rows = await _selectUserCategoryRemapRows(normalizedUserId);
  final remaps = <LocalCategoryRemapPreference>[];
  for (final row in rows) {
    final transactionType = _normalizeCategoryName(
      row['transaction_type']?.toString() ?? '',
    );
    final fromCategory = _normalizeCategoryName(
      row['from_category_name']?.toString() ?? '',
    );
    final toCategory = _normalizeCategoryName(
      row['to_category_name']?.toString() ?? '',
    );
    if (!canSaveCategoryRemap(
      fromCategory: fromCategory,
      toCategory: toCategory,
      transactionType: transactionType,
    )) {
      continue;
    }

    final useCountRaw = row['use_count'];
    final lastUsedAt = DateTime.tryParse(
          row['last_used_at']?.toString() ?? '',
        ) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    remaps.add(
      LocalCategoryRemapPreference(
        userId: normalizedUserId,
        transactionType: transactionType,
        fromCategory: fromCategory,
        toCategory: toCategory,
        useCount: useCountRaw is num ? useCountRaw.toInt() : 1,
        lastUsedAt: lastUsedAt,
        held: row['held'] == true,
      ),
    );
  }

  final database = await ref.read(localDatabaseProvider.future);
  await database.replaceCategoryRemapsFromRemote(
    userId: normalizedUserId,
    remaps: remaps,
  );
}
