import 'dart:async';

import 'package:collection/collection.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';

import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_snapshot_math.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/features/wallets/presentation/state/wallet_transfer_draft.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/bank_accounts_provider.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart'
    show drainMobileOutbox;
import 'package:moneko/core/sync/sync_coordinator.dart' show isClientRejection;
import 'package:uuid/uuid.dart';

final walletScopeHouseholdIdProvider = Provider<String?>((ref) {
  final scope = ref.watch(householdScopeProvider);
  return scope.activeAccountType == ActiveWalletType.personal
      ? null
      : scope.activeAccountHouseholdId;
});

Map<String, dynamic> _listWalletsFunctionBody({
  required String? householdId,
  required String selectedCurrency,
  List<String>? selectedCurrencies,
  required DateTime currentMonthStart,
  bool includeArchived = false,
}) {
  final normalizedCurrencies = selectedCurrencies == null
      ? null
      : (selectedCurrencies
          .map((currency) => currency.trim().toUpperCase())
          .where((currency) => currency.isNotEmpty)
          .toSet()
          .toList()
        ..sort());
  return {
    if (includeArchived) 'includeArchived': true,
    if (householdId != null && householdId.trim().isNotEmpty)
      'householdId': householdId,
    'currency': selectedCurrency.trim().toUpperCase(),
    if (normalizedCurrencies != null && normalizedCurrencies.isNotEmpty)
      'currencies': normalizedCurrencies,
    'monthStart': _formatListWalletsDate(currentMonthStart),
  };
}

String _formatListWalletsDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

final walletsByHouseholdIdProvider =
    FutureProvider.family<List<WalletEntity>, String?>(
        (ref, householdId) async {
  final authHeaders = ref.watch(walletAuthHeadersProvider);
  final scopeQuery = ref.watch(walletsScopeQueryProvider);
  final userId = ref.watch(authProvider.select((user) => user.uid));
  if (authHeaders == null) {
    // Avoid caching a transient unauthorized fetch during the post-login
    // handoff before auth state is ready in Riverpod.

    return const <WalletEntity>[];
  }

  try {
    final response = await runAuthenticatedWalletRead(
      auth: supabase.auth,
      userId: userId,
      invoke: (headers) => supabase.functions.invoke(
        'list-wallets',
        headers: headers,
        body: _listWalletsFunctionBody(
          householdId: householdId,
          selectedCurrency: scopeQuery.selectedCurrency,
          selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
          currentMonthStart: scopeQuery.currentMonthStart,
        ),
      ),
    );

    final payload = response.data as Map<String, dynamic>?;
    if (payload == null || payload['success'] != true) {
      final message = payload?['error']?.toString() ?? 'Failed to load wallets';
      throw Exception(message);
    }

    final data = payload['data'] as List<dynamic>? ?? const [];
    final wallets = data
        .whereType<Map<String, dynamic>>()
        .map(WalletEntity.fromJson)
        .toList(growable: false);

    return wallets;
  } catch (error) {
    rethrow;
  }
});

final shortcutDestinationWalletsByHouseholdIdProvider =
    FutureProvider.family<List<WalletEntity>, String?>(
        (ref, householdId) async {
  final authHeaders = ref.watch(walletAuthHeadersProvider);
  final userId = ref.watch(authProvider.select((user) => user.uid));
  if (authHeaders == null) return const <WalletEntity>[];

  final response = await runAuthenticatedWalletRead(
    auth: supabase.auth,
    userId: userId,
    invoke: (headers) => supabase.functions.invoke(
      'list-wallets',
      headers: headers,
      body: {
        if (householdId != null && householdId.trim().isNotEmpty)
          'householdId': householdId,
      },
    ),
  );
  final payload = response.data as Map<String, dynamic>?;
  if (payload == null || payload['success'] != true) {
    final message = payload?['error']?.toString() ?? 'Failed to load wallets';
    throw Exception(message);
  }

  final wallets = (payload['data'] as List<dynamic>? ?? const [])
      .whereType<Map<String, dynamic>>()
      .map(WalletEntity.fromJson)
      .where((wallet) => !wallet.isArchived)
      .toList(growable: false);
  _clearSyncedHiddenAccounts(ref, wallets);
  // Without a currency: the list a transfer uses when the app is offline.
  unawaited(
    persistWalletsList(
      ref,
      userId: userId,
      householdId: householdId,
      wallets: wallets,
    ),
  );
  return wallets;
});

/// Every active wallet of a Space, in any currency: the list last read, else
/// the one saved on this device. Null when there is neither.
final _knownWalletsProvider =
    Provider.family<List<WalletEntity>?, String?>((ref, householdId) {
  final loaded = ref
      .watch(shortcutDestinationWalletsByHouseholdIdProvider(householdId))
      .valueOrNull;
  // Signed-out reads are empty too.
  if (loaded != null && loaded.isNotEmpty) return loaded;
  final userId = ref.watch(authProvider.select((user) => user.uid));
  if (userId.isEmpty) return loaded;
  return readPersistedWalletsList(
        ref,
        userId: userId,
        householdId: householdId,
      ) ??
      loaded;
});

class WalletsCurrencyQuery {
  const WalletsCurrencyQuery({
    required this.householdId,
    required this.currency,
  });

  final String? householdId;
  final String currency;

  String get normalizedCurrency => currency.trim().toUpperCase();

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is WalletsCurrencyQuery &&
            other.householdId == householdId &&
            other.normalizedCurrency == normalizedCurrency;
  }

  @override
  int get hashCode => Object.hash(householdId, normalizedCurrency);
}

final walletsByCurrencyProvider =
    FutureProvider.family<List<WalletEntity>, WalletsCurrencyQuery>(
  (ref, query) {
    if (query.normalizedCurrency.isEmpty) {
      return const <WalletEntity>[];
    }
    final catalogProvider =
        shortcutDestinationWalletsByHouseholdIdProvider(query.householdId);
    final catalog = ref.read(catalogProvider);
    final hasTerminalCatalogError =
        catalog.hasError && !ErrorHandler.isRetryable(catalog.error);
    if (!catalog.isLoading && hasTerminalCatalogError) {
      ref.watch(catalogProvider);
      final error = catalog.error!;
      final stackTrace = catalog.stackTrace ?? StackTrace.current;
      Error.throwWithStackTrace(error, stackTrace);
    }
    final optimisticOverrides =
        ref.watch(optimisticScopedAccountsOverridesProvider);
    final scopedCurrencyOverrides = Map<String, WalletEntity>.fromEntries(
      optimisticOverrides.entries.where(
        (entry) => entry.value.householdId == query.householdId,
      ),
    );

    List<WalletEntity> project(List<WalletEntity> wallets) => _activeWallets(
          _mergeOptimisticAccounts(wallets, scopedCurrencyOverrides),
        )
            .where((wallet) =>
                wallet.householdId == query.householdId &&
                wallet.currency.trim().toUpperCase() ==
                    query.normalizedCurrency)
            .toList(growable: false);

    // The shell already preloads this all-currency catalog. Return warm options
    // synchronously, without a second balance/ledger read for each editor.
    if (catalog.hasValue && !catalog.isReloading && !hasTerminalCatalogError) {
      return project(ref.watch(catalogProvider).requireValue);
    }
    return ref.watch(catalogProvider.future).then(project);
  },
);

final walletsByCurrencyStateProvider =
    Provider.family<AsyncValue<List<WalletEntity>>, WalletsCurrencyQuery>(
  (ref, query) {
    final options = ref.watch(walletsByCurrencyProvider(query));
    // FutureProvider retains previous data even after a dependency change or
    // rejection. Never expose those options after auth reload or terminal denial.
    if (options.isReloading ||
        (options.hasError && !ErrorHandler.isRetryable(options.error))) {
      return options.unwrapPrevious();
    }
    return options;
  },
);

final optimisticScopedAccountsOverridesProvider =
    StateProvider<Map<String, WalletEntity>>((ref) => const {});

List<WalletEntity> _mergeOptimisticAccounts(
  List<WalletEntity> baseWallets,
  Map<String, WalletEntity> optimisticOverrides,
) {
  if (optimisticOverrides.isEmpty) {
    return baseWallets;
  }

  if (baseWallets.isEmpty) {
    return _sortWalletsByListOrder(optimisticOverrides.values);
  }

  final merged = baseWallets
      .map((wallet) => optimisticOverrides[wallet.id] ?? wallet)
      .toList(growable: true);

  final existingIds = merged.map((wallet) => wallet.id).toSet();
  final newOptimisticWallets = optimisticOverrides.values
      .where((wallet) => !existingIds.contains(wallet.id))
      .toList(growable: false);
  for (final optimistic in _sortWalletsByListOrder(newOptimisticWallets)) {
    final insertIndex = merged.indexWhere(
      (wallet) => _compareWalletListOrder(optimistic, wallet) < 0,
    );
    if (insertIndex == -1) {
      merged.add(optimistic);
    } else {
      merged.insert(insertIndex, optimistic);
    }
  }

  return merged;
}

List<WalletEntity> _sortWalletsByListOrder(Iterable<WalletEntity> wallets) {
  final sorted = wallets.toList(growable: false);
  sorted.sort(_compareWalletListOrder);
  return sorted;
}

/// Active wallets the free plan's limit counts, like the server
/// (`free-wallet-limit.ts`): every active wallet of the scope in any currency,
/// with this device's unconfirmed creates, restores and archives applied.
int countWalletsForFreeLimit({
  required List<WalletEntity> scopeWallets,
  required Map<String, WalletEntity> optimisticOverrides,
  required String? householdId,
}) {
  final scopedOverrides = {
    for (final entry in optimisticOverrides.entries)
      if (entry.value.householdId == householdId) entry.key: entry.value,
  };
  return _activeWallets(
    _mergeOptimisticAccounts(scopeWallets, scopedOverrides),
  ).length;
}

/// [countWalletsForFreeLimit] from a fresh read of the scope's wallets in
/// every currency. When they cannot be read in time, the wallets last read,
/// else [fallback] (the wallets on screen): the server enforces the limit.
Future<int> readWalletsForFreeLimitCount(
  WidgetRef ref, {
  required String? householdId,
  required List<WalletEntity> fallback,
}) async {
  final provider = shortcutDestinationWalletsByHouseholdIdProvider(householdId);
  final lastRead = ref.read(provider).valueOrNull;
  final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
  List<WalletEntity> scopeWallets;
  try {
    scopeWallets = await ref
        .refresh(provider.future)
        .timeout(const Duration(seconds: 4));
  } catch (_) {
    scopeWallets = lastRead ?? fallback;
  }
  return countWalletsForFreeLimit(
    scopeWallets: scopeWallets,
    optimisticOverrides: overrides,
    householdId: householdId,
  );
}

List<WalletEntity> _activeWallets(Iterable<WalletEntity> wallets) {
  return wallets.where((wallet) => !wallet.isArchived).toList(growable: false);
}

List<WalletEntity> _archivedWallets(Iterable<WalletEntity> wallets) {
  return wallets.where((wallet) => wallet.isArchived).toList(growable: false);
}

int _compareWalletListOrder(WalletEntity left, WalletEntity right) {
  if (left.isDefault != right.isDefault) {
    return left.isDefault ? -1 : 1;
  }
  if (left.isSystem != right.isSystem) {
    return left.isSystem ? -1 : 1;
  }
  final nameComparison = left.name.compareTo(right.name);
  if (nameComparison != 0) {
    return nameComparison;
  }
  return left.id.compareTo(right.id);
}

void _clearSyncedOptimisticAccounts(
  Ref ref,
  List<WalletEntity> serverWallets,
) {
  final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
  if (overrides.isEmpty || serverWallets.isEmpty) {
    return;
  }

  final serverById = <String, WalletEntity>{
    for (final wallet in serverWallets) wallet.id: wallet,
  };
  final nextOverrides = <String, WalletEntity>{};
  for (final entry in overrides.entries) {
    final serverWallet = serverById[entry.key];
    if (serverWallet == null ||
        !_walletOverrideMatchesServer(entry.value, serverWallet)) {
      nextOverrides[entry.key] = entry.value;
    }
  }

  if (nextOverrides.length == overrides.length) {
    return;
  }
  ref.read(optimisticScopedAccountsOverridesProvider.notifier).state =
      nextOverrides;
}

/// [_clearSyncedOptimisticAccounts] for the wallets the currency filter hides:
/// the filtered list never confirms their pending balance.
void _clearSyncedHiddenAccounts(Ref ref, List<WalletEntity> serverWallets) {
  if (ref.read(optimisticScopedAccountsOverridesProvider).isEmpty) return;
  final selectedCurrencies =
      ref.read(walletsScopeQueryProvider).normalizedSelectedCurrencies;
  _clearSyncedOptimisticAccounts(
    ref,
    serverWallets
        .where((wallet) =>
            !_walletMatchesSelectedCurrencies(wallet, selectedCurrencies))
        .toList(growable: false),
  );
}

bool _walletOverrideMatchesServer(
  WalletEntity optimistic,
  WalletEntity server,
) {
  return optimistic.name == server.name &&
      optimistic.icon == server.icon &&
      optimistic.color == server.color &&
      optimistic.logoUrl == server.logoUrl &&
      optimistic.currency == server.currency &&
      optimistic.openingBalanceCents == server.openingBalanceCents &&
      optimistic.goalAmountCents == server.goalAmountCents &&
      optimistic.isDefault == server.isDefault &&
      optimistic.excludeFromAnalytics == server.excludeFromAnalytics &&
      optimistic.isArchived == server.isArchived &&
      optimistic.currentBalanceCents == server.currentBalanceCents &&
      optimistic.hasProviderBalance == server.hasProviderBalance &&
      optimistic.linkedBankAccountId == server.linkedBankAccountId;
}

bool _walletMatchesSelectedCurrencies(
  WalletEntity wallet,
  List<String>? selectedCurrencies,
) {
  if (selectedCurrencies == null || selectedCurrencies.isEmpty) {
    return true;
  }
  return selectedCurrencies.contains(wallet.currency.trim().toUpperCase());
}

final archivedScopedAccountsProvider =
    FutureProvider<List<WalletEntity>>((ref) async {
  final authHeaders = ref.watch(walletAuthHeadersProvider);
  if (authHeaders == null) {
    return const <WalletEntity>[];
  }

  final householdId = ref.watch(walletScopeHouseholdIdProvider);
  final scopeQuery = ref.watch(walletsScopeQueryProvider);
  final optimisticOverrides =
      ref.watch(optimisticScopedAccountsOverridesProvider);
  final response = await supabase.functions.invoke(
    'list-wallets',
    headers: authHeaders,
    body: _listWalletsFunctionBody(
      householdId: householdId,
      selectedCurrency: scopeQuery.selectedCurrency,
      selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
      currentMonthStart: scopeQuery.currentMonthStart,
      includeArchived: true,
    ),
  );

  final payload = response.data as Map<String, dynamic>?;
  if (payload == null || payload['success'] != true) {
    final message =
        payload?['error']?.toString() ?? 'Failed to load accwalletsounts';
    throw Exception(message);
  }

  final data = payload['data'] as List<dynamic>? ?? const [];
  final serverArchivedWallets = data
      .whereType<Map<String, dynamic>>()
      .map(WalletEntity.fromJson)
      .where((wallet) => wallet.isArchived)
      .toList(growable: false);
  final scopedOverrides = Map<String, WalletEntity>.fromEntries(
    optimisticOverrides.entries.where(
      (entry) =>
          entry.value.householdId == householdId &&
          _walletMatchesSelectedCurrencies(
            entry.value,
            scopeQuery.normalizedSelectedCurrencies,
          ),
    ),
  );
  return _archivedWallets(
    _mergeOptimisticAccounts(serverArchivedWallets, scopedOverrides),
  );
});

final scopedWalletsProvider =
    AsyncNotifierProvider<ScopedWalletsNotifier, List<WalletEntity>>(
        ScopedWalletsNotifier.new);

class ScopedWalletsNotifier extends AsyncNotifier<List<WalletEntity>> {
  @override
  Future<List<WalletEntity>> build() async {
    final user = ref.watch(authProvider);
    final householdId = ref.watch(walletScopeHouseholdIdProvider);
    final scopeQuery = ref.watch(walletsScopeQueryProvider);
    final authHeaders = ref.watch(walletAuthHeadersProvider);
    ref.watch(dashboardRefreshSignalProvider);
    ref.watch(transactionsFeedRefreshSignalProvider);
    // Consuming the bypass must not invalidate this ref mid-refresh.
    ref.listen<int>(walletsPersistedCacheBypassCountProvider, (_, next) {
      if (next > 0) ref.invalidateSelf();
    });
    final bypassPersistedCache =
        ref.read(walletsPersistedCacheBypassCountProvider) > 0;
    final cacheKey = walletsListCacheKey(
      userId: user.uid,
      householdId: householdId,
      selectedCurrency: scopeQuery.selectedCurrency,
      selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
      currentMonthStart: scopeQuery.currentMonthStart,
    );

    if (user.uid.isEmpty) {
      return const <WalletEntity>[];
    }

    if (authHeaders == null) {
      final cachedSessionWallets =
          ref.read(walletsListSessionCacheProvider)[cacheKey];
      if (cachedSessionWallets != null) {
        return _activeWallets(cachedSessionWallets);
      }

      if (!bypassPersistedCache) {
        final persistedWallets = readPersistedWalletsList(
          ref,
          userId: user.uid,
          householdId: householdId,
          selectedCurrency: scopeQuery.selectedCurrency,
          selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
          currentMonthStart: scopeQuery.currentMonthStart,
        );
        if (persistedWallets != null) {
          final activePersistedWallets = _activeWallets(persistedWallets);
          ref.read(walletsListSessionCacheProvider.notifier).state = {
            ...ref.read(walletsListSessionCacheProvider),
            cacheKey: activePersistedWallets,
          };
          return activePersistedWallets;
        }
      }

      return const <WalletEntity>[];
    }

    final sessionCache = ref.read(walletsListSessionCacheProvider);
    final cachedSessionWallets = sessionCache[cacheKey];
    if (cachedSessionWallets != null) {
      return _activeWallets(cachedSessionWallets);
    }

    if (!bypassPersistedCache) {
      final persistedWallets = readPersistedWalletsList(
        ref,
        userId: user.uid,
        householdId: householdId,
        selectedCurrency: scopeQuery.selectedCurrency,
        selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
        currentMonthStart: scopeQuery.currentMonthStart,
      );
      if (persistedWallets != null) {
        final activePersistedWallets = _activeWallets(persistedWallets);
        Future<void>(() {
          ref.read(walletsListSessionCacheProvider.notifier).state = {
            ...ref.read(walletsListSessionCacheProvider),
            cacheKey: activePersistedWallets,
          };
        });
        Future<void>(() async {
          try {
            await refreshFromNetwork();
          } catch (_) {}
        });
        return activePersistedWallets;
      }
    }

    return refreshFromNetwork();
  }

  Future<List<WalletEntity>> refreshFromNetwork() async {
    final user = ref.read(authProvider);
    final householdId = ref.read(walletScopeHouseholdIdProvider);
    final scopeQuery = ref.read(walletsScopeQueryProvider);
    final refreshGeneration = ref.read(walletsRefreshSignalProvider);
    if (user.uid.isEmpty) {
      return const <WalletEntity>[];
    }

    final authHeaders = ref.read(walletAuthHeadersProvider);
    if (authHeaders == null) {
      return _activeWallets(state.valueOrNull ??
          readPersistedWalletsList(
            ref,
            userId: user.uid,
            householdId: householdId,
            selectedCurrency: scopeQuery.selectedCurrency,
            selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
            currentMonthStart: scopeQuery.currentMonthStart,
          ) ??
          const <WalletEntity>[]);
    }

    final requestKey = walletsListCacheKey(
      userId: user.uid,
      householdId: householdId,
      selectedCurrency: scopeQuery.selectedCurrency,
      selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
      currentMonthStart: scopeQuery.currentMonthStart,
    );
    final wallets =
        await ref.read(walletsByHouseholdIdProvider(householdId).future);
    _clearSyncedOptimisticAccounts(ref, wallets);
    final activeWallets = _activeWallets(wallets);
    final currentKey = walletsListCacheKey(
      userId: ref.read(authProvider).uid,
      householdId: ref.read(walletScopeHouseholdIdProvider),
      selectedCurrency: ref.read(walletsScopeQueryProvider).selectedCurrency,
      selectedCurrencies:
          ref.read(walletsScopeQueryProvider).normalizedSelectedCurrencies,
      currentMonthStart: ref.read(walletsScopeQueryProvider).currentMonthStart,
    );
    if (requestKey != currentKey ||
        refreshGeneration != ref.read(walletsRefreshSignalProvider)) {
      return state.valueOrNull ?? const <WalletEntity>[];
    }

    ref.read(walletsListSessionCacheProvider.notifier).state = {
      ...ref.read(walletsListSessionCacheProvider),
      requestKey: activeWallets,
    };
    ref.read(walletsPersistedCacheBypassCountProvider.notifier).state = 0;
    unawaited(
      persistWalletsList(
        ref,
        userId: user.uid,
        householdId: householdId,
        selectedCurrency: scopeQuery.selectedCurrency,
        selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
        currentMonthStart: scopeQuery.currentMonthStart,
        wallets: activeWallets,
      ),
    );
    state = AsyncData(activeWallets);
    return activeWallets;
  }
}

final effectiveScopeWalletsProvider = Provider<List<WalletEntity>>((ref) {
  final baseAccounts = ref.watch(scopedWalletsProvider).valueOrNull ?? const [];
  final scopeHouseholdId = ref.watch(walletScopeHouseholdIdProvider);
  final scopeQuery = ref.watch(walletsScopeQueryProvider);
  final selectedCurrencies = scopeQuery.normalizedSelectedCurrencies;
  final optimisticOverrides =
      ref.watch(optimisticScopedAccountsOverridesProvider);
  final scopedOverrides = Map<String, WalletEntity>.fromEntries(
    optimisticOverrides.entries.where(
      (entry) =>
          entry.value.householdId == scopeHouseholdId &&
          _walletMatchesSelectedCurrencies(
            entry.value,
            selectedCurrencies,
          ),
    ),
  );
  final filteredBaseAccounts = baseAccounts
      .where((wallet) => _walletMatchesSelectedCurrencies(
            wallet,
            selectedCurrencies,
          ))
      .toList(growable: false);
  return _activeWallets(
    _mergeOptimisticAccounts(filteredBaseAccounts, scopedOverrides),
  );
});

final defaultScopedAccountProvider = Provider<WalletEntity?>((ref) {
  final wallets = ref.watch(effectiveScopeWalletsProvider);
  final baseCurrency =
      ref.watch(selectedHomeCurrencyCodeProvider).trim().toUpperCase();

  if (baseCurrency.isNotEmpty) {
    for (final wallet in wallets) {
      if (!wallet.isDefault) continue;
      if (wallet.currency.trim().toUpperCase() == baseCurrency) {
        return wallet;
      }
    }
  }

  for (final wallet in wallets) {
    if (wallet.isDefault) return wallet;
  }
  return null;
});

final walletByIdProvider = Provider.family<WalletEntity?, String>((ref, id) {
  final wallets = ref.watch(effectiveScopeWalletsProvider);
  for (final wallet in wallets) {
    if (wallet.id == id) return wallet;
  }
  return null;
});

final serverWalletByIdProvider =
    Provider.family<WalletEntity?, String>((ref, id) {
  final accounts = ref.watch(scopedWalletsProvider).valueOrNull ?? const [];
  for (final account in accounts) {
    if (account.id == id) return account;
  }
  return null;
});

/// Every active wallet of a Space a transfer may use, whatever currencies the
/// wallet list is filtered to, with pending local balances. A transfer may
/// join wallets of two currencies. Read it with [readTransferWallets].
final transferWalletCatalogProvider =
    Provider.family<List<WalletEntity>, String?>((ref, householdId) {
  // The list on screen is filtered by the server.
  final listed = ref.watch(walletScopeHouseholdIdProvider) == householdId
      ? ref.watch(scopedWalletsProvider).valueOrNull ?? const <WalletEntity>[]
      : const <WalletEntity>[];
  final listedIds = listed.map((wallet) => wallet.id).toSet();
  final overrides = Map<String, WalletEntity>.fromEntries(
    ref.watch(optimisticScopedAccountsOverridesProvider).entries.where(
          (entry) => entry.value.householdId == householdId,
        ),
  );
  return _activeWallets(
    _mergeOptimisticAccounts(
      [
        ...listed,
        for (final wallet in ref.watch(_knownWalletsProvider(householdId)) ??
            const <WalletEntity>[])
          if (!listedIds.contains(wallet.id)) wallet,
      ],
      overrides,
    ),
  );
});

/// The wallets of [transferWalletCatalogProvider], once this device knows the
/// Space's wallets in every currency. When they cannot be read in time, the
/// wallets on screen are all there is.
Future<List<WalletEntity>> readTransferWallets(
  ProviderContainer container, {
  required String? householdId,
}) async {
  if (container.read(_knownWalletsProvider(householdId)) == null) {
    final provider =
        shortcutDestinationWalletsByHouseholdIdProvider(householdId);
    try {
      await (container.read(provider).hasError
              ? container.refresh(provider.future)
              : container.read(provider.future))
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }
  return container.read(transferWalletCatalogProvider(householdId));
}

class OptimisticWalletTransferOperation {
  const OptimisticWalletTransferOperation({
    required this.entries,
    required this.completion,
  });

  final List<ExpenseEntry> entries;
  final Future<Object?> completion;
}

/// What became of a transfer edit when [WalletActions.updateTransfer]
/// returned.
enum WalletTransferUpdateResult {
  /// The server applied the edit.
  saved,

  /// Stored on this device and queued; the outbox sends it.
  queued,

  /// The transfer had changed elsewhere, so the server kept it as stored.
  keptNewer,
}

/// Delete refused on this device: the wallet or one of its transactions has a
/// local change that has not synced yet. Nothing was sent to the server.
class WalletDeletePendingChangesException implements Exception {
  const WalletDeletePendingChangesException();

  @override
  String toString() =>
      'This wallet still has local changes waiting to sync. Try again after sync completes.';
}

class WalletActions {
  const WalletActions(this.ref);

  final Ref ref;

  Map<String, String> _requireAuthHeaders() {
    final authHeaders = ref.read(walletAuthHeadersProvider);
    if (authHeaders == null) {
      throw Exception('Authentication session could not be established');
    }
    return authHeaders;
  }

  void setOptimisticWallet(WalletEntity account) {
    final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
    ref.read(optimisticScopedAccountsOverridesProvider.notifier).state = {
      ...overrides,
      account.id: account,
    };
    unawaited(_persistOptimisticWallet(account));
  }

  void replaceOptimisticWallet({
    required String optimisticId,
    required WalletEntity account,
  }) {
    final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
    final nextOverrides = <String, WalletEntity>{...overrides}
      ..remove(optimisticId)
      ..[account.id] = account;
    ref.read(optimisticScopedAccountsOverridesProvider.notifier).state =
        nextOverrides;
    unawaited(
      _persistOptimisticWallet(
        account,
        replacedWalletId: optimisticId,
      ),
    );
  }

  void clearOptimisticWallet(String accountId) {
    final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
    if (!overrides.containsKey(accountId)) {
      return;
    }
    final nextOverrides = <String, WalletEntity>{...overrides}
      ..remove(accountId);
    ref.read(optimisticScopedAccountsOverridesProvider.notifier).state =
        nextOverrides;
  }

  void reconcileOptimisticAccountWithServer(WalletEntity serverAccount) {
    final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
    final optimistic = overrides[serverAccount.id];
    if (optimistic == null) {
      return;
    }

    if (!_walletOverrideMatchesServer(optimistic, serverAccount)) {
      return;
    }

    clearOptimisticWallet(serverAccount.id);
  }

  void refreshAccountData() {
    _invalidateAll();
  }

  /// True once the server stored the wallet; false while it stays queued
  /// on this device to be sent later.
  Future<bool> createAccount({
    required String name,
    required String icon,
    required String color,
    String? logoUrl,
    int openingBalanceCents = 0,
    int? goalAmountCents,
    required String currency,
    bool isDefault = false,
    bool excludeFromAnalytics = false,
  }) async {
    final householdId = ref.read(walletScopeHouseholdIdProvider);
    final user = ref.read(authProvider);
    final authHeaders = _requireAuthHeaders();
    final optimisticId =
        '$localWalletIdPrefix${DateTime.now().microsecondsSinceEpoch}';
    final optimisticWallet = WalletEntity(
      id: optimisticId,
      userId: user.uid,
      householdId: householdId,
      name: name,
      icon: icon,
      color: color,
      logoUrl: logoUrl,
      currency: currency.trim().toUpperCase(),
      openingBalanceCents: openingBalanceCents,
      goalAmountCents: goalAmountCents,
      isDefault: isDefault,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: openingBalanceCents,
      excludeFromAnalytics: excludeFromAnalytics,
    );
    setOptimisticWallet(optimisticWallet);
    final requestBody = {
      'name': name,
      'icon': icon,
      'color': color,
      'logoUrl': logoUrl,
      'currency': currency.trim().toUpperCase(),
      'openingBalanceCents': openingBalanceCents,
      'goalAmountCents': goalAmountCents,
      'isDefault': isDefault,
      'excludeFromAnalytics': excludeFromAnalytics,
      if (householdId != null) 'householdId': householdId,
    };
    final queued = await _enqueueWalletMutation(
      entityId: optimisticId,
      functionName: 'save-wallet',
      requestBody: requestBody,
    );

    try {
      // The outbox replays this create with the same id, so the server
      // stores the wallet once even if this answer is lost.
      final response = await supabase.functions.invoke(
        'save-wallet',
        headers: authHeaders,
        body: {...requestBody, 'clientMutationId': queued.clientMutationId},
      );
      _throwIfFailed(response.data, 'Failed to create wallet');
      final payload = response.data;
      final saved = payload is Map<String, dynamic>
          ? payload['data'] ?? payload['wallet'] ?? payload['account']
          : null;
      final savedId = saved is Map<String, dynamic> ? saved['id'] : null;
      // Writes queued meanwhile with the local ID now name the stored wallet.
      final movedWrites = await queued.database.retargetLocalWallet(
        localWalletId: optimisticId,
        serverWalletId: savedId is String ? savedId : '',
        syncedClientMutationId: queued.clientMutationId,
      );
      if (movedWrites) {
        ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
        ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
        // The writes that waited for this wallet can be sent now.
        unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
      }
      clearOptimisticWallet(optimisticId);

      if (saved is Map<String, dynamic>) {
        final savedWallet = WalletEntity.fromJson(saved);
        final hasCurrentBalance = saved['current_balance_cents'] is num;
        final reconciledWallet = hasCurrentBalance
            ? savedWallet
            : savedWallet.copyWith(
                currentBalanceCents: savedWallet.openingBalanceCents,
              );
        final matchesOptimisticWallet =
            _walletOverrideMatchesServer(optimisticWallet, reconciledWallet);
        replaceOptimisticWallet(
          optimisticId: optimisticId,
          account: reconciledWallet,
        );
        // The Shortcuts catalog reads a separate unfiltered wallet provider.
        // Refresh it when the canonical ID replaces the optimistic wallet.
        ref.invalidate(
            shortcutDestinationWalletsByHouseholdIdProvider(householdId));
        if (!matchesOptimisticWallet) {
          _invalidateAll();
        }
      } else {
        _invalidateAll();
      }
      return true;
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        return false;
      }
      await _cancelWalletMutation(queued.clientMutationId, error);
      clearOptimisticWallet(optimisticId);
      rethrow;
    }
  }

  Future<void> updateAccount({
    required String walletId,
    String? name,
    String? icon,
    String? color,
    String? logoUrl,
    int? openingBalanceCents,
    int? goalAmountCents,
    String? currency,
    bool includeGoalAmount = false,
    bool includeLogoUrl = false,
    bool? isDefault,
    bool? excludeFromAnalytics,
    bool invalidate = true,
  }) async {
    final authHeaders = _requireAuthHeaders();
    final existingWallet =
        ref.read(effectiveScopeWalletsProvider).where((wallet) {
      return wallet.id == walletId;
    }).firstOrNull;
    final requestedCurrency = currency?.trim().toUpperCase();
    if (existingWallet != null &&
        requestedCurrency != null &&
        requestedCurrency != existingWallet.currency.trim().toUpperCase()) {
      throw ArgumentError('Wallet currency cannot be changed after creation');
    }
    if (existingWallet != null) {
      final nextOpeningBalanceCents =
          openingBalanceCents ?? existingWallet.openingBalanceCents;
      final nextCurrentBalanceCents = openingBalanceCents == null
          ? existingWallet.currentBalanceCents
          : retargetWalletBalanceForOpeningChange(
              previousOpeningBalanceCents: existingWallet.openingBalanceCents,
              nextOpeningBalanceCents: openingBalanceCents,
              currentBalanceCents: existingWallet.currentBalanceCents,
            );
      setOptimisticWallet(existingWallet.copyWith(
        name: name ?? existingWallet.name,
        icon: icon ?? existingWallet.icon,
        color: color ?? existingWallet.color,
        logoUrl: includeLogoUrl ? logoUrl : null,
        clearLogoUrl: includeLogoUrl && logoUrl == null,
        openingBalanceCents: nextOpeningBalanceCents,
        goalAmountCents: includeGoalAmount
            ? goalAmountCents
            : (goalAmountCents ?? existingWallet.goalAmountCents),
        isDefault: isDefault ?? existingWallet.isDefault,
        currentBalanceCents: nextCurrentBalanceCents,
        excludeFromAnalytics:
            excludeFromAnalytics ?? existingWallet.excludeFromAnalytics,
      ));
    }

    final requestBody = {
      'accountId': walletId,
      if (name != null) 'name': name,
      if (icon != null) 'icon': icon,
      if (color != null) 'color': color,
      if (includeLogoUrl) 'logoUrl': logoUrl,
      if (requestedCurrency != null) 'currency': requestedCurrency,
      if (openingBalanceCents != null)
        'openingBalanceCents': openingBalanceCents,
      if (includeGoalAmount || goalAmountCents != null)
        'goalAmountCents': goalAmountCents,
      if (isDefault != null) 'isDefault': isDefault,
      if (excludeFromAnalytics != null)
        'excludeFromAnalytics': excludeFromAnalytics,
    };
    if (excludeFromAnalytics != null) {
      final userId = ref.read(authProvider).uid;
      if (userId.isNotEmpty) {
        await clearWalletAnalyticsPageStateCachesForUser(
          ref,
          userId: userId,
        );
        clearWalletsPageStateMemoryCaches(ref);
      }
    }
    String? clientMutationId;
    try {
      final queued = await _enqueueWalletMutation(
        entityId: walletId,
        wallet: existingWallet,
        functionName: 'update-wallet',
        requestBody: requestBody,
      );
      clientMutationId = queued.clientMutationId;
      // A new default also changes the previous one: only the outbox checks
      // the edits an older build queued before that.
      final changesCheckedWallets = isDefault == true &&
          (await queued.database.readUnconfirmedOpeningBalanceEdits())
              .isNotEmpty;
      if (changesCheckedWallets) {
        unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
      }
      if (changesCheckedWallets || await _sendsAfterEarlierChange(queued)) {
        if (invalidate) _invalidateAll();
        return;
      }
      final response = await supabase.functions.invoke(
        'update-wallet',
        headers: authHeaders,
        body: requestBody,
      );
      _throwIfFailed(response.data, 'Failed to update wallet');
      await queued.database.markMutationSynced(queued.clientMutationId);

      if (invalidate) {
        _invalidateAll();
      }
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        if (invalidate) _invalidateAll();
        return;
      }
      await _cancelWalletMutation(clientMutationId, error);
      clearOptimisticWallet(walletId);
      rethrow;
    }
  }

  Future<void> archiveAccount(String accountId) async {
    final authHeaders = _requireAuthHeaders();
    final existingWallet = ref.read(walletByIdProvider(accountId));
    if (existingWallet != null) {
      setOptimisticWallet(
        existingWallet.copyWith(isArchived: true, isDefault: false),
      );
    }
    String? clientMutationId;
    try {
      final requestBody = {'accountId': accountId};
      final queued = await _enqueueWalletMutation(
        entityId: accountId,
        wallet: existingWallet,
        functionName: 'archive-wallet',
        requestBody: requestBody,
      );
      clientMutationId = queued.clientMutationId;
      if (await _sendsAfterEarlierChange(queued)) {
        _invalidateAll();
        return;
      }
      final response = await supabase.functions.invoke(
        'archive-wallet',
        headers: authHeaders,
        body: requestBody,
      );
      _throwIfFailed(response.data, 'Failed to archive wallet');
      await queued.database.markMutationSynced(queued.clientMutationId);
      _invalidateAll();
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        _invalidateAll();
        return;
      }
      await _cancelWalletMutation(clientMutationId, error);
      clearOptimisticWallet(accountId);
      rethrow;
    }
  }

  Future<void> restoreAccount(String accountId) async {
    final authHeaders = _requireAuthHeaders();
    final existingWallet = ref
        .read(archivedScopedAccountsProvider)
        .valueOrNull
        ?.firstWhereOrNull((wallet) => wallet.id == accountId);
    if (existingWallet != null) {
      setOptimisticWallet(
        existingWallet.copyWith(isArchived: false, isDefault: false),
      );
    }
    String? clientMutationId;
    try {
      final requestBody = {'accountId': accountId};
      final queued = await _enqueueWalletMutation(
        entityId: accountId,
        wallet: existingWallet,
        functionName: 'restore-wallet',
        requestBody: requestBody,
      );
      clientMutationId = queued.clientMutationId;
      if (await _sendsAfterEarlierChange(queued)) {
        _invalidateAll();
        return;
      }
      final response = await supabase.functions.invoke(
        'restore-wallet',
        headers: authHeaders,
        body: requestBody,
      );
      _throwIfFailed(response.data, 'Failed to restore wallet');
      await queued.database.markMutationSynced(queued.clientMutationId);
      _invalidateAll();
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        _invalidateAll();
        return;
      }
      await _cancelWalletMutation(clientMutationId, error);
      clearOptimisticWallet(accountId);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> deleteAccount(String accountId) async {
    final authHeaders = _requireAuthHeaders();
    final existingWallet = ref.read(walletByIdProvider(accountId));
    final localDatabase = await ref.read(localDatabaseProvider.future);
    final hasPendingLocalChanges =
        await localDatabase.hasPendingWalletDeleteBlockers(
      walletId: accountId,
      bankAccountId: existingWallet?.linkedBankAccountId,
    );
    if (hasPendingLocalChanges) {
      throw const WalletDeletePendingChangesException();
    }
    final requestBody = {
      'accountId': accountId,
      'confirmDestructiveDelete': true,
    };

    final response = await supabase.functions.invoke(
      'delete-wallet',
      headers: authHeaders,
      body: requestBody,
    );
    _throwIfFailed(response.data, 'Failed to delete wallet');

    final payload = response.data is Map<String, dynamic>
        ? response.data as Map<String, dynamic>
        : const <String, dynamic>{};
    final data = payload['data'] is Map<String, dynamic>
        ? payload['data'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final transactionIds = (data['transactionIds'] as List?)
            ?.map((id) => id.toString())
            .where((id) => id.trim().isNotEmpty)
            .toList(growable: false) ??
        const <String>[];
    final bank = data['bank'] is Map<String, dynamic>
        ? data['bank'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final linkedBankAccountId = bank['linkedBankAccountId']?.toString().trim();

    try {
      await localDatabase.deleteTransactionsByIds(transactionIds);
      await localDatabase.deleteTransactionsForWallet(
        walletId: accountId,
        bankAccountId:
            linkedBankAccountId != null && linkedBankAccountId.isNotEmpty
                ? linkedBankAccountId
                : existingWallet?.linkedBankAccountId,
      );
    } catch (error) {}

    clearOptimisticWallet(accountId);
    _invalidateAll();
    return data;
  }

  Future<OptimisticWalletTransferOperation> createTransfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountCents,
    required String currency,
    required DateTime date,
    int? toAmountCents,
    String? toCurrency,
    String? exchangeRate,
    int feeAmountCents = 0,
    List<WalletEntity>? transferWallets,
    String? time,
    String? note,
  }) async {
    final authHeaders = _requireAuthHeaders();
    final wallets =
        transferWallets ?? _walletsForTransfer([fromAccountId, toAccountId]);
    final amounts = _transferAmounts(
      wallets: wallets,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      amountCents: amountCents,
      currency: currency,
      toAmountCents: toAmountCents,
      toCurrency: toCurrency,
      exchangeRate: exchangeRate,
      feeAmountCents: feeAmountCents,
    );
    final fromWallet =
        wallets.firstWhereOrNull((wallet) => wallet.id == fromAccountId);
    final toWallet =
        wallets.firstWhereOrNull((wallet) => wallet.id == toAccountId);
    final transferMutationEntityId =
        'optimistic-transfer-${DateTime.now().microsecondsSinceEpoch}';
    final clientMutationId = _walletMutationId(transferMutationEntityId);
    final requestBody = {
      'fromAccountId': fromAccountId,
      'toAccountId': toAccountId,
      'amountCents': amountCents,
      'currency': amounts.currency,
      ...amounts.requestFields,
      'date': formatDateOnlyYmd(date),
      'time': time,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      // Made once for this transfer and replayed with every retry, so a
      // retry after a lost reply gets the stored transfer back instead of
      // moving the money a second time.
      'clientRecordId': 'mobile-pending-${const Uuid().v4()}',
    };
    final user = ref.read(authProvider);
    final createdAt = DateTime.now().toUtc();
    final optimisticEntries = buildWalletTransferFeedEntries(
      transferJson: {
        'id': transferMutationEntityId,
        'from_account_id': fromAccountId,
        'to_account_id': toAccountId,
        'amount_cents': amountCents,
        'currency': amounts.currency,
        ...amounts.rowFields,
        'date': formatDateOnlyYmd(date),
        'time': time,
        'note': note,
        'created_by_user_id': user.uid,
        'household_id': fromWallet?.householdId ?? toWallet?.householdId,
        'created_at': createdAt.toIso8601String(),
      },
      fallbackUserId: user.uid,
      fromWallet: fromWallet,
      toWallet: toWallet,
    );

    try {
      final localDatabase = await ref.read(localDatabaseProvider.future);
      await localDatabase.writeOptimisticWalletTransfer(
        entries: optimisticEntries,
        clientMutationId: clientMutationId,
        entityId: transferMutationEntityId,
        payload: {
          'functionName': 'create-wallet-transfer',
          // Whose transfer it is, for the notice if the server rejects it.
          'userId': user.uid,
          'requestBody': requestBody,
          'affectedWalletIds': [fromAccountId, toAccountId],
        },
      );
      _applyTransferBalanceDeltas(
        _transferEntryBalanceDeltas(optimisticEntries),
        wallets: wallets,
      );
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;

      return OptimisticWalletTransferOperation(
        entries: optimisticEntries,
        completion: Future<Object?>(() async {
          try {
            return await _completeOptimisticTransfer(
              localDatabase: localDatabase,
              authHeaders: authHeaders,
              requestBody: requestBody,
              transferMutationEntityId: transferMutationEntityId,
              optimisticEntries: optimisticEntries,
              fromWallet: fromWallet,
              toWallet: toWallet,
            );
          } catch (error) {
            return error;
          }
        }),
      );
    } catch (error) {
      clearOptimisticWallet(fromAccountId);
      clearOptimisticWallet(toAccountId);
      rethrow;
    }
  }

  Future<List<ExpenseEntry>?> _completeOptimisticTransfer({
    required MonekoDatabase localDatabase,
    required Map<String, String> authHeaders,
    required Map<String, dynamic> requestBody,
    required String transferMutationEntityId,
    required List<ExpenseEntry> optimisticEntries,
    required WalletEntity? fromWallet,
    required WalletEntity? toWallet,
  }) async {
    final clientMutationId = _walletMutationId(transferMutationEntityId);
    try {
      // A transfer naming a wallet created on this device is sent by the
      // outbox, after that wallet's create and under its stored ID.
      if (await _sendsAfterEarlierChange((
        database: localDatabase,
        clientMutationId: clientMutationId,
      ))) {
        _invalidateAll();
        return null;
      }
      final response = await supabase.functions.invoke(
        'create-wallet-transfer',
        headers: authHeaders,
        body: requestBody,
      );
      _throwIfFailed(response.data, 'Failed to create transfer');
      final responsePayload = response.data;
      final savedTransfer =
          responsePayload is Map ? responsePayload['data'] : null;
      if (savedTransfer is! Map) {
        throw StateError('Transfer succeeded without a saved transfer');
      }
      final savedEntries = buildWalletTransferFeedEntries(
        transferJson: Map<String, dynamic>.from(savedTransfer),
        fallbackUserId: ref.read(authProvider).uid,
        fromWallet: fromWallet,
        toWallet: toWallet,
      );
      await localDatabase.replaceOptimisticWalletTransfer(
        optimisticIds: optimisticEntries.map((entry) => entry.id),
        savedEntries: savedEntries,
        clientMutationId: clientMutationId,
      );
      _invalidateAll();
      return savedEntries;
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        _invalidateAll();
        return null;
      }
      await localDatabase.rollbackOptimisticWalletTransfer(
        optimisticIds: optimisticEntries.map((entry) => entry.id),
        clientMutationId: clientMutationId,
        error: error,
      );
      await localDatabase.cancelPendingWalletTransferDependencies(
        transferId: transferMutationEntityId,
        error: error,
      );
      clearOptimisticWallet(requestBody['fromAccountId'] as String);
      clearOptimisticWallet(requestBody['toAccountId'] as String);
      await _clearWalletCachesForCurrentUser();
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      rethrow;
    }
  }

  Future<WalletTransferUpdateResult> updateTransfer({
    required WalletTransfer existingTransfer,
    required String fromAccountId,
    required String toAccountId,
    required int amountCents,
    required String currency,
    required DateTime date,
    required String? time,
    int? toAmountCents,
    String? toCurrency,
    String? exchangeRate,
    int feeAmountCents = 0,
    List<WalletEntity>? transferWallets,
    String? note,
  }) async {
    final authHeaders = _requireAuthHeaders();
    final localDatabase = await ref.read(localDatabaseProvider.future);
    existingTransfer = await _underStoredId(localDatabase, existingTransfer);
    final wallets =
        transferWallets ?? _walletsForTransfer([fromAccountId, toAccountId]);
    final amounts = _transferAmounts(
      wallets: wallets,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      amountCents: amountCents,
      currency: currency,
      toAmountCents: toAmountCents,
      toCurrency: toCurrency,
      exchangeRate: exchangeRate,
      feeAmountCents: feeAmountCents,
    );
    final mutationEntityId =
        'update-transfer:${existingTransfer.id}:${DateTime.now().microsecondsSinceEpoch}';
    // The rows on this device, fee included, are what a rejection restores.
    final storedEntries = await localDatabase.getWalletTransferEntries(
      existingTransfer.id,
    );
    final originalEntries = storedEntries.length >= 2
        ? storedEntries
        : _transferFeedEntries(transfer: existingTransfer, wallets: wallets);
    final storedFeeId =
        originalEntries
            .where((entry) => entry.transferFeeTransferId != null)
            .firstOrNull
            ?.id ??
        existingTransfer.feeExpenseId;
    final updatedTransfer = WalletTransfer(
      id: existingTransfer.id,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      amountCents: amountCents,
      currency: amounts.currency,
      toAmountCents: amounts.toAmountCents,
      toCurrency: amounts.toCurrency,
      exchangeRate: amounts.exchangeRate,
      feeAmountCents: feeAmountCents,
      feeExpenseId: storedFeeId,
      transferContractVersion: 2,
      date: date,
      time: time,
      note: note,
      createdAt: existingTransfer.createdAt,
      updatedAt: existingTransfer.updatedAt,
    );
    final updatedEntries = _transferFeedEntries(
      transfer: updatedTransfer,
      wallets: wallets,
      storedFee: originalEntries
          .where((entry) => entry.transferFeeTransferId != null)
          .firstOrNull,
    );
    _applyTransferBalanceDeltas([
      ..._transferEntryBalanceDeltas(originalEntries, reverse: true),
      ..._transferEntryBalanceDeltas(updatedEntries),
    ], wallets: wallets);
    try {
      final requestBody = {
        'transferId': existingTransfer.id,
        'fromAccountId': fromAccountId,
        'toAccountId': toAccountId,
        'amountCents': amountCents,
        'currency': amounts.currency,
        ...amounts.requestFields,
        'date': formatDateOnlyYmd(date),
        'time': updatedTransfer.time,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        // The stored transfer this edit was made from: a late or repeated
        // edit then leaves a transfer someone changed since as it is.
        if (!_isOptimisticTransferId(existingTransfer.id))
          'baseline': _transferEditBaseline(existingTransfer, originalEntries),
      };
      await localDatabase.writeOptimisticWalletTransferUpdate(
        originalEntries: originalEntries,
        updatedEntries: updatedEntries,
        clientMutationId: _walletMutationId(mutationEntityId),
        transferId: existingTransfer.id,
        payload: {
          'functionName': 'update-wallet-transfer',
          // Whose change it is: the transfer can be another member's.
          'userId': ref.read(authProvider).uid,
          'requestBody': requestBody,
          'affectedWalletIds': {
            existingTransfer.fromAccountId,
            existingTransfer.toAccountId,
            fromAccountId,
            toAccountId,
          }.toList(growable: false),
        },
      );
      _invalidateAll();
      // Left to the outbox for a transfer whose create is still queued, or
      // when an earlier edit of it is: the stored edit then compares with
      // what that edit was made from, and is sent after it.
      if (_isOptimisticTransferId(existingTransfer.id) ||
          await _sendsAfterEarlierChange((
            database: localDatabase,
            clientMutationId: _walletMutationId(mutationEntityId),
          ))) {
        return WalletTransferUpdateResult.queued;
      }
      final response = await supabase.functions.invoke(
        'update-wallet-transfer',
        headers: authHeaders,
        body: requestBody,
      );
      _throwIfFailed(response.data, 'Failed to update transfer');
      final savedTransfer = response.data is Map ? response.data['data'] : null;
      if (savedTransfer is! Map) {
        throw StateError('Transfer update succeeded without a saved transfer');
      }
      // When the transfer changed elsewhere first, the server keeps it and
      // returns it as stored: its wallets may differ from this edit's.
      final keptNewer = response.data['applied'] == false;
      final stored = Map<String, dynamic>.from(savedTransfer);
      final storedFromId =
          stored['from_account_id']?.toString() ?? fromAccountId;
      final storedToId = stored['to_account_id']?.toString() ?? toAccountId;
      await localDatabase.markOptimisticWalletTransferMutationSynced(
        clientMutationId: _walletMutationId(mutationEntityId),
        isDelete: false,
        savedEntries: buildWalletTransferFeedEntries(
          transferJson: {
            ...stored,
            // A stored fee keeps the details it was saved with.
            if (stored['fee_expense'] == null &&
                updatedEntries.any((e) => e.transferFeeTransferId != null))
              'fee_expense': updatedEntries
                  .firstWhere((e) => e.transferFeeTransferId != null)
                  .toJson(),
          },
          fallbackUserId: ref.read(authProvider).uid,
          fromWallet:
              wallets.where((wallet) => wallet.id == storedFromId).firstOrNull,
          toWallet:
              wallets.where((wallet) => wallet.id == storedToId).firstOrNull,
        ),
        confirmedTransfer: stored,
        applied: !keptNewer,
      );
      if (keptNewer) {
        // The optimistic balances assumed this edit; the server's win.
        for (final walletId in {
          existingTransfer.fromAccountId,
          existingTransfer.toAccountId,
          fromAccountId,
          toAccountId,
        }) {
          clearOptimisticWallet(walletId);
        }
      }
      _invalidateAll();
      if (keptNewer) {
        ref.read(appMutationErrorProvider.notifier).state =
            AppMutationErrorEvent(
              id: '${_walletMutationId(mutationEntityId)}:kept-newer',
              feature: transactionEditKeptNewerFeature,
              ownerId: ref.read(authProvider).uid,
            );
        return WalletTransferUpdateResult.keptNewer;
      }
      return WalletTransferUpdateResult.saved;
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        _invalidateAll();
        return WalletTransferUpdateResult.queued;
      }
      await localDatabase.rollbackOptimisticWalletTransferMutation(
        originalEntries: originalEntries,
        clientMutationId: _walletMutationId(mutationEntityId),
        isDelete: false,
        error: error,
      );
      clearOptimisticWallet(existingTransfer.fromAccountId);
      clearOptimisticWallet(existingTransfer.toAccountId);
      clearOptimisticWallet(fromAccountId);
      clearOptimisticWallet(toAccountId);
      rethrow;
    }
  }

  Future<void> deleteTransfer(WalletTransfer transfer) async {
    final authHeaders = _requireAuthHeaders();
    final localDatabase = await ref.read(localDatabaseProvider.future);
    transfer = await _underStoredId(localDatabase, transfer);
    final mutationEntityId =
        'delete-transfer:${transfer.id}:${DateTime.now().microsecondsSinceEpoch}';
    final wallets = _walletsForTransfer([
      transfer.fromAccountId,
      transfer.toAccountId,
    ]);
    // Both legs and the fee leave together.
    final storedEntries = await localDatabase.getWalletTransferEntries(
      transfer.id,
    );
    final entries = storedEntries.length >= 2
        ? storedEntries
        : _transferFeedEntries(transfer: transfer, wallets: wallets);
    _applyTransferBalanceDeltas(
      _transferEntryBalanceDeltas(entries, reverse: true),
      wallets: wallets,
    );
    try {
      final requestBody = {'transferId': transfer.id};
      await localDatabase.writeOptimisticWalletTransferDelete(
        entries: entries,
        clientMutationId: _walletMutationId(mutationEntityId),
        transferId: transfer.id,
        payload: {
          'functionName': 'delete-wallet-transfer',
          // Whose change it is: the transfer can be another member's.
          'userId': ref.read(authProvider).uid,
          'requestBody': requestBody,
          'affectedWalletIds': [transfer.fromAccountId, transfer.toAccountId],
        },
      );
      _invalidateAll();
      if (_isOptimisticTransferId(transfer.id) ||
          await _sendsAfterEarlierChange((
            database: localDatabase,
            clientMutationId: _walletMutationId(mutationEntityId),
          ))) {
        return;
      }
      final response = await supabase.functions.invoke(
        'delete-wallet-transfer',
        headers: authHeaders,
        body: requestBody,
      );
      _throwIfFailed(response.data, 'Failed to delete transfer');
      await localDatabase.markOptimisticWalletTransferMutationSynced(
        clientMutationId: _walletMutationId(mutationEntityId),
        isDelete: true,
      );
      _invalidateAll();
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        _invalidateAll();
        return;
      }
      await localDatabase.rollbackOptimisticWalletTransferMutation(
        originalEntries: entries,
        clientMutationId: _walletMutationId(mutationEntityId),
        isDelete: true,
        error: error,
      );
      clearOptimisticWallet(transfer.fromAccountId);
      clearOptimisticWallet(transfer.toAccountId);
      // The lists were told the rows had left; they are back.
      _invalidateAll();
      rethrow;
    }
  }

  void _applyTransferBalanceDeltas(
    Iterable<MapEntry<String, int>> deltas, {
    List<WalletEntity>? wallets,
  }) {
    final deltasByWalletId = <String, int>{};
    for (final delta in deltas) {
      deltasByWalletId[delta.key] =
          (deltasByWalletId[delta.key] ?? 0) + delta.value;
    }
    wallets ??= _walletsForTransfer(deltasByWalletId.keys);
    for (final entry in deltasByWalletId.entries) {
      if (entry.value == 0) {
        continue;
      }
      final wallet =
          wallets.firstWhereOrNull((wallet) => wallet.id == entry.key);
      if (wallet == null) {
        continue;
      }
      setOptimisticWallet(wallet.copyWith(
        currentBalanceCents: wallet.currentBalanceCents + entry.value,
      ));
    }
  }

  /// The wallets on screen, or when the currency filter hides one of
  /// [walletIds], every wallet of this Space.
  List<WalletEntity> _walletsForTransfer(Iterable<String> walletIds) {
    final visible = ref.read(effectiveScopeWalletsProvider);
    if (visible.map((wallet) => wallet.id).toSet().containsAll(walletIds)) {
      return visible;
    }
    return ref.read(
      transferWalletCatalogProvider(ref.read(walletScopeHouseholdIdProvider)),
    );
  }

  /// Each row's effect on its wallet: the source leg and the fee debit the
  /// source wallet, the received leg credits the destination, each in its
  /// own currency.
  Iterable<MapEntry<String, int>> _transferEntryBalanceDeltas(
    List<ExpenseEntry> entries, {
    bool reverse = false,
  }) => [
    for (final entry in entries)
      if (entry.walletId != null)
        MapEntry(
          entry.walletId!,
          (entry.type == 'income' ? 1 : -1) *
              entry.amountCents.abs() *
              (reverse ? -1 : 1),
        ),
  ];

  /// The stored values an edit was made from, compared by the server.
  Map<String, dynamic> _transferEditBaseline(
    WalletTransfer transfer,
    List<ExpenseEntry> storedEntries,
  ) {
    final incoming = storedEntries
        .where((entry) => entry.id.endsWith(':in'))
        .firstOrNull;
    final fee = storedEntries
        .where((entry) => entry.transferFeeTransferId != null)
        .firstOrNull;
    return {
      'from_account_id': transfer.fromAccountId,
      'to_account_id': transfer.toAccountId,
      'amount_cents': transfer.amountCents,
      'currency': transfer.currency,
      'to_amount_cents': incoming?.amountCents ?? transfer.receivedAmountCents,
      'to_currency': incoming?.currency ?? transfer.receivedCurrency,
      // Only a known rate is compared: one read from the server, or 1
      // between equal currencies. A rate derived on this device is not.
      if (transfer.exchangeRate != null)
        'exchange_rate': transfer.exchangeRate,
      'fee_amount_cents': fee?.amountCents ?? transfer.feeAmountCents,
      'date': formatDateOnlyYmd(transfer.date),
      'time': transfer.time,
      'note': transfer.note,
    };
  }

  /// The transfer contract version 2 fields for a transfer between
  /// [fromAccountId] and [toAccountId]: both currencies must be the wallets'
  /// own; a same-currency transfer receives its amount at rate 1.
  ({
    String currency,
    int toAmountCents,
    String toCurrency,
    String exchangeRate,
    Map<String, dynamic> requestFields,
    Map<String, dynamic> rowFields,
  })
  _transferAmounts({
    required List<WalletEntity> wallets,
    required String fromAccountId,
    required String toAccountId,
    required int amountCents,
    required String currency,
    required int? toAmountCents,
    required String? toCurrency,
    required String? exchangeRate,
    required int feeAmountCents,
  }) {
    final from = wallets.firstWhereOrNull((wallet) => wallet.id == fromAccountId);
    final to = wallets.firstWhereOrNull((wallet) => wallet.id == toAccountId);
    final source = currency.trim().toUpperCase();
    final target = (toCurrency ?? to?.currency ?? source).trim().toUpperCase();
    if (from == null ||
        to == null ||
        from.currency.trim().toUpperCase() != source ||
        to.currency.trim().toUpperCase() != target) {
      throw ArgumentError('Transfer currencies must match the wallet currencies');
    }
    final received = source == target ? amountCents : toAmountCents;
    if (amountCents <= 0 ||
        received == null ||
        received <= 0 ||
        feeAmountCents < 0 ||
        amountCents + feeAmountCents > maxTransferCents) {
      throw ArgumentError('Invalid transfer amounts');
    }
    final rate = source == target
        ? '1'
        : normalizeTransferRate(exchangeRate ?? '') ??
              deriveTransferRate(amountCents, received);
    if (source != target && convertTransferCents(amountCents, rate) != received) {
      throw ArgumentError('The received amount does not match the rate');
    }
    return (
      currency: source,
      toAmountCents: received,
      toCurrency: target,
      exchangeRate: rate,
      requestFields: {
        'toAmountCents': received,
        'toCurrency': target,
        'exchangeRate': rate,
        'feeAmountCents': feeAmountCents,
        'transferContractVersion': 2,
      },
      rowFields: {
        'to_amount_cents': received,
        'to_currency': target,
        'exchange_rate': rate,
        'fee_amount_cents': feeAmountCents,
        'transfer_contract_version': 2,
      },
    );
  }

  List<ExpenseEntry> _transferFeedEntries({
    required WalletTransfer transfer,
    required List<WalletEntity> wallets,
    ExpenseEntry? storedFee,
  }) {
    final fromWallet = wallets
        .firstWhereOrNull((wallet) => wallet.id == transfer.fromAccountId);
    final toWallet =
        wallets.firstWhereOrNull((wallet) => wallet.id == transfer.toAccountId);
    return buildWalletTransferFeedEntries(
      transferJson: {
        'id': transfer.id,
        'from_account_id': transfer.fromAccountId,
        'to_account_id': transfer.toAccountId,
        'amount_cents': transfer.amountCents,
        'currency': transfer.currency,
        'to_amount_cents': transfer.receivedAmountCents,
        'to_currency': transfer.receivedCurrency,
        'exchange_rate': transfer.exchangeRate,
        'fee_amount_cents': transfer.feeAmountCents,
        'fee_expense_id': transfer.feeExpenseId,
        'transfer_contract_version': transfer.transferContractVersion,
        if (storedFee != null && transfer.feeAmountCents > 0)
          'fee_expense': storedFee.toJson(),
        'date': formatDateOnlyYmd(transfer.date),
        'time': transfer.time,
        'note': transfer.note,
        'created_at': transfer.createdAt?.toIso8601String(),
        'updated_at': transfer.updatedAt?.toIso8601String(),
        'created_by_user_id': ref.read(authProvider).uid,
      },
      fallbackUserId: ref.read(authProvider).uid,
      fromWallet: fromWallet,
      toWallet: toWallet,
    );
  }

  bool _isOptimisticTransferId(String transferId) =>
      transferId.startsWith('optimistic-transfer-');

  /// A screen opened before a transfer's create was stored still holds its
  /// local ID. Once the create is stored, [transfer] is changed or deleted
  /// under the stored ID, like any stored transfer.
  Future<WalletTransfer> _underStoredId(
    MonekoDatabase database,
    WalletTransfer transfer,
  ) async {
    final storedId = await database.storedWalletTransferId(transfer.id);
    if (storedId == null) return transfer;
    return WalletTransfer(
      id: storedId,
      fromAccountId: transfer.fromAccountId,
      toAccountId: transfer.toAccountId,
      amountCents: transfer.amountCents,
      currency: transfer.currency,
      toAmountCents: transfer.toAmountCents,
      toCurrency: transfer.toCurrency,
      exchangeRate: transfer.exchangeRate,
      feeAmountCents: transfer.feeAmountCents,
      feeExpenseId: transfer.feeExpenseId,
      transferContractVersion: transfer.transferContractVersion,
      date: transfer.date,
      time: transfer.time,
      note: transfer.note,
      createdAt: transfer.createdAt,
      updatedAt: transfer.updatedAt,
    );
  }

  Future<void> updateBalance({
    required String walletId,
    required int targetBalanceCents,
    String? note,
    bool invalidate = true,
  }) async {
    final authHeaders = _requireAuthHeaders();
    final existingWallet =
        ref.read(effectiveScopeWalletsProvider).where((wallet) {
      return wallet.id == walletId;
    }).firstOrNull;
    if (existingWallet != null) {
      setOptimisticWallet(existingWallet.copyWith(
        currentBalanceCents: targetBalanceCents,
      ));
    }

    String? clientMutationId;
    try {
      final requestBody = {
        'accountId': walletId,
        'targetBalanceCents': targetBalanceCents,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      };
      final queued = await _enqueueWalletMutation(
        entityId: walletId,
        wallet: existingWallet,
        functionName: 'update-wallet-balance',
        requestBody: requestBody,
      );
      clientMutationId = queued.clientMutationId;
      if (await _sendsAfterEarlierChange(queued)) {
        if (invalidate) _invalidateAll();
        return;
      }
      // The outbox replays this change with the same id, so the server sets
      // the balance once even if this answer is lost.
      final response = await supabase.functions.invoke(
        'update-wallet-balance',
        headers: authHeaders,
        body: {...requestBody, 'clientMutationId': queued.clientMutationId},
      );
      _throwIfFailed(response.data, 'Failed to update account balance');
      await queued.database.markMutationSynced(queued.clientMutationId);

      if (invalidate) {
        _invalidateAll();
      }
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        if (invalidate) _invalidateAll();
        return;
      }
      await _cancelWalletMutation(clientMutationId, error);
      clearOptimisticWallet(walletId);
      rethrow;
    }
  }

  Future<void> _persistOptimisticWallet(
    WalletEntity account, {
    String? replacedWalletId,
  }) async {
    final user = ref.read(authProvider);
    if (user.uid.isEmpty) return;
    final householdId = account.householdId;
    final scopeQuery = ref.read(walletsScopeQueryProvider);
    final cacheKey = walletsListCacheKey(
      userId: user.uid,
      householdId: householdId,
      selectedCurrency: scopeQuery.selectedCurrency,
      selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
      currentMonthStart: scopeQuery.currentMonthStart,
    );
    final current = ref.read(walletsListSessionCacheProvider)[cacheKey] ??
        readPersistedWalletsList(
          ref,
          userId: user.uid,
          householdId: householdId,
          selectedCurrency: scopeQuery.selectedCurrency,
          selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
          currentMonthStart: scopeQuery.currentMonthStart,
        ) ??
        ref.read(scopedWalletsProvider).valueOrNull ??
        const <WalletEntity>[];
    final currentWithoutReplacedWallet = replacedWalletId == null
        ? current
        : current
            .where((wallet) => wallet.id != replacedWalletId)
            .toList(growable: false);
    final next = _activeWallets(
      _mergeOptimisticAccounts(
        currentWithoutReplacedWallet,
        {account.id: account},
      ),
    );
    ref.read(walletsListSessionCacheProvider.notifier).state = {
      ...ref.read(walletsListSessionCacheProvider),
      cacheKey: next,
    };
    await persistWalletsList(
      ref,
      userId: user.uid,
      householdId: householdId,
      selectedCurrency: scopeQuery.selectedCurrency,
      selectedCurrencies: scopeQuery.normalizedSelectedCurrencies,
      currentMonthStart: scopeQuery.currentMonthStart,
      wallets: next,
    );
  }

  /// Queues one wallet change under its own mutation ID, so a change made
  /// before an earlier one synced (an edit, then an archive) is kept beside
  /// it instead of replacing it.
  Future<_QueuedWalletMutation> _enqueueWalletMutation({
    required String entityId,
    required String functionName,
    required Map<String, dynamic> requestBody,
    WalletEntity? wallet,
    Set<String>? affectedWalletIds,
  }) async {
    final database = await ref.read(localDatabaseProvider.future);
    final clientMutationId = _walletMutationId(
      '$functionName:$entityId:${DateTime.now().microsecondsSinceEpoch}',
    );
    await database.enqueueMutation(
      clientMutationId: clientMutationId,
      entityType: 'wallet',
      entityId: entityId,
      operation: 'invoke_function',
      payload: {
        'functionName': functionName,
        // Whose change it is, for the notice if the server rejects it.
        'userId': ref.read(authProvider).uid,
        // Where it belongs, for a financial reset, which keeps shared Spaces.
        if (wallet != null) 'householdId': wallet.householdId,
        'requestBody': requestBody,
        // Older builds sent the opening balance with every edit; see
        // [MonekoDatabase.readUnconfirmedOpeningBalanceEdits].
        if (functionName == 'update-wallet' &&
            requestBody.containsKey('openingBalanceCents'))
          'openingBalanceChanged': true,
        if (affectedWalletIds != null)
          'affectedWalletIds': affectedWalletIds
              .where((id) => id.trim().isNotEmpty)
              .toSet()
              .toList(growable: false),
      },
    );
    return (database: database, clientMutationId: clientMutationId);
  }

  /// True when an earlier change of the same item is still queued. This one
  /// is then left to the outbox, which sends them in the order they were
  /// made, instead of overtaking it.
  Future<bool> _sendsAfterEarlierChange(_QueuedWalletMutation queued) async {
    if (!await queued.database.mutationWaitsForEarlierWrite(
      queued.clientMutationId,
    )) {
      return false;
    }
    unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
    return true;
  }

  Future<void> _cancelWalletMutation(
    String? clientMutationId,
    Object error,
  ) async {
    if (clientMutationId != null) {
      try {
        final database = await ref.read(localDatabaseProvider.future);
        await database.markMutationCancelled(
          clientMutationId: clientMutationId,
          error: error,
        );
      } catch (cancelError) {}
    }
    await _clearWalletCachesForCurrentUser();
  }

  Future<void> _clearWalletCachesForCurrentUser() async {
    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty) return;
    await clearAllWalletsCachesForUser(ref, userId: userId);
  }

  String _walletMutationId(String entityId) {
    final normalized = entityId.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    return 'mobile:wallet_$normalized';
  }

  void _throwIfFailed(dynamic data, String fallback) {
    if (data is Map<String, dynamic> && data['success'] == true) {
      return;
    }
    if (data is Map<String, dynamic>) {
      final message = (data['error'] ?? data['message'])?.toString().trim();
      throw {
        'error': (message == null || message.isEmpty) ? fallback : message,
        if (data['code'] != null) 'code': data['code'].toString(),
        if (data['status'] is int) 'status': data['status'] as int,
        if (data['details'] != null) 'details': data['details'],
        if (data['hint'] != null) 'hint': data['hint'],
      };
    }

    throw Exception(fallback);
  }

  void _invalidateAll() {
    ref.invalidate(walletsByHouseholdIdProvider);
    ref.invalidate(shortcutDestinationWalletsByHouseholdIdProvider);
    ref.invalidate(walletsByCurrencyProvider);
    ref.invalidate(scopedWalletsProvider);
    ref.invalidate(archivedScopedAccountsProvider);
    ref.invalidate(walletsHistoryProvider);
    ref.invalidate(walletsMonthSnapshotProvider);
    ref.invalidate(walletsScopeQueryProvider);
    ref.invalidate(walletsPageStateProvider);
    ref.invalidate(bankAccountsProvider);
    ref.invalidate(bankConnectionsProvider);
    ref.read(walletsRefreshSignalProvider.notifier).state += 1;
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
    final userId = ref.read(authProvider).uid;
    if (userId.isNotEmpty) {
      ref.read(walletsListSessionCacheProvider.notifier).state = const {};
      ref.read(walletsPageStateSessionCacheProvider.notifier).state = const {};
      ref.read(walletsPersistedCacheBypassCountProvider.notifier).state = 1;
      ref.read(walletsPageStatePersistedCacheBypassProvider.notifier).state = 1;
    }
    if (userId.isNotEmpty) {
      unawaited(
        ref.read(analyticsProvider.notifier).loadData(
              userId,
              forceReload: true,
            ),
      );
    }
    ref.invalidate(householdExpensesProvider);
    ref.invalidate(recurringTransactionsProvider);
  }
}

typedef _QueuedWalletMutation = ({
  MonekoDatabase database,
  String clientMutationId,
});

final walletActionsProvider = Provider<WalletActions>((ref) {
  return WalletActions(ref);
});

/// As in the outbox, a change sent from the screen is undone only when the
/// server rejected the request (a 4xx other than 401, 408, 425 or 429); an
/// expired session or any other failure leaves it queued for the outbox.
bool _shouldKeepQueuedLocalMutation(Object error) => !isClientRejection(error);
