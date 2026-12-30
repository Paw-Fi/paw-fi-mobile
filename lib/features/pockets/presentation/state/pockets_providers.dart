import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' as foundation;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/features/app_version/presentation/providers/version_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/auth/presentation/states/auth_session_renewed_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/utils/converted_transaction_summary.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/held_pocket_plan.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_name.dart';
import 'package:moneko/features/pockets/domain/pocket_transaction_reference.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_feature_hint_provider.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:moneko/features/pockets/data/pockets_months_reader.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_cache_store.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';

import 'package:moneko/features/pockets/presentation/utils/pocket_budget_amount_steps.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

final pocketWallClockProvider = Provider<DateTime Function()>((ref) {
  final preferredTimezone = ref.watch(appPreferredTimezoneProvider);
  return () => profileFinancialWallTime(
    instant: DateTime.now(),
    preferredTimezone: preferredTimezone,
  );
});

const rolloverBackendUnavailableMessage =
    'Pocket rollover is not available until the app backend is updated.';

bool isMissingRolloverColumnError(Object error) {
  if (error is! PostgrestException) return false;
  final message =
      '${error.code} ${error.message} ${error.details} ${error.hint}'
          .toLowerCase();
  final mentionsRolloverColumn =
      message.contains('rollover_group_id') ||
      message.contains('rollover_enabled') ||
      message.contains('rollover_negative') ||
      message.contains('rollover_cap_cents') ||
      message.contains('opening_rollover_cents');
  return mentionsRolloverColumn &&
      (error.code == '42703' || error.code == 'PGRST204');
}

bool _rowHasRolloverFields(Map<String, dynamic> row) {
  return row.containsKey('rollover_group_id') ||
      row.containsKey('rollover_enabled') ||
      row.containsKey('rollover_negative') ||
      row.containsKey('rollover_cap_cents') ||
      row.containsKey('opening_rollover_cents') ||
      row.containsKey('rollover_from_previous_cents');
}

// L1 in-memory month cache.
// - Keyed by (user, scope, month, currency) + a couple toggles that affect the
//   computed output.
// - TTL-based freshness with stale-while-revalidate refresh.
// - Explicit invalidation happens via provider disposal (ref.invalidate) and
//   a small set of global signals (auth/push refresh).
typedef _CacheKey = ({
  String userId,
  PocketsScopeType scope,
  String? householdId,
  String periodMonth,
  String currency,
  String currenciesKey,
  int financialMonthStartDay,
  bool includeUpcomingRecurring,
  bool allowCurrencyFallback,
});

@foundation.visibleForTesting
class PocketRolloverBreakdownCents {
  const PocketRolloverBreakdownCents({
    required this.baseBudgetCents,
    required this.rolloverFromPreviousCents,
    required this.openingRolloverCents,
    required this.availableBudgetCents,
    required this.spentCents,
    required this.remainingCents,
    required this.carryToNextPeriodCents,
  });

  final int baseBudgetCents;
  final int rolloverFromPreviousCents;
  final int openingRolloverCents;
  final int availableBudgetCents;
  final int spentCents;
  final int remainingCents;
  final int carryToNextPeriodCents;
}

PocketRolloverBreakdownCents calculatePocketRolloverBreakdownCents({
  required int baseBudgetCents,
  required int incomingRolloverCents,
  required int openingRolloverCents,
  required int spentCents,
  required bool rolloverEnabled,
  required bool rolloverNegative,
  required int? rolloverCapCents,
}) {
  final sanitizedBase = math.max(0, baseBudgetCents);
  final signedSpent = spentCents;
  final sanitizedOpening = rolloverEnabled ? openingRolloverCents : 0;
  final sanitizedIncoming = rolloverEnabled ? incomingRolloverCents : 0;
  final positiveCap = rolloverCapCents == null
      ? null
      : math.max(0, rolloverCapCents).toInt();

  int cappedPositive(int value) {
    if (positiveCap == null || value <= 0) return value;
    return math.min(value, positiveCap);
  }

  if (!rolloverEnabled) {
    final remaining = sanitizedBase - signedSpent;
    return PocketRolloverBreakdownCents(
      baseBudgetCents: sanitizedBase,
      rolloverFromPreviousCents: 0,
      openingRolloverCents: 0,
      availableBudgetCents: sanitizedBase,
      spentCents: signedSpent,
      remainingCents: remaining,
      carryToNextPeriodCents: 0,
    );
  }

  final incoming = sanitizedIncoming;
  final available = sanitizedBase + incoming + sanitizedOpening;
  final remaining = available - signedSpent;
  final carry = remaining < 0 && !rolloverNegative
      ? 0
      : cappedPositive(remaining);

  return PocketRolloverBreakdownCents(
    baseBudgetCents: sanitizedBase,
    rolloverFromPreviousCents: incoming,
    openingRolloverCents: sanitizedOpening,
    availableBudgetCents: available,
    spentCents: signedSpent,
    remainingCents: remaining,
    carryToNextPeriodCents: carry,
  );
}

class _PocketsMonthCacheEntry {
  _PocketsMonthCacheEntry({
    required this.state,
    required this.fetchedAt,
    required this.lastAccessAt,
  });

  PocketsState state;
  DateTime fetchedAt;
  DateTime lastAccessAt;
  Future<PocketsState>? inFlight;
}

class _PocketsMonthCache {
  static const _maxEntries = 64;

  final _entries = <_CacheKey, _PocketsMonthCacheEntry>{};

  /// When something a month depends on last may have changed, by user.
  final _changedAt = <String, DateTime>{};

  void clear() => _entries.clear();

  void invalidate(_CacheKey key) => _entries.remove(key);

  void invalidateUser(String userId) {
    if (userId.trim().isEmpty) return;
    _entries.removeWhere((key, _) => key.userId == userId);
  }

  void noticeChange(String userId) {
    _changedAt[userId] = DateTime.now();
    invalidateUser(userId);
  }

  /// Whether a month the device saved at [savedAt] may miss a change: it is
  /// shown, but the server has to be asked.
  bool isFromBeforeChange(String userId, DateTime savedAt) =>
      _changedAt[userId]?.isBefore(savedAt) == false;

  PocketsState? getAny(_CacheKey key, DateTime now) {
    final entry = _entries[key];
    if (entry == null) return null;
    entry.lastAccessAt = now;
    return entry.state;
  }

  bool isFresh(_CacheKey key, DateTime now, DateTime monthStart) {
    final entry = _entries[key];
    if (entry == null) return false;
    return now.difference(entry.fetchedAt) <= _ttlFor(key, monthStart);
  }

  Future<PocketsState>? getInFlight(_CacheKey key) => _entries[key]?.inFlight;

  void setInFlight(_CacheKey key, Future<PocketsState> future, DateTime now) {
    final entry = _entries.putIfAbsent(
      key,
      () => _PocketsMonthCacheEntry(
        state: PocketsState.initial(),
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(0),
        lastAccessAt: now,
      ),
    );
    entry.inFlight = future;
    entry.lastAccessAt = now;
  }

  void clearInFlight(_CacheKey key) {
    final entry = _entries[key];
    if (entry == null) return;
    entry.inFlight = null;
  }

  /// [answeredAt] is when the server gave [state], if that was not just now.
  void set(
    _CacheKey key,
    PocketsState state,
    DateTime now, {
    DateTime? answeredAt,
  }) {
    final entry = _entries.putIfAbsent(
      key,
      () => _PocketsMonthCacheEntry(
        state: state,
        fetchedAt: answeredAt ?? now,
        lastAccessAt: now,
      ),
    );

    entry.state = state;
    entry.fetchedAt = answeredAt ?? now;
    entry.lastAccessAt = now;
    entry.inFlight = null;

    _evictIfNeeded();
  }

  Duration _ttlFor(_CacheKey key, DateTime monthStart) {
    final now = DateTime.now();
    final currentMonthStart = financialCycleStartForDate(
      now,
      startDay: key.financialMonthStartDay,
    );

    if (monthStart.isAfter(currentMonthStart)) {
      return const Duration(seconds: 20);
    }

    if (monthStart == currentMonthStart) {
      if (key.includeUpcomingRecurring) {
        return const Duration(seconds: 15);
      }
      return const Duration(seconds: 45);
    }

    // Past months are generally stable.
    return const Duration(minutes: 30);
  }

  void _evictIfNeeded() {
    if (_entries.length <= _maxEntries) return;
    final entries = _entries.entries.toList(growable: false);
    entries.sort(
      (a, b) => a.value.lastAccessAt.compareTo(b.value.lastAccessAt),
    );

    final overflow = _entries.length - _maxEntries;
    for (var i = 0; i < overflow; i++) {
      _entries.remove(entries[i].key);
    }
  }
}

Duration _pocketsCacheTtl(_CacheKey key, DateTime monthStart) {
  final now = DateTime.now();
  final currentMonthStart = financialCycleStartForDate(
    now,
    startDay: key.financialMonthStartDay,
  );

  if (monthStart.isAfter(currentMonthStart)) {
    return const Duration(seconds: 20);
  }

  if (monthStart == currentMonthStart) {
    if (key.includeUpcomingRecurring) {
      return const Duration(seconds: 15);
    }
    return const Duration(seconds: 45);
  }

  return const Duration(minutes: 30);
}

const _fallbackPocketCurrencyRates = CurrencyRateTable(
  baseCurrency: 'USD',
  rates: CurrencyRates.rates,
  isStale: true,
);

@foundation.visibleForTesting
List<String>? normalizePocketSelectedCurrencies(List<String>? currencies) {
  final normalized = currencies
      ?.map((currency) => currency.trim().toUpperCase())
      .where((currency) => currency.isNotEmpty)
      .toSet()
      .toList();
  if (normalized == null || normalized.length < 2) return null;
  normalized.sort();
  return normalized;
}

@foundation.visibleForTesting
String resolvePocketResponseCurrency({
  required String requestedCurrency,
  required String? responseCurrency,
  required bool allowCurrencyFallback,
}) {
  final requested = requestedCurrency.trim().toUpperCase();
  final response = responseCurrency?.trim().toUpperCase();
  if (allowCurrencyFallback && response != null && response.isNotEmpty) {
    return response;
  }
  return requested;
}

String _pocketsCurrenciesCacheKey(
  String selectedCurrency,
  List<String>? selectedCurrencies,
) {
  final normalized = normalizePocketSelectedCurrencies(selectedCurrencies);
  if (normalized == null) return selectedCurrency.trim().toUpperCase();
  return normalized.join(',');
}

bool _sameStringList(List<String>? left, List<String>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null || left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

bool _allowsPocketExpenseCurrency(
  ExpenseEntry expense,
  String selectedCurrency,
  List<String>? selectedCurrencies,
) {
  final normalizedSelected = normalizePocketSelectedCurrencies(
    selectedCurrencies,
  );
  final expenseCurrency = expense.currency?.trim().toUpperCase();
  if (normalizedSelected != null) {
    return expenseCurrency == null ||
        expenseCurrency.isEmpty ||
        normalizedSelected.contains(expenseCurrency);
  }
  final normalizedCurrency = selectedCurrency.trim().toUpperCase();
  return normalizedCurrency.isEmpty || expenseCurrency == normalizedCurrency;
}

double _pocketExpenseAmountInCurrency(
  ExpenseEntry expense,
  String targetCurrency,
  CurrencyRateTable rates,
) {
  final normalizedTarget = targetCurrency.trim().toUpperCase();
  final sourceCurrency = expense.currency?.trim().toUpperCase();
  if (normalizedTarget.isEmpty ||
      sourceCurrency == null ||
      sourceCurrency.isEmpty ||
      sourceCurrency == normalizedTarget) {
    return expense.spendingEffect;
  }
  return convertAmountCentsToCurrency(
        expense.amountCents.abs(),
        fromCurrency: sourceCurrency,
        targetCurrency: normalizedTarget,
        rates: rates,
      ) /
      100.0 *
      expense.effectiveSpendingMultiplier;
}

@foundation.visibleForTesting
Map<String, double> calculatePocketNativeSpentByEnvelopeId({
  required Iterable<PocketEnvelope> pockets,
  required Map<String, List<String>> categoriesByEnvelopeId,
  required Iterable<ExpenseEntry> expenses,
}) {
  final spentById = <String, double>{};
  for (final pocket in pockets) {
    final pocketCurrency = pocket.currency.trim().toUpperCase();
    final categories = categoriesByEnvelopeId[pocket.id] ?? const <String>[];
    if (pocketCurrency.isEmpty || categories.isEmpty) {
      spentById[pocket.id] = 0;
      continue;
    }

    final normalizedCategories = categories
        .map((category) => category.trim().toLowerCase())
        .where((category) => category.isNotEmpty)
        .toSet();
    var totalSpent = 0.0;
    for (final expense in expenses) {
      final expenseCurrency = expense.currency?.trim().toUpperCase();
      if (expenseCurrency != pocketCurrency) continue;
      final expenseCategory = (expense.category ?? '').trim().toLowerCase();
      if (normalizedCategories.contains(expenseCategory)) {
        totalSpent += expense.spendingEffect;
      }
    }
    spentById[pocket.id] = totalSpent;
  }
  return spentById;
}

@foundation.visibleForTesting
double resolvePocketMonthTotalSpend({
  required bool hasTransactionData,
  required Iterable<ExpenseEntry> transactionExpenses,
  required double rpcTotalSpend,
}) {
  if (!hasTransactionData) return rpcTotalSpend;
  return transactionExpenses.fold<double>(
    0,
    (sum, expense) => sum + expense.spendingEffect,
  );
}

final _pocketsMonthCache = _PocketsMonthCache();

/// Signals that a locally persisted pocket budget or envelope configuration
/// changed. Visible Home period rings use [pocketsProvider] for each period,
/// so every mounted period must recompute rather than only the Pockets page's
/// active provider instance.
final pocketsRefreshSignalProvider = StateProvider<int>((ref) => 0);

Future<void> clearPocketsCachesForUser(
  Ref ref, {
  required String userId,
}) async {
  if (userId.trim().isEmpty) {
    _pocketsMonthCache.clear();
    return;
  }

  _pocketsMonthCache.invalidateUser(userId);
  final bypass = ref.read(pocketsPersistedCacheBypassCountProvider.notifier);
  bypass.state++;
  try {
    await clearAllPersistedPocketsCachesForUser(ref, userId: userId);
  } finally {
    bypass.state = bypass.state > 0 ? bypass.state - 1 : 0;
  }
}

enum PocketsRollbackRestoreResult { restored, unavailable, stale }

Future<PocketsRollbackRestoreResult> restorePocketsRollbackSnapshot(
  Map<String, dynamic> payload, {
  required MonekoDatabase database,
  required LocalMutationOutboxData mutation,
}) async {
  final rawState = payload['rollbackState'];
  final userId = payload['userId']?.toString().trim() ?? '';
  final currency = payload['currency']?.toString().trim().toUpperCase() ?? '';
  if (rawState is! Map || userId.isEmpty || currency.isEmpty) {
    return PocketsRollbackRestoreResult.unavailable;
  }

  final rollbackState = PocketsState.fromCacheJson(
    Map<String, dynamic>.from(rawState),
  ).copyWith(isLoading: false, clearError: true);
  final scopeName = payload['scope']?.toString();
  PocketsScopeType? scope;
  for (final value in PocketsScopeType.values) {
    if (value.name == scopeName) {
      scope = value;
      break;
    }
  }
  if (scope == null) return PocketsRollbackRestoreResult.unavailable;

  final selectedCurrencies =
      ((payload['selectedCurrencies'] as List?) ?? const [])
          .map((value) => value.toString())
          .toList(growable: false);
  final normalizedSelectedCurrencies = normalizePocketSelectedCurrencies(
    selectedCurrencies,
  );
  final financialMonthStartDay = normalizeFinancialMonthStartDay(
    (payload['financialMonthStartDay'] as num?)?.toInt(),
  );
  // Intents queued by older versions may carry true; every reader now uses
  // the confirmed-only key.
  const includeUpcomingRecurring = defaultIncludeUpcomingRecurringInPockets;
  final allowCurrencyFallback = payload['allowCurrencyFallback'] == true;
  final householdId = payload['householdId']?.toString();
  final periodMonth = _formatDate(rollbackState.periodMonth);
  final currenciesKey = _pocketsCurrenciesCacheKey(
    currency,
    normalizedSelectedCurrencies,
  );
  final cacheKey = (
    userId: userId,
    scope: scope,
    householdId: householdId,
    periodMonth: periodMonth,
    currency: currency,
    currenciesKey: currenciesKey,
    financialMonthStartDay: financialMonthStartDay,
    includeUpcomingRecurring: includeUpcomingRecurring,
    allowCurrencyFallback: allowCurrencyFallback,
  );
  final restoredAt = DateTime.now();
  final cachePayload = <String, dynamic>{
    'cached_at': restoredAt.toIso8601String(),
    'state': rollbackState.toCacheJson(),
  };
  final didRestore = await persistPocketsRollbackCacheIfMutationMatches(
    database,
    key: pocketsPersistedCacheKey(
      userId: userId,
      scope: scope.name,
      householdId: householdId,
      periodMonth: periodMonth,
      currency: currency,
      currenciesKey: currenciesKey,
      financialMonthStartDay: financialMonthStartDay,
      includeUpcomingRecurring: includeUpcomingRecurring,
      allowCurrencyFallback: allowCurrencyFallback,
    ),
    payload: cachePayload,
    mutation: mutation,
  );
  if (!didRestore) return PocketsRollbackRestoreResult.stale;
  _pocketsMonthCache.set(cacheKey, rollbackState, restoredAt);
  return PocketsRollbackRestoreResult.restored;
}

void _invalidatePocketsCachesForUser(
  Ref ref,
  String userId, {
  bool clearPersisted = false,
}) {
  if (userId.trim().isEmpty) {
    _pocketsMonthCache.clear();
    return;
  }

  _pocketsMonthCache.invalidateUser(userId);
  if (!clearPersisted) return;
  ref.read(pocketsPersistedCacheBypassCountProvider.notifier).state++;
  unawaited(() async {
    try {
      await clearAllPersistedPocketsCachesForUser(ref, userId: userId);
    } finally {
      final notifier = ref.read(
        pocketsPersistedCacheBypassCountProvider.notifier,
      );
      notifier.state = notifier.state > 0 ? notifier.state - 1 : 0;
    }
  }());
}

// Global cache invalidation hooks.
// We keep this provider separate so it can listen once per ProviderContainer.
final _pocketsMonthCacheInvalidationProvider = Provider<void>((ref) {
  // Reads sent before a change are not shared with the reloads it triggers.
  void invalidateSharedReads() =>
      ref.read(pocketsMonthRequestGateProvider).invalidate();

  // Clear all caches when auth user changes (login/logout).
  ref.listen(authProvider, (previous, next) {
    if (previous == null) {
      return;
    }
    final prevId = previous.uid;
    final nextId = next.uid;
    if (prevId != nextId) {
      ref.read(pocketsMonthRequestGateProvider)
        ..invalidate()
        ..resetBackoff()
        ..monthsReader?.forget();
      _pocketsMonthCache.clear();
      if (prevId.isNotEmpty) {
        unawaited(clearPocketsCachesForUser(ref, userId: prevId));
      }
      if (nextId.isNotEmpty) {
        _invalidatePocketsCachesForUser(ref, nextId);
      }
    }
  });

  // A read refused by an expired session (for example a resume resync that
  // ran before the token refresh) is re-read once the session is renewed.
  // Mounted months reload only when something was actually backing off.
  ref.listen(authSessionRenewedSignalProvider, (previous, next) {
    if (previous == null || previous == next) return;
    if (ref.read(pocketsMonthRequestGateProvider).resetBackoff()) {
      ref.read(pocketsRefreshSignalProvider.notifier).state++;
    }
  });

  // Invalidate caches when the active account scope changes (personal/portfolio/household)
  // or when household selection changes. Even though cache keys include these fields,
  // explicit invalidation keeps memory bounded and ensures we don't serve stale data
  // across account switches.
  ref.listen(viewModeProvider, (previous, next) {
    if (previous == null) return;
    if (previous.mode != next.mode) {
      invalidateSharedReads();
      final uid = ref.read(authProvider).uid;
      if (uid.isNotEmpty) {
        _invalidatePocketsCachesForUser(ref, uid);
      } else {
        _pocketsMonthCache.clear();
      }
    }
  });

  ref.listen(selectedHouseholdProvider, (previous, next) {
    if (previous == null) return;
    final prevId = previous.householdId ?? previous.household?.id;
    final nextId = next.householdId ?? next.household?.id;
    if (prevId != nextId) {
      invalidateSharedReads();
      final uid = ref.read(authProvider).uid;
      if (uid.isNotEmpty) {
        _invalidatePocketsCachesForUser(ref, uid);
      } else {
        _pocketsMonthCache.clear();
      }
    }
  });

  void noticeChange(int? previous, int next) {
    if (previous == null || previous == next) return;
    invalidateSharedReads();
    final uid = ref.read(authProvider).uid;
    if (uid.isNotEmpty) {
      _pocketsMonthCache.noticeChange(uid);
    } else {
      _pocketsMonthCache.clear();
    }
  }

  // Push-triggered refreshes (new transactions, sync, etc.).
  ref.listen(transactionsFeedRefreshSignalProvider, noticeChange);

  // UI-triggered refreshes (e.g., transaction saves) typically bump this.
  ref.listen(dashboardRefreshSignalProvider, noticeChange);

  // Budget edits do not change transactions, so they need their own signal.
  // This keeps every mounted month provider (including Home's visible period
  // rings) in sync with the optimistic persisted pocket snapshot.
  ref.listen(pocketsRefreshSignalProvider, noticeChange);
});

@foundation.visibleForTesting
String normalizePocketTemplateName(String name) => name.trim();

@foundation.visibleForTesting
List<Map<String, dynamic>> buildUniqueEnvelopeCategoryLinks({
  required String envelopeId,
  required List<String> categories,
}) {
  final seen = <String>{};
  final payload = <Map<String, dynamic>>[];

  for (final category in categories) {
    final normalized = category.toLowerCase().trim();
    if (normalized.isEmpty || !seen.add(normalized)) {
      continue;
    }
    payload.add({'envelope_id': envelopeId, 'category': normalized});
  }

  return payload;
}

@foundation.visibleForTesting
List<Map<String, dynamic>> resolveEnvelopeRowsForViewedMonth({
  required String? budgetId,
  required List<Map<String, dynamic>> budgetBoundEnvelopeRows,
  required List<Map<String, dynamic>> legacyBudgetlessEnvelopeRows,
}) {
  final normalizedBudgetId = budgetId?.trim();
  if (normalizedBudgetId == null || normalizedBudgetId.isEmpty) {
    return const <Map<String, dynamic>>[];
  }

  if (budgetBoundEnvelopeRows.isNotEmpty) {
    return budgetBoundEnvelopeRows;
  }

  return legacyBudgetlessEnvelopeRows;
}

List<int> rebalancePocketBudgetAmounts({
  required List<int> currentAmountsCents,
  required int newTotalBudgetCents,
  int allocationStepCents = 1,
}) {
  if (currentAmountsCents.isEmpty) {
    return const <int>[];
  }

  final sanitizedTarget = math.max(0, newTotalBudgetCents);
  final sanitizedStep = math.max(1, allocationStepCents);
  final sanitizedCurrent = currentAmountsCents
      .map((amount) => math.max(0, amount))
      .toList(growable: false);
  final currentTotal = sanitizedCurrent.fold<int>(
    0,
    (sum, amount) => sum + amount,
  );
  final targetUnits = sanitizedTarget ~/ sanitizedStep;

  if (targetUnits == 0) {
    return List<int>.filled(sanitizedCurrent.length, 0, growable: false);
  }

  if (currentTotal == 0) {
    final baseShare = targetUnits ~/ sanitizedCurrent.length;
    final remainder = targetUnits % sanitizedCurrent.length;
    return List<int>.generate(
      sanitizedCurrent.length,
      (index) => (baseShare + (index < remainder ? 1 : 0)) * sanitizedStep,
      growable: false,
    );
  }

  final scaled = <({int index, int floorUnits, double remainder})>[];
  var assigned = 0;

  for (var index = 0; index < sanitizedCurrent.length; index++) {
    final exact = sanitizedCurrent[index] * targetUnits / currentTotal;
    final floorUnits = exact.floor();
    assigned += floorUnits;
    scaled.add((
      index: index,
      floorUnits: floorUnits,
      remainder: exact - floorUnits,
    ));
  }

  final result = scaled
      .map((entry) => entry.floorUnits)
      .toList(growable: false);
  var remaining = targetUnits - assigned;

  if (remaining > 0) {
    final byRemainder = [...scaled]
      ..sort((a, b) {
        final compareRemainder = b.remainder.compareTo(a.remainder);
        if (compareRemainder != 0) return compareRemainder;
        return a.index.compareTo(b.index);
      });

    for (var i = 0; i < byRemainder.length && remaining > 0; i++) {
      result[byRemainder[i].index] += 1;
      remaining -= 1;
    }
  }

  return result.map((units) => units * sanitizedStep).toList(growable: false);
}

List<int> rebalanceSiblingPocketBudgetAmounts({
  required List<int> siblingAmountsCents,
  required int targetPocketAmountCents,
  required int totalBudgetCents,
  int allocationStepCents = 1,
}) {
  if (siblingAmountsCents.isEmpty) {
    return const <int>[];
  }

  final sanitizedTotalBudget = math.max(0, totalBudgetCents);
  final sanitizedTargetPocketAmount = targetPocketAmountCents
      .clamp(0, sanitizedTotalBudget)
      .toInt();
  final sanitizedSiblingAmounts = siblingAmountsCents
      .map((amount) => math.max(0, amount))
      .toList(growable: false);
  final remainingBudgetForSiblings = math.max(
    0,
    sanitizedTotalBudget - sanitizedTargetPocketAmount,
  );

  return rebalancePocketBudgetAmounts(
    currentAmountsCents: sanitizedSiblingAmounts,
    newTotalBudgetCents: remainingBudgetForSiblings,
    allocationStepCents: allocationStepCents,
  );
}

@foundation.visibleForTesting
List<int> rescalePocketBudgetAmountsForTotalBudgetChange({
  required List<int> currentAmountsCents,
  required int previousTotalBudgetCents,
  required int newTotalBudgetCents,
  int allocationStepCents = 1,
}) {
  if (currentAmountsCents.isEmpty) {
    return const <int>[];
  }

  final sanitizedTarget = math.max(0, newTotalBudgetCents);
  final sanitizedPreviousTotal = math.max(0, previousTotalBudgetCents);
  final sanitizedCurrent = currentAmountsCents
      .map((amount) => math.max(0, amount))
      .toList(growable: false);
  final currentAllocatedTotal = sanitizedCurrent.fold<int>(
    0,
    (sum, amount) => sum + amount,
  );

  if (sanitizedTarget == 0) {
    return List<int>.filled(sanitizedCurrent.length, 0, growable: false);
  }

  if (sanitizedTarget == sanitizedPreviousTotal) {
    return sanitizedCurrent;
  }

  if (sanitizedPreviousTotal == 0) {
    return rebalancePocketBudgetAmounts(
      currentAmountsCents: sanitizedCurrent,
      newTotalBudgetCents: sanitizedTarget,
      allocationStepCents: allocationStepCents,
    );
  }

  if (currentAllocatedTotal == 0) {
    return List<int>.filled(sanitizedCurrent.length, 0, growable: false);
  }

  final scaledAllocatedTotal = _scaleCentsByBudgetRatioRoundedAndCappedAtTarget(
    amountCents: currentAllocatedTotal,
    previousTotalBudgetCents: sanitizedPreviousTotal,
    newTotalBudgetCents: sanitizedTarget,
  );
  final targetAllocatedTotal = math.min(sanitizedTarget, scaledAllocatedTotal);

  return rebalancePocketBudgetAmounts(
    currentAmountsCents: sanitizedCurrent,
    newTotalBudgetCents: targetAllocatedTotal,
    allocationStepCents: allocationStepCents,
  );
}

int _scaleCentsByBudgetRatioRoundedAndCappedAtTarget({
  required int amountCents,
  required int previousTotalBudgetCents,
  required int newTotalBudgetCents,
}) {
  if (amountCents <= 0 ||
      previousTotalBudgetCents <= 0 ||
      newTotalBudgetCents <= 0) {
    return 0;
  }

  final numerator = BigInt.from(amountCents) * BigInt.from(newTotalBudgetCents);
  final denominator = BigInt.from(previousTotalBudgetCents);
  final rounded = (numerator + (denominator ~/ BigInt.from(2))) ~/ denominator;
  final cappedTarget = BigInt.from(newTotalBudgetCents);
  final capped = rounded > cappedTarget ? cappedTarget : rounded;
  return capped.toInt();
}

@foundation.visibleForTesting
PocketsState applyRebalancedBudgetToPocketsState({
  required PocketsState state,
  required double newTotalBudget,
}) {
  final hasSavedBaseline = _canUseSavedPocketBaseline(state);
  final baselinePockets = hasSavedBaseline ? state.saved : state.editing;
  final baselineTotalBudget = hasSavedBaseline
      ? state.savedTotalBudget
      : state.totalBudget;
  final previousTotalBudgetCents = (baselineTotalBudget * 100).round();
  final allocationStepCents = pocketBudgetAdjustmentStepCents(state.currency);
  final newTotalBudgetCents = (newTotalBudget * 100).round();
  final rebalancedAmounts = rescalePocketBudgetAmountsForTotalBudgetChange(
    currentAmountsCents: baselinePockets
        .map((pocket) => pocket.budgetAmountCents)
        .toList(growable: false),
    previousTotalBudgetCents: previousTotalBudgetCents,
    newTotalBudgetCents: newTotalBudgetCents,
    allocationStepCents: allocationStepCents,
  );

  final rebalancedEditing = state.editing.isEmpty
      ? state.editing
      : List<PocketEnvelope>.generate(
          state.editing.length,
          (index) => state.editing[index].copyWith(
            budgetAmountCents: rebalancedAmounts[index],
          ),
          growable: false,
        );

  return state.copyWith(
    totalBudget: newTotalBudgetCents / 100.0,
    editing: rebalancedEditing,
  );
}

@foundation.visibleForTesting
PocketsState applyNativeBudgetProjectionToState({
  required PocketsState state,
  required String currency,
  required double nativeAmount,
  required CurrencyRateTable rates,
}) {
  final normalizedCurrency = currency.trim().toUpperCase();
  if (normalizedCurrency.isEmpty ||
      !nativeAmount.isFinite ||
      nativeAmount < 0) {
    return state;
  }

  final displayCurrency = state.currency.trim().toUpperCase();
  final updatedNativeBudgets = Map<String, double>.from(
    state.nativeBudgetByCurrency,
  )..[normalizedCurrency] = nativeAmount;
  final nextTotalBudget = updatedNativeBudgets.entries.fold<double>(
    0,
    (sum, entry) =>
        sum +
        (entry.key == displayCurrency
            ? entry.value
            : rates.convert(entry.value, entry.key, displayCurrency)),
  );

  return state.copyWith(
    totalBudget: nextTotalBudget,
    savedTotalBudget: nextTotalBudget,
    nativeBudgetByCurrency: updatedNativeBudgets,
    clearError: true,
  );
}

/// Shows [native]'s Pockets, one currency's plan, in a view of several
/// currencies.
@foundation.visibleForTesting
PocketsState applyNativePocketsProjectionToState({
  required PocketsState state,
  required PocketsState native,
}) {
  final currency = native.currency.trim().toUpperCase();
  bool isNative(PocketEnvelope pocket) =>
      pocket.currency.trim().toUpperCase() == currency;
  final nativeById = {for (final pocket in native.saved) pocket.id: pocket};
  final shownIds = {for (final pocket in state.saved) pocket.id};
  final pockets = <PocketEnvelope>[
    for (final pocket in state.saved)
      if (!isNative(pocket)) pocket else ?nativeById[pocket.id],
    for (final pocket in native.saved)
      if (!shownIds.contains(pocket.id)) pocket,
  ];
  final removedIds = {
    for (final pocket in state.saved)
      if (isNative(pocket) && !nativeById.containsKey(pocket.id)) pocket.id,
  };
  final categories = {
    for (final entry in state.envelopeCategories.entries)
      if (!removedIds.contains(entry.key)) entry.key: entry.value,
    ...native.envelopeCategories,
  };
  return state.copyWith(
    saved: pockets,
    editing: pockets.map((pocket) => pocket.copyWith()).toList(),
    envelopeCategories: categories,
    savedEnvelopeCategories: categories,
    isLoading: false,
    clearError: true,
  );
}

@foundation.visibleForTesting
bool canReusePocketBudgetRowForCurrency(
  Map<String, dynamic>? row,
  String currency,
) {
  if (row == null) return false;
  final rowCurrency = (row['currency'] as String?)?.trim().toUpperCase() ?? '';
  final normalizedCurrency = currency.trim().toUpperCase();
  return rowCurrency.isEmpty || rowCurrency == normalizedCurrency;
}

@foundation.visibleForTesting
bool pocketCurrenciesMatchWriteCurrency(
  Iterable<PocketEnvelope> pockets,
  String currency,
) {
  final normalizedCurrency = currency.trim().toUpperCase();
  return pockets.every((pocket) {
    final pocketCurrency = pocket.currency.trim().toUpperCase();
    return pocketCurrency.isEmpty || pocketCurrency == normalizedCurrency;
  });
}

bool _canUseSavedPocketBaseline(PocketsState state) {
  if (state.saved.length != state.editing.length) {
    return false;
  }

  for (var index = 0; index < state.saved.length; index++) {
    if (state.saved[index].id != state.editing[index].id) {
      return false;
    }
  }

  return true;
}

/// Scope for pockets: personal or household.
enum PocketsScopeType { personal, portfolio, household }

const includeUpcomingRecurringInPocketsPreferenceKey =
    'include_upcoming_recurring_in_pockets';
// Owner rule (2026-12-17): a recurring occurrence is spending only once the
// user confirms it. Unconfirmed occurrences, upcoming or overdue, never count
// in Pocket spent/left, the Home budget header, its period ring or the home
// screen widget. The server enforces the same rule for every client
// (20261220110000_confirmed_only_recurring_spending.sql); a preference
// stored by older versions is no longer read.
const defaultIncludeUpcomingRecurringInPockets = false;

// The recurring-inclusion flag of Pocket month reads. Always false; kept so
// provider-family and cache keys stay stable.
final includeUpcomingRecurringInPocketsProvider = StateProvider<bool>(
  (ref) => defaultIncludeUpcomingRecurringInPockets,
);

class PocketsScopeParams {
  const PocketsScopeParams({
    required this.scope,
    this.householdId,
    this.periodMonth,
    this.currency,
    this.selectedCurrencies,
    this.financialMonthStartDay = 1,
    this.isBootstrapCurrency = false,
    this.includeUpcomingRecurring = defaultIncludeUpcomingRecurringInPockets,
  });

  final PocketsScopeType scope;
  final String? householdId;
  final DateTime? periodMonth;
  final String? currency;
  final List<String>? selectedCurrencies;
  final int financialMonthStartDay;
  final bool isBootstrapCurrency;
  // CRITICAL: carry this flag through every derived pocket scope.
  // STRICT REQUIREMENT: if a page/provider forgets to forward it, that viewed
  // month falls back to non-recurring pocket math and reintroduces the bug.
  final bool includeUpcomingRecurring;

  List<String>? get normalizedSelectedCurrencies =>
      normalizePocketSelectedCurrencies(selectedCurrencies);

  String? get normalizedCurrency {
    final normalized = currency?.trim().toUpperCase();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  int get normalizedFinancialMonthStartDay =>
      normalizeFinancialMonthStartDay(financialMonthStartDay);

  DateTime? get normalizedPeriodMonth => periodMonth == null
      ? null
      : financialCycleStartForDate(
          periodMonth!,
          startDay: normalizedFinancialMonthStartDay,
        );

  PocketsScopeParams copyWith({
    PocketsScopeType? scope,
    String? householdId,
    DateTime? periodMonth,
    String? currency,
    List<String>? selectedCurrencies,
    int? financialMonthStartDay,
    bool? isBootstrapCurrency,
    bool? includeUpcomingRecurring,
  }) {
    return PocketsScopeParams(
      scope: scope ?? this.scope,
      householdId: householdId ?? this.householdId,
      periodMonth: periodMonth ?? this.periodMonth,
      currency: currency ?? this.currency,
      selectedCurrencies: selectedCurrencies ?? this.selectedCurrencies,
      financialMonthStartDay:
          financialMonthStartDay ?? this.financialMonthStartDay,
      isBootstrapCurrency: isBootstrapCurrency ?? this.isBootstrapCurrency,
      includeUpcomingRecurring:
          includeUpcomingRecurring ?? this.includeUpcomingRecurring,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PocketsScopeParams &&
        other.scope == scope &&
        other.householdId == householdId &&
        other.normalizedPeriodMonth == normalizedPeriodMonth &&
        other.normalizedCurrency == normalizedCurrency &&
        _sameStringList(
          other.normalizedSelectedCurrencies,
          normalizedSelectedCurrencies,
        ) &&
        other.normalizedFinancialMonthStartDay ==
            normalizedFinancialMonthStartDay &&
        other.isBootstrapCurrency == isBootstrapCurrency &&
        other.includeUpcomingRecurring == includeUpcomingRecurring;
  }

  @override
  int get hashCode => Object.hash(
    scope,
    householdId,
    normalizedPeriodMonth,
    normalizedCurrency,
    Object.hashAll(normalizedSelectedCurrencies ?? const <String>[]),
    normalizedFinancialMonthStartDay,
    isBootstrapCurrency,
    includeUpcomingRecurring,
  );
}

/// The scope that owns [currency]'s plan. A view of several currencies mixes
/// their Pockets and shows a converted total, so nothing is saved from it.
PocketsScopeParams nativePocketsScopeParams(
  PocketsScopeParams params, {
  required String currency,
  DateTime? periodMonth,
}) => params.normalizedSelectedCurrencies == null
    ? params
    : params.copyWith(
        currency: currency.trim().toUpperCase(),
        selectedCurrencies: const [],
        periodMonth: periodMonth,
        isBootstrapCurrency: false,
      );

PocketsScopeParams previousPocketsScopeParams(PocketsScopeParams params) {
  final currentMonth = financialCycleStartForDate(
    params.periodMonth ?? DateTime.now(),
    startDay: params.normalizedFinancialMonthStartDay,
  );
  return params.copyWith(
    periodMonth: previousFinancialCycleStart(
      currentMonth,
      startDay: params.normalizedFinancialMonthStartDay,
    ),
  );
}

Future<List<RecurringTransaction>> loadScopedRecurringTransactions({
  required String userId,
  required PocketsScopeType scope,
  required String? householdId,
  MonekoDatabase? localDatabase,
  int limit = 250,
}) async {
  if (scope != PocketsScopeType.personal &&
      (householdId == null || householdId.trim().isEmpty)) {
    return const <RecurringTransaction>[];
  }

  final localTransactions = <RecurringTransaction>[];
  final pendingRecurringIds = <String>{};
  final pendingDeletedRecurringIds = <String>{};
  if (localDatabase != null) {
    try {
      final localRows = await localDatabase.getRecurringTransactions(
        userId: userId,
        householdId: householdId,
        limit: limit,
      );
      localTransactions.addAll(
        localRows.map(recurringTransactionFromExpenseEntry),
      );
      final mutations = await localDatabase.getOutboxMutations();
      for (final mutation in mutations) {
        if (mutation.status == localMutationStatusSynced ||
            mutation.status == localMutationStatusCancelled) {
          continue;
        }
        if (mutation.operation == 'delete_recurring_transaction' ||
            mutation.operation == 'delete_recurring_template') {
          try {
            final payload = jsonDecode(mutation.payloadJson);
            final recurringId = payload is Map
                ? payload['recurringId']?.toString()
                : null;
            pendingDeletedRecurringIds.add(
              recurringId?.isNotEmpty == true
                  ? recurringId!
                  : mutation.entityId,
            );
          } catch (_) {
            pendingDeletedRecurringIds.add(mutation.entityId);
          }
          continue;
        }
        if (mutation.operation == 'update_recurring_expense' ||
            mutation.operation == 'update_recurring_income') {
          pendingRecurringIds.add(mutation.entityId);
          continue;
        }
        if (mutation.operation == 'create') {
          try {
            final payload = jsonDecode(mutation.payloadJson);
            final transaction = payload is Map ? payload['transaction'] : null;
            if (transaction is Map && transaction['is_recurring'] == true) {
              pendingRecurringIds.add(mutation.entityId);
            }
          } catch (_) {}
          continue;
        }
        if (!mutation.operation.contains('recurring_occurrence')) continue;
        try {
          final payload = jsonDecode(mutation.payloadJson);
          final requestBody = payload is Map ? payload['requestBody'] : null;
          final recurringId = requestBody is Map
              ? requestBody['recurringId']?.toString()
              : null;
          if (recurringId != null && recurringId.isNotEmpty) {
            pendingRecurringIds.add(recurringId);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  try {
    dynamic scopedQuery = supabase
        .from('expenses')
        .select(_recurringExpensesSelectFields)
        .eq('is_recurring', true)
        .isFilter('deleted_at', null)
        .isFilter('provider', null)
        .isFilter('bank_account_id', null);

    switch (scope) {
      case PocketsScopeType.personal:
        scopedQuery = scopedQuery
            .eq('user_id', userId)
            .isFilter('household_id', null);
        break;
      case PocketsScopeType.portfolio:
        scopedQuery = scopedQuery
            .eq('user_id', userId)
            .eq('household_id', householdId!);
        break;
      case PocketsScopeType.household:
        scopedQuery = scopedQuery.eq('household_id', householdId!);
        break;
    }

    final rows = await scopedQuery.order('date', ascending: false).limit(limit);
    final enrichedRows = await _enrichRecurringRowsWithSplitPayer(
      rows: rows.cast<Map<String, dynamic>>(),
    );
    final transactions = <RecurringTransaction>[];

    for (final item in enrichedRows) {
      try {
        transactions.add(RecurringTransaction.fromJson(item));
      } catch (error) {}
    }
    if (localTransactions.isEmpty ||
        (pendingRecurringIds.isEmpty && pendingDeletedRecurringIds.isEmpty)) {
      return transactions;
    }
    final localById = <String, RecurringTransaction>{
      for (final transaction in localTransactions)
        if (pendingRecurringIds.contains(transaction.id))
          transaction.id: transaction,
    };
    return <RecurringTransaction>[
      ...transactions
          .where(
            (transaction) =>
                !pendingDeletedRecurringIds.contains(transaction.id),
          )
          .map(
            (transaction) => localById.remove(transaction.id) ?? transaction,
          ),
      ...localById.values,
    ];
  } catch (_) {
    if (localTransactions.isNotEmpty) return localTransactions;
    rethrow;
  }
}

// CRITICAL: keep account_id in this recurring select.
// STRICT REQUIREMENT: wallet-scoped recurring transactions cannot be attached
// back to the correct wallet without account_id, and removing it reintroduces
// the "wallet recurring transactions are missing" regression.
const _recurringExpensesSelectFields =
    'id, date, category, category_icon_key, raw_text, merchant, merchant_id, merchant_structured_name, merchants(domain, logo_identifier), breakdown, source, amount_cents, '
    'currency, owner_type, privacy_scope, household_id, is_recurring, '
    'user_id, split_group_id, account_id, bank_account_id, provider, recurrence_rule, type, '
    'attachments, created_at, updated_at';

Future<List<Map<String, dynamic>>> _enrichRecurringRowsWithSplitPayer({
  required List<Map<String, dynamic>> rows,
}) async {
  final splitGroupIds = rows
      .map((row) => row['split_group_id'] as String?)
      .where((splitGroupId) => splitGroupId != null && splitGroupId.isNotEmpty)
      .cast<String>()
      .toSet()
      .toList(growable: false);

  if (splitGroupIds.isEmpty) {
    return rows;
  }

  try {
    final splitRows = await supabase
        .from('expense_split_groups')
        .select('id, payer_user_id')
        .inFilter('id', splitGroupIds);

    final splitPayerByGroupId = <String, String>{
      for (final row in splitRows.cast<Map<String, dynamic>>())
        if ((row['id'] as String?) != null &&
            (row['payer_user_id'] as String?) != null)
          (row['id'] as String): (row['payer_user_id'] as String),
    };

    return applySplitPayerToRecurringRows(
      rows: rows,
      splitPayerByGroupId: splitPayerByGroupId,
    );
  } catch (error) {
    return rows;
  }
}

@foundation.visibleForTesting
List<Map<String, dynamic>> applySplitPayerToRecurringRows({
  required List<Map<String, dynamic>> rows,
  required Map<String, String> splitPayerByGroupId,
}) {
  if (rows.isEmpty || splitPayerByGroupId.isEmpty) {
    return rows;
  }

  return rows
      .map((row) {
        final splitGroupId = row['split_group_id'] as String?;
        if (splitGroupId == null || splitGroupId.isEmpty) {
          return row;
        }

        final payerUserId = splitPayerByGroupId[splitGroupId];
        if (payerUserId == null || payerUserId.isEmpty) {
          return row;
        }

        final existingPayer = row['payer_user_id'] as String?;
        if (existingPayer != null && existingPayer.isNotEmpty) {
          return row;
        }

        return <String, dynamic>{...row, 'payer_user_id': payerUserId};
      })
      .toList(growable: false);
}

/// Recurring forecast rows the app itself adds to a Pocket month: none.
///
/// A scheduled occurrence is not an actual, so the client projection
/// ([projectRecurringTransactionsAsExpenseEntries] without unconfirmed
/// occurrences) is empty for every input. The Pocket month and detail reads
/// use this value directly instead of loading recurring series and their
/// occurrence ledgers to produce it. Forecasts that count toward a Pocket come
/// from the server (`projected_recurring_expenses` and the period members).
const List<ExpenseEntry> clientProjectedPocketMonthExpenses = <ExpenseEntry>[];

/// The server's `projected_recurring_expenses` rows of a month read, as
/// Pocket spending rows: one rule for every month, with or without actual
/// rows, and only when the read included forecasts (the recurring setting).
///
/// The server already leaves out occurrences that are confirmed or recorded
/// as an identical actual. An actual that the server has not seen yet (a
/// pending local row) replaces its forecast here by the same rules, so an
/// occurrence is never counted twice. Projected income never counts.
List<ExpenseEntry> pocketProjectedRecurringExpenses({
  required List<Map<String, dynamic>> rows,
  required Iterable<ExpenseEntry> actualExpenses,
}) {
  if (rows.isEmpty) return const <ExpenseEntry>[];
  final projected = [
    for (final row in rows)
      if ((row['type'] as String? ?? 'expense').trim().toLowerCase() !=
          'income')
        ExpenseEntry.fromJson(row).copyWith(isRecurring: false),
  ];
  return dedupeProjectedRecurringExpenseEntries(
    projectedExpenses: projected,
    actualExpenses: actualExpenses.toList(growable: false),
  );
}

List<Map<String, dynamic>> _projectedRecurringRowsOf(
  Iterable<Map<String, dynamic>> payloads,
) => payloads
    .expand(
      (payload) =>
          (payload['projected_recurring_expenses'] as List?) ?? const [],
    )
    .whereType<Map>()
    .map((row) => Map<String, dynamic>.from(row))
    .toList(growable: false);

Future<List<ExpenseEntry>> loadProjectedPocketMonthExpenses({
  required String userId,
  required PocketsScopeType scope,
  required String? householdId,
  required DateTime monthStart,
  int financialMonthStartDay = 1,
  required String selectedCurrency,
  List<String>? selectedCurrencies,
  required bool includeUpcomingRecurring,
  required List<ExpenseEntry> actualExpenses,
  MonekoDatabase? localDatabase,
  Iterable<RecurringTransaction>? scopedRecurringTransactions,
  Iterable<ExpenseEntry> confirmedOccurrenceSuppressionEntries =
      const <ExpenseEntry>[],
}) async {
  // Unconfirmed recurring occurrences are not Pocket spending (owner rule
  // 2026-12-17); callers pass includeUpcomingRecurring = false.
  if (!includeUpcomingRecurring) {
    return const <ExpenseEntry>[];
  }

  final recurringTransactions =
      scopedRecurringTransactions?.toList(growable: false) ??
      await loadScopedRecurringTransactions(
        userId: userId,
        scope: scope,
        householdId: householdId,
        localDatabase: localDatabase,
      );
  if (recurringTransactions.isEmpty) {
    return const <ExpenseEntry>[];
  }

  final normalizedSelectedCurrencies = normalizePocketSelectedCurrencies(
    selectedCurrencies,
  );
  final periodEnd = calendarDay(
    nextFinancialCycleStart(monthStart, startDay: financialMonthStartDay),
    -1,
  );
  final projectedExpenses =
      projectRecurringTransactionsAsExpenseEntries(
            recurringTransactions: recurringTransactions
                .where(
                  (transaction) => transaction.type.toLowerCase() == 'expense',
                )
                .toList(growable: false),
            // CRITICAL: project for the viewed month, not "from now forward".
            // STRICT REQUIREMENT: this is what fixes the April 1 recurring item still
            // appearing in April even when the recurring rule is created or edited on
            // April 3.
            rangeStart: monthStart,
            rangeEnd: periodEnd,
            selectedCurrency: normalizedSelectedCurrencies == null
                ? selectedCurrency
                : null,
            selectedCurrencies: normalizedSelectedCurrencies,
          )
          .where((expense) {
            return _allowsPocketExpenseCurrency(
              expense,
              selectedCurrency,
              normalizedSelectedCurrencies,
            );
          })
          .toList(growable: false);

  return dedupeProjectedRecurringExpenseEntries(
    projectedExpenses: projectedExpenses,
    actualExpenses: [
      ...actualExpenses,
      ...confirmedOccurrenceSuppressionEntries,
    ],
  );
}

@foundation.visibleForTesting
List<ExpenseEntry> filterPocketActualExpenses(Iterable<ExpenseEntry> expenses) {
  return expenses
      .where((expense) => expense.effectiveSpendingMultiplier != 0)
      .toList(growable: false);
}

@foundation.visibleForTesting
Map<String, double> calculatePocketCategorySpendingTotals(
  Iterable<ExpenseEntry> expenses,
) {
  final totals = <String, double>{};
  for (final expense in expenses) {
    final category = (expense.category ?? 'uncategorized').trim().toLowerCase();
    totals.update(
      category,
      (total) => total + expense.spendingEffect,
      ifAbsent: () => expense.spendingEffect,
    );
  }
  return totals;
}

bool shouldLoadLocalPocketExpenseOverlaySyncStatus(String syncStatus) {
  return syncStatus == localSyncStatusLocal ||
      syncStatus == localSyncStatusSynced;
}

@foundation.visibleForTesting
List<ExpenseEntry> resolveInMemoryPocketOverlayExpenses({
  required PocketsScopeType scopeType,
  required String? householdId,
  required DateTime monthStart,
  int financialMonthStartDay = 1,
  required String selectedCurrency,
  List<String>? selectedCurrencies,
  required Iterable<ExpenseEntry> personalExpenses,
  required Map<String, List<ExpenseEntry>> householdExpensesByHouseholdId,
}) {
  final source = switch (scopeType) {
    PocketsScopeType.personal => personalExpenses,
    PocketsScopeType.portfolio || PocketsScopeType.household =>
      householdId == null || householdId.trim().isEmpty
          ? const <ExpenseEntry>[]
          : householdExpensesByHouseholdId[householdId] ??
                const <ExpenseEntry>[],
  };
  final periodEndExclusive = nextFinancialCycleStart(
    monthStart,
    startDay: financialMonthStartDay,
  );
  return filterPocketActualExpenses(source)
      .where((expense) {
        if (!expense.id.startsWith('optimistic_')) return false;
        if (expense.date.isBefore(monthStart) ||
            !expense.date.isBefore(periodEndExclusive)) {
          return false;
        }
        return _allowsPocketExpenseCurrency(
          expense,
          selectedCurrency,
          selectedCurrencies,
        );
      })
      .toList(growable: false);
}

List<ExpenseEntry> _mergeUniquePocketExpenses(
  Iterable<ExpenseEntry> base,
  Iterable<ExpenseEntry> overlay,
) {
  final seen = <String>{};
  final identityIndexes = <String, int>{};
  final merged = <ExpenseEntry>[];

  for (final entry in [...base, ...overlay]) {
    if (entry.id.isEmpty || !seen.add(entry.id)) continue;

    final keys = _pocketExpenseIdentityKeys(entry);
    final existingIndex = keys
        .map((key) => identityIndexes[key])
        .whereType<int>()
        .firstOrNull;
    if (existingIndex != null) {
      final existing = merged[existingIndex];
      if (_isOptimisticPocketExpenseId(existing.id) !=
          _isOptimisticPocketExpenseId(entry.id)) {
        if (!_isOptimisticPocketExpenseId(entry.id)) {
          merged[existingIndex] = entry;
        }
        for (final key in keys) {
          identityIndexes[key] = existingIndex;
        }
        continue;
      }
    }

    for (final key in keys) {
      identityIndexes[key] = merged.length;
    }
    merged.add(entry);
  }

  return merged;
}

bool _isOptimisticPocketExpenseId(String id) => id.startsWith('optimistic_');

Set<String> _pocketExpenseIdentityKeys(ExpenseEntry entry) {
  final idempotencyKey = entry.idempotencyKey?.trim();
  return {
    entry.id,
    ..._pocketExpenseAliasIds(entry),
    if (idempotencyKey != null && idempotencyKey.isNotEmpty)
      'idempotency:$idempotencyKey',
  };
}

Set<String> _pocketExpenseAliasIds(ExpenseEntry entry) {
  final recordId = entry.clientRecordId?.trim();
  final key = entry.idempotencyKey?.trim();
  return {
    if (recordId != null && recordId.isNotEmpty) recordId,
    if (key?.startsWith('mobile:optimistic_') == true)
      key!.substring('mobile:'.length),
  };
}

Set<String> _pocketExpenseAppliedKeys(ExpenseEntry entry) => {
  entry.id,
  for (final alias in _pocketExpenseAliasIds(entry)) 'alias:$alias',
};

@foundation.visibleForTesting
PocketsState applyLocalPocketExpenseOverlay({
  required PocketsState state,
  required Iterable<ExpenseEntry> expenses,
  List<String>? selectedCurrencies,
  CurrencyRateTable? rates,
  Set<String> explicitOnlyExpenseIds = const {},
}) {
  if (expenses.isEmpty) return state;

  final dedupedExpenses = _mergeUniquePocketExpenses(
    const <ExpenseEntry>[],
    expenses,
  );
  if (dedupedExpenses.isEmpty) return state;

  final monthStart = state.periodMonth;
  final periodEndExclusive = nextFinancialCycleStart(
    monthStart,
    startDay: state.financialMonthStartDay,
  );
  final selectedCurrency = state.currency.trim().toUpperCase();
  final existingOverlayIds = state.localOverlayExpenseIds;
  final overlay = filterPocketActualExpenses(dedupedExpenses)
      .where((expense) {
        if (expense.id.isEmpty ||
            existingOverlayIds.contains(expense.id) ||
            (_isOptimisticPocketExpenseId(expense.id)
                ? existingOverlayIds.contains('alias:${expense.id}')
                : _pocketExpenseAliasIds(
                    expense,
                  ).any(existingOverlayIds.contains))) {
          return false;
        }
        if (expense.date.isBefore(monthStart) ||
            !expense.date.isBefore(periodEndExclusive)) {
          return false;
        }
        return _allowsPocketExpenseCurrency(
          expense,
          selectedCurrency,
          selectedCurrencies,
        );
      })
      .toList(growable: false);

  if (overlay.isEmpty) return state;

  // An assignment changes category matching, never whether an actual expense
  // counts in the monthly total.
  final categoryOverlay = overlay.where(
    (expense) => !explicitOnlyExpenseIds.contains(expense.id),
  );
  final hasMultiCurrencySelection =
      normalizePocketSelectedCurrencies(selectedCurrencies) != null;
  // Pockets V2: assignment- and currency-aware Pockets are recomputed by the
  // full V2 path; never apply category-only arithmetic to them here.
  final decidedPocketIds = state.assignmentIndex.pocketIdsWithDecisions;
  final v2PocketIds = <String>{
    for (final pocket in [...state.saved, ...state.editing])
      if (pocket.usesV2Calculation ||
          decidedPocketIds.contains(pocket.rolloverGroupId))
        pocket.id,
  };
  final spentByEnvelopeId = hasMultiCurrencySelection
      ? calculatePocketNativeSpentByEnvelopeId(
          pockets: state.editing
              .where((pocket) => !v2PocketIds.contains(pocket.id))
              .toList(growable: false),
          categoriesByEnvelopeId: state.envelopeCategories,
          expenses: categoryOverlay,
        )
      : <String, double>{};
  final aggregateSpentByEnvelopeId = <String, double>{};
  final aggregateOverlaySpend = overlay.fold<double>(0, (sum, expense) {
    return sum +
        _pocketExpenseAmountInCurrency(
          expense,
          selectedCurrency,
          rates ?? _fallbackPocketCurrencyRates,
        );
  });
  final linkedCategories = <String>{};
  for (final entry in state.envelopeCategories.entries) {
    final envelopeId = entry.key;
    final isV2Pocket = v2PocketIds.contains(envelopeId);
    for (final category in entry.value) {
      final normalizedCategory = category.trim().toLowerCase();
      if (normalizedCategory.isEmpty) continue;
      linkedCategories.add(normalizedCategory);
      if (isV2Pocket) continue;
      for (final expense in categoryOverlay) {
        final expenseCategory = (expense.category ?? '').trim().toLowerCase();
        if (expenseCategory == normalizedCategory) {
          final amount = _pocketExpenseAmountInCurrency(
            expense,
            selectedCurrency,
            rates ?? _fallbackPocketCurrencyRates,
          );
          aggregateSpentByEnvelopeId.update(
            envelopeId,
            (current) => current + amount,
            ifAbsent: () => amount,
          );
          if (!hasMultiCurrencySelection) {
            spentByEnvelopeId.update(
              envelopeId,
              (current) => current + amount,
              ifAbsent: () => amount,
            );
          }
        }
      }
    }
  }

  List<PocketEnvelope> addOverlaySpend(List<PocketEnvelope> pockets) {
    return pockets
        .map((pocket) {
          final extraSpent = spentByEnvelopeId[pocket.id] ?? 0;
          if (extraSpent == 0) return pocket;
          return pocket.copyWith(spent: pocket.spent + extraSpent);
        })
        .toList(growable: false);
  }

  final uncategorizedByCategory = <String, UncategorizedCategory>{
    for (final item in state.uncategorized) item.category: item,
  };
  final uncategorizedExpenses = state.uncategorizedExpenses.map(
    (key, value) => MapEntry(key, value.toList(growable: true)),
  );
  var unallocatedOverlaySpend = 0.0;

  for (final expense in categoryOverlay) {
    // V2 unassigned lists come from the server; pending rows join them after
    // sync while Pocket spending already reflects them.
    if (v2PocketIds.isNotEmpty) break;
    final category = (expense.category ?? 'uncategorized').trim().toLowerCase();
    final key = category.isEmpty ? 'uncategorized' : category;
    if (linkedCategories.contains(key)) continue;

    final amount = _pocketExpenseAmountInCurrency(
      expense,
      selectedCurrency,
      rates ?? _fallbackPocketCurrencyRates,
    );
    unallocatedOverlaySpend += amount;
    final previous = uncategorizedByCategory[key];
    uncategorizedByCategory[key] = UncategorizedCategory(
      category: key,
      amount: (previous?.amount ?? 0) + amount,
    );
    uncategorizedExpenses
        .putIfAbsent(key, () => <Map<String, dynamic>>[])
        .add(expense.toJson());
  }

  final overlaid = state.copyWith(
    saved: addOverlaySpend(state.saved),
    editing: addOverlaySpend(state.editing),
    aggregateTotalSpent: state.aggregateTotalSpent == null
        ? null
        : state.aggregateTotalSpent! + aggregateOverlaySpend,
    aggregateSpentByEnvelopeId: {
      ...state.aggregateSpentByEnvelopeId,
      for (final entry in aggregateSpentByEnvelopeId.entries)
        entry.key:
            (state.aggregateSpentByEnvelopeId[entry.key] ?? 0) + entry.value,
    },
    unallocatedSpend: state.unallocatedSpend + unallocatedOverlaySpend,
    uncategorized: uncategorizedByCategory.values.toList(growable: false),
    uncategorizedExpenses: uncategorizedExpenses.map(
      (key, value) => MapEntry(key, value.toList(growable: false)),
    ),
    localOverlayExpenseIds: {
      ...existingOverlayIds,
      ...overlay.expand(_pocketExpenseAppliedKeys),
    },
  );
  // A just-included pending create must not rejoin the unassigned rows
  // before the reload marks its Pocket as V2.
  return withoutIncludedUnassignedExpenses(overlaid);
}

/// Pockets V2: an expense with an explicit include decision belongs to a
/// Pocket, so it leaves the unassigned list as soon as the decision is made;
/// the server list catches up after sync. Its category total drops by the
/// row's `amount_cents` (exactly what the server summed) and a category with
/// nothing left disappears. A removal that leaves an expense in no Pocket
/// shows after sync, because only the server sees every Pocket of the Space
/// in every currency.
/// Client-derived key on V2 unassigned rows: the row amount in the view's
/// display currency, converted exactly like the category totals.
const pocketUnassignedDisplayCentsKey = 'pocket_display_amount_cents';

@foundation.visibleForTesting
PocketsState withoutIncludedUnassignedExpenses(PocketsState state) {
  if (state.uncategorizedExpenses.isEmpty || state.assignments.isEmpty) {
    return state;
  }
  final index = state.assignmentIndex;
  final included = <String>{
    for (final assignment in state.assignments)
      if (index.stateFor(assignment.expenseId, assignment.pocketId) ==
          PocketAssignmentState.include)
        assignment.expenseId,
  };
  if (included.isEmpty) return state;
  final removedCentsByCategory = <String, double>{};
  final remaining = <String, List<Map<String, dynamic>>>{};
  for (final entry in state.uncategorizedExpenses.entries) {
    final kept = <Map<String, dynamic>>[];
    for (final row in entry.value) {
      if (included.contains(row['id']?.toString())) {
        final cents =
            (row[pocketUnassignedDisplayCentsKey] as num?) ??
            (row['amount_cents'] as num?) ??
            0;
        removedCentsByCategory[entry.key] =
            (removedCentsByCategory[entry.key] ?? 0) + cents.toDouble();
      } else {
        kept.add(row);
      }
    }
    if (kept.isNotEmpty) remaining[entry.key] = kept;
  }
  if (removedCentsByCategory.isEmpty) return state;
  final removedTotalCents = removedCentsByCategory.values.fold<double>(
    0,
    (sum, cents) => sum + cents,
  );
  return state.copyWith(
    uncategorized: [
      for (final total in state.uncategorized)
        if (!removedCentsByCategory.containsKey(total.category))
          total
        else if (remaining.containsKey(total.category))
          UncategorizedCategory(
            category: total.category,
            amount:
                (total.amount * 100 - removedCentsByCategory[total.category]!) /
                100.0,
          ),
    ],
    uncategorizedExpenses: remaining,
    unallocatedSpend: math.max(
      0.0,
      state.unallocatedSpend - removedTotalCents / 100.0,
    ),
  );
}

@foundation.visibleForTesting
PocketsState rebuildPocketSpendingFromLocalFeed({
  required PocketsState state,
  required Iterable<ExpenseEntry> expenses,
  required bool isComplete,
  Iterable<ExpenseEntry> projectedExpenses = const [],
  List<String>? selectedCurrencies,
  CurrencyRateTable? rates,
  Set<String> explicitOnlyExpenseIds = const {},
}) {
  // An empty partial cache must never erase an authoritative RPC amount.
  if (!isComplete) return state;
  final actualExpenses = expenses
      .where((entry) => !entry.isRecurring)
      .toList(growable: false);
  if (actualExpenses.isEmpty && state.localOverlayExpenseIds.isEmpty) {
    return state;
  }
  final decidedPocketIds = state.assignmentIndex.pocketIdsWithDecisions;
  final v2PocketIds = <String>{
    for (final pocket in [...state.saved, ...state.editing])
      if (pocket.usesV2Calculation ||
          decidedPocketIds.contains(pocket.rolloverGroupId))
        pocket.id,
  };
  final hasV2Pockets = v2PocketIds.isNotEmpty;
  PocketEnvelope resetLegacy(PocketEnvelope pocket) =>
      v2PocketIds.contains(pocket.id) ? pocket : pocket.copyWith(spent: 0);
  final base = state.copyWith(
    saved: state.saved.map(resetLegacy).toList(),
    editing: state.editing.map(resetLegacy).toList(),
    aggregateTotalSpent: 0,
    aggregateSpentByEnvelopeId: {
      for (final entry in state.aggregateSpentByEnvelopeId.entries)
        if (v2PocketIds.contains(entry.key)) entry.key: entry.value,
    },
    unallocatedSpend: hasV2Pockets ? state.unallocatedSpend : 0,
    uncategorized: hasV2Pockets ? state.uncategorized : const [],
    uncategorizedExpenses: hasV2Pockets
        ? state.uncategorizedExpenses
        : const {},
    localOverlayExpenseIds: const {},
  );
  final updated = applyLocalPocketExpenseOverlay(
    state: base,
    expenses: [...actualExpenses, ...projectedExpenses],
    selectedCurrencies: selectedCurrencies,
    rates: rates,
    explicitOnlyExpenseIds: explicitOnlyExpenseIds,
  );
  if (hasV2Pockets) {
    return updated.copyWith(unallocatedSpend: state.unallocatedSpend);
  }
  return updated.copyWith(
    unallocatedSpend: math.max(
      0.0,
      updated.totalSpent -
          updated.aggregateSpentByEnvelopeId.values.fold<double>(
            0,
            (sum, amount) => sum + amount,
          ),
    ),
  );
}

/// Pockets V2 spending of one Pocket instance, in its native cents.
///
/// Base-currency Pockets without explicit inclusions are recomputed exactly
/// like the server (explicit exclusion, automatic category match) over the
/// same actual rows plus pending local rows and the server forecast rows, so
/// offline edits and pending decisions show immediately. Pockets that auto-add
/// all currencies, or that have explicit inclusions (which count in any
/// currency, and may not be loaded locally), keep the server's
/// transaction-date conversion as the base and only add local estimates for
/// pending decisions and offline creates; a missing rate adds nothing.
@foundation.visibleForTesting
int resolveV2PocketSpend({
  required Map<String, dynamic> envelopeRow,
  required Set<String> categories,
  required List<ExpenseEntry> nativeExpenses,
  List<Map<String, dynamic>> projectedRows = const [],
  required Set<String> pendingLocalExpenseIds,
  required PocketAssignmentIndex assignments,
  required PocketAssignmentIndex serverAssignments,
  required Map<String, double> rates,
  // Server value plus pending changes even for a base Pocket without
  // inclusions (an incomplete local feed, or a locally promoted Pocket).
  bool deltaOnly = false,
  // Reports each pending foreign contribution: estimated with today's rates,
  // or missing (still a member, not counted).
  void Function({required bool missing})? onPendingConversion,
}) {
  final pocketId =
      envelopeRow['rollover_group_id']?.toString() ??
      envelopeRow['pocket_id']?.toString();
  final pocketCurrency = (envelopeRow['currency'] as String? ?? '')
      .trim()
      .toUpperCase();
  final tracksAll = envelopeRow['currency_tracking'] == 'all';
  final normalizedCategories = {
    for (final category in categories)
      if (category.trim().isNotEmpty) category.trim().toLowerCase(),
  };

  PocketMembership? membership(
    ExpenseEntry expense,
    PocketAssignmentIndex index,
  ) => resolvePocketMembership(
    expenseId: expense.id,
    isProjected: expense.isRecurring,
    category: expense.category,
    expenseCurrency: expense.currency ?? pocketCurrency,
    pocketId: pocketId,
    pocketCurrency: pocketCurrency,
    tracksAllCurrencies: tracksAll,
    pocketCategories: normalizedCategories,
    assignments: index,
    nullCategoryKey: 'uncategorized',
  );

  int signedCents(ExpenseEntry expense) =>
      (expense.spendingEffect * 100).round();

  final hasInclusions =
      pocketId != null &&
      (assignments.pocketIdsWithInclusions.contains(pocketId) ||
          serverAssignments.pocketIdsWithInclusions.contains(pocketId));
  if (!deltaOnly && !tracksAll && !hasInclusions) {
    var total = 0;
    for (final expense in nativeExpenses) {
      if (membership(expense, assignments) != null) {
        total += signedCents(expense);
      }
    }
    for (final row in projectedRows) {
      final projectedMember = resolvePocketMembership(
        expenseId: null,
        isProjected: true,
        category: row['category'] as String?,
        expenseCurrency: (row['currency'] as String?) ?? pocketCurrency,
        pocketId: pocketId,
        pocketCurrency: pocketCurrency,
        tracksAllCurrencies: false,
        pocketCategories: normalizedCategories,
        assignments: PocketAssignmentIndex.empty,
        nullCategoryKey: 'uncategorized',
      );
      if (projectedMember != null) {
        total += ((row['amount_cents'] as num?)?.toInt() ?? 0).abs();
      }
    }
    return total;
  }

  var total = (envelopeRow['spent_cents'] as num?)?.toInt() ?? 0;
  for (final expense in nativeExpenses) {
    final isLocalCreate =
        pendingLocalExpenseIds.contains(expense.id) &&
        _isOptimisticPocketExpenseId(expense.id);
    // A pending decision here, or one elsewhere that moved the expense out
    // of this Pocket (an inclusion in another Pocket, a restore).
    final hasPendingDecision =
        pocketId != null &&
        (assignments.isPending(expense.id, pocketId) ||
            assignments.stateFor(expense.id, pocketId) !=
                serverAssignments.stateFor(expense.id, pocketId));
    // Restoring automatic tracking (or a new explicit-only save) changes
    // automatic matching for every Pocket.
    final hasPendingPolicyChange =
        assignments.isExplicitOnly(expense.id) !=
        serverAssignments.isExplicitOnly(expense.id);
    if (!isLocalCreate && !hasPendingDecision && !hasPendingPolicyChange) {
      continue;
    }
    final after = membership(expense, assignments) != null;
    final before = isLocalCreate
        ? false
        : membership(expense, serverAssignments) != null;
    if (after == before) continue;
    final fromCurrency = (expense.currency ?? pocketCurrency)
        .trim()
        .toUpperCase();
    final estimate = estimatePocketContributionCents(
      amountCents: signedCents(expense),
      fromCurrency: fromCurrency,
      toCurrency: pocketCurrency,
      rates: rates,
    );
    if (fromCurrency != pocketCurrency && after) {
      onPendingConversion?.call(missing: estimate == null);
    }
    if (estimate == null) continue;
    total += after ? estimate : -estimate;
  }
  return total;
}

/// Pockets V2 spending between backend reads. A V2 Pocket that counts
/// explicit inclusions or other currencies is its server spend plus local
/// estimates for pending creates and pending decisions (the backend read's
/// delta rule), so an expense added to a Pocket shows at once, also offline.
/// Other Pockets keep their last computed value, and so does a Pocket whose
/// pending decision just left the outbox (synced or rejected) until the
/// backend read that follows reconciles it. A missing exchange rate adds
/// nothing; the next backend read replaces every value.
@foundation.visibleForTesting
PocketsState applyLocalV2PocketSpend({
  required PocketsState state,
  required List<ExpenseEntry> expenses,
  required List<PocketAssignment> pendingAssignments,
  required Map<String, double> rates,
  List<PocketMembershipPolicy> pendingPolicies = const [],
  List<String>? selectedCurrencies,
  Map<String, int> cancelledRevisions = const {},
  bool legacyCategorySpendIsProjected = false,
  // The cycle contains an explicit-only expense: every Pocket is computed
  // with the membership rules, like the server.
  bool promoteEveryPocket = false,
}) {
  final confirmed = [
    for (final assignment in state.assignments)
      if (!assignment.isPending) assignment,
  ];
  String key(PocketAssignment assignment) =>
      '${assignment.expenseId}|${assignment.pocketId}';
  final pendingKeys = {for (final item in pendingAssignments) key(item)};
  bool wasCancelled(String expenseId, int? revision) =>
      revision != null && cancelledRevisions[expenseId] == revision;
  final cancelledPocketIds = {
    for (final assignment in state.assignments)
      if (assignment.isPending &&
          wasCancelled(assignment.expenseId, assignment.revision))
        assignment.pocketId,
  };
  final settling = [
    for (final assignment in state.assignments)
      if (assignment.isPending &&
          !pendingKeys.contains(key(assignment)) &&
          !wasCancelled(assignment.expenseId, assignment.revision))
        assignment,
  ];
  final expenseById = {for (final expense in expenses) expense.id: expense};
  // Keep a just-settled inclusion in the projection until the next server
  // read. If we have its expense, the same Pocket can accept another local
  // addition without waiting for that read.
  final settlingInclusions = settling
      .where(
        (item) =>
            item.state == PocketAssignmentState.include &&
            expenseById.containsKey(item.expenseId),
      )
      .toSet();
  final settlingPocketIds = {
    for (final item in settling)
      if (!settlingInclusions.contains(item)) item.pocketId,
  };
  final confirmedPolicies = [
    for (final policy in state.membershipPolicies)
      if (!policy.isPending) policy,
  ];
  final pendingPolicyIds = {for (final item in pendingPolicies) item.expenseId};
  final settlingPolicies = [
    for (final policy in state.membershipPolicies)
      if (policy.isPending &&
          !pendingPolicyIds.contains(policy.expenseId) &&
          !wasCancelled(policy.expenseId, policy.revision))
        policy,
  ];
  // Settling entries stay until the backend read that follows replaces the
  // whole list; nothing accumulates across overlays.
  final assignments = [...confirmed, ...settling, ...pendingAssignments];
  final policies = [
    ...confirmedPolicies,
    ...settlingPolicies,
    ...pendingPolicies,
  ];
  final index = PocketAssignmentIndex.from(
    [...confirmed, ...settlingInclusions, ...pendingAssignments],
    policies: [...confirmedPolicies, ...pendingPolicies],
  );
  final serverIndex = PocketAssignmentIndex.from(
    confirmed,
    policies: confirmedPolicies,
  );
  // A policy that just left the outbox (synced or rejected) may still change
  // automatic membership: the Pockets its expense can affect keep their
  // value until the backend read that follows.
  bool settlingPolicyAffects(PocketEnvelope pocket, String pocketId) {
    for (final policy in settlingPolicies) {
      final expense = expenseById[policy.expenseId];
      if (expense == null) return true;
      if (index.stateFor(policy.expenseId, pocketId) !=
              PocketAssignmentState.automatic ||
          serverIndex.stateFor(policy.expenseId, pocketId) !=
              PocketAssignmentState.automatic) {
        return true;
      }
      final category = (expense.category ?? 'uncategorized')
          .trim()
          .toLowerCase();
      if ((state.envelopeCategories[pocket.id] ?? const <String>[]).any(
        (candidate) => candidate.trim().toLowerCase() == category,
      )) {
        return true;
      }
    }
    return false;
  }

  // A pending explicit choice or restore changes automatic matching in every
  // Pocket, also in Pockets without inclusions.
  final localExplicitOnly = index.explicitOnlyExpenseIds;
  final serverExplicitOnly = serverIndex.explicitOnlyExpenseIds;
  final hasPendingExplicitChange =
      localExplicitOnly.length != serverExplicitOnly.length ||
      !localExplicitOnly.containsAll(serverExplicitOnly);
  final previousIndex = cancelledPocketIds.isEmpty
      ? null
      : state.assignmentIndex;

  final displayCurrency = state.currency.trim().toUpperCase();
  final expenseIds = expenseById.keys.toSet();
  final pendingExplicitCreates = {
    for (final policy in pendingPolicies)
      if (policy.isExplicitOnly &&
          _isOptimisticPocketExpenseId(policy.expenseId))
        policy.expenseId,
  };
  final countedExpenseIds = {...state.localOverlayExpenseIds};
  var aggregateTotalSpent = state.aggregateTotalSpent;
  if (aggregateTotalSpent != null) {
    for (final policy in pendingPolicies) {
      final expense = expenseById[policy.expenseId];
      if (!policy.isExplicitOnly ||
          policy.isHeld ||
          expense == null ||
          !_isOptimisticPocketExpenseId(expense.id) ||
          !index.isExplicitOnly(expense.id) ||
          _pocketExpenseAppliedKeys(expense).any(countedExpenseIds.contains) ||
          !_allowsPocketExpenseCurrency(
            expense,
            displayCurrency,
            selectedCurrencies,
          )) {
        continue;
      }
      final cents = estimatePocketContributionCents(
        amountCents: (expense.spendingEffect * 100).round(),
        fromCurrency: expense.currency ?? displayCurrency,
        toCurrency: displayCurrency,
        rates: rates,
      );
      if (cents == null) continue;
      aggregateTotalSpent = aggregateTotalSpent! + cents / 100.0;
      countedExpenseIds.addAll(_pocketExpenseAppliedKeys(expense));
    }
  }
  final aggregateById = Map<String, double>.of(
    state.aggregateSpentByEnvelopeId,
  );
  final spentCentsById = <String, int>{};
  final pendingFxById = <String, ({int missing, int estimated})>{};

  int? localSpendCents(PocketEnvelope pocket) {
    final pocketId = pocket.rolloverGroupId;
    final base = pocket.serverSpentCents;
    if (pocketId == null ||
        base == null ||
        settlingPocketIds.contains(pocketId) ||
        settlingPolicyAffects(pocket, pocketId)) {
      return null;
    }
    final countsBeyondCategories =
        pocket.tracksAllCurrencies ||
        index.pocketIdsWithInclusions.contains(pocketId) ||
        serverIndex.pocketIdsWithInclusions.contains(pocketId);
    final categories = {
      for (final category
          in state.envelopeCategories[pocket.id] ?? const <String>[])
        category.trim().toLowerCase(),
    };
    final changesCategorySpend =
        (pocket.usesV2Calculation || !legacyCategorySpendIsProjected) &&
        (hasPendingExplicitChange || previousIndex != null) &&
        expenses.any(
          (expense) =>
              !pendingExplicitCreates.contains(expense.id) &&
              (index.isExplicitOnly(expense.id) !=
                      serverIndex.isExplicitOnly(expense.id) ||
                  (previousIndex != null &&
                      cancelledRevisions.containsKey(expense.id) &&
                      previousIndex.isExplicitOnly(expense.id) !=
                          index.isExplicitOnly(expense.id))) &&
              (expense.currency ?? pocket.currency).trim().toUpperCase() ==
                  pocket.currency.trim().toUpperCase() &&
              categories.contains(
                (expense.category ?? 'uncategorized').trim().toLowerCase(),
              ),
        );
    // A promoted cycle: a Pocket the server already computes with the
    // membership rules, or one that now counts an inclusion, follows its
    // server value plus pending changes. A locally legacy Pocket keeps the
    // local feed recomputation, which already leaves explicit-only expenses
    // out and includes pending edits.
    if (!cancelledPocketIds.contains(pocketId) &&
        !countsBeyondCategories &&
        !changesCategorySpend &&
        !((promoteEveryPocket || hasPendingExplicitChange) &&
            pocket.usesV2Calculation)) {
      return null;
    }
    if (!cancelledPocketIds.contains(pocketId) &&
        !promoteEveryPocket &&
        !pocket.usesV2Calculation &&
        !changesCategorySpend &&
        !index.pocketIdsWithInclusions.contains(pocketId)) {
      return null;
    }
    var missingCount = 0;
    var estimatedCount = 0;
    final cents = resolveV2PocketSpend(
      envelopeRow: {
        'rollover_group_id': pocketId,
        'currency': pocket.currency,
        'currency_tracking': pocket.currencyTracking,
        'spent_cents': base,
      },
      categories: categories,
      nativeExpenses: expenses,
      pendingLocalExpenseIds: expenseIds,
      assignments: index,
      serverAssignments: serverIndex,
      rates: rates,
      deltaOnly: true,
      onPendingConversion: ({required bool missing}) {
        if (missing) {
          missingCount++;
        } else {
          estimatedCount++;
        }
      },
    );
    pendingFxById[pocket.id] = (
      missing: missingCount,
      estimated: estimatedCount,
    );
    return cents;
  }

  PocketEnvelope apply(PocketEnvelope pocket) {
    final cents = spentCentsById[pocket.id] ?? localSpendCents(pocket);
    if (cents == null) return pocket;
    final previousCents = (pocket.spent * 100).round();
    if (!spentCentsById.containsKey(pocket.id)) {
      spentCentsById[pocket.id] = cents;
      final difference = estimatePocketContributionCents(
        amountCents: cents - previousCents,
        fromCurrency: pocket.currency,
        toCurrency: displayCurrency,
        rates: rates,
      );
      final previousAggregate = aggregateById[pocket.id];
      if (difference != null && difference != 0 && previousAggregate != null) {
        aggregateById[pocket.id] = previousAggregate + difference / 100.0;
      }
    }
    final fx = pendingFxById[pocket.id];
    final unchanged =
        cents == previousCents &&
        (fx == null ||
            (fx.missing == pocket.pendingFxMissingCount &&
                fx.estimated == pocket.pendingFxEstimatedCount));
    return unchanged
        ? pocket
        : pocket.copyWith(
            spent: cents / 100.0,
            pendingFxMissingCount: fx?.missing,
            pendingFxEstimatedCount: fx?.estimated,
          );
  }

  final saved = state.saved.map(apply).toList(growable: false);
  final editing = state.editing.map(apply).toList(growable: false);
  return withoutIncludedUnassignedExpenses(
    state.copyWith(
      saved: saved,
      editing: editing,
      aggregateSpentByEnvelopeId: aggregateById,
      aggregateTotalSpent: aggregateTotalSpent,
      localOverlayExpenseIds: countedExpenseIds,
      assignments: assignments,
      membershipPolicies: policies,
    ),
  );
}

/// Expenses of one cycle and scope that pending Pocket decisions refer to,
/// read by id in any currency, so an explicit inclusion counts before it
/// syncs even when the currency filter left it out.
@foundation.visibleForTesting
Future<List<ExpenseEntry>> loadPocketDecisionExpenses(
  MonekoDatabase database, {
  required List<PocketAssignment> pendingAssignments,
  required Set<String> knownExpenseIds,
  required String? householdId,
  required DateTime monthStart,
  required DateTime monthEnd,
  // Expenses whose membership policy is changing (restore or settling).
  Iterable<String> policyExpenseIds = const [],
  Map<String, ExpenseEntry> spendSnapshots = const {},
  Set<String> tombstonedExpenseIds = const {},
}) async {
  final result = <ExpenseEntry>[];
  final seen = {...knownExpenseIds};
  for (final expenseId in {
    for (final assignment in pendingAssignments) assignment.expenseId,
    ...policyExpenseIds,
  }) {
    if (!seen.add(expenseId) || tombstonedExpenseIds.contains(expenseId)) {
      continue;
    }
    final expense =
        await database.getTransactionByIdOrClientRecordId(expenseId) ??
        spendSnapshots[expenseId];
    if (expense == null) continue;
    final expenseHouseholdId = expense.householdId?.trim();
    final isOtherRow = expense.id != expenseId && seen.contains(expense.id);
    if (isOtherRow ||
        tombstonedExpenseIds.contains(expense.id) ||
        expense.effectiveSpendingMultiplier == 0 ||
        (expenseHouseholdId?.isEmpty ?? true ? null : expenseHouseholdId) !=
            householdId ||
        expense.date.isBefore(monthStart) ||
        !expense.date.isBefore(monthEnd)) {
      continue;
    }
    seen.add(expense.id);
    result.add(expense);
  }
  return result;
}

@foundation.visibleForTesting
Map<String, dynamic> buildPocketsMonthMutationPayload({
  required String userId,
  required PocketsScopeType scopeType,
  required String? householdId,
  required String periodMonth,
  required String currency,
  required String? budgetId,
  required int totalBudgetCents,
  required List<PocketEnvelope> pockets,
  required Map<String, List<String>> envelopeCategories,
  List<String> deletedPocketIds = const [],
  String? mutationRevision,
  int? expectedServerRevision,
  bool replaceCategories = true,
  PocketsState? rollbackState,
}) {
  final nameKeys = [for (final pocket in pockets) pocketNameKey(pocket.name)];
  // Two new Pockets with one name are sent without it: the server lets only
  // Pockets with a lineage (a copied month) share a name.
  String? newLineage(PocketEnvelope pocket) =>
      pocket.id.startsWith('optimistic-') &&
          nameKeys.where((key) => key == pocketNameKey(pocket.name)).length == 1
      ? pocket.rolloverGroupId ?? newPocketLineageId(userId, pocket.id)
      : null;
  return {
    if (mutationRevision != null) 'mutationRevision': mutationRevision,
    if (expectedServerRevision != null)
      'expectedServerRevision': expectedServerRevision,
    if (rollbackState != null) 'rollbackState': rollbackState.toCacheJson(),
    'userId': userId,
    'scope': scopeType.name,
    'householdId': householdId,
    'periodMonth': periodMonth,
    'currency': currency,
    'budgetId': budgetId,
    'totalBudgetCents': totalBudgetCents,
    'replaceMissingPockets': false,
    'replaceCategories': replaceCategories,
    pocketEmptyCategoriesKnownKey: true,
    'deletedPocketIds': deletedPocketIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false),
    'pockets': pockets
        .map(
          (pocket) => {
            'id': pocket.id,
            'name': pocket.name,
            if (pocket.hasCarryOverrideFields)
              'carryOverrideCents': pocket.carryOverrideCents,
            'budgetAmountCents': pocket.budgetAmountCents,
            'currency': pocket.currency,
            'icon': pocket.icon,
            'color': pocket.color,
            'logoUrl': pocket.logoUrl,
            'rolloverGroupId': ?newLineage(pocket),
            if (pocket.hasRolloverFields) ...{
              if (pocket.rolloverGroupId != null)
                'rolloverGroupId': pocket.rolloverGroupId,
              'rolloverEnabled': pocket.rolloverEnabled,
              'rolloverNegative': pocket.rolloverNegative,
              'rolloverCapCents': pocket.rolloverCapCents,
              'openingRolloverCents': pocket.openingRolloverCents,
            },
            // Without this key the server keeps the Pocket's links; a new
            // Pocket has none to keep.
            if (envelopeCategories[pocket.id] ??
                    (pocket.id.startsWith('optimistic-')
                        ? const <String>[]
                        : null)
                case final categories?)
              'categories': categories
                  .map((category) => category.trim().toLowerCase())
                  .where((category) => category.isNotEmpty)
                  .toSet()
                  .toList(growable: false),
            // Pockets V2: only sent when the server supplied a policy, so a
            // snapshot built from an older payload never changes it.
            if (pocket.currencyTracking != null)
              'currencyTracking': pocket.currencyTracking,
          },
        )
        .toList(growable: false),
  };
}

({List<PocketEnvelope> pockets, Map<String, List<String>> categories})
buildPocketReviewDraft({
  required PocketsState current,
  required List<dynamic> rawPockets,
  required List<dynamic> deletedPocketIds,
  required bool replaceCategories,
  required bool replaceMissingPockets,
  required String? householdId,
}) {
  final deletedIds = deletedPocketIds.map((value) => value.toString()).toSet();
  if (rawPockets.isNotEmpty &&
      rawPockets.every(
        (row) =>
            row is Map &&
            row.containsKey('carryOverrideCents') &&
            !row.containsKey('budgetAmountCents'),
      )) {
    final overrides = <String, int?>{
      for (final row in rawPockets.cast<Map>())
        row['id'] as String: (row['carryOverrideCents'] as num?)?.toInt(),
    };
    return (
      pockets: [
        for (final pocket in current.saved)
          overrides.containsKey(pocket.id)
              ? pocket.withCarryOverride(overrides[pocket.id])
              : pocket,
      ],
      categories: current.envelopeCategories,
    );
  }
  final currentById = <String, PocketEnvelope>{
    for (final pocket in current.saved) pocket.id: pocket,
  };
  final pockets = <PocketEnvelope>[];
  // A Pocket the draft lists without categories keeps its own.
  final categories = <String, List<String>>{...current.envelopeCategories};
  for (final deletedId in deletedIds) {
    categories.remove(deletedId);
  }
  for (final raw in rawPockets) {
    if (raw is! Map) continue;
    final item = Map<String, dynamic>.from(raw);
    final id = item['id']?.toString();
    final name = item['name']?.toString().trim();
    if (id == null ||
        id.isEmpty ||
        name == null ||
        name.isEmpty ||
        deletedIds.contains(id)) {
      continue;
    }
    final existing = currentById[id];
    final currency =
        item['currency']?.toString().toUpperCase() ??
        current.currency.toUpperCase();
    if (currency != current.currency.toUpperCase()) continue;
    final hasOverride = item.containsKey('carryOverrideCents');
    final draft = PocketEnvelope(
      id: id,
      name: name,
      budgetAmountCents: (item['budgetAmountCents'] as num?)?.toInt() ?? 0,
      spent: existing?.spent ?? 0,
      currency: currency,
      icon: item.containsKey('icon')
          ? item['icon']?.toString()
          : existing?.icon,
      color: item.containsKey('color')
          ? item['color']?.toString()
          : existing?.color,
      logoUrl: item.containsKey('logoUrl')
          ? item['logoUrl']?.toString()
          : existing?.logoUrl,
      budgetId: current.budgetId,
      householdId: existing?.householdId ?? householdId,
      rolloverGroupId: item.containsKey('rolloverGroupId')
          ? item['rolloverGroupId']?.toString()
          : existing?.rolloverGroupId,
      rolloverEnabled: item.containsKey('rolloverEnabled')
          ? item['rolloverEnabled'] == true
          : existing?.rolloverEnabled ?? false,
      rolloverNegative: item.containsKey('rolloverNegative')
          ? item['rolloverNegative'] == true
          : existing?.rolloverNegative ?? false,
      rolloverCapCents: item.containsKey('rolloverCapCents')
          ? (item['rolloverCapCents'] as num?)?.toInt()
          : existing?.rolloverCapCents,
      openingRolloverCents: item.containsKey('openingRolloverCents')
          ? (item['openingRolloverCents'] as num?)?.toInt() ?? 0
          : existing?.openingRolloverCents ?? 0,
      hasRolloverFields:
          item.containsKey('rolloverEnabled') ||
          existing?.hasRolloverFields == true,
      rolloverFromPreviousCents: existing?.rolloverFromPreviousCents ?? 0,
      automaticIncomingCents: existing?.automaticIncomingCents,
      carryOverrideCents: hasOverride
          ? (item['carryOverrideCents'] as num?)?.toInt()
          : existing?.carryOverrideCents,
      hasCarryOverrideFields:
          hasOverride || existing?.hasCarryOverrideFields == true,
      lastUpdated: existing?.lastUpdated ?? DateTime.now(),
      currencyTracking: item.containsKey('currencyTracking')
          ? item['currencyTracking']?.toString()
          : existing?.currencyTracking,
    );
    pockets.add(
      draft.hasCarryOverrideFields
          ? draft.withCarryOverride(draft.carryOverrideCents)
          : draft,
    );
    final rawCategories = item['categories'];
    if (rawCategories is List) {
      final incomingCategories = rawCategories
          .map((category) => category.toString().trim().toLowerCase())
          .where((category) => category.isNotEmpty)
          .toSet();
      categories[id] = replaceCategories
          ? incomingCategories.toList(growable: false)
          : {
              ...(categories[id] ?? const <String>[]),
              ...incomingCategories,
            }.toList(growable: false);
    }
  }
  if (!replaceMissingPockets) {
    final draftIds = pockets.map((pocket) => pocket.id).toSet();
    for (final pocket in current.saved) {
      if (!deletedIds.contains(pocket.id) && !draftIds.contains(pocket.id)) {
        pockets.add(pocket.copyWith());
      }
    }
  }
  return (pockets: pockets, categories: categories);
}

/// Advance only a local successor based on this exact confirmed snapshot.
/// Newer server reads and held conflicts are never automatically rebased.
Future<bool> reconcilePocketsMonthWriteResult({
  required MonekoDatabase database,
  required LocalMutationOutboxData completed,
  required PocketMonthWriteResult result,
}) async {
  final original = withoutUnknownPocketCategories(
    Map<String, dynamic>.from(jsonDecode(completed.payloadJson) as Map),
  );
  final rows = await database.getOutboxMutations();
  final current = rows
      .where((row) => row.clientMutationId == completed.clientMutationId)
      .firstOrNull;
  if (current == null ||
      current.payloadJson == completed.payloadJson ||
      !const {
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      }.contains(current.status)) {
    return false;
  }
  final next = Map<String, dynamic>.from(
    jsonDecode(current.payloadJson) as Map,
  );
  final rollback = original['rollbackState'];
  if (rollback is! Map ||
      next['mutationRevision'] == original['mutationRevision'] ||
      next['expectedServerRevision'] != original['expectedServerRevision'] ||
      ![
        'userId',
        'scope',
        'householdId',
        'periodMonth',
        'currency',
      ].every((key) => next[key] == original[key])) {
    return false;
  }
  final ids = result.canonicalPocketIds;
  next['pockets'] = (next['pockets'] as List).map((raw) {
    final pocket = Map<String, dynamic>.from(raw as Map);
    return {...pocket, 'id': ids[pocket['id']] ?? pocket['id']};
  }).toList();
  next['deletedPocketIds'] = ((next['deletedPocketIds'] as List?) ?? const [])
      .map((id) => ids[id] ?? id)
      .toSet()
      .toList();
  next['budgetId'] = result.budgetId;
  {
    final baseline = PocketsState.fromCacheJson(
      Map<String, dynamic>.from(rollback),
    ).copyWith(currency: original['currency'] as String);
    final confirmedDraft = buildPocketReviewDraft(
      current: baseline,
      rawPockets: original['pockets'] as List,
      deletedPocketIds: (original['deletedPocketIds'] as List?) ?? const [],
      replaceCategories: original['replaceCategories'] != false,
      replaceMissingPockets: original['replaceMissingPockets'] == true,
      householdId: original['householdId'] as String?,
    );
    var confirmed = baseline.copyWith(
      saved: confirmedDraft.pockets
          .map((pocket) => pocket.copyWith(budgetId: result.budgetId))
          .toList(),
      editing: confirmedDraft.pockets
          .map((pocket) => pocket.copyWith(budgetId: result.budgetId))
          .toList(),
      budgetId: result.budgetId,
      serverRevision: result.revision,
      totalBudget: (original['totalBudgetCents'] as num).toDouble() / 100,
      savedTotalBudget: (original['totalBudgetCents'] as num).toDouble() / 100,
      envelopeCategories: confirmedDraft.categories,
      savedEnvelopeCategories: confirmedDraft.categories,
      clearError: true,
    );
    for (final entry in ids.entries) {
      confirmed = rebindOptimisticPocketIdInState(
        confirmed,
        optimisticId: entry.key,
        canonicalId: entry.value,
      );
    }
    next['expectedServerRevision'] = result.revision;
    next['rollbackState'] = confirmed.toCacheJson();
  }
  return database.replacePendingMutationPayloadIfMatches(
    clientMutationId: current.clientMutationId,
    expectedPayloadJson: current.payloadJson,
    payload: next,
  );
}

class PocketsState {
  const PocketsState({
    required this.isLoading,
    this.error,
    required this.saved,
    required this.editing,
    this.budgetId,
    this.serverRevision,
    required this.periodMonth,
    this.financialMonthStartDay = 1,
    required this.previousBudget,
    required this.hasPreviousMonthPockets,
    required this.currency,
    required this.totalBudget,
    required this.savedTotalBudget,
    this.nativeBudgetByCurrency = const {},
    this.aggregateTotalSpent,
    this.aggregateSpentByEnvelopeId = const {},
    required this.unallocatedSpend,
    required this.uncategorized,
    required this.uncategorizedExpenses,
    this.envelopeCategories = const {},
    this.savedEnvelopeCategories = const {},
    this.localOverlayExpenseIds = const {},
    this.reviewMutations = const [],
    this.pendingCarryPocketIds = const {},
    this.features = PocketFeatures.none,
    this.assignments = const [],
    this.projectedRecurringExpenses = const [],
    this.membershipPolicies = const [],
  });

  final bool isLoading;
  final String? error;
  final List<PocketEnvelope> saved;
  final List<PocketEnvelope> editing;
  final String? budgetId;
  final int? serverRevision;
  final DateTime periodMonth;
  final int financialMonthStartDay;
  final double previousBudget;
  final bool hasPreviousMonthPockets;
  final String currency;
  final double totalBudget;
  final double savedTotalBudget; // Track original budget for change detection
  final Map<String, double> nativeBudgetByCurrency;
  final double? aggregateTotalSpent;
  final Map<String, double> aggregateSpentByEnvelopeId;
  final double unallocatedSpend;
  final List<UncategorizedCategory> uncategorized;
  final Map<String, List<Map<String, dynamic>>> uncategorizedExpenses;
  final Map<String, List<String>> envelopeCategories;
  final Map<String, List<String>> savedEnvelopeCategories;
  final Set<String> localOverlayExpenseIds;
  final List<LocalMutationOutboxData> reviewMutations;
  final Set<String> pendingCarryPocketIds;

  /// Pockets V2 rollout state for this scope, from the month read.
  final PocketFeatures features;

  /// Explicit transaction decisions for this cycle: confirmed server rows
  /// followed by pending local decisions (later entries win).
  final List<PocketAssignment> assignments;

  /// The month read's `projected_recurring_expenses` rows (empty when the
  /// recurring setting is off), kept so a local recomputation counts the
  /// same forecasts as the server.
  final List<Map<String, dynamic>> projectedRecurringExpenses;

  /// Membership policies of this cycle's expenses: confirmed server rows
  /// followed by pending local changes (later entries win).
  final List<PocketMembershipPolicy> membershipPolicies;

  PocketAssignmentIndex get assignmentIndex =>
      PocketAssignmentIndex.from(assignments, policies: membershipPolicies);

  bool get hasChanges {
    // Check if budget has changed
    if ((totalBudget - savedTotalBudget).abs() > 0.01) {
      return true;
    }

    if (saved.length != editing.length) {
      return true;
    }
    for (var i = 0; i < saved.length; i++) {
      if (_pocketHasUserEditableChanges(saved[i], editing[i])) {
        return true;
      }
    }
    final baselineCategories = savedEnvelopeCategories.isEmpty
        ? envelopeCategories
        : savedEnvelopeCategories;
    if (!_normalizedEnvelopeCategoriesEqual(
      baselineCategories,
      envelopeCategories,
    )) {
      return true;
    }

    return false;
  }

  double get totalSpent =>
      aggregateTotalSpent ??
      (editing.isNotEmpty
          ? editing.fold<double>(0, (sum, p) => sum + p.spent)
          : saved.fold<double>(0, (sum, p) => sum + p.spent));

  bool get hasDisplayData {
    return periodMonth.year != 1970 ||
        saved.isNotEmpty ||
        editing.isNotEmpty ||
        budgetId != null ||
        totalBudget != 0 ||
        previousBudget != 0 ||
        uncategorized.isNotEmpty;
  }

  PocketsState copyWith({
    bool? isLoading,
    String? error,
    List<PocketEnvelope>? saved,
    List<PocketEnvelope>? editing,
    String? budgetId,
    int? serverRevision,
    DateTime? periodMonth,
    int? financialMonthStartDay,
    double? previousBudget,
    bool? hasPreviousMonthPockets,
    String? currency,
    double? totalBudget,
    double? savedTotalBudget,
    Map<String, double>? nativeBudgetByCurrency,
    double? aggregateTotalSpent,
    Map<String, double>? aggregateSpentByEnvelopeId,
    double? unallocatedSpend,
    List<UncategorizedCategory>? uncategorized,
    Map<String, List<Map<String, dynamic>>>? uncategorizedExpenses,
    Map<String, List<String>>? envelopeCategories,
    Map<String, List<String>>? savedEnvelopeCategories,
    Set<String>? localOverlayExpenseIds,
    List<LocalMutationOutboxData>? reviewMutations,
    Set<String>? pendingCarryPocketIds,
    PocketFeatures? features,
    List<PocketAssignment>? assignments,
    List<Map<String, dynamic>>? projectedRecurringExpenses,
    List<PocketMembershipPolicy>? membershipPolicies,
    bool clearError = false,
  }) {
    return PocketsState(
      features: features ?? this.features,
      assignments: assignments ?? this.assignments,
      projectedRecurringExpenses:
          projectedRecurringExpenses ?? this.projectedRecurringExpenses,
      membershipPolicies: membershipPolicies ?? this.membershipPolicies,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      saved: saved ?? this.saved,
      editing: editing ?? this.editing,
      budgetId: budgetId ?? this.budgetId,
      serverRevision: serverRevision ?? this.serverRevision,
      reviewMutations: reviewMutations ?? this.reviewMutations,
      pendingCarryPocketIds:
          pendingCarryPocketIds ?? this.pendingCarryPocketIds,
      periodMonth: periodMonth ?? this.periodMonth,
      financialMonthStartDay: normalizeFinancialMonthStartDay(
        financialMonthStartDay ?? this.financialMonthStartDay,
      ),
      previousBudget: previousBudget ?? this.previousBudget,
      hasPreviousMonthPockets:
          hasPreviousMonthPockets ?? this.hasPreviousMonthPockets,
      currency: currency ?? this.currency,
      totalBudget: totalBudget ?? this.totalBudget,
      savedTotalBudget: savedTotalBudget ?? this.savedTotalBudget,
      nativeBudgetByCurrency:
          nativeBudgetByCurrency ?? this.nativeBudgetByCurrency,
      aggregateTotalSpent: aggregateTotalSpent ?? this.aggregateTotalSpent,
      aggregateSpentByEnvelopeId:
          aggregateSpentByEnvelopeId ?? this.aggregateSpentByEnvelopeId,
      unallocatedSpend: unallocatedSpend ?? this.unallocatedSpend,
      uncategorized: uncategorized ?? this.uncategorized,
      uncategorizedExpenses:
          uncategorizedExpenses ?? this.uncategorizedExpenses,
      envelopeCategories: envelopeCategories ?? this.envelopeCategories,
      savedEnvelopeCategories:
          savedEnvelopeCategories ??
          (envelopeCategories != null && this.savedEnvelopeCategories.isEmpty
              ? this.envelopeCategories
              : this.savedEnvelopeCategories),
      localOverlayExpenseIds:
          localOverlayExpenseIds ?? this.localOverlayExpenseIds,
    );
  }

  factory PocketsState.initial() => PocketsState(
    isLoading: true,
    error: null,
    saved: [],
    editing: [],
    budgetId: null,
    periodMonth: DateTime(1970, 1, 1),
    financialMonthStartDay: 1,
    previousBudget: 0,
    hasPreviousMonthPockets: false,
    currency: 'USD',
    totalBudget: 0,
    savedTotalBudget: 0,
    aggregateTotalSpent: null,
    aggregateSpentByEnvelopeId: const {},
    unallocatedSpend: 0,
    uncategorized: [],
    uncategorizedExpenses: {},
    envelopeCategories: const {},
    savedEnvelopeCategories: const {},
    localOverlayExpenseIds: const {},
  );

  Map<String, dynamic> toCacheJson() {
    return {
      'is_loading': isLoading,
      'error': error,
      'saved': saved.map((pocket) => pocket.toJson()).toList(growable: false),
      'editing': editing
          .map((pocket) => pocket.toJson())
          .toList(growable: false),
      'budget_id': budgetId,
      'server_revision': serverRevision,
      'period_month': periodMonth.toIso8601String(),
      'financial_month_start_day': financialMonthStartDay,
      'previous_budget': previousBudget,
      'has_previous_month_pockets': hasPreviousMonthPockets,
      'currency': currency,
      'total_budget': totalBudget,
      'saved_total_budget': savedTotalBudget,
      'native_budget_by_currency': nativeBudgetByCurrency,
      'aggregate_total_spent': aggregateTotalSpent,
      'aggregate_spent_by_envelope_id': aggregateSpentByEnvelopeId,
      'unallocated_spend': unallocatedSpend,
      'uncategorized': uncategorized
          .map((item) => item.toJson())
          .toList(growable: false),
      'uncategorized_expenses': uncategorizedExpenses,
      'envelope_categories': envelopeCategories.map(
        (key, value) => MapEntry(key, value.toList(growable: false)),
      ),
      'saved_envelope_categories': savedEnvelopeCategories.map(
        (key, value) => MapEntry(key, value.toList(growable: false)),
      ),
      'local_overlay_expense_ids': localOverlayExpenseIds.toList(
        growable: false,
      ),
      'pocket_features': features.toJson(),
      'pocket_assignments': assignments
          .map((assignment) => assignment.toJson())
          .toList(growable: false),
      'projected_recurring_expenses': projectedRecurringExpenses,
      'pocket_membership_policies': membershipPolicies
          .map((policy) => policy.toJson())
          .toList(growable: false),
    };
  }

  factory PocketsState.fromCacheJson(Map<String, dynamic> json) {
    final currency = json['currency'] as String? ?? 'USD';
    final saved = ((json['saved'] as List?) ?? const [])
        .cast<Map>()
        .map((row) => PocketEnvelope.fromJson(Map<String, dynamic>.from(row)))
        .toList(growable: false);
    final editing = ((json['editing'] as List?) ?? const [])
        .cast<Map>()
        .map((row) => PocketEnvelope.fromJson(Map<String, dynamic>.from(row)))
        .toList(growable: false);
    final envelopeCategories = _parseEnvelopeCategories(
      json['envelope_categories'] as Map?,
    );
    final savedEnvelopeCategories = _parseEnvelopeCategories(
      json['saved_envelope_categories'] as Map?,
    );

    return PocketsState(
      isLoading: json['is_loading'] == true,
      error: json['error'] as String?,
      saved: saved,
      editing: editing,
      budgetId: json['budget_id'] as String?,
      serverRevision: _parseOptionalInt(json['server_revision']),
      periodMonth: DateTime.parse(
        json['period_month'] as String? ??
            DateTime(1970, 1, 1).toIso8601String(),
      ),
      financialMonthStartDay: normalizeFinancialMonthStartDay(
        _parseOptionalInt(json['financial_month_start_day']),
      ),
      previousBudget: (json['previous_budget'] as num?)?.toDouble() ?? 0,
      hasPreviousMonthPockets: json['has_previous_month_pockets'] == true,
      currency: currency,
      totalBudget: (json['total_budget'] as num?)?.toDouble() ?? 0,
      savedTotalBudget: (json['saved_total_budget'] as num?)?.toDouble() ?? 0,
      nativeBudgetByCurrency:
          ((json['native_budget_by_currency'] as Map?) ?? const {}).map(
            (key, value) => MapEntry(
              key.toString().trim().toUpperCase(),
              (value as num?)?.toDouble() ?? 0,
            ),
          ),
      aggregateTotalSpent: (json['aggregate_total_spent'] as num?)?.toDouble(),
      aggregateSpentByEnvelopeId:
          ((json['aggregate_spent_by_envelope_id'] as Map?) ?? const {}).map(
            (key, value) =>
                MapEntry(key.toString(), (value as num?)?.toDouble() ?? 0),
          ),
      unallocatedSpend: (json['unallocated_spend'] as num?)?.toDouble() ?? 0,
      uncategorized: ((json['uncategorized'] as List?) ?? const [])
          .cast<Map>()
          .map(
            (row) =>
                UncategorizedCategory.fromJson(Map<String, dynamic>.from(row)),
          )
          .toList(growable: false),
      uncategorizedExpenses:
          ((json['uncategorized_expenses'] as Map?) ?? const {}).map(
            (key, value) => MapEntry(
              key.toString(),
              ((value as List?) ?? const [])
                  .cast<Map>()
                  .map((row) => Map<String, dynamic>.from(row))
                  .toList(growable: false),
            ),
          ),
      envelopeCategories: envelopeCategories,
      savedEnvelopeCategories: savedEnvelopeCategories.isEmpty
          ? envelopeCategories
          : savedEnvelopeCategories,
      localOverlayExpenseIds:
          ((json['local_overlay_expense_ids'] as List?) ?? const [])
              .map((id) => id.toString())
              .where((id) => id.isNotEmpty)
              .toSet(),
      features: PocketFeatures.fromJson(json['pocket_features']),
      assignments: parsePocketAssignments(json['pocket_assignments']),
      projectedRecurringExpenses: _projectedRecurringRowsOf([json]),
      membershipPolicies: parsePocketMembershipPolicies(
        json['pocket_membership_policies'],
      ),
    );
  }
}

List<PocketAssignment> parsePocketAssignments(Object? raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((row) => PocketAssignment.fromJson(Map<String, dynamic>.from(row)))
      .whereType<PocketAssignment>()
      .toList(growable: false);
}

@foundation.visibleForTesting
PocketsState rebindOptimisticPocketIdInState(
  PocketsState state, {
  required String optimisticId,
  required String canonicalId,
}) {
  if (optimisticId == canonicalId ||
      !state.saved.any((pocket) => pocket.id == optimisticId)) {
    return state;
  }

  Map<String, T> rekey<T>(Map<String, T> values) {
    if (!values.containsKey(optimisticId)) return values;
    return Map<String, T>.fromEntries(
      values.entries.map(
        (entry) => entry.key == optimisticId
            ? MapEntry(canonicalId, entry.value)
            : entry,
      ),
    );
  }

  List<PocketEnvelope> rebind(List<PocketEnvelope> pockets) => pockets
      .map(
        (pocket) => pocket.id == optimisticId
            ? pocket.copyWith(id: canonicalId)
            : pocket,
      )
      .toList(growable: false);

  return state.copyWith(
    saved: rebind(state.saved),
    editing: rebind(state.editing),
    aggregateSpentByEnvelopeId: rekey(state.aggregateSpentByEnvelopeId),
    envelopeCategories: rekey(state.envelopeCategories),
    savedEnvelopeCategories: rekey(state.savedEnvelopeCategories),
  );
}

int? _parseOptionalInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

bool _pocketHasUserEditableChanges(
  PocketEnvelope saved,
  PocketEnvelope editing,
) {
  final rolloverChanged = saved.hasRolloverFields || editing.hasRolloverFields
      ? saved.rolloverGroupId != editing.rolloverGroupId ||
            saved.rolloverEnabled != editing.rolloverEnabled ||
            saved.rolloverNegative != editing.rolloverNegative ||
            saved.rolloverCapCents != editing.rolloverCapCents ||
            saved.openingRolloverCents != editing.openingRolloverCents ||
            saved.carryOverrideCents != editing.carryOverrideCents
      : false;

  return saved.id != editing.id ||
      saved.name != editing.name ||
      saved.budgetAmountCents != editing.budgetAmountCents ||
      saved.currency.trim().toUpperCase() !=
          editing.currency.trim().toUpperCase() ||
      saved.icon != editing.icon ||
      saved.color != editing.color ||
      saved.logoUrl != editing.logoUrl ||
      rolloverChanged;
}

Map<String, List<String>> _parseEnvelopeCategories(Map? raw) {
  return (raw ?? const {}).map(
    (key, value) => MapEntry(
      key.toString(),
      _normalizeCategoryListPreservingOrder((value as List?) ?? const []),
    ),
  );
}

bool _normalizedEnvelopeCategoriesEqual(
  Map<String, List<String>> left,
  Map<String, List<String>> right,
) {
  final leftKeys = left.keys.toSet();
  final rightKeys = right.keys.toSet();
  if (leftKeys.length != rightKeys.length || !leftKeys.containsAll(rightKeys)) {
    return false;
  }
  for (final key in leftKeys) {
    final leftCategories = _normalizeCategoryList(left[key] ?? const []);
    final rightCategories = _normalizeCategoryList(right[key] ?? const []);
    if (leftCategories.length != rightCategories.length) return false;
    for (var i = 0; i < leftCategories.length; i++) {
      if (leftCategories[i] != rightCategories[i]) return false;
    }
  }
  return true;
}

List<String> _normalizeCategoryList(Iterable<Object?> categories) {
  final normalized =
      categories
          .map((category) => category.toString().trim().toLowerCase())
          .where((category) => category.isNotEmpty)
          .toSet()
          .toList(growable: false)
        ..sort();
  return normalized;
}

List<String> _normalizeCategoryListPreservingOrder(
  Iterable<Object?> categories,
) {
  final seen = <String>{};
  final normalized = <String>[];
  for (final category in categories) {
    final value = category.toString().trim().toLowerCase();
    if (value.isEmpty || !seen.add(value)) continue;
    normalized.add(value);
  }
  return normalized;
}

class UncategorizedCategory {
  const UncategorizedCategory({required this.category, required this.amount});

  final String category;
  final double amount;

  Map<String, dynamic> toJson() {
    return {'category': category, 'amount': amount};
  }

  factory UncategorizedCategory.fromJson(Map<String, dynamic> json) {
    return UncategorizedCategory(
      category: json['category'] as String? ?? 'uncategorized',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
    );
  }
}

@foundation.visibleForTesting
PocketsState applyPocketCategoryAssignmentProjection({
  required PocketsState state,
  required String pocketId,
  required String category,
  List<String>? selectedCurrencies,
}) {
  final normalizedCategory = category.trim().toLowerCase();
  final categoryIndex = state.uncategorized.indexWhere(
    (item) => item.category.trim().toLowerCase() == normalizedCategory,
  );
  if (pocketId.trim().isEmpty || normalizedCategory.isEmpty) return state;

  final categoryAmount = categoryIndex < 0
      ? 0.0
      : state.uncategorized[categoryIndex].amount;
  final categoryExpenseRows = <Map<String, dynamic>>[];
  for (final entry in state.uncategorizedExpenses.entries) {
    if (entry.key.trim().toLowerCase() == normalizedCategory) {
      categoryExpenseRows.addAll(entry.value);
    }
  }
  final categoryExpenses = categoryExpenseRows
      .map(ExpenseEntry.fromJson)
      .toList(growable: false);
  final hasMultiCurrencySelection =
      normalizePocketSelectedCurrencies(selectedCurrencies) != null;
  PocketEnvelope? targetPocket;
  for (final pocket in state.editing) {
    if (pocket.id == pocketId) {
      targetPocket = pocket;
      break;
    }
  }
  if (targetPocket == null) return state;
  final targetPocketCurrency = targetPocket.currency.trim().toUpperCase();
  final nativeAmount = hasMultiCurrencySelection
      ? categoryExpenses
            .where(
              (expense) =>
                  expense.currency?.trim().toUpperCase() ==
                  targetPocketCurrency,
            )
            .fold<double>(0, (sum, expense) => sum + expense.spendingEffect)
      : categoryAmount;

  List<PocketEnvelope> updatePockets(List<PocketEnvelope> pockets) {
    return pockets
        .map((pocket) {
          if (pocket.id != pocketId || nativeAmount == 0) return pocket;
          return pocket.copyWith(spent: pocket.spent + nativeAmount);
        })
        .toList(growable: false);
  }

  final nextCategories = <String, List<String>>{...state.envelopeCategories};
  nextCategories[pocketId] = {
    ...(nextCategories[pocketId] ?? const <String>[]).map(
      (value) => value.trim().toLowerCase(),
    ),
    normalizedCategory,
  }.where((value) => value.isNotEmpty).toList(growable: false);
  final baselineCategories = state.savedEnvelopeCategories.isEmpty
      ? state.envelopeCategories
      : state.savedEnvelopeCategories;
  final nextSavedCategories = <String, List<String>>{...baselineCategories};
  nextSavedCategories[pocketId] = {
    ...(nextSavedCategories[pocketId] ?? const <String>[]).map(
      (value) => value.trim().toLowerCase(),
    ),
    normalizedCategory,
  }.where((value) => value.isNotEmpty).toList(growable: false);

  return state.copyWith(
    saved: updatePockets(state.saved),
    editing: updatePockets(state.editing),
    aggregateSpentByEnvelopeId: {
      ...state.aggregateSpentByEnvelopeId,
      pocketId:
          (state.aggregateSpentByEnvelopeId[pocketId] ?? 0) + categoryAmount,
    },
    unallocatedSpend: math.max(0, state.unallocatedSpend - categoryAmount),
    uncategorized: state.uncategorized
        .where(
          (item) => item.category.trim().toLowerCase() != normalizedCategory,
        )
        .toList(growable: false),
    uncategorizedExpenses: Map<String, List<Map<String, dynamic>>>.fromEntries(
      state.uncategorizedExpenses.entries.where(
        (entry) => entry.key.trim().toLowerCase() != normalizedCategory,
      ),
    ),
    envelopeCategories: nextCategories,
    savedEnvelopeCategories: nextSavedCategories,
    clearError: true,
  );
}

@foundation.visibleForTesting
PocketsState rollbackPocketCategoryAssignmentProjection({
  required PocketsState current,
  required PocketsState previous,
  required String pocketId,
  required String category,
  List<String>? selectedCurrencies,
}) {
  final normalizedCategory = category.trim().toLowerCase();
  final projected = applyPocketCategoryAssignmentProjection(
    state: previous,
    pocketId: pocketId,
    category: normalizedCategory,
    selectedCurrencies: selectedCurrencies,
  );

  double spentFor(List<PocketEnvelope> pockets) {
    for (final pocket in pockets) {
      if (pocket.id == pocketId) return pocket.spent;
    }
    return 0;
  }

  List<PocketEnvelope> rollbackPocketSpend(
    List<PocketEnvelope> pockets,
    double delta,
  ) {
    if (delta == 0) return pockets;
    return pockets
        .map((pocket) {
          if (pocket.id != pocketId) return pocket;
          return pocket.copyWith(spent: math.max(0, pocket.spent - delta));
        })
        .toList(growable: false);
  }

  Map<String, List<String>> rollbackCategories(
    Map<String, List<String>> currentCategories,
    Map<String, List<String>> previousCategories,
  ) {
    final previousValues = previousCategories[pocketId] ?? const <String>[];
    final categoryPreviouslyExisted = previousValues.any(
      (value) => value.trim().toLowerCase() == normalizedCategory,
    );
    final nextValues = (currentCategories[pocketId] ?? const <String>[])
        .where(
          (value) =>
              categoryPreviouslyExisted ||
              value.trim().toLowerCase() != normalizedCategory,
        )
        .toList(growable: false);
    return {
      ...currentCategories,
      if (nextValues.isNotEmpty) pocketId: nextValues,
    }..removeWhere((key, value) => key == pocketId && nextValues.isEmpty);
  }

  final editingSpentDelta =
      spentFor(projected.editing) - spentFor(previous.editing);
  final savedSpentDelta = spentFor(projected.saved) - spentFor(previous.saved);
  final aggregateDelta =
      (projected.aggregateSpentByEnvelopeId[pocketId] ?? 0) -
      (previous.aggregateSpentByEnvelopeId[pocketId] ?? 0);
  final unallocatedDelta =
      previous.unallocatedSpend - projected.unallocatedSpend;
  final restoredUncategorized = current.uncategorized
      .where((item) => item.category.trim().toLowerCase() != normalizedCategory)
      .toList(growable: true);
  restoredUncategorized.addAll(
    previous.uncategorized.where(
      (item) => item.category.trim().toLowerCase() == normalizedCategory,
    ),
  );
  final restoredExpenses = <String, List<Map<String, dynamic>>>{
    for (final entry in current.uncategorizedExpenses.entries)
      if (entry.key.trim().toLowerCase() != normalizedCategory)
        entry.key: entry.value,
    for (final entry in previous.uncategorizedExpenses.entries)
      if (entry.key.trim().toLowerCase() == normalizedCategory)
        entry.key: entry.value,
  };
  final nextAggregateSpent = {
    ...current.aggregateSpentByEnvelopeId,
    pocketId: math.max(
      0.0,
      (current.aggregateSpentByEnvelopeId[pocketId] ?? 0) - aggregateDelta,
    ),
  }..removeWhere((key, value) => key == pocketId && value == 0);

  return current.copyWith(
    saved: rollbackPocketSpend(current.saved, savedSpentDelta),
    editing: rollbackPocketSpend(current.editing, editingSpentDelta),
    aggregateSpentByEnvelopeId: nextAggregateSpent,
    unallocatedSpend: current.unallocatedSpend + unallocatedDelta,
    uncategorized: restoredUncategorized,
    uncategorizedExpenses: restoredExpenses,
    envelopeCategories: rollbackCategories(
      current.envelopeCategories,
      previous.envelopeCategories,
    ),
    savedEnvelopeCategories: rollbackCategories(
      current.savedEnvelopeCategories,
      previous.savedEnvelopeCategories,
    ),
  );
}

class _PendingPocketCategoryAssignment {
  const _PendingPocketCategoryAssignment({
    required this.revision,
    required this.pocketId,
    required this.category,
    required this.previousState,
  });

  final int revision;
  final String pocketId;
  final String category;
  final PocketsState previousState;
}

class PocketsMutationHandle {
  const PocketsMutationHandle({
    required this.clientMutationId,
    required this.revision,
  });

  final String clientMutationId;
  final String revision;
}

@foundation.visibleForTesting
PocketsState resolvePocketsRollbackStateForReplacement({
  required Iterable<LocalMutationOutboxData> existingMutations,
  required String clientMutationId,
  required PocketsState currentRollbackState,
}) {
  for (final existing in existingMutations) {
    if (existing.clientMutationId != clientMutationId ||
        (existing.status != localMutationStatusQueued &&
            existing.status != localMutationStatusFailed &&
            existing.status != localMutationStatusSyncing &&
            existing.status != localMutationStatusNeedsReview)) {
      continue;
    }
    try {
      final existingPayload = jsonDecode(existing.payloadJson);
      final existingRollback = existingPayload is Map
          ? existingPayload['rollbackState']
          : null;
      if (existingRollback is Map) {
        return PocketsState.fromCacheJson(
          Map<String, dynamic>.from(existingRollback),
        );
      }
    } catch (_) {}
    break;
  }
  return currentRollbackState;
}

@foundation.visibleForTesting
List<String> resolvePocketsDeletedPocketIdsForReplacement({
  required Iterable<LocalMutationOutboxData> existingMutations,
  required String clientMutationId,
  required Iterable<String> currentDeletedPocketIds,
}) {
  final deletedPocketIds = <String>{};

  void addIds(Iterable<dynamic> ids) {
    deletedPocketIds.addAll(
      ids.map((id) => id.toString().trim()).where((id) => id.isNotEmpty),
    );
  }

  for (final existing in existingMutations) {
    if (existing.clientMutationId != clientMutationId ||
        (existing.status != localMutationStatusQueued &&
            existing.status != localMutationStatusFailed &&
            existing.status != localMutationStatusSyncing &&
            existing.status != localMutationStatusNeedsReview)) {
      continue;
    }
    try {
      final existingPayload = jsonDecode(existing.payloadJson);
      final existingDeletedPocketIds = existingPayload is Map
          ? existingPayload['deletedPocketIds']
          : null;
      if (existingDeletedPocketIds is Iterable) {
        addIds(existingDeletedPocketIds);
      }
    } catch (_) {}
    break;
  }

  addIds(currentDeletedPocketIds);
  return deletedPocketIds.toList(growable: false);
}

@foundation.visibleForTesting
bool shouldRestoreOptimisticPockets({
  required String? latestMutationRevision,
  required PocketsMutationHandle mutation,
  required LocalMutationOutboxData? currentMutation,
}) {
  if (latestMutationRevision != mutation.revision) return false;
  if (currentMutation == null) return true;
  if (currentMutation.clientMutationId != mutation.clientMutationId ||
      currentMutation.status != localMutationStatusCancelled) {
    return false;
  }
  try {
    final payload = jsonDecode(currentMutation.payloadJson);
    return payload is Map &&
        payload['mutationRevision']?.toString() == mutation.revision;
  } catch (_) {
    return false;
  }
}

/// How long a Pocket month waits for further change signals before it
/// reloads. One save raises several signals in separate event-loop turns (the
/// refresh signals first, the SQLite revision after), and this window lets
/// them share a single reload.
@foundation.visibleForTesting
const Duration pocketsSilentReloadDebounce = Duration(milliseconds: 120);

/// [PocketsState.error] while offline for a month this device never loaded.
/// There is no trustworthy value, so the page shows its error and retry
/// instead of an empty month (a zero budget and a "create a budget" prompt).
const String pocketsOfflineUnavailableError = 'pockets_offline_unavailable';

class PocketsNotifier extends StateNotifier<PocketsState> {
  PocketsNotifier(this.ref, this.params) : super(PocketsState.initial()) {
    _seenTotalsStep = serverTotalsStep(ref.read);
    _seenUnsentStep = unsentEntriesStep(ref.read);
    // Auto-load once when the notifier is created.
    // This ensures that:
    // - The first time a pockets provider is watched, data starts loading immediately.
    // - Warmed providers can serve SQLite cache first, then reconcile silently.
    ref.listen<int>(transactionsFeedRefreshSignalProvider, (previous, next) {
      if (previous == null || previous == next) return;
      _scheduleSilentReload();
    });
    ref.listen<int>(dashboardRefreshSignalProvider, (previous, next) {
      if (previous == null || previous == next) return;
      _scheduleSilentReload();
    });
    ref.listen<AsyncValue<int>>(localTransactionRevisionProvider, (
      previous,
      next,
    ) {
      final previousRevision = previous?.valueOrNull;
      final nextRevision = next.valueOrNull;
      if (previousRevision == null ||
          nextRevision == null ||
          previousRevision == nextRevision) {
        return;
      }
      _scheduleSilentReload(onlyEntriesStored: true);
    });
    ref.listen<int>(pocketsRefreshSignalProvider, (previous, next) {
      if (previous == null || previous == next) return;
      _serverMayDiffer = true;
      _scheduleSilentReload();
      if (state.hasChanges) {
        unawaited(_applyLocalV2PocketSpendOverlay(preserveBudgetDraft: true));
      }
    });
    // A month that could not be read offline loads once the device is back
    // online.
    ref.listen<AsyncValue<bool>>(networkReachabilityProvider, (previous, next) {
      if (next.valueOrNull != true ||
          state.error != pocketsOfflineUnavailableError) {
        return;
      }
      unawaited(load());
    });
    ref.listen<List<ExpenseEntry>>(
      analyticsProvider.select((state) => state.pendingExpenses),
      (previous, next) {
        if (params.scope != PocketsScopeType.personal) return;
        if (previous == null || identical(previous, next)) return;
        _scheduleSilentReload();
      },
    );
    ref.listen<Map<String, List<ExpenseEntry>>>(
      householdOptimisticExpensesProvider,
      (previous, next) {
        if (params.scope == PocketsScopeType.personal) return;
        if (previous == null || identical(previous, next)) return;
        _scheduleSilentReload();
      },
    );
    Future.microtask(() async {
      await load();
      // A persisted snapshot predates decisions queued since; show them.
      if (mounted) await _applyLocalV2PocketSpendOverlay();
    });
  }

  final Ref ref;
  final PocketsScopeParams params;
  Future<MonekoDatabase>? _mutationDatabase;
  String? _reportedFailure;

  /// Whether the current state error is a rejected change that was already
  /// reported through the app-level mutation error, so screens must not
  /// show it again.
  bool get hasReportedFailure =>
      mounted && _reportedFailure != null && state.error == _reportedFailure;

  /// [hasReportedFailure] for [error], the state error a screen observed.
  bool isReportedMutationError(String? error) =>
      error != null && error == _reportedFailure && hasReportedFailure;

  @override
  set state(PocketsState value) {
    // The report covers this error only while it stays the state's error.
    if (value.error != _reportedFailure) _reportedFailure = null;
    super.state = value;
  }

  Future<MonekoDatabase> _readMutationDatabase() {
    final existing = _mutationDatabase;
    if (existing != null) return existing;
    final database = ref.read(localDatabaseProvider.future);
    _mutationDatabase = database;
    return database;
  }

  _CacheKey? _lastCacheKey;

  bool _hasLoadedOnce = false;
  bool _hasPendingSilentReload = false;
  bool _isDrainingSilentReload = false;
  Timer? _silentReloadTimer;
  bool _isFastLocalOverlayScheduled = false;
  int _refreshRevision = 0;

  /// The reload that is due was asked for by more than entries stored on this
  /// device. It stays so until a month read after that is on show.
  bool _isReloadUrgent = false;

  /// The server's month may be another one than the one on show was made of.
  bool _serverMayDiffer = true;
  int _seenTotalsStep = 0;
  int _seenUnsentStep = 0;
  int _pocketsMutationSequence = 0;
  String? _latestPocketsMutationRevision;
  Object? _stagedEnvelopeSnapshot;
  String? _envelopeSnapshotRevision;
  int _categoryAssignmentMutationSequence = 0;
  final Map<String, int> _categoryAssignmentRevisions = {};
  final Map<String, _PendingPocketCategoryAssignment>
  _pendingCategoryAssignments = {};
  bool get _isPreview => ref.read(previewModeProvider).isActive;

  PocketsState _withPendingCategoryAssignments(PocketsState base) {
    var projected = base;
    for (final assignment in _pendingCategoryAssignments.values) {
      projected = applyPocketCategoryAssignmentProjection(
        state: projected,
        pocketId: assignment.pocketId,
        category: assignment.category,
        selectedCurrencies: params.normalizedSelectedCurrencies,
      );
    }
    return projected;
  }

  Future<PocketsState> _withNeedsReviewPocketDraft(
    PocketsState base, {
    required String userId,
  }) async {
    final database = await ref.read(localDatabaseProvider.future);
    final mutations = await database.getOutboxMutations();
    final carryOverrides = <String, int?>{};
    final reviewMutations = <LocalMutationOutboxData>[];
    for (final mutation in mutations) {
      if (mutation.operation != 'save_pockets_month') continue;
      final Object? decoded;
      try {
        decoded = jsonDecode(mutation.payloadJson);
      } on FormatException {
        continue;
      }
      if (decoded is! Map ||
          decoded['userId'] != userId ||
          decoded['scope'] != params.scope.name ||
          decoded['householdId'] != params.householdId ||
          decoded['periodMonth'] != _formatBudgetMonth(base.periodMonth)) {
        continue;
      }
      if (mutation.status == localMutationStatusNeedsReview) {
        reviewMutations.add(mutation);
      } else if (decoded['carryOverridesOnly'] == true &&
          const {
            localMutationStatusQueued,
            localMutationStatusFailed,
            localMutationStatusSyncing,
          }.contains(mutation.status)) {
        final currency = decoded['currency'];
        final rows = decoded['pockets'];
        if (rows is! List) continue;
        for (final row in rows.whereType<Map>()) {
          final id = row['id'];
          if (id is String &&
              base.saved.any(
                (pocket) => pocket.id == id && pocket.currency == currency,
              )) {
            carryOverrides[id] = (row['carryOverrideCents'] as num?)?.toInt();
          }
        }
      }
    }
    return _projectCarryOverrides(
      base.copyWith(
        reviewMutations: reviewMutations,
        pendingCarryPocketIds: carryOverrides.keys.toSet(),
      ),
      carryOverrides,
    );
  }

  PocketsState _projectCarryOverrides(
    PocketsState base,
    Map<String, int?> overrides,
  ) {
    if (overrides.isEmpty) return base;
    List<PocketEnvelope> project(List<PocketEnvelope> pockets) => [
      for (final pocket in pockets)
        if (pocket.rolloverEnabled && overrides.containsKey(pocket.id))
          pocket.withCarryOverride(overrides[pocket.id])
        else
          pocket,
    ];
    return base.copyWith(
      saved: project(base.saved),
      editing: project(base.editing),
      clearError: true,
    );
  }

  /// The native scope is taken from the durable intent, independent of the
  /// currently selected currencies. Read the canonical plan before applying
  /// the explicit user choice, and never use a cached revision to rebase.
  Future<PocketsNotifier> _loadPocketReviewNative(
    LocalMutationOutboxData review,
  ) async {
    final payload = Map<String, dynamic>.from(
      jsonDecode(review.payloadJson) as Map,
    );
    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty ||
        payload['userId'] != userId ||
        payload['scope'] != params.scope.name ||
        payload['householdId'] != params.householdId) {
      throw StateError('Pocket plan belongs to another scope.');
    }
    final month = DateTime.parse(payload['periodMonth'] as String);
    final nativeParams = PocketsScopeParams(
      scope: params.scope,
      householdId: params.householdId,
      currency: payload['currency'] as String,
      periodMonth: DateTime(
        month.year,
        month.month,
        (payload['financialMonthStartDay'] as num?)?.toInt() ??
            params.normalizedFinancialMonthStartDay,
      ),
      financialMonthStartDay:
          (payload['financialMonthStartDay'] as num?)?.toInt() ??
          params.normalizedFinancialMonthStartDay,
      // Intents queued by older versions may carry true; read the
      // confirmed-only instance the page shows.
      includeUpcomingRecurring: defaultIncludeUpcomingRecurringInPockets,
    );
    await supabase.rpc(
      'get_pockets_month_v4',
      params: {
        'p_user_id': userId,
        'p_scope': nativeParams.scope.name,
        'p_household_id': nativeParams.householdId,
        'p_budget_month': _formatDate(nativeParams.periodMonth!),
        'p_currency': nativeParams.currency,
        'p_include_projected_recurring': nativeParams.includeUpcomingRecurring,
        'p_allow_currency_fallback': false,
      },
    );
    if (!mounted || ref.read(authProvider).uid != userId) {
      throw StateError('Account changed.');
    }
    final native = ref.read(pocketsProvider(nativeParams).notifier);
    if (native.state.hasChanges) {
      throw StateError(
        'Save or reset your current Pocket edits before reviewing this plan.',
      );
    }
    native._prepareFreshMutationReload();
    await native._load(bypassCache: true, force: true);
    if (!native.mounted ||
        native.state.error != null ||
        native.state.serverRevision == null ||
        ref.read(authProvider).uid != userId) {
      throw const PocketMonthRevisionUnavailable();
    }
    return native;
  }

  Future<PocketsState> preparePocketReview(
    LocalMutationOutboxData review,
  ) async => (await _loadPocketReviewNative(review)).state;

  /// Throws [HeldPocketNamesTaken], with nothing sent and the plan still held,
  /// until [nameAnswers] settles every name another Pocket of the month has.
  Future<void> resolvePocketReview(
    LocalMutationOutboxData review, {
    required bool reapply,
    Map<String, String?> nameAnswers = const {},
  }) async {
    final database = await ref.read(localDatabaseProvider.future);
    final current = (await database.getOutboxMutations())
        .where(
          (row) =>
              row.clientMutationId == review.clientMutationId &&
              row.payloadJson == review.payloadJson &&
              row.status == localMutationStatusNeedsReview,
        )
        .firstOrNull;
    if (current == null) {
      throw StateError(
        'The saved Pocket plan changed. Refresh and review it again.',
      );
    }
    final payload = Map<String, dynamic>.from(
      jsonDecode(review.payloadJson) as Map,
    );
    final userId = ref.read(authProvider).uid;
    if (payload['userId'] != userId || userId.isEmpty) {
      throw StateError('Pocket plan belongs to another account.');
    }
    if (!reapply) {
      final discarded = await database.discardMutationReviewIfPayloadMatches(
        clientMutationId: review.clientMutationId,
        expectedPayloadJson: review.payloadJson,
      );
      if (!discarded) throw StateError('The saved Pocket plan was replaced.');
      // Offline discard restores a trustworthy pre-write snapshot only when
      // this view still carries that revision. A newer canonical read wins.
      final rollback = payload['rollbackState'];
      if (mounted &&
          !state.hasChanges &&
          rollback is Map &&
          params.normalizedSelectedCurrencies == null &&
          state.currency.toUpperCase() == payload['currency'] &&
          state.serverRevision != null &&
          pocketMonthReviewAllowsRollback(review.lastError) &&
          state.serverRevision == payload['expectedServerRevision']) {
        final restored = await restorePocketsRollbackSnapshot(
          payload,
          database: database,
          mutation: review,
        );
        if (restored == PocketsRollbackRestoreResult.restored && mounted) {
          state = PocketsState.fromCacheJson(
            Map<String, dynamic>.from(rollback),
          );
        }
      }
    } else {
      // A malformed acknowledgement can follow a committed create. Resolve
      // its original idempotency key before a fresh snapshot can duplicate it.
      PocketMonthWriteResult? acknowledged;
      final isMixedCurrency = isMixedCurrencyPocketSnapshot(payload);
      if (!isMixedCurrency &&
          pocketMonthReviewNeedsAcknowledgement(review.lastError)) {
        acknowledged = await recoverPocketMonthAcknowledgement(
          clientMutationId: review.clientMutationId,
          payload: payload,
        );
        if (acknowledged != null) {
          final ids = acknowledged.canonicalPocketIds;
          payload['pockets'] = (payload['pockets'] as List).map((raw) {
            final pocket = Map<String, dynamic>.from(raw as Map);
            return {...pocket, 'id': ids[pocket['id']] ?? pocket['id']};
          }).toList();
          payload['deletedPocketIds'] =
              ((payload['deletedPocketIds'] as List?) ?? const [])
                  .map((id) => ids[id] ?? id)
                  .toList();
        }
      }
      final native = await _loadPocketReviewNative(review);
      final latest = (await database.getOutboxMutations()).any(
        (row) =>
            row.clientMutationId == review.clientMutationId &&
            row.payloadJson == review.payloadJson &&
            row.status == localMutationStatusNeedsReview,
      );
      if (!latest) throw StateError('The saved Pocket plan was replaced.');
      final previous = native.state;
      // Another member deleted these meanwhile; the server refuses a plan
      // that names one. A Pocket created here has no server ID yet.
      final currentIds = {for (final pocket in previous.saved) pocket.id};
      payload['pockets'] = (payload['pockets'] as List)
          .where(
            (raw) =>
                currentIds.contains(raw['id']) ||
                syncRecordIdChecksum('${raw['id']}') == null,
          )
          .toList();
      // A Pocket deleted here before its first save was answered.
      payload['deletedPocketIds'] = [
        for (final id in (payload['deletedPocketIds'] as List?) ?? const [])
          previous.saved
                  .where(
                    (pocket) =>
                        pocket.rolloverGroupId ==
                        newPocketLineageId(userId, '$id'),
                  )
                  .firstOrNull
                  ?.id ??
              '$id',
      ];
      final plan = settleHeldPocketNames(
        pockets: payload['pockets'] as List,
        deletedIds: {...(payload['deletedPocketIds'] as List).cast<String>()},
        currency: previous.currency,
        current: previous.saved,
        currentCategories: previous.envelopeCategories,
        answers: nameAnswers,
        nameRefused:
            review.lastError?.contains(pocketNameTakenCode) == true &&
            payload['expectedServerRevision'] == previous.serverRevision,
      );
      if (plan.taken.isNotEmpty) throw HeldPocketNamesTaken(plan.taken);
      payload['pockets'] = plan.pockets;
      final hasNothingLeft =
          payload['carryOverridesOnly'] == true &&
          (payload['pockets'] as List).isEmpty;
      if (hasNothingLeft ||
          acknowledged != null &&
              previous.serverRevision == acknowledged.revision) {
        final retired = await database.discardMutationReviewIfPayloadMatches(
          clientMutationId: review.clientMutationId,
          expectedPayloadJson: review.payloadJson,
        );
        if (!retired) throw StateError('The saved Pocket plan was replaced.');
        if (!mounted) return;
        _prepareFreshMutationReload();
        await _load(bypassCache: true, force: true);
        ref.read(pocketsRefreshSignalProvider.notifier).state++;
        return;
      }
      final draft = buildPocketReviewDraft(
        current: previous,
        rawPockets: withoutUnknownPocketCategories(payload)['pockets'] as List,
        deletedPocketIds: (payload['deletedPocketIds'] as List?) ?? const [],
        replaceCategories: payload['replaceCategories'] != false,
        replaceMissingPockets: payload['replaceMissingPockets'] == true,
        householdId: native.params.householdId,
      );
      if (payload['carryOverridesOnly'] == true) {
        native.state = previous.copyWith(
          saved: draft.pockets,
          editing: draft.pockets,
        );
      } else {
        native.applyOptimisticPockets(
          pockets: draft.pockets,
          // An older version's converted total is not this currency's.
          totalBudget: isMixedCurrency
              ? previous.totalBudget
              : (payload['totalBudgetCents'] as num).toDouble() / 100,
          envelopeCategories: draft.categories,
        );
      }
      final replacement = await native.queueCurrentPocketsSnapshotForSync(
        deletedPocketIds: ((payload['deletedPocketIds'] as List?) ?? const [])
            .cast<String>(),
        rollbackState: previous,
        replaceCategories: payload['replaceCategories'] != false,
        carryOverrides: payload['carryOverridesOnly'] == true
            ? (payload['pockets'] as List).cast<Map>()
            : null,
        resolvesReview: true,
      );
      // A legacy key can differ from the current month key. Retire it only
      // after its replacement is durable; payload matching protects newer work.
      if (replacement.clientMutationId != review.clientMutationId) {
        await database.discardMutationReviewIfPayloadMatches(
          clientMutationId: review.clientMutationId,
          expectedPayloadJson: review.payloadJson,
        );
      }
      try {
        await native.persistQueuedPocketsSnapshotNow(replacement);
        await native.markQueuedPocketsSnapshotSynced(replacement);
      } on PocketMonthRevisionConflict catch (error) {
        await native.handlePocketRevisionConflict(replacement, error);
        rethrow;
      } catch (error) {
        if (!_shouldKeepQueuedLocalMutation(error)) {
          await native.cancelQueuedPocketsSnapshot(replacement, error);
          if (await native._restoreOptimisticPockets(
            previous.copyWith(
              error: ErrorHandler.getUserFriendlyMessage(error),
            ),
            mutation: replacement,
            reportMessage: _failureReportMessage(error),
          )) {
            markPocketsFailureReported(error);
          }
          rethrow;
        }
      }
    }
    if (!mounted) return;
    _prepareFreshMutationReload();
    await _load(bypassCache: reapply, force: true);
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
  }

  @override
  void dispose() {
    _silentReloadTimer?.cancel();
    _silentReloadTimer = null;
    super.dispose();
  }

  void _scheduleSilentReload({bool onlyEntriesStored = false}) {
    if (!mounted) return;
    _refreshRevision++;
    _hasPendingSilentReload = true;
    if (!onlyEntriesStored) _isReloadUrgent = true;
    if (state.hasChanges) return;
    _applyFastInMemoryPocketExpenseOverlay();
    if (!_isFastLocalOverlayScheduled) {
      _isFastLocalOverlayScheduled = true;
      Future.microtask(() {
        _isFastLocalOverlayScheduled = false;
        if (mounted) unawaited(_applyFastLocalOverlays());
      });
    }
    final cacheKey = _lastCacheKey;
    if (cacheKey != null) {
      _pocketsMonthCache.clearInFlight(cacheKey);
    }
    if (state.isLoading && _hasLoadedOnce) return;
    _reloadAfterBurst();
  }

  /// Trailing debounce: every signal of one burst restarts the wait, so the
  /// burst ends in a single reload. The local overlay is not delayed.
  void _reloadAfterBurst() {
    _silentReloadTimer?.cancel();
    _silentReloadTimer = Timer(pocketsSilentReloadDebounce, () {
      _silentReloadTimer = null;
      if (mounted) unawaited(_drainPendingSilentReload());
    });
  }

  void _prepareFreshMutationReload() {
    _refreshRevision++;
    final cacheKey = _lastCacheKey;
    if (cacheKey != null) {
      _pocketsMonthCache.invalidate(cacheKey);
    }
  }

  void _applyFastInMemoryPocketExpenseOverlay() {
    // Durable rows own pending state when SQLite is available or still opening.
    // A legacy analytics alias is not evidence of an active queued mutation.
    if (!ref.read(localDatabaseProvider).hasError) return;
    if (!mounted || state.hasChanges || !state.hasDisplayData) return;
    final authUser = ref.read(authProvider);
    if (authUser.uid.trim().isEmpty) return;

    final monthStart = state.periodMonth;
    final overlay = _loadInMemoryPocketOverlayExpenses(
      monthStart: monthStart,
      selectedCurrency: state.currency,
    );
    if (overlay.isEmpty) return;

    final updated = applyLocalPocketExpenseOverlay(
      state: state,
      expenses: overlay,
      selectedCurrencies: params.normalizedSelectedCurrencies,
      rates: ref.read(currencyRateTableProvider).valueOrNull,
    );
    if (!identical(updated, state)) {
      state = updated;
    }
  }

  Future<void> _drainPendingSilentReload() async {
    if (_isDrainingSilentReload) return;
    _isDrainingSilentReload = true;
    try {
      // A running debounce owns the next reload: a burst that is still
      // arriving when a load ends must not be split into two loads.
      while (mounted &&
          _hasPendingSilentReload &&
          !state.hasChanges &&
          _silentReloadTimer == null) {
        if (_incomingPages() case final pages?) {
          unawaited(
            pages
                .timeout(
                  // A dead connection holds a month up no longer than its own.
                  PocketsMonthRequestGate.defaultSendTimeout,
                  onTimeout: () => _isReloadUrgent = true,
                )
                .then((_) {
                  if (mounted) _reloadAfterBurst();
                }),
          );
          return;
        }
        _hasPendingSilentReload = false;
        _noticeWhatChanged();
        await _load(bypassCache: true, isUnchanged: !_serverMayDiffer);
      }
    } finally {
      _isDrainingSilentReload = false;
    }
  }

  /// Set while a sync still brings pages and nothing but stored entries asks
  /// for the reload: the server is asked once, when they are in, and not again
  /// for every list that is stored meanwhile.
  Future<void>? _incomingPages() =>
      _isReloadUrgent ||
          !state.hasDisplayData ||
          !ref.exists(mobileSyncServiceProvider)
      ? null
      : ref.read(mobileSyncServiceProvider).valueOrNull?.incomingPages;

  /// Entries stored on this device that still wait to be sent cannot have
  /// changed the server's month; the reload counts them over the month it read
  /// last. Whatever else ended in this burst may have.
  void _noticeWhatChanged() {
    final totals = serverTotalsStep(ref.read);
    final unsent = unsentEntriesStep(ref.read);
    if (totals != _seenTotalsStep || unsent == _seenUnsentStep) {
      _serverMayDiffer = true;
    }
    _seenTotalsStep = totals;
    _seenUnsentStep = unsent;
  }

  /// The month on show holds all that was known when it was read.
  void _noticeShown() {
    _serverMayDiffer = false;
    _isReloadUrgent = false;
  }

  Future<bool> _applyFastLocalPocketExpenseOverlay() async {
    if (!mounted || state.hasChanges || !state.hasDisplayData) return false;
    if (params.scope != PocketsScopeType.personal &&
        params.householdId?.trim().isNotEmpty != true) {
      return false;
    }
    final authUser = ref.read(authProvider);
    if (authUser.uid.trim().isEmpty) return false;

    final monthStart = state.periodMonth;
    final refreshRevision = _refreshRevision;
    try {
      final database = await ref.read(localDatabaseProvider.future);
      if (!mounted ||
          refreshRevision != _refreshRevision ||
          authUser.uid != ref.read(authProvider).uid) {
        return false;
      }
      final query = LocalTransactionsFeedQuery(
        userId: authUser.uid,
        householdId: params.scope == PocketsScopeType.personal
            ? null
            : params.householdId,
        currency: state.currency,
        currencies: params.normalizedSelectedCurrencies,
        type: 'expense',
        startDate: monthStart,
        endDate: calendarDay(
          nextFinancialCycleStart(
            monthStart,
            startDay: state.financialMonthStartDay,
          ),
          -1,
        ),
        pageSize: 500,
      );
      final localRevision = database.transactionRevision;
      final isComplete = await database.isTransactionsFeedCacheComplete(query);
      final mutations = await database.getOutboxMutations();
      final cancelledRevisions = cancelledPocketDecisionRevisions(
        mutations,
        userId: authUser.uid,
      );
      bool wasCancelled(String id, int? revision) =>
          revision != null && cancelledRevisions[id] == revision;
      final explicitOnly = PocketAssignmentIndex.from(
        [
          for (final assignment in state.assignments)
            if (!assignment.isPending ||
                !wasCancelled(assignment.expenseId, assignment.revision))
              assignment,
          ...pendingPocketAssignmentsFromOutbox(
            mutations,
            userId: authUser.uid,
          ),
        ],
        policies: [
          for (final policy in state.membershipPolicies)
            if (!policy.isPending ||
                !wasCancelled(policy.expenseId, policy.revision))
              policy,
          ...pendingPocketPoliciesFromOutbox(mutations, userId: authUser.uid),
        ],
      ).explicitOnlyExpenseIds;
      final localExpenses = await database.getTransactionsFeedItems(
        query,
        syncStatus: isComplete ? null : localSyncStatusLocal,
      );
      // A forecast an actual has replaced is not counted, wherever that
      // actual was assigned.
      final projectedExpenses = pocketProjectedRecurringExpenses(
        rows: state.projectedRecurringExpenses,
        actualExpenses: localExpenses,
      );
      if (!mounted ||
          state.hasChanges ||
          (!isComplete && localExpenses.isEmpty) ||
          refreshRevision != _refreshRevision ||
          localRevision != database.transactionRevision ||
          monthStart != state.periodMonth ||
          authUser.uid != ref.read(authProvider).uid) {
        return false;
      }

      final rates = ref.read(currencyRateTableProvider).valueOrNull;
      if (rates == null &&
          [...localExpenses, ...projectedExpenses].any(
            (entry) =>
                entry.currency?.trim().isNotEmpty == true &&
                entry.currency?.trim().toUpperCase() !=
                    state.currency.trim().toUpperCase(),
          )) {
        return false;
      }
      final updated = isComplete
          ? rebuildPocketSpendingFromLocalFeed(
              state: state,
              expenses: localExpenses,
              isComplete: true,
              projectedExpenses: projectedExpenses,
              selectedCurrencies: params.normalizedSelectedCurrencies,
              rates: rates,
              explicitOnlyExpenseIds: explicitOnly,
            )
          : applyLocalPocketExpenseOverlay(
              state: state,
              expenses: localExpenses,
              selectedCurrencies: params.normalizedSelectedCurrencies,
              rates: rates,
              explicitOnlyExpenseIds: explicitOnly,
            );
      if (!identical(updated, state)) {
        state = updated;
      }
      return isComplete;
    } catch (_) {
      return false;
      // Retain the visible snapshot if SQLite or conversion cannot resolve.
    }
  }

  List<ExpenseEntry> _loadInMemoryPocketOverlayExpenses({
    required DateTime monthStart,
    required String selectedCurrency,
  }) {
    return resolveInMemoryPocketOverlayExpenses(
      scopeType: params.scope,
      householdId: params.householdId,
      monthStart: monthStart,
      financialMonthStartDay: params.normalizedFinancialMonthStartDay,
      selectedCurrency: selectedCurrency,
      selectedCurrencies: params.normalizedSelectedCurrencies,
      personalExpenses: ref.read(analyticsProvider).pendingExpenses,
      householdExpensesByHouseholdId: ref.read(
        householdOptimisticExpensesProvider,
      ),
    );
  }

  dynamic _applyAccountScopeFilter(
    dynamic query,
    String userId, {
    required PocketsScopeType scope,
    required String? householdId,
  }) {
    return switch (scope) {
      PocketsScopeType.personal =>
        query.eq('user_id', userId).isFilter('household_id', null),
      PocketsScopeType.portfolio =>
        query.eq('user_id', userId).eq('household_id', householdId!),
      PocketsScopeType.household => query.eq('household_id', householdId!),
    };
  }

  // ignore: unused_element
  Future<bool> _hasAnyPocketsForPeriodMonth({
    required String periodMonth,
    required String currency,
    required PocketsScopeType scope,
    required String userId,
    required String? householdId,
  }) async {
    var budgetQuery = supabase
        .from('budgets')
        .select('id')
        .eq('period_month', periodMonth)
        .eq('currency', currency);

    budgetQuery = _applyAccountScopeFilter(
      budgetQuery,
      userId,
      scope: scope,
      householdId: householdId,
    );

    final budgetRow = await budgetQuery.limit(1).maybeSingle();
    final budgetId = budgetRow?['id'] as String?;
    if (budgetId == null || budgetId.isEmpty) return false;

    var envelopeQuery = supabase
        .from('budget_envelopes')
        .select('id')
        .eq('budget_id', budgetId)
        .eq('currency', currency);

    envelopeQuery = _applyAccountScopeFilter(
      envelopeQuery,
      userId,
      scope: scope,
      householdId: householdId,
    );

    final envelopeRow = await envelopeQuery.limit(1).maybeSingle();
    return envelopeRow != null;
  }

  /// Public method to trigger data loading. Should be called by the UI
  /// when the pockets page is displayed (not on provider creation).
  ///
  /// This method loads pockets data using the best available currency:
  /// 1. From homeFilterProvider.selectedCurrency (user selection)
  /// 2. From analyticsProvider.preferredCurrency (if loaded)
  /// 3. Fallback to 'USD'
  ///
  /// No polling required - just use what's available.
  ///
  /// [force] marks an explicit user action (retry, a user's own edit): it
  /// reads the month even while automatic reads of it are backing off.
  Future<void> load({bool bypassCache = false, bool force = false}) async {
    if (!mounted) return;
    // Avoid duplicate loads if already loading
    if (state.isLoading && _hasLoadedOnce) return;
    _hasLoadedOnce = true;

    final authUser = ref.read(authProvider);
    if (authUser.isEmpty && !_isPreview) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, error: 'Not authenticated');
      return;
    }

    try {
      await _load(bypassCache: bypassCache, force: force);
    } finally {
      if (mounted && _hasPendingSilentReload && !state.hasChanges) {
        unawaited(_drainPendingSilentReload());
      }
    }
  }

  /// Reconcile the active transaction window before recomputing pocket totals.
  ///
  /// A normal [load] remains local-first. User-initiated pull-to-refresh must
  /// explicitly refresh the transaction feed because a complete local feed
  /// cache otherwise remains authoritative and can hide another household
  /// member's recent edits.
  Future<void> refresh() async {
    if (!_isPreview &&
        ref.read(networkReachabilityProvider).valueOrNull != false) {
      final authUser = ref.read(authProvider);
      final householdId = params.householdId?.trim();
      final hasValidScope =
          params.scope == PocketsScopeType.personal ||
          (householdId != null && householdId.isNotEmpty);
      if (authUser.uid.trim().isNotEmpty &&
          hasValidScope &&
          state.hasDisplayData) {
        final query = buildPocketsTransactionsRefreshQuery(
          userId: authUser.uid,
          params: params,
          state: state,
        );
        try {
          await ref
              .read(transactionsFeedServiceProvider)
              .refreshFromRemote(query);
        } catch (error) {}
      }
    }

    await load(bypassCache: true, force: true);
  }

  Future<void> _load({
    bool bypassCache = false,
    bool force = false,
    bool isUnchanged = false,
  }) async {
    final refreshRevision = _refreshRevision;

    if (!mounted || _stagedEnvelopeSnapshot != null) return;

    // Ensure global invalidation listeners are registered.
    ref.watch(_pocketsMonthCacheInvalidationProvider);

    if (_isPreview) {
      state = state.copyWith(isLoading: true, clearError: true);
      _applyPreviewState();
      return;
    }

    try {
      final authUser = ref.read(authProvider);
      final periodSelection = ref.read(periodFilterProvider);
      final financialMonthStartDay = params.normalizedFinancialMonthStartDay;

      final DateTime monthStart;
      if (params.periodMonth != null) {
        monthStart = financialCycleStartForDate(
          params.periodMonth!,
          startDay: financialMonthStartDay,
        );
      } else {
        final range = resolvePeriodDateRange(
          periodSelection,
          now: ref.read(pocketWallClockProvider)(),
          financialMonthStartDay: financialMonthStartDay,
        );
        monthStart = range.start;
      }

      final periodMonth = _formatDate(monthStart);

      final scopeType = params.scope;
      final isHousehold = scopeType == PocketsScopeType.household;
      final isPortfolio = scopeType == PocketsScopeType.portfolio;
      final householdId =
          params.householdId ?? (_isPreview ? 'preview-house-1' : null);

      if (isHousehold && householdId == null) {
        if (!mounted) return;
        state = PocketsState(
          isLoading: false,
          error: null,
          saved: const [],
          editing: const [],
          budgetId: null,
          periodMonth: monthStart,
          financialMonthStartDay: financialMonthStartDay,
          previousBudget: 0,
          hasPreviousMonthPockets: false,
          currency: params.currency ?? 'USD',
          totalBudget: 0,
          savedTotalBudget: 0,
          unallocatedSpend: 0,
          uncategorized: const [],
          uncategorizedExpenses: const {},
        );
        return;
      }

      if (isPortfolio && householdId == null) {
        if (!mounted) return;
        state = PocketsState(
          isLoading: false,
          error: 'No portfolio selected for portfolio budget view',
          saved: const [],
          editing: const [],
          budgetId: null,
          periodMonth: monthStart,
          financialMonthStartDay: financialMonthStartDay,
          previousBudget: 0,
          hasPreviousMonthPockets: false,
          currency: params.currency ?? 'USD',
          totalBudget: 0,
          savedTotalBudget: 0,
          unallocatedSpend: 0,
          uncategorized: const [],
          uncategorizedExpenses: const {},
        );
        return;
      }

      // Resolve initial currency for this scope/month.
      // Must match main_menu_screen.dart / CurrencyDropdownButton behavior:
      // 1. Home filter's selectedCurrency (set by HomePage + currency selector)
      // 2. Analytics preferred currency
      // 3. Fallback to USD
      final fallbackCurrency = ref.read(selectedHomeCurrencyCodeProvider);
      final requestedCurrency = params.currency?.trim().toUpperCase();
      final allowCurrencyFallback = params.isBootstrapCurrency;
      final initialCurrency = (requestedCurrency ?? fallbackCurrency)
          .toUpperCase();
      var selectedCurrency = initialCurrency;
      final selectedCurrencies = params.normalizedSelectedCurrencies;
      final currenciesKey = _pocketsCurrenciesCacheKey(
        selectedCurrency,
        selectedCurrencies,
      );

      final cacheKey = (
        userId: authUser.uid,
        scope: scopeType,
        householdId: householdId,
        periodMonth: periodMonth,
        currency: selectedCurrency,
        currenciesKey: currenciesKey,
        financialMonthStartDay: financialMonthStartDay,
        includeUpcomingRecurring: params.includeUpcomingRecurring,
        allowCurrencyFallback: allowCurrencyFallback,
      );
      _lastCacheKey = cacheKey;
      final persistedCacheKey = pocketsPersistedCacheKey(
        userId: authUser.uid,
        scope: scopeType.name,
        householdId: householdId,
        periodMonth: periodMonth,
        currency: selectedCurrency,
        currenciesKey: currenciesKey,
        financialMonthStartDay: financialMonthStartDay,
        includeUpcomingRecurring: params.includeUpcomingRecurring,
        allowCurrencyFallback: allowCurrencyFallback,
      );
      final bypassPersistedCache =
          ref.read(pocketsPersistedCacheBypassCountProvider) > 0;

      final now = DateTime.now();
      final pending = await _pendingLocalPocketMutations(
        authUser.uid,
        monthStart,
        selectedCurrency,
      );
      if (!mounted || _refreshRevision != refreshRevision) return;
      if (pending.ownsVisibleSnapshot && state.hasDisplayData) {
        state = state.copyWith(isLoading: false);
        return;
      }
      final isOffline =
          ref.read(networkReachabilityProvider).valueOrNull == false;
      if (!bypassCache || pending.nativeMonthWrite) {
        final cached = _pocketsMonthCache.getAny(cacheKey, now);
        if (cached != null) {
          final isFresh =
              !pending.any &&
              _pocketsMonthCache.isFresh(cacheKey, now, monthStart);

          // Serve cached state immediately.
          if (!mounted) return;
          final cachedWithReviewDraft = await _withNeedsReviewPocketDraft(
            cached.copyWith(isLoading: false, clearError: true),
            userId: authUser.uid,
          );
          if (!mounted || _refreshRevision != refreshRevision) return;
          state = _withPendingCategoryAssignments(cachedWithReviewDraft);

          // If stale, refresh in the background (deduped per key).
          if (!isFresh && !isOffline && !pending.nativeMonthWrite) {
            final existingInFlight = _pocketsMonthCache.getInFlight(cacheKey);
            if (existingInFlight == null) {
              final backgroundRefreshRevision = _refreshRevision;
              unawaited(
                _refreshFromBackend(
                      cacheKey: cacheKey,
                      monthStart: monthStart,
                      periodMonth: periodMonth,
                      scopeType: scopeType,
                      householdId: householdId,
                      initialCurrency: initialCurrency,
                      allowCurrencyFallback: allowCurrencyFallback,
                      showLoadingIndicator: false,
                    )
                    .then((loaded) async {
                      if (!mounted) return;
                      if (_refreshRevision != backgroundRefreshRevision) return;
                      // Avoid clobbering local edits.
                      if (state.hasChanges) return;
                      if (_lastCacheKey != cacheKey) return;
                      final reviewed = await _withNeedsReviewPocketDraft(
                        loaded,
                        userId: authUser.uid,
                      );
                      if (!mounted ||
                          _refreshRevision != backgroundRefreshRevision) {
                        return;
                      }
                      _noticeShown();
                      state = _withPendingCategoryAssignments(reviewed);
                    })
                    .catchError((Object error, StackTrace stackTrace) {}),
              );
            }
          }
          return;
        }

        if (!bypassPersistedCache) {
          final persistedPayload = await readPersistedPocketsCache(
            ref,
            key: persistedCacheKey,
          );
          if (persistedPayload != null) {
            final statePayload = resolvePersistedPocketsStatePayload(
              persistedPayload,
            );
            if (statePayload != null) {
              final persistedState = PocketsState.fromCacheJson(
                statePayload,
              ).copyWith(isLoading: false, clearError: true);
              final cachedAt = resolvePersistedPocketsCachedAt(
                persistedPayload,
              );
              // From before a change it counts as old, also when the read that
              // follows fails.
              final answeredAt =
                  cachedAt == null ||
                      _pocketsMonthCache.isFromBeforeChange(
                        authUser.uid,
                        cachedAt,
                      )
                  ? DateTime.fromMillisecondsSinceEpoch(0)
                  : cachedAt;
              final isFresh =
                  !pending.any &&
                  now.difference(answeredAt) <=
                      _pocketsCacheTtl(cacheKey, monthStart);

              _pocketsMonthCache.set(
                cacheKey,
                persistedState,
                now,
                answeredAt: answeredAt,
              );
              if (!mounted) return;
              // A cold start (also offline) offers Pocket decisions as the
              // server last reported them; the next read confirms or hides.
              if (persistedState.features.canAssignTransactions) {
                ref
                        .read(pocketAssignmentsAvailableHintProvider.notifier)
                        .state =
                    true;
              }
              final persistedWithReviewDraft =
                  await _withNeedsReviewPocketDraft(
                    persistedState,
                    userId: authUser.uid,
                  );
              if (!mounted || _refreshRevision != refreshRevision) return;
              state = _withPendingCategoryAssignments(persistedWithReviewDraft);
              if (!isFresh && !isOffline && !pending.nativeMonthWrite) {
                final backgroundRefreshRevision = _refreshRevision;
                Future<void>(() async {
                  try {
                    final loaded = await _refreshFromBackend(
                      cacheKey: cacheKey,
                      monthStart: monthStart,
                      periodMonth: periodMonth,
                      scopeType: scopeType,
                      householdId: householdId,
                      initialCurrency: initialCurrency,
                      allowCurrencyFallback: allowCurrencyFallback,
                      showLoadingIndicator: false,
                    );
                    if (!mounted) return;
                    if (_refreshRevision != backgroundRefreshRevision) return;
                    if (state.hasChanges) return;
                    if (_lastCacheKey != cacheKey) return;
                    final reviewed = await _withNeedsReviewPocketDraft(
                      loaded,
                      userId: authUser.uid,
                    );
                    if (!mounted ||
                        _refreshRevision != backgroundRefreshRevision) {
                      return;
                    }
                    _noticeShown();
                    state = _withPendingCategoryAssignments(reviewed);
                  } catch (error) {}
                });
              }
              return;
            }
          }
        }
      }

      if (isOffline) {
        if (!state.hasDisplayData) {
          // Never loaded: an empty month would read as a zero budget and
          // offer to create a plan the server may already have.
          state = PocketsState.initial().copyWith(
            isLoading: false,
            error: pocketsOfflineUnavailableError,
          );
          return;
        }
        state = state.copyWith(isLoading: false, clearError: true);
        await _applyFastLocalOverlays();
        return;
      }

      // A month whose last read failed is not re-read automatically until its
      // backoff expires. A visible month stays as it is (local rows still
      // apply); a month never loaded keeps its error, never an empty month.
      final blockingError = force
          ? null
          : _blockingMonthReadError(
              userId: authUser.uid,
              scopeType: scopeType,
              householdId: householdId,
              periodMonth: periodMonth,
              initialCurrency: initialCurrency,
              allowCurrencyFallback: allowCurrencyFallback,
            );
      if (blockingError != null) {
        if (state.hasDisplayData) {
          state = state.copyWith(isLoading: false);
          await _applyFastLocalOverlays();
        } else {
          state = state.copyWith(
            isLoading: false,
            error: ErrorHandler.getUserFriendlyMessage(blockingError),
          );
        }
        return;
      }

      // No cache (or bypass requested), show loader.

      state = state.copyWith(isLoading: true, clearError: true);

      final loadedState = await _refreshFromBackend(
        cacheKey: cacheKey,
        monthStart: monthStart,
        periodMonth: periodMonth,
        scopeType: scopeType,
        householdId: householdId,
        initialCurrency: initialCurrency,
        allowCurrencyFallback: allowCurrencyFallback,
        showLoadingIndicator: true,
        force: force,
        isUnchanged: isUnchanged,
      );
      // Something changed since this read began, and another one follows. What
      // is on show may hold that change already and stays. Where nothing is on
      // show yet, this answer is shown until then.
      bool isOutdated() => _refreshRevision != refreshRevision;
      bool isUseless() =>
          !mounted ||
          authUser.uid != ref.read(authProvider).uid ||
          (isOutdated() && (state.hasDisplayData || state.hasChanges));
      if (isUseless()) return;
      final loadedWithReviewDraft = await _withNeedsReviewPocketDraft(
        loadedState,
        userId: authUser.uid,
      );
      if (isUseless()) return;
      state = _withPendingCategoryAssignments(loadedWithReviewDraft);
      if (isOutdated()) {
        await _applyFastLocalOverlays();
      } else {
        _noticeShown();
      }

      return;
    } catch (e) {
      if (!mounted) return;
      if (_refreshRevision != refreshRevision) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        error: ErrorHandler.getUserFriendlyMessage(e),
      );
    }
  }

  bool _isMissingRpcFunctionError(Object error, String functionName) {
    if (error is! PostgrestException) return false;
    return error.code == '42883' ||
        error.message.toLowerCase().contains(functionName.toLowerCase());
  }

  String _monthRequestKey({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String currency,
    required bool allowCurrencyFallback,
  }) => pocketsMonthRequestKey(
    userId: userId,
    scope: scopeType.name,
    householdId: householdId,
    budgetMonth: _budgetMonthForPeriod(periodMonth),
    currency: currency,
    includeProjectedRecurring: params.includeUpcomingRecurring,
    allowCurrencyFallback: allowCurrencyFallback,
  );

  /// The failure that keeps automatic reads of this month backing off, if
  /// any of the reads it needs is still backing off.
  Object? _blockingMonthReadError({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String initialCurrency,
    required bool allowCurrencyFallback,
  }) {
    final gate = ref.read(pocketsMonthRequestGateProvider);
    final selectedCurrencies = params.normalizedSelectedCurrencies;
    final reads = selectedCurrencies != null && selectedCurrencies.length > 1
        ? [for (final currency in selectedCurrencies) (currency, false)]
        : [(initialCurrency, allowCurrencyFallback)];
    for (final (currency, allowFallback) in reads) {
      final error = gate.blockingError(
        _monthRequestKey(
          userId: userId,
          scopeType: scopeType,
          householdId: householdId,
          periodMonth: periodMonth,
          currency: currency,
          allowCurrencyFallback: allowFallback,
        ),
      );
      if (error != null) return error;
    }
    return null;
  }

  /// Reads of the month the user is looking at (Home period or Pockets page)
  /// start before neighbour preloads and those for the home-screen widgets of
  /// the other Spaces.
  bool _isForegroundMonth(DateTime monthStart) {
    if (ref.exists(householdScopeProvider) &&
        ref.read(householdScopeProvider).activeAccountHouseholdId !=
            params.householdId) {
      return false;
    }
    bool isMonth(DateTime? date) =>
        date != null &&
        financialCycleStartForDate(
              date,
              startDay: params.normalizedFinancialMonthStartDay,
            ) ==
            monthStart;
    if (isMonth(ref.read(pocketsForegroundMonthProvider))) return true;
    final homeSelection = homePeriodSelectionProvider(
      ref.read(authProvider).uid,
    );
    return ref.exists(homeSelection) &&
        isMonth(ref.read(homeSelection).selectedDate);
  }

  Future<Map<String, dynamic>> _fetchPocketsMonthPayload({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String selectedCurrency,
    required bool includeUpcomingRecurring,
    required bool allowCurrencyFallback,
    required bool highPriority,
    required bool force,
    required bool isUnchanged,
  }) {
    // Identical overlapping reads from any provider instance share one call.
    return ref
        .read(pocketsMonthRequestGateProvider)
        .run(
          pocketsMonthRequestKey(
            userId: userId,
            scope: scopeType.name,
            householdId: householdId,
            budgetMonth: _budgetMonthForPeriod(periodMonth),
            currency: selectedCurrency,
            includeProjectedRecurring: includeUpcomingRecurring,
            allowCurrencyFallback: allowCurrencyFallback,
          ),
          () => _sendPocketsMonthRead(
            userId: userId,
            scopeType: scopeType,
            householdId: householdId,
            periodMonth: periodMonth,
            selectedCurrency: selectedCurrency,
            includeUpcomingRecurring: includeUpcomingRecurring,
            allowCurrencyFallback: allowCurrencyFallback,
          ),
          // Only a read without forecasts, which every read is, can go
          // together with others.
          ask: includeUpcomingRecurring
              ? null
              : PocketsMonthAsk(
                  userId: userId,
                  scope: scopeType.name,
                  householdId: householdId,
                  budgetMonth: _budgetMonthForPeriod(periodMonth),
                  currency: selectedCurrency,
                  allowCurrencyFallback: allowCurrencyFallback,
                ),
          highPriority: highPriority,
          force: force,
          isUnchanged: isUnchanged,
        );
  }

  Future<Map<String, dynamic>> _sendPocketsMonthRead({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String selectedCurrency,
    required bool includeUpcomingRecurring,
    required bool allowCurrencyFallback,
  }) async {
    final budgetMonth = _budgetMonthForPeriod(periodMonth);
    try {
      final response = await supabase.rpc(
        'get_pockets_month_v4',
        params: <String, dynamic>{
          'p_user_id': userId,
          'p_scope': switch (scopeType) {
            PocketsScopeType.personal => 'personal',
            PocketsScopeType.portfolio => 'portfolio',
            PocketsScopeType.household => 'household',
          },
          'p_household_id': householdId,
          'p_budget_month': budgetMonth,
          'p_currency': selectedCurrency,
          // Always false: only confirmed recurring occurrences are spending.
          // The server ignores true from older clients.
          'p_include_projected_recurring': includeUpcomingRecurring,
          'p_allow_currency_fallback': allowCurrencyFallback,
        },
      );
      return Map<String, dynamic>.from(response as Map);
    } catch (error) {
      if (!_isMissingRpcFunctionError(error, 'get_pockets_month_v4')) {
        rethrow;
      }

      try {
        final response = await supabase.rpc(
          'get_pockets_month_v3',
          params: <String, dynamic>{
            'p_user_id': userId,
            'p_scope': switch (scopeType) {
              PocketsScopeType.personal => 'personal',
              PocketsScopeType.portfolio => 'portfolio',
              PocketsScopeType.household => 'household',
            },
            'p_household_id': householdId,
            'p_budget_month': budgetMonth,
            'p_currency': selectedCurrency,
            'p_include_projected_recurring': includeUpcomingRecurring,
            'p_allow_currency_fallback': allowCurrencyFallback,
          },
        );
        return Map<String, dynamic>.from(response as Map);
      } catch (v3Error) {
        if (!_isMissingRpcFunctionError(v3Error, 'get_pockets_month_v3')) {
          rethrow;
        }
        final response = await supabase.rpc(
          'get_pockets_month_v2',
          params: <String, dynamic>{
            'p_user_id': userId,
            'p_scope': switch (scopeType) {
              PocketsScopeType.personal => 'personal',
              PocketsScopeType.portfolio => 'portfolio',
              PocketsScopeType.household => 'household',
            },
            'p_household_id': householdId,
            'p_period_month': periodMonth,
            'p_currency': selectedCurrency,
            'p_include_projected_recurring': includeUpcomingRecurring,
            'p_allow_currency_fallback': allowCurrencyFallback,
          },
        );
        return Map<String, dynamic>.from(response as Map);
      }
    }
  }

  Future<PocketsState> _refreshFromBackend({
    required _CacheKey cacheKey,
    required DateTime monthStart,
    required String periodMonth,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String initialCurrency,
    required bool allowCurrencyFallback,
    required bool showLoadingIndicator,
    bool force = false,
    bool isUnchanged = false,
  }) async {
    final refreshRevision = _refreshRevision;
    final existingInFlight = _pocketsMonthCache.getInFlight(cacheKey);
    if (existingInFlight != null) {
      return existingInFlight;
    }
    final highPriority = force || _isForegroundMonth(monthStart);

    Future<PocketsState> doFetch() async {
      final authUser = ref.read(authProvider);
      var selectedCurrency = initialCurrency;

      final selectedCurrencies = params.normalizedSelectedCurrencies;
      final hasMultiCurrencySelection =
          selectedCurrencies != null && selectedCurrencies.length > 1;
      final rateTable = hasMultiCurrencySelection
          ? await ref.read(currencyRateTableProvider.future)
          : null;
      final payloads = hasMultiCurrencySelection
          ? await Future.wait(
              selectedCurrencies.map(
                (currency) => _fetchPocketsMonthPayload(
                  userId: authUser.uid,
                  scopeType: scopeType,
                  householdId: householdId,
                  periodMonth: periodMonth,
                  selectedCurrency: currency,
                  includeUpcomingRecurring: cacheKey.includeUpcomingRecurring,
                  allowCurrencyFallback: false,
                  highPriority: highPriority,
                  force: force,
                  isUnchanged: isUnchanged,
                ),
              ),
            )
          : <Map<String, dynamic>>[
              await _fetchPocketsMonthPayload(
                userId: authUser.uid,
                scopeType: scopeType,
                householdId: householdId,
                periodMonth: periodMonth,
                selectedCurrency: selectedCurrency,
                includeUpcomingRecurring: cacheKey.includeUpcomingRecurring,
                allowCurrencyFallback: allowCurrencyFallback,
                highPriority: highPriority,
                force: force,
                isUnchanged: isUnchanged,
              ),
            ];
      final payload = payloads.firstWhere(
        (payload) =>
            (payload['selected_currency'] as String?)?.toUpperCase() ==
            selectedCurrency.toUpperCase(),
        orElse: () => payloads.first,
      );
      final budgetRows = payloads
          .map((payload) => payload['budget'])
          .whereType<Map>()
          .toList(growable: false);
      final budgetRow = payload['budget'] as Map?;
      final budgetId =
          budgetRow?['id']?.toString() ??
          (budgetRows.isEmpty ? null : budgetRows.first['id']?.toString());
      final rpcCurrency = payload['selected_currency'] as String?;
      if (!hasMultiCurrencySelection) {
        selectedCurrency = resolvePocketResponseCurrency(
          requestedCurrency: initialCurrency,
          responseCurrency: rpcCurrency,
          allowCurrencyFallback: allowCurrencyFallback,
        );
      }

      double centsInSelectedCurrency(num? amountCents, String? sourceCurrency) {
        final rawCents = amountCents?.toDouble() ?? 0.0;
        if (!hasMultiCurrencySelection || rateTable == null) {
          return rawCents;
        }
        final source = sourceCurrency?.trim().toUpperCase();
        if (source == null || source.isEmpty || source == selectedCurrency) {
          return rawCents;
        }
        return rateTable.convert(rawCents / 100.0, source, selectedCurrency) *
            100.0;
      }

      final hasPreviousMonthPockets = payloads.any(
        (payload) => payload['has_previous_month_pockets'] == true,
      );
      final previousBudget = payloads.fold<double>(0.0, (sum, payload) {
        final sourceCurrency = (payload['selected_currency'] as String?)
            ?.toUpperCase();
        return sum +
            centsInSelectedCurrency(
              payload['previous_budget_cents'] as num?,
              sourceCurrency,
            );
      });
      final totalBudget = budgetRows.fold<double>(0.0, (sum, row) {
        return sum +
            centsInSelectedCurrency(
              row['total_budget_cents'] as num?,
              row['currency'] as String?,
            );
      });
      final nativeBudgetByCurrency = <String, double>{};
      for (final currency in selectedCurrencies ?? <String>[selectedCurrency]) {
        final normalized = currency.trim().toUpperCase();
        if (normalized.isNotEmpty) {
          nativeBudgetByCurrency[normalized] = 0;
        }
      }
      for (final row in budgetRows) {
        final currency = (row['currency'] as String?)?.trim().toUpperCase();
        if (currency == null || currency.isEmpty) continue;
        final amount =
            ((row['total_budget_cents'] as num?)?.toDouble() ?? 0) / 100.0;
        nativeBudgetByCurrency.update(
          currency,
          (current) => current + amount,
          ifAbsent: () => amount,
        );
      }

      final envRows = payloads
          .expand((payload) => ((payload['envelopes'] as List?) ?? const []))
          .cast<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);

      final envIds = envRows
          .map((e) => e['id'] as String)
          .toList(growable: false);

      // Servers before 20261230110000 return the Pockets without their picture.
      if (envRows.any((row) => !row.containsKey('logo_url'))) {
        try {
          final logoRows = await supabase
              .from('budget_envelopes')
              .select('id,logo_url')
              .inFilter('id', envIds);
          final logoUrlByEnvelopeId = <String, String?>{
            for (final row in (logoRows as List?) ?? const [])
              if (row is Map && row['id'] is String)
                row['id'] as String: row['logo_url'] as String?,
          };
          for (final row in envRows) {
            row['logo_url'] = logoUrlByEnvelopeId[row['id'] as String];
          }
        } catch (error) {}
      }

      final allocationRows = payloads
          .expand((payload) => ((payload['allocations'] as List?) ?? const []))
          .cast<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);
      final allocationCentsByEnvelopeId = <String, int>{
        for (final row in allocationRows)
          if ((row['envelope_id'] as String?) != null)
            if (((row['amount_cents'] as num?)?.toInt() ?? 0) > 0)
              (row['envelope_id'] as String): (row['amount_cents'] as num?)!
                  .toInt(),
      };

      final categoryLinksRows = payloads
          .expand(
            (payload) => ((payload['category_links'] as List?) ?? const []),
          )
          .cast<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);

      final categoriesByEnvelopeId = <String, List<String>>{};
      for (final row in categoryLinksRows) {
        final envId = row['envelope_id'] as String;
        final category = (row['category'] as String? ?? '')
            .trim()
            .toLowerCase();
        if (category.isEmpty) continue;
        categoriesByEnvelopeId.putIfAbsent(envId, () => []).add(category);
      }

      // Pockets V2: rollout state and explicit decisions. Confirmed server
      // rows come first and pending local decisions last, so the latest
      // local choice wins until the server confirms or rejects it.
      final pocketFeatures = PocketFeatures.fromJson(
        payload['pocket_features'],
      );
      final serverAssignments = payloads
          .expand((item) => parsePocketAssignments(item['pocket_assignments']))
          .toList(growable: false);
      final pendingAssignments = await _loadPendingPocketAssignments(
        authUser.uid,
      );
      final effectiveAssignments = <PocketAssignment>[
        ...serverAssignments,
        ...pendingAssignments,
      ];
      // Expenses saved with an explicit Pocket count only where they were
      // added: confirmed policies of this cycle, then pending local changes.
      final serverPolicies = {
        for (final item in payloads)
          for (final policy in parsePocketMembershipPolicies(
            item['pocket_membership_policies'],
          ))
            policy.expenseId: policy,
      }.values.toList(growable: false);
      final pendingPolicies = await _loadPendingPocketPolicies(authUser.uid);
      final effectivePolicies = [...serverPolicies, ...pendingPolicies];
      final assignmentIndex = PocketAssignmentIndex.from(
        effectiveAssignments,
        policies: effectivePolicies,
      );
      final serverAssignmentIndex = PocketAssignmentIndex.from(
        serverAssignments,
        policies: serverPolicies,
      );
      final decidedPocketIds = assignmentIndex.pocketIdsWithDecisions;
      final envRowById = <String, Map<String, dynamic>>{
        for (final row in envRows) row['id'] as String: row,
      };
      final serverSpentByEnvelopeId = <String, int>{
        for (final item in payloads)
          for (final row
              in ((item['spent_by_envelope'] as List?) ?? const [])
                  .whereType<Map>())
            if (row['envelope_id'] != null &&
                (row['spent_cents'] as num?) != null)
              row['envelope_id'].toString(): (row['spent_cents'] as num)
                  .round(),
      };
      // Like the server, a cycle containing an explicit-only expense (also a
      // pending one) computes every Pocket with the membership rules.
      final policyScopeId = scopeType == PocketsScopeType.personal
          ? null
          : householdId;
      final promotesEveryPocket =
          serverPolicies.isNotEmpty ||
          pendingPolicies.any(
            (policy) =>
                policy.isExplicitOnly &&
                !policy.isHeld &&
                policy.belongsTo(
                  householdId: policyScopeId,
                  start: monthStart,
                  end: nextFinancialCycleStart(
                    monthStart,
                    startDay: cacheKey.financialMonthStartDay,
                  ),
                ),
          );
      bool isV2Envelope(Map<String, dynamic> row) =>
          promotesEveryPocket ||
          row['calculation_mode'] == 'v2' ||
          row['currency_tracking'] == 'all' ||
          decidedPocketIds.contains(row['rollover_group_id']?.toString());
      final hasV2Pockets = envRows.any(isV2Envelope);
      // Register as soon as the backend knows Pockets V2, before any scope is
      // activated, so adoption can be measured ahead of activation (Desktop
      // registers at session start in the same way).
      if (payload.containsKey('pocket_features')) {
        unawaited(_registerPocketClientCapability(authUser.uid));
      }

      // CRITICAL: treat RPC actual_expenses as persisted rows only.
      // STRICT REQUIREMENT: the recurring month projection is merged below on
      // purpose. Do not mix recurring template rows into actual_expenses or the
      // monthly pocket totals will double count.
      final actualExpenses = await _loadPocketMonthTransactions(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        monthStart: monthStart,
        financialMonthStartDay: cacheKey.financialMonthStartDay,
        selectedCurrency: selectedCurrency,
        selectedCurrencies: selectedCurrencies,
      );
      final filteredActualExpenses = filterPocketActualExpenses(actualExpenses);
      final pendingLocalOnlyExpenses =
          await _loadLocalPocketExpensesForStatuses(
            userId: authUser.uid,
            scopeType: scopeType,
            householdId: householdId,
            monthStart: monthStart,
            financialMonthStartDay: cacheKey.financialMonthStartDay,
            selectedCurrency: selectedCurrency,
            selectedCurrencies: selectedCurrencies,
            syncStatuses: const [localSyncStatusLocal],
          );
      final syncedLocalExpenses = await _loadLocalPocketExpensesForStatuses(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        monthStart: monthStart,
        financialMonthStartDay: cacheKey.financialMonthStartDay,
        selectedCurrency: selectedCurrency,
        selectedCurrencies: selectedCurrencies,
        syncStatuses: const [localSyncStatusSynced],
      );
      final pendingLocalExpenses = _mergeUniqueExpenses(
        pendingLocalOnlyExpenses,
        syncedLocalExpenses,
      );
      final inMemoryOverlayExpenses = ref.read(localDatabaseProvider).hasError
          ? _loadInMemoryPocketOverlayExpenses(
              monthStart: monthStart,
              selectedCurrency: selectedCurrency,
            )
          : const <ExpenseEntry>[];
      final localOverlayExpenses = hasMultiCurrencySelection
          ? inMemoryOverlayExpenses
          : _mergeUniqueExpenses(pendingLocalExpenses, inMemoryOverlayExpenses);
      final actualExpensesWithPending = _mergeUniqueExpenses(
        filteredActualExpenses,
        localOverlayExpenses,
      );

      // Server forecasts count by the same rule whether or not the month has
      // actual rows; an empty month uses the server totals, which include
      // them.
      final serverProjectedRows = cacheKey.includeUpcomingRecurring
          ? _projectedRecurringRowsOf(payloads)
          : const <Map<String, dynamic>>[];
      final projectedRecurringExpenses = pocketProjectedRecurringExpenses(
        rows: serverProjectedRows,
        actualExpenses: actualExpensesWithPending,
      );

      // Unconfirmed recurring occurrences are not spending (owner rule
      // 2026-12-17): the flag is always false and the server returns no
      // forecast rows, so this list holds actual rows only.
      final monthlyExpenses = <ExpenseEntry>[
        ...actualExpensesWithPending,
        ...projectedRecurringExpenses,
      ];
      final spendExpenses = hasMultiCurrencySelection
          ? convertTransactionsToCurrency(
              monthlyExpenses,
              targetCurrency: selectedCurrency,
              rates: await ref.read(currencyRateTableProvider.future),
            )
          : monthlyExpenses;
      final monthlyExpenseRows = monthlyExpenses
          .map((expense) => expense.toJson())
          .toList(growable: false);
      final pocketShellsForNativeSpend = envRows
          .map((row) {
            final id = row['id'] as String;
            final currency = row['currency'] as String? ?? selectedCurrency;
            final rawAmountCents =
                allocationCentsByEnvelopeId[id] ??
                (row['budget_amount_cents'] as num?)?.toInt() ??
                0;
            return PocketEnvelope(
              id: id,
              name: row['name'] as String? ?? '',
              budgetAmountCents: rawAmountCents,
              spent: 0,
              currency: currency,
              icon: row['icon']?.toString(),
              color: row['color'] as String?,
              logoUrl: row['logo_url'] as String?,
              budgetId: row['budget_id'] as String? ?? budgetId,
              householdId: row['household_id'] as String?,
              rolloverGroupId: row['rollover_group_id'] as String?,
              rolloverEnabled: row['rollover_enabled'] == true,
              rolloverNegative: row['rollover_negative'] == true,
              rolloverCapCents: (row['rollover_cap_cents'] as num?)?.toInt(),
              openingRolloverCents:
                  (row['opening_rollover_cents'] as num?)?.toInt() ?? 0,
              rolloverFromPreviousCents:
                  (row['rollover_from_previous_cents'] as num?)?.toInt() ?? 0,
              automaticIncomingCents: (row['automatic_incoming_cents'] as num?)
                  ?.toInt(),
              carryOverrideCents: (row['carry_override_cents'] as num?)
                  ?.toInt(),
              hasCarryOverrideFields: row.containsKey('carry_override_cents'),
              hasRolloverFields: _rowHasRolloverFields(row),
              availableBudgetCents:
                  (row['available_budget_cents'] as num?)?.toInt() ??
                  rawAmountCents,
              remainingCents: (row['remaining_cents'] as num?)?.toInt(),
              lastUpdated: DateTime.now(),
            );
          })
          .toList(growable: false);
      final nativeSpentById = hasMultiCurrencySelection
          ? calculatePocketNativeSpentByEnvelopeId(
              pockets: pocketShellsForNativeSpend,
              categoriesByEnvelopeId: categoriesByEnvelopeId,
              expenses: monthlyExpenses,
            )
          : const <String, double>{};

      final rpcTotalMonthlySpend = payloads.fold<double>(0, (sum, payload) {
        final sourceCurrency = (payload['selected_currency'] as String?)
            ?.toUpperCase();
        return sum +
            centsInSelectedCurrency(
                  payload['total_spend_cents'] as num?,
                  sourceCurrency,
                ) /
                100.0;
      });
      final shouldComputeSpendFromTransactions =
          actualExpensesWithPending.isNotEmpty;
      final spentById = <String, double>{};
      final aggregateSpentById = <String, double>{};
      final decisionExpenses = hasV2Pockets
          ? await _loadPocketDecisionExpenses(
              pendingAssignments,
              userId: authUser.uid,
              policyExpenseIds: {
                for (final policy in pendingPolicies)
                  if (!policy.isExplicitOnly) policy.expenseId,
              },
              knownExpenseIds: {
                for (final expense in actualExpensesWithPending) expense.id,
              },
              householdId: householdId,
              monthStart: monthStart,
              financialMonthStartDay: cacheKey.financialMonthStartDay,
            )
          : const <ExpenseEntry>[];
      // Pending foreign contributions per V2 Pocket: estimated or missing.
      final pendingFxByEnvelopeId = <String, ({int missing, int estimated})>{};
      final totalMonthlySpend = resolvePocketMonthTotalSpend(
        hasTransactionData: shouldComputeSpendFromTransactions,
        transactionExpenses: spendExpenses,
        rpcTotalSpend: rpcTotalMonthlySpend,
      );

      if (shouldComputeSpendFromTransactions) {
        // Preserve existing semantics: when projections are included, all spend
        // calculations include both actual + projected expenses.
        final rateTable = hasV2Pockets
            ? await ref.read(currencyRateTableProvider.future)
            : null;
        // Server forecast rows (category membership only), so V2 Pockets
        // match the authoritative calculation and the detail list. A row an
        // actual has replaced is left out, as for legacy Pockets.
        final countedProjectedIds = {
          for (final expense in projectedRecurringExpenses) expense.id,
        };
        final v2ProjectedRows = [
          for (final row in serverProjectedRows)
            if (countedProjectedIds.contains(row['id']?.toString())) row,
        ];
        final v2NativeExpenses = [
          ...actualExpensesWithPending,
          ...decisionExpenses,
        ];
        for (final envId in envIds) {
          final envRow = envRowById[envId];
          if (envRow != null && isV2Envelope(envRow)) {
            final v2Spend = resolveV2PocketSpend(
              // A Pocket promoted locally keeps the server's legacy spend as
              // the base of its pending changes.
              envelopeRow:
                  envRow['spent_cents'] == null &&
                      serverSpentByEnvelopeId[envId] != null
                  ? {...envRow, 'spent_cents': serverSpentByEnvelopeId[envId]}
                  : envRow,
              categories: (categoriesByEnvelopeId[envId] ?? const <String>[])
                  .toSet(),
              nativeExpenses: v2NativeExpenses,
              projectedRows: v2ProjectedRows,
              pendingLocalExpenseIds: {
                for (final expense in localOverlayExpenses) expense.id,
              },
              assignments: assignmentIndex,
              serverAssignments: serverAssignmentIndex,
              rates: rateTable?.rates ?? const <String, double>{},
              onPendingConversion: ({required bool missing}) {
                final current =
                    pendingFxByEnvelopeId[envId] ?? (missing: 0, estimated: 0);
                pendingFxByEnvelopeId[envId] = missing
                    ? (
                        missing: current.missing + 1,
                        estimated: current.estimated,
                      )
                    : (
                        missing: current.missing,
                        estimated: current.estimated + 1,
                      );
              },
            );
            spentById[envId] = v2Spend / 100.0;
            aggregateSpentById[envId] =
                centsInSelectedCurrency(
                  v2Spend,
                  (envRow['currency'] as String?)?.toUpperCase(),
                ) /
                100.0;
            continue;
          }
          final categories = categoriesByEnvelopeId[envId] ?? const <String>[];
          if (categories.isEmpty) {
            spentById[envId] = 0.0;
            aggregateSpentById[envId] = 0.0;
            continue;
          }
          var totalSpent = 0.0;
          for (final expense in spendExpenses) {
            final expenseCategory = (expense.category ?? '')
                .trim()
                .toLowerCase();
            if (categories.contains(expenseCategory)) {
              totalSpent += expense.spendingEffect;
            }
          }
          aggregateSpentById[envId] = totalSpent;
          spentById[envId] = hasMultiCurrencySelection
              ? nativeSpentById[envId] ?? 0.0
              : totalSpent;
        }
      } else {
        for (final payload in payloads) {
          final sourceCurrency = (payload['selected_currency'] as String?)
              ?.toUpperCase();
          final spentRows =
              ((payload['spent_by_envelope'] as List?) ?? const [])
                  .cast<Map>()
                  .map((row) => Map<String, dynamic>.from(row));
          for (final row in spentRows) {
            final envId = row['envelope_id']?.toString();
            if (envId == null || envId.isEmpty) continue;
            final rawSpentCents =
                (row['spent_cents'] as num?)?.toDouble() ?? 0.0;
            spentById[envId] = rawSpentCents / 100.0;
            aggregateSpentById[envId] =
                centsInSelectedCurrency(rawSpentCents, sourceCurrency) / 100.0;
          }
        }

        // Ensure empty envelopes still get 0 spent.
        for (final envId in envIds) {
          spentById.putIfAbsent(envId, () => 0.0);
          aggregateSpentById.putIfAbsent(envId, () => 0.0);
        }
      }

      final pockets = envRows.map((row) {
        final id = row['id'] as String;
        final name = row['name'] as String? ?? '';
        final currency = row['currency'] as String? ?? selectedCurrency;
        final resolvedAmountCents =
            allocationCentsByEnvelopeId[id] ??
            (row['budget_amount_cents'] as num?)?.toInt() ??
            0;
        final spent = spentById[id] ?? 0;
        final hhId = row['household_id'] as String?;

        // Icon can be stored as an int codepoint or a string name in the DB.
        // Use toString() to preserve whatever value is present instead of
        // dropping non-string types to null via a failed cast.
        final dynamic rawIcon = row['icon'];
        final String? icon = rawIcon?.toString();

        final color = row['color'] as String?;
        final bId = row['budget_id'] as String? ?? budgetId;
        final availableBudgetCents =
            (row['available_budget_cents'] as num?)?.toInt() ??
            resolvedAmountCents;
        final spentCents = (spent * 100).round();
        final remainingCents = shouldComputeSpendFromTransactions
            ? availableBudgetCents - spentCents
            : (row['remaining_cents'] as num?)?.toInt() ??
                  (availableBudgetCents - spentCents);

        return PocketEnvelope(
          id: id,
          name: name,
          budgetAmountCents: resolvedAmountCents,
          spent: spent,
          currency: currency,
          icon: icon,
          color: color,
          logoUrl: row['logo_url'] as String?,
          budgetId: bId,
          householdId: hhId,
          rolloverGroupId: row['rollover_group_id'] as String?,
          rolloverEnabled: row['rollover_enabled'] == true,
          rolloverNegative: row['rollover_negative'] == true,
          rolloverCapCents: (row['rollover_cap_cents'] as num?)?.toInt(),
          openingRolloverCents:
              (row['opening_rollover_cents'] as num?)?.toInt() ?? 0,
          rolloverFromPreviousCents:
              (row['rollover_from_previous_cents'] as num?)?.toInt() ?? 0,
          automaticIncomingCents: (row['automatic_incoming_cents'] as num?)
              ?.toInt(),
          carryOverrideCents: (row['carry_override_cents'] as num?)?.toInt(),
          hasCarryOverrideFields: row.containsKey('carry_override_cents'),
          hasRolloverFields: _rowHasRolloverFields(row),
          availableBudgetCents: availableBudgetCents,
          remainingCents: remainingCents,
          lastUpdated: DateTime.now(),
          currencyTracking: switch (row['currency_tracking']) {
            'all' => 'all',
            'base' => 'base',
            _ => null,
          },
          calculationMode: isV2Envelope(row) ? 'v2' : 'legacy',
          manualMemberCount: (row['manual_member_count'] as num?)?.toInt() ?? 0,
          fxMissingCount: (row['fx_missing_count'] as num?)?.toInt() ?? 0,
          fxEstimatedCount: (row['fx_estimated_count'] as num?)?.toInt() ?? 0,
          fxProvisionalCount:
              (row['fx_provisional_count'] as num?)?.toInt() ?? 0,
          // The server's spend of this instance: the base local pending
          // changes are estimated on (any Pocket can be promoted locally).
          serverSpentCents:
              (row['spent_cents'] as num?)?.toInt() ??
              serverSpentByEnvelopeId[id],
          pendingFxMissingCount: pendingFxByEnvelopeId[id]?.missing ?? 0,
          pendingFxEstimatedCount: pendingFxByEnvelopeId[id]?.estimated ?? 0,
        );
      }).toList();

      final uncategorized = <UncategorizedCategory>[];
      final uncategorizedExpensesMap = <String, List<Map<String, dynamic>>>{};

      var v2UnassignedSpend = 0.0;
      if (shouldComputeSpendFromTransactions && hasV2Pockets) {
        // Pockets V2: the server's unassigned lists are authoritative. They
        // contain every eligible row (including forecasts) that belongs to no
        // Pocket of the scope in any currency, never total minus overlapping
        // Pocket totals. Pending includes leave them at once
        // (withoutIncludedUnassignedExpenses); other pending changes reach
        // them after sync. Pocket spending above already reflects them.
        for (final item in payloads) {
          final sourceCurrency = (item['selected_currency'] as String?)
              ?.toUpperCase();
          for (final row
              in ((item['uncategorized_totals'] as List?) ?? const [])
                  .whereType<Map>()) {
            final category = (row['category'] as String? ?? 'uncategorized')
                .trim()
                .toLowerCase();
            final amount =
                centsInSelectedCurrency(
                  row['amount_cents'] as num?,
                  sourceCurrency,
                ) /
                100.0;
            v2UnassignedSpend += amount;
            final index = uncategorized.indexWhere(
              (entry) => entry.category == category,
            );
            if (index >= 0) {
              uncategorized[index] = UncategorizedCategory(
                category: category,
                amount: uncategorized[index].amount + amount,
              );
            } else {
              uncategorized.add(
                UncategorizedCategory(category: category, amount: amount),
              );
            }
          }
          for (final group
              in ((item['uncategorized_expenses'] as List?) ?? const [])
                  .whereType<Map>()) {
            final category = (group['category'] as String? ?? 'uncategorized')
                .trim()
                .toLowerCase();
            final expenses = ((group['expenses'] as List?) ?? const [])
                .whereType<Map>()
                .map(
                  (row) => <String, dynamic>{
                    ...Map<String, dynamic>.from(row),
                    pocketUnassignedDisplayCentsKey: centsInSelectedCurrency(
                      row['amount_cents'] as num?,
                      sourceCurrency,
                    ),
                  },
                )
                .toList(growable: false);
            if (expenses.isEmpty) continue;
            uncategorizedExpensesMap
                .putIfAbsent(category, () => <Map<String, dynamic>>[])
                .addAll(expenses);
          }
        }
      } else if (shouldComputeSpendFromTransactions) {
        // When projecting recurring spend, build uncategorized from the same
        // combined expense list as before.
        final expenseTotalsByCategory = calculatePocketCategorySpendingTotals(
          spendExpenses,
        );

        final linkedCategories = categoryLinksRows
            .map((r) => ((r['category'] as String?) ?? '').trim().toLowerCase())
            .where((c) => c.isNotEmpty)
            .toSet();

        expenseTotalsByCategory.forEach((cat, amount) {
          if (!linkedCategories.contains(cat)) {
            final key = cat.isEmpty ? 'uncategorized' : cat;
            uncategorized.add(
              UncategorizedCategory(category: key, amount: amount),
            );
            final matches = monthlyExpenseRows.where((row) {
              final rowCategory =
                  (row['category'] as String? ?? 'uncategorized')
                      .trim()
                      .toLowerCase();
              return rowCategory == cat;
            });
            for (final m in matches) {
              uncategorizedExpensesMap
                  .putIfAbsent(key, () => <Map<String, dynamic>>[])
                  .add(m);
            }
          }
        });
      } else {
        final uncategorizedTotalsRows =
            ((payload['uncategorized_totals'] as List?) ?? const [])
                .cast<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList(growable: false);
        for (final row in uncategorizedTotalsRows) {
          final category = (row['category'] as String? ?? 'uncategorized')
              .trim()
              .toLowerCase();
          final amount =
              ((row['amount_cents'] as num?)?.toDouble() ?? 0.0) / 100.0;
          uncategorized.add(
            UncategorizedCategory(category: category, amount: amount),
          );
        }

        final uncategorizedExpenseGroups =
            ((payload['uncategorized_expenses'] as List?) ?? const [])
                .cast<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList(growable: false);
        for (final group in uncategorizedExpenseGroups) {
          final category = (group['category'] as String? ?? 'uncategorized')
              .trim()
              .toLowerCase();
          final expenses = ((group['expenses'] as List?) ?? const [])
              .cast<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false);
          if (expenses.isEmpty) continue;
          uncategorizedExpensesMap[category] = expenses;
        }
      }

      final totalEnvelopeSpend = aggregateSpentById.values.fold<double>(
        0,
        (sum, amount) => sum + amount,
      );

      final unallocatedSpend =
          shouldComputeSpendFromTransactions && hasV2Pockets
          ? math.max(0.0, v2UnassignedSpend)
          : math.max(0.0, totalMonthlySpend - totalEnvelopeSpend);

      if (pocketFeatures.canAssignTransactions) {
        ref.read(pocketAssignmentsAvailableHintProvider.notifier).state = true;
      }

      final loadedState = PocketsState(
        features: pocketFeatures,
        assignments: effectiveAssignments,
        membershipPolicies: effectivePolicies,
        isLoading: false,
        error: null,
        saved: pockets,
        editing: pockets.map((p) => p.copyWith()).toList(),
        budgetId: budgetId,
        serverRevision: _parseOptionalInt(payload['server_revision']),
        periodMonth: monthStart,
        financialMonthStartDay: cacheKey.financialMonthStartDay,
        previousBudget: previousBudget / 100.0,
        hasPreviousMonthPockets: hasPreviousMonthPockets,
        currency: selectedCurrency,
        totalBudget: totalBudget / 100.0,
        savedTotalBudget: totalBudget / 100.0, // Initialize saved budget
        nativeBudgetByCurrency: nativeBudgetByCurrency,
        aggregateTotalSpent: totalMonthlySpend,
        aggregateSpentByEnvelopeId: aggregateSpentById,
        unallocatedSpend: unallocatedSpend,
        uncategorized: uncategorized,
        uncategorizedExpenses: uncategorizedExpensesMap,
        envelopeCategories: categoriesByEnvelopeId.map(
          (key, value) => MapEntry(key, value.toList(growable: false)),
        ),
        savedEnvelopeCategories: categoriesByEnvelopeId.map(
          (key, value) => MapEntry(key, value.toList(growable: false)),
        ),
        localOverlayExpenseIds: actualExpensesWithPending
            .expand(_pocketExpenseAppliedKeys)
            .toSet(),
        projectedRecurringExpenses: serverProjectedRows,
      );
      if (!shouldComputeSpendFromTransactions && decisionExpenses.isNotEmpty) {
        return applyLocalV2PocketSpend(
          state: loadedState,
          expenses: decisionExpenses,
          pendingAssignments: pendingAssignments,
          pendingPolicies: pendingPolicies,
          selectedCurrencies: params.normalizedSelectedCurrencies,
          rates:
              ref.read(currencyRateTableProvider).valueOrNull?.rates ??
              const <String, double>{},
          promoteEveryPocket: promotesEveryPocket,
        );
      }
      return withoutIncludedUnassignedExpenses(loadedState);
    }

    final now = DateTime.now();
    final future = doFetch();
    _pocketsMonthCache.setInFlight(cacheKey, future, now);

    if (showLoadingIndicator && mounted && !state.hasDisplayData) {
      state = state.copyWith(isLoading: true, clearError: true);
    }

    try {
      final loaded = await future;
      final completedAt = DateTime.now();
      if (!mounted || _refreshRevision != refreshRevision) {
        return loaded;
      }
      // The write receipt is newer than a read started against an older plan.
      final revision = state.serverRevision;
      if (params.normalizedSelectedCurrencies == null &&
          revision != null &&
          state.periodMonth == loaded.periodMonth &&
          state.currency == loaded.currency &&
          (loaded.serverRevision ?? -1) < revision) {
        return state.copyWith(isLoading: false);
      }
      _pocketsMonthCache.set(cacheKey, loaded, completedAt);

      // If the RPC selected a different currency (bootstrap fallback), cache
      // under that effective currency too so subsequent navigations hit.
      if (loaded.currency.toUpperCase() != cacheKey.currency.toUpperCase()) {
        final effectiveKey = (
          userId: cacheKey.userId,
          scope: cacheKey.scope,
          householdId: cacheKey.householdId,
          periodMonth: cacheKey.periodMonth,
          currency: loaded.currency.toUpperCase(),
          currenciesKey: cacheKey.currenciesKey,
          financialMonthStartDay: cacheKey.financialMonthStartDay,
          includeUpcomingRecurring: cacheKey.includeUpcomingRecurring,
          allowCurrencyFallback: cacheKey.allowCurrencyFallback,
        );
        _pocketsMonthCache.set(effectiveKey, loaded, completedAt);
        unawaited(
          persistPocketsCache(
            ref,
            key: pocketsPersistedCacheKey(
              userId: cacheKey.userId,
              scope: cacheKey.scope.name,
              householdId: cacheKey.householdId,
              periodMonth: cacheKey.periodMonth,
              currency: loaded.currency.toUpperCase(),
              currenciesKey: cacheKey.currenciesKey,
              financialMonthStartDay: cacheKey.financialMonthStartDay,
              includeUpcomingRecurring: cacheKey.includeUpcomingRecurring,
              allowCurrencyFallback: cacheKey.allowCurrencyFallback,
            ),
            payload: {
              'cached_at': completedAt.toIso8601String(),
              'state': loaded.toCacheJson(),
            },
          ),
        );
      }
      unawaited(
        persistPocketsCache(
          ref,
          key: pocketsPersistedCacheKey(
            userId: cacheKey.userId,
            scope: cacheKey.scope.name,
            householdId: cacheKey.householdId,
            periodMonth: cacheKey.periodMonth,
            currency: cacheKey.currency,
            currenciesKey: cacheKey.currenciesKey,
            financialMonthStartDay: cacheKey.financialMonthStartDay,
            includeUpcomingRecurring: cacheKey.includeUpcomingRecurring,
            allowCurrencyFallback: cacheKey.allowCurrencyFallback,
          ),
          payload: {
            'cached_at': completedAt.toIso8601String(),
            'state': loaded.toCacheJson(),
          },
        ),
      );

      return loaded;
    } finally {
      _pocketsMonthCache.clearInFlight(cacheKey);
    }
  }

  Future<List<ExpenseEntry>> _loadPocketMonthTransactions({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required DateTime monthStart,
    required int financialMonthStartDay,
    required String selectedCurrency,
    required List<String>? selectedCurrencies,
  }) async {
    if (userId.trim().isEmpty) return const <ExpenseEntry>[];
    if (scopeType != PocketsScopeType.personal &&
        (householdId == null || householdId.trim().isEmpty)) {
      return const <ExpenseEntry>[];
    }

    final monthEnd = calendarDay(
      nextFinancialCycleStart(monthStart, startDay: financialMonthStartDay),
      -1,
    );
    final query = TransactionsFeedQuery(
      userId: userId,
      householdId: scopeType == PocketsScopeType.personal ? null : householdId,
      selectedCurrency: selectedCurrency,
      selectedCurrencies: selectedCurrencies,
      selectedCategory: null,
      selectedType: 'expense',
      searchQuery: '',
      startDate: monthStart,
      endDate: monthEnd,
      pageSize: 500,
    );
    return ref.read(transactionsFeedServiceProvider).fetchAllPages(query);
  }

  Future<List<ExpenseEntry>> _loadLocalPocketExpensesForStatuses({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required DateTime monthStart,
    required int financialMonthStartDay,
    required String selectedCurrency,
    List<String>? selectedCurrencies,
    required List<String> syncStatuses,
  }) async {
    if (userId.trim().isEmpty) return const <ExpenseEntry>[];
    if (scopeType != PocketsScopeType.personal &&
        (householdId == null || householdId.trim().isEmpty)) {
      return const <ExpenseEntry>[];
    }
    if (syncStatuses.isEmpty) return const <ExpenseEntry>[];

    try {
      final database = await ref.read(localDatabaseProvider.future);
      final monthEnd = calendarDay(
        nextFinancialCycleStart(monthStart, startDay: financialMonthStartDay),
        -1,
      );
      final query = LocalTransactionsFeedQuery(
        userId: userId,
        householdId: scopeType == PocketsScopeType.personal
            ? null
            : householdId,
        currency: selectedCurrency,
        currencies: selectedCurrencies,
        category: null,
        accountId: null,
        categories: null,
        type: 'all',
        searchQuery: '',
        startDate: monthStart,
        endDate: monthEnd,
        pageSize: 500,
      );
      final items = <ExpenseEntry>[];
      for (final syncStatus in syncStatuses) {
        if (!shouldLoadLocalPocketExpenseOverlaySyncStatus(syncStatus)) {
          continue;
        }
        items.addAll(
          await database.getTransactionsFeedItems(
            query,
            syncStatus: syncStatus,
          ),
        );
      }
      return filterPocketActualExpenses(items);
    } catch (error) {
      return const <ExpenseEntry>[];
    }
  }

  List<ExpenseEntry> _mergeUniqueExpenses(
    Iterable<ExpenseEntry> base,
    Iterable<ExpenseEntry> overlay,
  ) {
    return _mergeUniquePocketExpenses(base, overlay);
  }

  Future<({bool any, bool nativeMonthWrite, bool ownsVisibleSnapshot})>
  _pendingLocalPocketMutations(
    String userId,
    DateTime month,
    String currency,
  ) async {
    const empty = (
      any: false,
      nativeMonthWrite: false,
      ownsVisibleSnapshot: false,
    );
    if (userId.trim().isEmpty) return empty;
    try {
      final database = await ref.read(localDatabaseProvider.future);
      final mutations = await database.getOutboxMutations();
      var any = false;
      var nativeMonthWrite = false;
      var ownsVisibleSnapshot = false;
      final budgetMonth = _formatBudgetMonth(month);
      for (final mutation in mutations) {
        if (mutation.status == localMutationStatusSynced ||
            mutation.status == localMutationStatusCancelled) {
          continue;
        }
        any =
            any ||
            mutation.entityType == 'transaction' ||
            mutation.entityType == 'pockets_month' ||
            mutation.entityType == 'pocket_category';
        if (params.normalizedSelectedCurrencies != null ||
            mutation.operation != 'save_pockets_month' ||
            !const {
              localMutationStatusQueued,
              localMutationStatusFailed,
              localMutationStatusSyncing,
            }.contains(mutation.status)) {
          continue;
        }
        final Object? payload;
        try {
          payload = jsonDecode(mutation.payloadJson);
        } on FormatException {
          continue;
        }
        if (payload is Map &&
            payload['userId'] == userId &&
            payload['scope'] == params.scope.name &&
            payload['householdId'] == params.householdId &&
            payload['periodMonth'] == budgetMonth &&
            payload['currency'] == currency &&
            payload['carryOverridesOnly'] != true) {
          nativeMonthWrite = true;
          ownsVisibleSnapshot =
              ownsVisibleSnapshot ||
              (_envelopeSnapshotRevision != null &&
                  payload['mutationRevision'] == _envelopeSnapshotRevision);
        }
      }
      return (
        any: any,
        nativeMonthWrite: nativeMonthWrite,
        ownsVisibleSnapshot: ownsVisibleSnapshot,
      );
    } catch (_) {
      return empty;
    }
  }

  void _applyPreviewState() {
    final mockPockets = PreviewMockData.pockets;
    final savedPockets = _clonePockets(mockPockets);
    final editingPockets = _clonePockets(mockPockets);
    final totalBudget = savedPockets.fold<double>(
      0,
      (sum, pocket) => sum + pocket.budgetAmountCents / 100.0,
    );
    final totalSpent = savedPockets.fold<double>(
      0,
      (sum, pocket) => sum + pocket.spent,
    );
    final now = DateTime.now();
    final financialMonthStartDay =
        PreviewMockData.contact.financialMonthStartDay;

    state = PocketsState(
      isLoading: false,
      error: null,
      saved: savedPockets,
      editing: editingPockets,
      budgetId: 'preview-budget-main',
      periodMonth: financialCycleStartForDate(
        now,
        startDay: financialMonthStartDay,
      ),
      financialMonthStartDay: financialMonthStartDay,
      previousBudget: totalBudget,
      hasPreviousMonthPockets: true,
      currency:
          PreviewMockData.contact.preferredCurrency?.toUpperCase() ?? 'USD',
      totalBudget: totalBudget,
      savedTotalBudget: totalBudget,
      unallocatedSpend: math.max(totalBudget - totalSpent, 0),
      uncategorized: const [],
      uncategorizedExpenses: const {},
    );
  }

  List<PocketEnvelope> _clonePockets(List<PocketEnvelope> pockets) {
    return pockets
        .map(
          (p) => PocketEnvelope(
            id: p.id,
            name: p.name,
            budgetAmountCents: p.budgetAmountCents,
            spent: p.spent,
            currency: p.currency,
            icon: p.icon,
            color: p.color,
            logoUrl: p.logoUrl,
            budgetId: p.budgetId,
            householdId: p.householdId,
            rolloverGroupId: p.rolloverGroupId,
            rolloverEnabled: p.rolloverEnabled,
            rolloverNegative: p.rolloverNegative,
            rolloverCapCents: p.rolloverCapCents,
            openingRolloverCents: p.openingRolloverCents,
            rolloverFromPreviousCents: p.rolloverFromPreviousCents,
            automaticIncomingCents: p.automaticIncomingCents,
            carryOverrideCents: p.carryOverrideCents,
            hasCarryOverrideFields: p.hasCarryOverrideFields,
            hasRolloverFields: p.hasRolloverFields,
            availableBudgetCents: p.availableBudgetCents,
            remainingCents: p.remainingCents,
            lastUpdated: p.lastUpdated,
          ),
        )
        .toList(growable: false);
  }

  void updateTotalBudget(double newTotal) {
    if (newTotal < 0) return;

    state = applyRebalancedBudgetToPocketsState(
      state: state,
      newTotalBudget: newTotal,
    );
  }

  Future<void> applyNativeBudgetProjection(
    String currency,
    double nativeAmount,
  ) async {
    final normalizedCurrency = currency.trim().toUpperCase();
    if (params.normalizedSelectedCurrencies == null ||
        normalizedCurrency.isEmpty ||
        !nativeAmount.isFinite ||
        nativeAmount < 0) {
      return;
    }

    final rates = await ref.read(currencyRateTableProvider.future);
    state = applyNativeBudgetProjectionToState(
      state: state,
      currency: normalizedCurrency,
      nativeAmount: nativeAmount,
      rates: rates,
    );

    try {
      final authUser = ref.read(authProvider);
      await _persistCurrentStateSnapshot(
        userId: authUser.uid,
        scopeType: params.scope,
        householdId: params.householdId,
        periodMonth: _formatDate(state.periodMonth),
        currency: state.currency,
      );
    } catch (error) {}
  }

  /// Shows a change saved through its own currency's scope ([native]) in
  /// this view of several currencies, before a reload can bring it.
  Future<void> applyNativePocketsProjection(PocketsState native) async {
    if (!mounted ||
        params.normalizedSelectedCurrencies == null ||
        !native.hasDisplayData ||
        !state.hasDisplayData) {
      return;
    }
    state = applyNativePocketsProjectionToState(state: state, native: native);
    try {
      await _persistCurrentStateSnapshot(
        userId: ref.read(authProvider).uid,
        scopeType: params.scope,
        householdId: params.householdId,
        periodMonth: _formatDate(state.periodMonth),
        currency: state.currency,
      );
    } catch (_) {
      // Only the cache; the next load rebuilds it.
    }
    // A read that started before the save must not replace what it saved.
    _scheduleSilentReload();
  }

  void reusePreviousBudget(double amount) {
    if (amount <= 0) return;
    updateTotalBudget(amount);
  }

  void applySuggestedPocketAmounts(
    Map<String, int> suggestedAmountsCents, {
    int? suggestedTotalBudgetCents,
  }) {
    if (suggestedAmountsCents.isEmpty) return;
    int totalCents = 0;
    final updatedEditing = state.editing
        .map((pocket) {
          final suggested = suggestedAmountsCents[pocket.id];
          if (suggested != null) {
            totalCents += suggested;
            return pocket.copyWith(budgetAmountCents: suggested);
          } else {
            totalCents += pocket.budgetAmountCents;
            return pocket;
          }
        })
        .toList(growable: false);

    final nextTotalBudgetCents =
        suggestedTotalBudgetCents != null &&
            suggestedTotalBudgetCents == totalCents
        ? suggestedTotalBudgetCents
        : totalCents;
    state = state.copyWith(
      totalBudget: nextTotalBudgetCents / 100.0,
      editing: updatedEditing,
    );
  }

  /// Copies the prior month's pockets and returns their canonical ID mapping.
  ///
  /// A month copy creates new envelope rows, so callers that hold source-month
  /// envelope IDs (for example AI suggestions) must use this mapping before
  /// applying any changes to the copied pockets.
  ///
  /// A copy depends on server reads, so offline it fails before anything is
  /// queued. [allowQueue] lets a copy whose write cannot reach the server
  /// stay queued ([PocketsChangeQueued]); false makes it online-only, as for
  /// [saveChanges]. A copy across several currencies is all or none: see
  /// [_copyPocketsForCurrencies]. A change of the destination still waiting
  /// to sync or be reviewed is never replaced: [PocketsEarlierChangeWaiting].
  Future<Map<String, String>> copyPocketsFromMonth(
    DateTime sourceMonth, {
    bool allowQueue = true,
  }) async {
    if (state.isLoading) {
      throw StateError('Wait for pockets to finish loading before copying');
    }
    if (state.editing.isNotEmpty) {
      throw StateError('The destination month already has pockets');
    }

    final authUser = ref.read(authProvider);
    if (authUser.isEmpty) {
      if (!mounted) return const <String, String>{};
      state = state.copyWith(error: 'Not authenticated');
      return const <String, String>{};
    }

    final explicitCurrency = params.isBootstrapCurrency
        ? null
        : params.currency?.trim().toUpperCase();

    // Currency resolution:
    // - If user explicitly selected a currency, use that.
    // - Otherwise, prefer the currently loaded/header currency for reads.
    // - Only fall back to the current budget row if we still have no currency.
    // - Last resort: analytics/"USD".
    final hasExplicitCurrency =
        explicitCurrency != null && explicitCurrency.isNotEmpty;

    var effectiveCurrency = explicitCurrency ?? '';
    if (effectiveCurrency.isEmpty) {
      effectiveCurrency = state.currency.trim().toUpperCase();
    }
    if (effectiveCurrency.isEmpty) {
      effectiveCurrency = ref.read(selectedHomeCurrencyCodeProvider);
    }

    if (!hasExplicitCurrency && effectiveCurrency.trim().isEmpty) {
      try {
        final currentBudgetId = state.budgetId;
        if (currentBudgetId != null && currentBudgetId.isNotEmpty) {
          final row = await supabase
              .from('budgets')
              .select(
                'id,currency,period_month,total_budget_cents,household_id,user_id',
              )
              .eq('id', currentBudgetId)
              .maybeSingle();
          final c = (row?['currency'] as String?)?.toUpperCase().trim();
          if (c != null && c.isNotEmpty) {
            effectiveCurrency = c;
          }
        }
      } catch (_) {
        // ignore
      }
    }
    if (effectiveCurrency.trim().isEmpty) {
      final analytics = ref.read(analyticsProvider);
      effectiveCurrency =
          (analytics.preferredCurrency?.toUpperCase().trim() ?? 'USD');
    }

    final scopeType = params.scope;
    final isHouseholdScope = scopeType == PocketsScopeType.household;
    final isScopedToHousehold = scopeType != PocketsScopeType.personal;
    final householdId = params.householdId;

    if (isScopedToHousehold && householdId == null) {
      if (!mounted) return const <String, String>{};
      state = state.copyWith(error: 'No household selected');
      return const <String, String>{};
    }

    final sourceMonthStart = financialCycleStartForDate(
      sourceMonth,
      startDay: params.normalizedFinancialMonthStartDay,
    );
    final sourcePeriodMonth = _formatBudgetMonth(sourceMonthStart);

    final targetMonth = params.periodMonth ?? DateTime.now();
    final targetMonthStart = financialCycleStartForDate(
      targetMonth,
      startDay: params.normalizedFinancialMonthStartDay,
    );
    if (sourceMonthStart == targetMonthStart) {
      throw StateError('Source and destination months must be different');
    }
    final targetPeriodMonth = _formatBudgetMonth(targetMonthStart);

    final selectedCurrencies = params.normalizedSelectedCurrencies;
    if (selectedCurrencies != null && selectedCurrencies.length > 1) {
      return _copyPocketsForCurrencies(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        sourceMonthStart: sourceMonthStart,
        targetMonthStart: targetMonthStart,
        currencies: selectedCurrencies,
        allowQueue: allowQueue,
      );
    }

    if (!mounted) return const <String, String>{};
    await _requireNoWaitingPocketsChange(
      periodMonth: _formatDate(targetMonthStart),
      currency: effectiveCurrency,
      report: allowQueue,
    );
    if (!mounted) return const <String, String>{};
    state = state.copyWith(isLoading: false, clearError: true);

    final previousState = state;
    PocketsMutationHandle? queuedMutation;
    var sourceRolloverGroupIds = const <String, String?>{};
    try {
      // The destination budget is read inside the try: offline, the copy
      // fails before anything is queued and is reported once.
      var currentBudgetId = state.budgetId?.trim();
      if (currentBudgetId == null || currentBudgetId.isEmpty) {
        final existingTargetBudget = await _findBudgetRowForPeriod(
          periodMonth: targetPeriodMonth,
          isHousehold: isHouseholdScope,
          householdId: householdId,
          userId: authUser.uid,
          currency: effectiveCurrency,
        );
        var resolvedTargetBudget = existingTargetBudget;
        resolvedTargetBudget ??= await _findBudgetRowForPeriod(
          periodMonth: _formatDate(targetMonthStart),
          isHousehold: isHouseholdScope,
          householdId: householdId,
          userId: authUser.uid,
          currency: effectiveCurrency,
        );
        currentBudgetId = (resolvedTargetBudget?['id'] as String?)?.trim();
      }

      // Debug: list candidate budgets for the source period for this user/scope.
      // This helps detect currency mismatches (e.g., source pockets exist in EUR but effectiveCurrency is USD).
      try {
        var candidates = supabase
            .from('budgets')
            .select(
              'id,period_month,currency,total_budget_cents,household_id,user_id',
            )
            .eq('period_month', sourcePeriodMonth);
        candidates = _applyAccountScopeFilter(
          candidates,
          authUser.uid,
          scope: scopeType,
          householdId: householdId,
        );
        final rows = await candidates
            .order('updated_at', ascending: false)
            .limit(10);
        final list = (rows as List?)?.cast<Map<String, dynamic>>() ?? const [];

        for (final r in list) {
          final bid = r['id'] as String?;
          if (bid == null || bid.isEmpty) continue;
          try {
            await supabase
                .from('budget_envelopes')
                .select(
                  'id,name,currency,budget_amount_cents,rollover_group_id,rollover_enabled,rollover_negative,rollover_cap_cents,opening_rollover_cents',
                )
                .eq('budget_id', bid)
                .order('name')
                .limit(20);
          } catch (_) {
            // ignore
          }
        }
      } catch (_) {
        // ignore
      }

      final baseBudgetQuery = supabase
          .from('budgets')
          .select('id,total_budget_cents')
          .eq('period_month', sourcePeriodMonth)
          .eq('currency', effectiveCurrency);

      final scopedBudgetQuery = _applyAccountScopeFilter(
        baseBudgetQuery,
        authUser.uid,
        scope: scopeType,
        householdId: householdId,
      );

      var sourceBudgetRow = await scopedBudgetQuery.maybeSingle();
      sourceBudgetRow ??= await _findBudgetRowForPeriod(
        periodMonth: _formatDate(sourceMonthStart),
        isHousehold: isHouseholdScope,
        householdId: householdId,
        userId: authUser.uid,
        currency: effectiveCurrency,
      );
      final sourceBudgetId = sourceBudgetRow?['id'] as String?;
      final sourceTotalBudgetCents =
          (sourceBudgetRow?['total_budget_cents'] as num?)?.toInt() ?? 0;

      if (sourceBudgetId == null || sourceBudgetId.isEmpty) {
        if (!mounted) return const <String, String>{};
        state = state.copyWith(
          isLoading: false,
          error: 'No pockets found for the previous month',
        );
        throw Exception('No pockets found for the previous month');
      }

      // Fetch envelopes for the previous month budget
      List<Map<String, dynamic>> envRows;
      try {
        var envelopesQuery = supabase
            .from('budget_envelopes')
            .select(
              'id,name,budget_amount_cents,color,icon,logo_url,rollover_group_id,rollover_enabled,rollover_negative,rollover_cap_cents,opening_rollover_cents,currency_tracking',
            )
            .eq('currency', effectiveCurrency)
            .eq('budget_id', sourceBudgetId);

        envelopesQuery = _applyAccountScopeFilter(
          envelopesQuery,
          authUser.uid,
          scope: scopeType,
          householdId: householdId,
        );

        final envelopesRes = await envelopesQuery.order('name');
        envRows = (envelopesRes as List?)?.cast<Map<String, dynamic>>() ?? [];
      } catch (e) {
        if (!isMissingRolloverColumnError(e)) rethrow;

        var envelopesQuery = supabase
            .from('budget_envelopes')
            .select('id,name,budget_amount_cents,color,icon,logo_url')
            .eq('currency', effectiveCurrency)
            .eq('budget_id', sourceBudgetId);
        envelopesQuery = _applyAccountScopeFilter(
          envelopesQuery,
          authUser.uid,
          scope: scopeType,
          householdId: householdId,
        );
        final envelopesRes = await envelopesQuery.order('name');
        envRows = (envelopesRes as List?)?.cast<Map<String, dynamic>>() ?? [];
      }

      if (envRows.isEmpty) {
        if (!mounted) return const <String, String>{};
        state = state.copyWith(
          isLoading: false,
          error: 'No pockets found for the previous month',
        );
        throw Exception('No pockets found for the previous month');
      }

      final sourceEnvIds = envRows
          .map((row) => row['id'] as String?)
          .whereType<String>()
          .toList();
      sourceRolloverGroupIds = {
        for (final row in envRows)
          if (row['id'] is String)
            row['id'] as String: row['rollover_group_id'] as String?,
      };

      final allocationsRes = await supabase
          .from('envelope_allocations')
          .select('envelope_id,amount_cents')
          .eq('period_month', sourcePeriodMonth)
          .inFilter('envelope_id', sourceEnvIds);
      final allocationRows =
          (allocationsRes as List?)?.cast<Map<String, dynamic>>() ?? [];
      final allocationCentsByEnvelopeId = <String, int>{
        for (final row in allocationRows)
          if ((row['envelope_id'] as String?) != null)
            if (((row['amount_cents'] as num?)?.toInt() ?? 0) > 0)
              (row['envelope_id'] as String): (row['amount_cents'] as num?)!
                  .toInt(),
      };

      final categoryLinksRes = await supabase
          .from('envelope_category_links')
          .select('envelope_id,category')
          .inFilter('envelope_id', sourceEnvIds);

      final categoryLinksRows =
          (categoryLinksRes as List?)?.cast<Map<String, dynamic>>() ?? [];

      final categoriesByEnvelopeId = <String, List<String>>{};
      for (final row in categoryLinksRows) {
        final envId = row['envelope_id'] as String?;
        final category = (row['category'] as String?)?.toLowerCase().trim();
        if (envId == null || envId.isEmpty) continue;
        if (category == null || category.isEmpty) continue;
        categoriesByEnvelopeId
            .putIfAbsent(envId, () => <String>[])
            .add(category);
      }

      final copiedAt = DateTime.now();
      final optimisticPockets = envRows
          .asMap()
          .entries
          .map((entry) {
            final index = entry.key;
            final row = entry.value;
            final sourceEnvId = row['id'] as String? ?? 'source-$index';
            final rawAmountCents =
                allocationCentsByEnvelopeId[sourceEnvId] ??
                (row['budget_amount_cents'] as num?)?.toInt() ??
                0;
            return PocketEnvelope(
              id: 'optimistic-pocket-${copiedAt.microsecondsSinceEpoch}-$index',
              name: row['name'] as String? ?? '',
              budgetAmountCents: rawAmountCents,
              spent: 0,
              currency: effectiveCurrency,
              icon: row['icon']?.toString(),
              color: row['color'] as String?,
              logoUrl: row['logo_url'] as String?,
              budgetId: currentBudgetId,
              householdId: isScopedToHousehold ? householdId : null,
              rolloverGroupId: row['rollover_group_id'] as String?,
              rolloverEnabled: row['rollover_enabled'] == true,
              rolloverNegative: row['rollover_negative'] == true,
              rolloverCapCents: (row['rollover_cap_cents'] as num?)?.toInt(),
              openingRolloverCents: 0,
              hasRolloverFields: _rowHasRolloverFields(row),
              lastUpdated: copiedAt,
              currencyTracking: row['currency_tracking'] as String?,
            );
          })
          .toList(growable: false);
      final optimisticCategories = <String, List<String>>{};
      for (var index = 0; index < optimisticPockets.length; index++) {
        final sourceEnvId = envRows[index]['id'] as String?;
        optimisticCategories[optimisticPockets[index].id] = sourceEnvId == null
            ? const <String>[]
            : categoriesByEnvelopeId[sourceEnvId] ?? const <String>[];
      }
      if (!mounted) return const <String, String>{};
      // A total the user already set for this month stays.
      final copiedTotalBudget = state.totalBudget > 0
          ? state.totalBudget
          : sourceTotalBudgetCents / 100.0;
      state = state.copyWith(
        isLoading: false,
        saved: optimisticPockets,
        editing: optimisticPockets.map((pocket) => pocket.copyWith()).toList(),
        budgetId: currentBudgetId,
        periodMonth: targetMonthStart,
        currency: effectiveCurrency,
        totalBudget: copiedTotalBudget,
        savedTotalBudget: copiedTotalBudget,
        envelopeCategories: optimisticCategories,
        savedEnvelopeCategories: optimisticCategories,
        clearError: true,
      );
      queuedMutation = await _queuePocketsSnapshot(
        rollbackState: previousState,
        onlyIfNoWaitingChange: true,
        // An online-only copy is never left waiting in the queue.
        isCopy: allowQueue,
      );

      if (!allowQueue) await _claimOwnChangeForSend(queuedMutation);
      final writeResult = await persistQueuedPocketsSnapshotNow(queuedMutation);
      if (!mounted ||
          _latestPocketsMutationRevision != queuedMutation.revision) {
        return const {};
      }
      final copiedPocketIds = <String, String>{};
      for (var index = 0; index < envRows.length; index++) {
        final sourceId = envRows[index]['id']?.toString();
        final optimisticId = optimisticPockets[index].id;
        final canonicalId = writeResult.canonicalPocketIds[optimisticId];
        if (sourceId != null && canonicalId != null) {
          copiedPocketIds[sourceId] = canonicalId;
        }
      }

      _prepareFreshMutationReload();
      await _load(bypassCache: true, force: true);

      // Refresh analytics + widgets so other surfaces reflect the copied pockets.
      ref.read(analyticsProvider.notifier).refresh(authUser.uid);
      ref.read(widgetSyncVersionProvider.notifier).state++;
      await markQueuedPocketsSnapshotSynced(queuedMutation);
      return copiedPocketIds;
    } catch (e, stackTrace) {
      if (e is PocketsEarlierChangeWaiting) {
        // Refused before queueing: the earlier change's row is untouched.
        // A newer change made meanwhile keeps the screen.
        if (mounted &&
            _refusedStepRevisions[e] == _latestPocketsMutationRevision) {
          await _restoreOptimisticPockets(
            previousState.copyWith(isLoading: false, clearError: true),
            silent: true,
          );
        }
        if (allowQueue) _reportEarlierChangeWaiting(e);
        rethrow;
      }
      if (queuedMutation != null && e is PocketMonthRevisionConflict) {
        await _handlePocketRevisionConflict(queuedMutation, e);
        if (!allowQueue) await _releaseOwnChange(queuedMutation);
        rethrow;
      }
      if (!allowQueue) {
        if (await _endOnlineOnlyFailure(
          e,
          stackTrace,
          previousState: previousState,
          mutation: queuedMutation,
          isCopy: true,
          sourceRolloverGroupIds: sourceRolloverGroupIds,
        )) {
          return _copyAppliedByOutbox(sourceRolloverGroupIds, authUser.uid);
        }
      } else if (queuedMutation != null && _shouldKeepQueuedLocalMutation(e)) {
        ref.read(analyticsProvider.notifier).refresh(authUser.uid);
        ref.read(widgetSyncVersionProvider.notifier).state++;
        Error.throwWithStackTrace(PocketsChangeQueued(e), stackTrace);
      }
      // Online-only steps cancel only a change they claimed (above).
      if (allowQueue && queuedMutation != null) {
        await cancelQueuedPocketsSnapshot(queuedMutation, e);
      }
      if (!mounted) rethrow;
      if (await _restoreOptimisticPockets(
        previousState.copyWith(
          isLoading: false,
          error: ErrorHandler.getUserFriendlyMessage(e),
        ),
        mutation: queuedMutation,
        reloadBeforeReport: _mayHideCommittedWrite(e),
        reportFailure: true,
        reportMessage: _failureReportMessage(
          e,
          unqueuedCopy: queuedMutation == null,
        ),
      )) {
        markPocketsFailureReported(e);
      }
      rethrow;
    }
  }

  Future<void> revertChanges() async {
    if (!mounted) return;
    state = state.copyWith(
      editing: state.saved.map((p) => p.copyWith()).toList(),
      totalBudget: state.savedTotalBudget, // Restore original budget
      envelopeCategories: state.savedEnvelopeCategories.isEmpty
          ? state.envelopeCategories
          : state.savedEnvelopeCategories,
      clearError: true,
    );
    if (_hasPendingSilentReload) _scheduleSilentReload();
  }

  Future<Map<String, dynamic>?> _findBudgetRowForPeriod({
    required String periodMonth,
    required bool isHousehold,
    required String? householdId,
    required String userId,
    String? currency,
    bool allowAnyUser = false,
  }) async {
    var query = supabase
        .from('budgets')
        .select(
          'id,total_budget_cents,period_month,household_id,user_id,currency',
        )
        .eq('period_month', periodMonth);

    if (currency != null) {
      query = query.eq('currency', currency);
    }

    if (isHousehold) {
      query = query.eq('household_id', householdId!);
    } else if (allowAnyUser) {
      query = query.isFilter('household_id', null);
    } else {
      query = _applyAccountScopeFilter(
        query,
        userId,
        scope: params.scope,
        householdId: params.householdId,
      );
    }

    return query.limit(1).maybeSingle();
  }

  String _resolveWriteCurrency() {
    final explicitCurrency = params.isBootstrapCurrency
        ? null
        : params.currency?.trim().toUpperCase();
    if (explicitCurrency != null && explicitCurrency.isNotEmpty) {
      return explicitCurrency;
    }

    final loadedCurrency = state.currency.trim().toUpperCase();
    if (loadedCurrency.isNotEmpty) {
      return loadedCurrency;
    }

    final filter = ref.read(homeFilterProvider);
    final analytics = ref.read(analyticsProvider);
    return (filter.selectedCurrency?.trim().toUpperCase() ??
            analytics.preferredCurrency?.trim().toUpperCase() ??
            'USD')
        .toUpperCase();
  }

  Future<void> _handlePocketRevisionConflict(
    PocketsMutationHandle mutation,
    PocketMonthRevisionConflict error,
  ) async {
    if (!mounted) return;
    final localDraft = state;
    final database = await _readMutationDatabase();
    final queued = await _currentQueuedPocketsMutation(mutation);
    if (queued != null &&
        (jsonDecode(queued.payloadJson) as Map)['expectedServerRevision'] !=
            error.expectedRevision) {
      return;
    }
    if (queued == null ||
        !mounted ||
        _latestPocketsMutationRevision != mutation.revision) {
      return;
    }
    final held = await database.markMutationNeedsReviewIfPayloadMatches(
      clientMutationId: queued.clientMutationId,
      expectedPayloadJson: queued.payloadJson,
      error: pocketMonthReviewError(error),
    );
    if (!held ||
        !mounted ||
        _latestPocketsMutationRevision != mutation.revision) {
      return;
    }
    try {
      _prepareFreshMutationReload();
      await _load(bypassCache: true, force: true);
      if (mounted && _latestPocketsMutationRevision == mutation.revision) {
        final userId = ref.read(authProvider).uid;
        if (userId.isNotEmpty) {
          await _persistCurrentStateSnapshot(
            userId: userId,
            scopeType: params.scope,
            householdId: params.householdId,
            periodMonth: _formatDate(state.periodMonth),
            currency: _resolveWriteCurrency(),
          );
        }
      }
    } catch (_) {
      if (mounted && _latestPocketsMutationRevision == mutation.revision) {
        state = localDraft.copyWith(
          error:
              'This Pocket plan changed on another device. Refresh the '
              'plan before saving again.',
        );
      }
    }
    if (!mounted) return;
    final userId = ref.read(authProvider).uid;
    if (userId.isNotEmpty) {
      ref.read(analyticsProvider.notifier).refresh(userId);
    }
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
  }

  Future<void> handlePocketRevisionConflict(
    PocketsMutationHandle mutation,
    PocketMonthRevisionConflict error,
  ) => _handlePocketRevisionConflict(mutation, error);

  Future<void> saveCurrentCarryOverride({
    required String pocketId,
    required int? cents,
  }) async {
    if (!mounted) {
      throw StateError('The Pocket editor must reload before saving');
    }
    if (_isPreview) {
      throw StateError('Preview data cannot be saved');
    }
    final currentCycleStart = financialCycleStartForDate(
      ref.read(pocketWallClockProvider)(),
      startDay: params.normalizedFinancialMonthStartDay,
    );
    if (state.periodMonth != currentCycleStart ||
        params.normalizedSelectedCurrencies != null ||
        state.isLoading ||
        state.hasChanges ||
        state.serverRevision == null) {
      throw StateError('The current Pocket budget is unavailable for editing');
    }
    final original = state;
    final pocket = state.saved.where((pocket) => pocket.id == pocketId).single;
    if (!pocket.rolloverEnabled || pocket.automaticIncomingCents == null) {
      throw StateError(
        'The current Pocket rollover is unavailable for editing',
      );
    }
    if (pocket.carryOverrideCents == cents) return;
    await _saveChanges(
      rollbackState: original,
      carryPocketId: pocketId,
      carryOverrideCents: cents,
    );
  }

  /// [allowQueue] false makes the save online-only: offline, nothing is
  /// queued, the edits are restored and [PocketsOfflineUnavailable] is
  /// thrown unreported.
  Future<void> saveChanges({bool allowQueue = true}) =>
      _saveChanges(allowQueue: allowQueue);

  /// Saves [totalBudget] for a screen that does not show this month's draft.
  /// When refused, the state before it returns: an unsaved edit left here
  /// would be invisible, and would block reviewing an earlier change.
  Future<void> saveTotalBudget(double totalBudget) {
    final before = state;
    updateTotalBudget(totalBudget);
    return _saveChanges(rollbackState: before);
  }

  Future<void> _saveChanges({
    PocketsState? rollbackState,
    String? carryPocketId,
    int? carryOverrideCents,
    bool allowQueue = true,
  }) async {
    if (!mounted) return;
    if (!state.hasChanges && carryPocketId == null) return;
    if (_isPreview) {
      _showPreviewModeToast();
      return;
    }
    // Only this save's own rejection counts as reported for its callers.
    _reportedFailure = null;
    if (!allowQueue) {
      await _requireNoWaitingPocketsChange(
        periodMonth: _formatDate(state.periodMonth),
        currency: _resolveWriteCurrency(),
      );
      if (!mounted) return;
    }
    final previousState = rollbackState ?? state;
    PocketsMutationHandle? queuedMutation;
    var didQueue = false;
    try {
      final authUser = ref.read(authProvider);
      final selectedCurrency = _resolveWriteCurrency();
      if (params.normalizedSelectedCurrencies != null) {
        throw Exception('Select one currency before editing pockets');
      }
      // Persist against the month being viewed, not the global filter window
      final viewedMonth = params.periodMonth ?? DateTime.now();
      final monthStart = carryPocketId != null
          ? state.periodMonth
          : financialCycleStartForDate(
              viewedMonth,
              startDay: params.normalizedFinancialMonthStartDay,
            );
      final financialPeriodMonth = _formatDate(monthStart);
      final periodMonth = _formatBudgetMonth(monthStart);
      final scopeType = params.scope;
      final isScopedToHousehold = scopeType != PocketsScopeType.personal;
      final householdId = params.householdId;

      if (isScopedToHousehold && householdId == null) {
        throw Exception('No household selected for scoped budget save');
      }
      if (!pocketCurrenciesMatchWriteCurrency(
        state.editing,
        selectedCurrency,
      )) {
        throw Exception('Pocket currencies do not match the selected budget');
      }

      final optimisticSaved = carryPocketId == null
          ? state.editing
          : [
              for (final pocket in state.editing)
                if (pocket.id == carryPocketId)
                  pocket.withCarryOverride(carryOverrideCents)
                else
                  pocket,
            ];
      if (carryPocketId == null) {
        state = state.copyWith(
          isLoading: false,
          saved: optimisticSaved,
          editing: optimisticSaved.map((pocket) => pocket.copyWith()).toList(),
          savedTotalBudget: state.totalBudget,
          savedEnvelopeCategories: state.envelopeCategories,
          clearError: true,
        );
      }
      queuedMutation = _nextPocketsMutation(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        periodMonth: financialPeriodMonth,
        currency: selectedCurrency,
      );
      final queuedPayload = await _enqueuePocketsSaveMutation(
        mutation: queuedMutation,
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        periodMonth: periodMonth,
        currency: selectedCurrency,
        budgetId: state.budgetId,
        totalBudgetCents: (state.totalBudget * 100).round(),
        pockets: optimisticSaved,
        rollbackState: previousState,
        expectedServerRevision: carryPocketId == null
            ? null
            : previousState.serverRevision,
        carryPocketId: carryPocketId,
        onlyIfNoWaitingChange: !allowQueue,
      );
      didQueue = true;
      if (carryPocketId != null) {
        if (!mounted ||
            ref.read(authProvider).uid != authUser.uid ||
            _latestPocketsMutationRevision != queuedMutation.revision) {
          return;
        }
        final overrides = <String, int?>{
          for (final row in (queuedPayload['pockets'] as List).cast<Map>())
            if (row.containsKey('carryOverrideCents') &&
                row['id'] is String &&
                (queuedPayload['carryOverridesOnly'] == true ||
                    row['id'] == carryPocketId))
              row['id'] as String: (row['carryOverrideCents'] as num?)?.toInt(),
        };
        state = _projectCarryOverrides(
          state.copyWith(pendingCarryPocketIds: overrides.keys.toSet()),
          overrides,
        );
      }
      await _persistCurrentStateSnapshot(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        periodMonth: financialPeriodMonth,
        currency: selectedCurrency,
      );
      // The saved snapshot is now available locally. Notify every mounted
      // period provider so Home's date selector updates immediately instead
      // of waiting for a later Pockets-page visit or remote refresh.
      ref.read(pocketsRefreshSignalProvider.notifier).state++;

      if (!allowQueue) await _claimOwnChangeForSend(queuedMutation);
      await persistQueuedPocketsSnapshotNow(queuedMutation);
      if (!mounted) return;
      if (_latestPocketsMutationRevision != queuedMutation.revision) {
        if (carryPocketId != null &&
            ref.read(authProvider).uid == authUser.uid) {
          _prepareFreshMutationReload();
          ref.read(pocketsRefreshSignalProvider.notifier).state++;
        }
        return;
      }

      // Reload from backend to ensure consistency
      _prepareFreshMutationReload();
      await _load(bypassCache: true, force: true);
      if (!mounted || ref.read(authProvider).uid != authUser.uid) return;

      // Also refresh analytics so widgets and summaries reflect updated
      // budgets and envelope allocations (used by WidgetSyncManager).
      ref.read(analyticsProvider.notifier).refresh(authUser.uid);

      // Force widget sync so both budget and top-spending widgets
      // reflect the latest pocket configuration.
      ref.read(widgetSyncVersionProvider.notifier).state++;
      await markQueuedPocketsSnapshotSynced(queuedMutation);
    } catch (e, stackTrace) {
      if (e is PocketsEarlierChangeWaiting) {
        // Refused before queueing: the earlier change's row is untouched.
        // A newer change made meanwhile keeps the screen.
        if (mounted &&
            _refusedStepRevisions[e] == _latestPocketsMutationRevision) {
          await _restoreOptimisticPockets(
            previousState.copyWith(isLoading: false, clearError: true),
            silent: true,
          );
        }
        rethrow;
      }
      if (queuedMutation != null && e is PocketMonthRevisionConflict) {
        await _handlePocketRevisionConflict(queuedMutation, e);
        if (!allowQueue) await _releaseOwnChange(queuedMutation);
        rethrow;
      }
      if (!allowQueue) {
        if (await _endOnlineOnlyFailure(
          e,
          stackTrace,
          previousState: previousState,
          mutation: queuedMutation,
          isCopy: false,
          useDurableRollback: carryPocketId != null,
        )) {
          await _reloadAfterOutboxApplied(ref.read(authProvider).uid);
          return;
        }
      } else if (didQueue &&
          queuedMutation != null &&
          _shouldKeepQueuedLocalMutation(e)) {
        if (!mounted) return;
        ref
            .read(analyticsProvider.notifier)
            .refresh(ref.read(authProvider).uid);
        ref.read(widgetSyncVersionProvider.notifier).state++;
        return;
      }
      // Online-only steps cancel only a change they claimed (above).
      if (allowQueue && queuedMutation != null) {
        await cancelQueuedPocketsSnapshot(queuedMutation, e);
      }
      if (!mounted) rethrow;
      final errorMessage = isMissingRolloverColumnError(e)
          ? rolloverBackendUnavailableMessage
          : ErrorHandler.getUserFriendlyMessage(e);
      if (await _restoreOptimisticPockets(
        previousState.copyWith(error: errorMessage),
        mutation: queuedMutation,
        useDurableRollback: carryPocketId != null,
        reloadBeforeReport: _mayHideCommittedWrite(e),
        reportFailure: true,
        reportMessage: _failureReportMessage(e),
      )) {
        markPocketsFailureReported(e);
      }
      rethrow;
    }
  }

  void applyOptimisticPockets({
    required List<PocketEnvelope> pockets,
    double? totalBudget,
    String? budgetId,
    Map<String, List<String>>? envelopeCategories,
  }) {
    if (!mounted) return;
    // Fence reads started before this snapshot has a durable outbox owner.
    _stagedEnvelopeSnapshot = Object();
    _prepareFreshMutationReload();
    state = state.copyWith(
      isLoading: false,
      saved: pockets,
      editing: pockets.map((pocket) => pocket.copyWith()).toList(),
      totalBudget: totalBudget ?? state.totalBudget,
      savedTotalBudget: totalBudget ?? state.totalBudget,
      budgetId: budgetId,
      envelopeCategories: envelopeCategories,
      savedEnvelopeCategories: envelopeCategories,
      clearError: true,
    );
  }

  Future<PocketsMutationHandle> rebindOptimisticPocketId({
    required String optimisticId,
    required String canonicalId,
    PocketsState? rollbackState,
  }) async {
    if (!mounted) throw StateError('Pockets provider is no longer mounted');
    state = rebindOptimisticPocketIdInState(
      state,
      optimisticId: optimisticId,
      canonicalId: canonicalId,
    );
    final authUser = ref.read(authProvider);
    if (authUser.isEmpty) throw StateError('Not authenticated');
    await _persistCurrentStateSnapshot(
      userId: authUser.uid,
      scopeType: params.scope,
      householdId: params.householdId,
      periodMonth: _formatDate(state.periodMonth),
      currency: _resolveWriteCurrency(),
    );
    return queueCurrentPocketsSnapshotForSync(rollbackState: rollbackState);
  }

  /// [onlyIfNoWaitingChange] refuses, with [PocketsEarlierChangeWaiting],
  /// to replace a change to this month that has not synced yet;
  /// [resolvesReview] replaces the change held for review it resolves.
  Future<PocketsMutationHandle> queueCurrentPocketsSnapshotForSync({
    List<String> deletedPocketIds = const [],
    PocketsState? rollbackState,
    bool replaceCategories = true,
    List<Map>? carryOverrides,
    bool onlyIfNoWaitingChange = false,
    bool resolvesReview = false,
  }) => _queuePocketsSnapshot(
    deletedPocketIds: deletedPocketIds,
    rollbackState: rollbackState,
    replaceCategories: replaceCategories,
    carryOverrides: carryOverrides,
    onlyIfNoWaitingChange: onlyIfNoWaitingChange,
    resolvesReview: resolvesReview,
  );

  /// [isCopy] marks a copy of last month that may stay queued, which no
  /// later change replaces while it waits ([pocketsCopyKey]).
  Future<PocketsMutationHandle> _queuePocketsSnapshot({
    List<String> deletedPocketIds = const [],
    PocketsState? rollbackState,
    bool replaceCategories = true,
    List<Map>? carryOverrides,
    bool onlyIfNoWaitingChange = false,
    bool resolvesReview = false,
    bool isCopy = false,
  }) async {
    final staged = _stagedEnvelopeSnapshot;
    final authUser = ref.read(authProvider);
    if (authUser.isEmpty) {
      throw StateError('Not authenticated');
    }
    final selectedCurrency = _resolveWriteCurrency();
    // As in [_saveChanges]: this view's total is converted and its Pockets
    // belong to several plans.
    if (params.normalizedSelectedCurrencies != null) {
      throw Exception('Select one currency before editing pockets');
    }
    if (!pocketCurrenciesMatchWriteCurrency(state.saved, selectedCurrency)) {
      throw Exception('Pocket currencies do not match the selected budget');
    }
    final monthStart = state.periodMonth;
    final financialPeriodMonth = _formatDate(monthStart);
    final periodMonth = _formatBudgetMonth(monthStart);
    final scopeType = params.scope;
    final isScopedToHousehold = scopeType != PocketsScopeType.personal;
    final householdId = params.householdId;
    if (isScopedToHousehold && householdId == null) {
      throw StateError('No household selected for scoped budget save');
    }
    final mutation = _nextPocketsMutation(
      userId: authUser.uid,
      scopeType: scopeType,
      householdId: householdId,
      periodMonth: financialPeriodMonth,
      currency: selectedCurrency,
    );
    await _enqueuePocketsSaveMutation(
      mutation: mutation,
      userId: authUser.uid,
      scopeType: scopeType,
      householdId: householdId,
      periodMonth: periodMonth,
      currency: selectedCurrency,
      budgetId: state.budgetId,
      totalBudgetCents: (state.totalBudget * 100).round(),
      pockets: state.saved,
      deletedPocketIds: deletedPocketIds,
      replaceCategories: replaceCategories,
      rollbackState: rollbackState,
      carryOverrides: carryOverrides,
      onlyIfNoWaitingChange: onlyIfNoWaitingChange,
      resolvesReview: resolvesReview,
      isCopy: isCopy,
    );
    await _persistCurrentStateSnapshot(
      userId: authUser.uid,
      scopeType: scopeType,
      householdId: householdId,
      periodMonth: financialPeriodMonth,
      currency: selectedCurrency,
    );
    if (staged != null && identical(_stagedEnvelopeSnapshot, staged)) {
      _stagedEnvelopeSnapshot = null;
      _envelopeSnapshotRevision = mutation.revision;
      if (mounted && ref.read(authProvider).uid == authUser.uid) {
        ref.read(pocketsRefreshSignalProvider.notifier).state++;
      }
    }
    return mutation;
  }

  Future<LocalMutationOutboxData?> _currentPocketsMutation(
    PocketsMutationHandle mutation,
  ) async {
    if (!mounted && _mutationDatabase == null) return null;
    final database = await _readMutationDatabase();
    final rows = await database.getOutboxMutations();
    for (final row in rows) {
      if (row.clientMutationId == mutation.clientMutationId) return row;
    }
    return null;
  }

  Future<LocalMutationOutboxData?> _currentQueuedPocketsMutation(
    PocketsMutationHandle mutation,
  ) async {
    final current = await _currentPocketsMutation(mutation);
    if (current == null) return null;
    try {
      final payload = jsonDecode(current.payloadJson);
      return payload is Map &&
              payload['mutationRevision']?.toString() == mutation.revision
          ? current
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> markQueuedPocketsSnapshotSynced(
    PocketsMutationHandle mutation,
  ) async {
    final current = await _currentQueuedPocketsMutation(mutation);
    if (current == null) return;
    final database = await _readMutationDatabase();
    await database.markMutationSyncedIfPayloadMatches(
      clientMutationId: mutation.clientMutationId,
      expectedPayloadJson: current.payloadJson,
    );
  }

  Future<void> cancelQueuedPocketsSnapshot(
    PocketsMutationHandle mutation,
    Object error,
  ) async {
    final current = await _currentQueuedPocketsMutation(mutation);
    if (current == null) return;
    final database = await _readMutationDatabase();
    await database.markMutationCancelledIfPayloadMatches(
      clientMutationId: mutation.clientMutationId,
      expectedPayloadJson: current.payloadJson,
      error: error,
    );
  }

  /// Restores [previousState] after a rejected change; a queued [mutation]
  /// reports its failure once, app-wide.
  ///
  /// [reportMessage] must be localized text; without it the report shows
  /// the translated generic Pockets failure.
  Future<void> restoreOptimisticPockets(
    PocketsState previousState, {
    PocketsMutationHandle? mutation,
    bool useDurableRollback = false,
    String? reportMessage,
  }) => _restoreOptimisticPockets(
    previousState,
    mutation: mutation,
    useDurableRollback: useDurableRollback,
    reportMessage: reportMessage,
  );

  /// [reportFailure] also reports a change that never reached the queue;
  /// [silent] reports nothing, for a caller that says what failed.
  /// Returns whether the failure was reported.
  Future<bool> _restoreOptimisticPockets(
    PocketsState previousState, {
    PocketsMutationHandle? mutation,
    bool useDurableRollback = false,
    bool reportFailure = false,
    String? reportMessage,
    bool silent = false,
    bool reloadBeforeReport = false,
  }) async {
    if (!mounted) return false;
    // An earlier report never covers this rollback.
    _reportedFailure = null;
    final currentMutation = mutation == null
        ? null
        : await _currentPocketsMutation(mutation);
    if (!mounted) return false;
    if (currentMutation != null &&
        (jsonDecode(currentMutation.payloadJson) as Map)['userId'] !=
            ref.read(authProvider).uid) {
      return false;
    }
    if (mutation != null &&
        !shouldRestoreOptimisticPockets(
          latestMutationRevision: _latestPocketsMutationRevision,
          mutation: mutation,
          currentMutation: currentMutation,
        )) {
      _prepareFreshMutationReload();
      return false;
    }
    final durableRollback = useDurableRollback && currentMutation != null
        ? (jsonDecode(currentMutation.payloadJson) as Map)['rollbackState']
        : null;
    final restored = durableRollback is Map
        ? PocketsState.fromCacheJson(
            Map<String, dynamic>.from(durableRollback),
          ).copyWith(error: previousState.error)
        : previousState;
    _stagedEnvelopeSnapshot = null;
    _prepareFreshMutationReload();
    final reports = !silent && (mutation != null || reportFailure);
    if (reports) _reportedFailure = restored.error;
    state = restored;
    final authUser = ref.read(authProvider);
    if (!authUser.isEmpty) {
      await _persistCurrentStateSnapshot(
        userId: authUser.uid,
        scopeType: params.scope,
        householdId: params.householdId,
        periodMonth: _formatDate(restored.periodMonth),
        currency: restored.currency,
      );
    }
    if (!mounted || ref.read(authProvider).uid != authUser.uid) return false;
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
    if (reloadBeforeReport) {
      // The write may have been saved behind the error: show the month as
      // the server has it before saying it failed.
      _prepareFreshMutationReload();
      try {
        await _load(bypassCache: true, force: true);
      } catch (_) {
        // Best effort; the next read shows it.
      }
      if (!mounted || ref.read(authProvider).uid != authUser.uid) {
        return false;
      }
    }
    if (reports) {
      _emitPocketsFailure(
        id: mutation?.clientMutationId,
        message: reportMessage,
      );
    }
    return reports;
  }

  /// The user's localized texts; the notifier has no BuildContext.
  AppLocalizations get _l10n => lookupAppLocalizations(
    resolveSupportedAppLocale(ref.read(localeProvider)),
  );

  /// Localized text for a rejected change, or null for the translated
  /// generic Pockets failure; never raw English. A copy that could not reach
  /// the server before anything was queued says so.
  String? _failureReportMessage(Object error, {bool unqueuedCopy = false}) {
    final l10n = _l10n;
    if (unqueuedCopy && _isConnectionFailure(error)) {
      return l10n.pocketsCopyOfflineFailed;
    }
    return pocketFeatureErrorMessage(l10n, error);
  }

  /// Shows a rejected Pocket change once, app-wide. [message] must be
  /// localized.
  void _emitPocketsFailure({String? id, String? message}) {
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id:
          id ??
          'pockets-${params.hashCode}-${DateTime.now().microsecondsSinceEpoch}',
      feature: 'pockets',
      message: message,
    );
  }

  /// [budgetAmountsCents], one per template, saves those exact amounts (an
  /// AI first plan) with their sum as the month total, instead of splitting
  /// [totalBudget] by weight.
  ///
  /// [allowQueue] false makes it online-only, as for [saveChanges]. It starts
  /// from a month shown as empty, so it never replaces a change still waiting
  /// to sync or be reviewed ([PocketsEarlierChangeWaiting]), nor, from the
  /// template sheet, a plan that has synced since
  /// ([PocketsMonthAlreadyPlanned]).
  Future<void> createBudgetFromTemplate({
    required double totalBudget,
    required List<PocketTemplate> pockets,
    List<int>? budgetAmountsCents,
    bool allowQueue = true,
  }) async {
    if (!mounted) return;
    if (_isPreview) {
      _showPreviewModeToast();
      return;
    }

    final authUser = ref.read(authProvider);
    if (authUser.isEmpty) {
      state = state.copyWith(error: 'Not authenticated');
      return;
    }

    await _requireNoWaitingPocketsChange(
      periodMonth: _formatDate(
        financialCycleStartForDate(
          params.periodMonth ?? DateTime.now(),
          startDay: params.normalizedFinancialMonthStartDay,
        ),
      ),
      currency: _resolveWriteCurrency(),
      report: allowQueue,
    );
    if (!mounted) return;
    if (allowQueue && (state.editing.isNotEmpty || state.totalBudget != 0)) {
      final planned = PocketsMonthAlreadyPlanned();
      _emitPocketsFailure(message: _l10n.pocketsMonthAlreadyPlanned);
      markPocketsFailureReported(planned);
      throw planned;
    }
    final previousState = state;
    state = state.copyWith(isLoading: false, clearError: true);
    PocketsMutationHandle? queuedMutation;

    try {
      final selectedCurrency = _resolveWriteCurrency();

      final viewedMonth = params.periodMonth ?? DateTime.now();
      final monthStart = financialCycleStartForDate(
        viewedMonth,
        startDay: params.normalizedFinancialMonthStartDay,
      );
      final financialPeriodMonth = _formatDate(monthStart);
      final periodMonth = _formatBudgetMonth(monthStart);

      final scopeType = params.scope;
      final isScopedToHousehold = scopeType != PocketsScopeType.personal;
      final householdId = params.householdId;

      if (isScopedToHousehold && householdId == null) {
        throw Exception('No household selected for scoped budget');
      }

      final exactAmountsCents =
          budgetAmountsCents != null &&
              budgetAmountsCents.length == pockets.length
          ? budgetAmountsCents
          : null;
      final totalBudgetCents = exactAmountsCents != null
          ? exactAmountsCents.fold<int>(0, (sum, amount) => sum + amount)
          : (totalBudget * 100).round();
      final normalizedTotalBudget = totalBudgetCents / 100.0;
      final weightedPocketAmounts = pockets
          .map(
            (template) =>
                (normalizedTotalBudget * template.weight * 100).round(),
          )
          .toList(growable: false);
      final rebalancedPocketAmounts =
          exactAmountsCents ??
          rebalancePocketBudgetAmounts(
            currentAmountsCents: weightedPocketAmounts,
            newTotalBudgetCents: totalBudgetCents,
          );
      final now = DateTime.now();
      final optimisticPockets = pockets
          .asMap()
          .entries
          .map((entry) {
            final index = entry.key;
            final template = entry.value;
            return PocketEnvelope(
              id: 'optimistic-pocket-${now.microsecondsSinceEpoch}-$index',
              name: normalizePocketTemplateName(template.name),
              budgetAmountCents: rebalancedPocketAmounts[index],
              spent: 0,
              currency: selectedCurrency,
              icon: template.iconName,
              color: template.color == null
                  ? null
                  : '#${(template.color!.r * 255).round().toRadixString(16).padLeft(2, '0')}${(template.color!.g * 255).round().toRadixString(16).padLeft(2, '0')}${(template.color!.b * 255).round().toRadixString(16).padLeft(2, '0')}',
              householdId: isScopedToHousehold ? householdId : null,
              lastUpdated: now,
            );
          })
          .toList(growable: false);
      final optimisticCategories = <String, List<String>>{
        for (var i = 0; i < optimisticPockets.length; i++)
          optimisticPockets[i].id: pockets[i].suggestedCategories
              .map((category) => category.trim().toLowerCase())
              .where((category) => category.isNotEmpty)
              .toSet()
              .toList(growable: false),
      };
      state = state.copyWith(
        isLoading: false,
        saved: optimisticPockets,
        editing: optimisticPockets.map((pocket) => pocket.copyWith()).toList(),
        periodMonth: monthStart,
        currency: selectedCurrency,
        totalBudget: normalizedTotalBudget,
        savedTotalBudget: normalizedTotalBudget,
        envelopeCategories: optimisticCategories,
        savedEnvelopeCategories: optimisticCategories,
        clearError: true,
      );
      queuedMutation = _nextPocketsMutation(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        periodMonth: financialPeriodMonth,
        currency: selectedCurrency,
      );
      await _enqueuePocketsSaveMutation(
        mutation: queuedMutation,
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        periodMonth: periodMonth,
        currency: selectedCurrency,
        budgetId: state.budgetId,
        totalBudgetCents: totalBudgetCents,
        pockets: optimisticPockets,
        rollbackState: previousState,
        onlyIfNoWaitingChange: true,
      );
      await _persistCurrentStateSnapshot(
        userId: authUser.uid,
        scopeType: scopeType,
        householdId: householdId,
        periodMonth: financialPeriodMonth,
        currency: selectedCurrency,
      );

      if (!allowQueue) await _claimOwnChangeForSend(queuedMutation);
      await persistQueuedPocketsSnapshotNow(queuedMutation);
      if (!mounted ||
          _latestPocketsMutationRevision != queuedMutation.revision) {
        return;
      }

      // 4. Refresh
      _prepareFreshMutationReload();
      await _load(bypassCache: true, force: true);
      ref.read(analyticsProvider.notifier).refresh(authUser.uid);
      ref.read(widgetSyncVersionProvider.notifier).state++;
      await markQueuedPocketsSnapshotSynced(queuedMutation);
    } catch (e, stackTrace) {
      if (e is PocketsEarlierChangeWaiting) {
        // Refused before queueing: the earlier change's row is untouched.
        // A newer change made meanwhile keeps the screen.
        if (mounted &&
            _refusedStepRevisions[e] == _latestPocketsMutationRevision) {
          await _restoreOptimisticPockets(
            previousState.copyWith(isLoading: false, clearError: true),
            silent: true,
          );
        }
        if (allowQueue) _reportEarlierChangeWaiting(e);
        rethrow;
      }
      if (queuedMutation != null && e is PocketMonthRevisionConflict) {
        await _handlePocketRevisionConflict(queuedMutation, e);
        if (!allowQueue) await _releaseOwnChange(queuedMutation);
        rethrow;
      }
      if (!allowQueue) {
        if (await _endOnlineOnlyFailure(
          e,
          stackTrace,
          previousState: previousState,
          mutation: queuedMutation,
          isCopy: false,
        )) {
          await _reloadAfterOutboxApplied(authUser.uid);
          return;
        }
      } else if (queuedMutation != null && _shouldKeepQueuedLocalMutation(e)) {
        ref.read(analyticsProvider.notifier).refresh(authUser.uid);
        ref.read(widgetSyncVersionProvider.notifier).state++;
        return;
      }
      // Online-only steps cancel only a change they claimed (above).
      if (allowQueue && queuedMutation != null) {
        await cancelQueuedPocketsSnapshot(queuedMutation, e);
      }
      if (!mounted) rethrow;
      if (await _restoreOptimisticPockets(
        previousState.copyWith(
          isLoading: false,
          error: ErrorHandler.getUserFriendlyMessage(e),
        ),
        mutation: queuedMutation,
        reloadBeforeReport: _mayHideCommittedWrite(e),
        reportFailure: true,
        reportMessage: _failureReportMessage(e),
      )) {
        markPocketsFailureReported(e);
      }
      rethrow;
    }
  }

  /// A copy across several currencies, all or none (owner decision
  /// 2026-12-22). Every destination is checked and every currency read
  /// first: a change still waiting in a destination, a refusal or a read
  /// that fails leaves nothing queued. Then every currency is queued
  /// together, claimed by this step, and sent one by one. Until one is
  /// saved or held for review, a failure cancels them all: a view showing
  /// several currencies cannot show a queued copy, so none is left queued.
  /// After that the rest stay queued, shown here, and sync. A change held
  /// for review is never cancelled. Each outcome is reported once:
  /// - every copy saved -> source-to-copied Pocket IDs;
  /// - unreachable before any was saved -> all cancelled,
  ///   [PocketsOfflineUnavailable] (reported unless online-only);
  /// - unreachable (or, with [allowQueue], a retryable answer) after one
  ///   was saved -> the rest kept queued: [PocketsChangeQueued], or
  ///   [PocketsChangeStillSyncing] when online-only; unreported;
  /// - held for review -> [PocketsChangeNeedsReview] (online-only), as a
  ///   single-currency copy otherwise;
  /// - any other refusal -> reported once and rethrown.
  Future<Map<String, String>> _copyPocketsForCurrencies({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required DateTime sourceMonthStart,
    required DateTime targetMonthStart,
    required Iterable<String> currencies,
    required bool allowQueue,
  }) async {
    final sourcePeriodMonth = _formatBudgetMonth(sourceMonthStart);
    final targetPeriodMonth = _formatBudgetMonth(targetMonthStart);
    final isHouseholdScope = scopeType == PocketsScopeType.household;
    final isScopedToHousehold = scopeType != PocketsScopeType.personal;
    final ordered = <String>{
      for (final rawCurrency in currencies)
        if (rawCurrency.trim().isNotEmpty) rawCurrency.trim().toUpperCase(),
    }.toList(growable: false);
    final copiedPocketIds = <String, String>{};
    final sourceRolloverGroupIds = <String, String?>{};
    final prepared = <_PreparedCurrencyCopy>[];

    // 1. Check and read every currency; 2. queue them all together.
    try {
      for (final currency in ordered) {
        await _requireNoWaitingPocketsChange(
          periodMonth: _formatDate(targetMonthStart),
          currency: currency,
        );
      }
      for (final currency in ordered) {
        final copy = await _prepareCurrencyCopy(
          userId: userId,
          scopeType: scopeType,
          householdId: householdId,
          sourceMonthStart: sourceMonthStart,
          sourcePeriodMonth: sourcePeriodMonth,
          targetMonthStart: targetMonthStart,
          targetPeriodMonth: targetPeriodMonth,
          isHouseholdScope: isHouseholdScope,
          isScopedToHousehold: isScopedToHousehold,
          currency: currency,
          copiedPocketIds: copiedPocketIds,
          sourceRolloverGroupIds: sourceRolloverGroupIds,
        );
        if (copy != null) prepared.add(copy);
      }
      if (sourceRolloverGroupIds.isEmpty) {
        throw Exception('No pockets found for the previous month');
      }
      if (prepared.isNotEmpty) {
        await _queueClaimedCopies(
          prepared,
          userId: userId,
          scopeType: scopeType,
          householdId: householdId,
          periodMonth: targetPeriodMonth,
        );
      }
    } catch (error, stackTrace) {
      // Nothing was queued.
      if (!mounted) rethrow;
      if (error is PocketsEarlierChangeWaiting) {
        if (allowQueue) _reportEarlierChangeWaiting(error);
        rethrow;
      }
      if (_isConnectionFailure(error)) {
        final offline = PocketsOfflineUnavailable(error);
        if (allowQueue) {
          _emitPocketsFailure(message: _l10n.pocketsCopyOfflineFailed);
          markPocketsFailureReported(offline);
        }
        Error.throwWithStackTrace(offline, stackTrace);
      }
      final message = ErrorHandler.getUserFriendlyMessage(error);
      if (!isReportedPocketsFailure(error)) {
        _emitPocketsFailure(
          message: _failureReportMessage(error, unqueuedCopy: true),
        );
        markPocketsFailureReported(error);
      }
      _reportedFailure = message;
      state = state.copyWith(isLoading: false, error: message);
      rethrow;
    }
    if (prepared.isEmpty) {
      // Every Pocket was already copied (an earlier answer was lost).
      await _reloadAfterCopy(userId);
      return copiedPocketIds;
    }

    // 3. Send them one by one.
    final database = await _readMutationDatabase();
    var saved = 0;
    final savedCopies = <_PreparedCurrencyCopy>[];
    final canonicalIds = <String, String>{};
    final held = <_PreparedCurrencyCopy>[];
    Object? heldError;
    StackTrace? heldStackTrace;
    Object? refusal;
    StackTrace? refusalStackTrace;
    Object? stop;
    StackTrace? stopStackTrace;
    var unsent = const <_PreparedCurrencyCopy>[];
    for (var index = 0; index < prepared.length; index++) {
      final copy = prepared[index];
      if (!mounted || ref.read(authProvider).uid != userId) {
        // Another account now: the rest goes back to the outbox, whose
        // original actor sends it.
        for (final rest in prepared.sublist(index)) {
          await _releaseClaimedCopy(database, rest);
        }
        const deferred = PocketMonthWriteDeferred();
        // Queued for the account that made it, as a single-currency copy.
        if (allowQueue) throw const PocketsChangeQueued(deferred);
        throw deferred;
      }
      final row = await _currentQueuedPocketsMutation(copy.mutation);
      // Replaced by a newer change to that month meanwhile: it owns it.
      if (row == null || row.status != localMutationStatusSyncing) continue;
      try {
        final result = await savePocketMonthSnapshot(
          userId: userId,
          scope: scopeType.name,
          householdId: householdId,
          periodMonth: targetPeriodMonth,
          currency: copy.currency,
          expectedRevision: copy.expectedRevision,
          mutationId:
              '${copy.mutation.clientMutationId}:'
              '${copy.mutation.revision}',
          snapshot: copy.payload,
        );
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
        );
        saved++;
        savedCopies.add(copy);
        canonicalIds.addAll(result.canonicalPocketIds);
        for (final MapEntry(key: optimisticId, value: sourceId)
            in copy.sourceIdByOptimisticId.entries) {
          final canonicalId = result.canonicalPocketIds[optimisticId];
          if (canonicalId != null) copiedPocketIds[sourceId] = canonicalId;
        }
      } catch (error, stackTrace) {
        if (error is PocketMonthRevisionConflict ||
            error is PocketMonthRevisionUnavailable ||
            error is PocketMonthRevisionResponseError) {
          // The server could not confirm it: held for review, as the outbox
          // holds it, never cancelled.
          await database.markMutationNeedsReviewIfPayloadMatches(
            clientMutationId: row.clientMutationId,
            expectedPayloadJson: row.payloadJson,
            error: pocketMonthReviewError(error),
          );
          held.add(copy);
          heldError ??= error;
          heldStackTrace ??= stackTrace;
          continue;
        }
        final committed = saved > 0 || held.isNotEmpty;
        final keepQueued =
            _isConnectionFailure(error) ||
            (allowQueue && _shouldKeepQueuedLocalMutation(error));
        if (!committed || keepQueued) {
          stop = error;
          stopStackTrace = stackTrace;
          unsent = prepared.sublist(index);
          break;
        }
        // Refused after another currency was saved: only this one is
        // dropped; the others stay.
        await database.markMutationCancelledIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: error,
        );
        refusal ??= error;
        refusalStackTrace ??= stackTrace;
      }
    }

    if (stop != null) {
      if (saved > 0 || held.isNotEmpty) {
        // Another currency is already saved: the rest stays queued, shown
        // here until it syncs.
        for (final copy in unsent) {
          await _releaseClaimedCopy(database, copy);
        }
        await _reloadAfterCopy(userId);
        // Saved ones too, in case the reload failed (deduped otherwise).
        _showQueuedCopies([...savedCopies, ...held, ...unsent], canonicalIds);
        _reportCopyRefusal(refusal);
        if (heldError != null && !allowQueue) {
          // Pointed to the review: the held copy does not sync by itself.
          Error.throwWithStackTrace(
            PocketsChangeNeedsReview(
              heldError,
              isCopy: true,
              mutation: held.first.mutation,
              sourceRolloverGroupIds: Map.unmodifiable(sourceRolloverGroupIds),
            ),
            heldStackTrace!,
          );
        }
        if (allowQueue) {
          Error.throwWithStackTrace(PocketsChangeQueued(stop), stopStackTrace!);
        }
        Error.throwWithStackTrace(
          PocketsChangeStillSyncing(
            isCopy: true,
            sourceRolloverGroupIds: Map.unmodifiable(sourceRolloverGroupIds),
          ),
          stopStackTrace!,
        );
      }
      // Nothing saved yet: none is copied.
      for (final copy in unsent) {
        final row = await _currentQueuedPocketsMutation(copy.mutation);
        if (row == null || row.status != localMutationStatusSyncing) continue;
        await database.markMutationCancelledIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: stop,
        );
      }
      if (_isConnectionFailure(stop)) {
        // A write whose answer was lost may have saved: show what the
        // server has. Trying again maps it by lineage, never copies twice.
        await _reloadAfterCopy(userId);
        final offline = PocketsOfflineUnavailable(stop);
        if (allowQueue && mounted) {
          _emitPocketsFailure(message: _l10n.pocketsCopyOfflineFailed);
          markPocketsFailureReported(offline);
        }
        Error.throwWithStackTrace(offline, stopStackTrace!);
      }
      if (_mayHideCommittedWrite(stop)) await _reloadAfterCopy(userId);
      _reportCopyRefusal(stop);
      Error.throwWithStackTrace(stop, stopStackTrace!);
    }

    await _reloadAfterCopy(userId);
    if (refusal != null) _reportCopyRefusal(refusal);
    if (heldError != null) {
      if (!allowQueue) {
        // Pointed to the review even when another currency was refused.
        if (mounted) ref.read(widgetSyncVersionProvider.notifier).state++;
        Error.throwWithStackTrace(
          PocketsChangeNeedsReview(
            heldError,
            isCopy: true,
            mutation: held.first.mutation,
            sourceRolloverGroupIds: Map.unmodifiable(sourceRolloverGroupIds),
          ),
          heldStackTrace!,
        );
      }
      if (refusal != null) {
        Error.throwWithStackTrace(refusal, refusalStackTrace!);
      }
      // As a single-currency copy: kept on this device, held for review.
      if (heldError is PocketMonthRevisionConflict) {
        Error.throwWithStackTrace(heldError, heldStackTrace!);
      }
      Error.throwWithStackTrace(
        PocketsChangeQueued(heldError),
        heldStackTrace!,
      );
    }
    if (refusal != null) {
      Error.throwWithStackTrace(refusal, refusalStackTrace!);
    }
    return copiedPocketIds;
  }

  /// Shows copies still queued in this view until they sync, saved ones by
  /// their [canonicalIds]: a Pocket the view already has (same ID or
  /// lineage) is not shown twice.
  void _showQueuedCopies(
    List<_PreparedCurrencyCopy> copies,
    Map<String, String> canonicalIds,
  ) {
    if (!mounted || copies.isEmpty) return;
    final shownLineages = {
      for (final pocket in state.saved)
        if (pocket.rolloverGroupId != null) pocket.rolloverGroupId,
    };
    final shownIds = {for (final pocket in state.saved) pocket.id};
    final queued = [
      for (final copy in copies)
        for (final pocket in copy.pockets)
          if (!shownIds.contains(pocket.id) &&
              (pocket.rolloverGroupId == null ||
                  !shownLineages.contains(pocket.rolloverGroupId)))
            pocket,
    ];
    if (queued.isEmpty) return;
    final categories = {for (final copy in copies) ...copy.categories};
    var next = state.copyWith(
      saved: [...state.saved, ...queued],
      editing: [
        ...state.editing,
        for (final pocket in queued) pocket.copyWith(),
      ],
      envelopeCategories: {...state.envelopeCategories, ...categories},
      savedEnvelopeCategories: {
        ...state.savedEnvelopeCategories,
        ...categories,
      },
    );
    for (final pocket in queued) {
      final canonicalId = canonicalIds[pocket.id];
      if (canonicalId == null) continue;
      next = rebindOptimisticPocketIdInState(
        next,
        optimisticId: pocket.id,
        canonicalId: canonicalId,
      );
    }
    state = next;
  }

  /// Queues every prepared copy in one transaction, each claimed by this
  /// step; refused, with nothing queued, when a destination has a change
  /// still waiting to sync.
  Future<void> _queueClaimedCopies(
    List<_PreparedCurrencyCopy> prepared, {
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
  }) async {
    final database = await _readMutationDatabase();
    if (!mounted || ref.read(authProvider).uid != userId) {
      throw StateError('The Pocket editor must reload before saving');
    }
    try {
      await database.enqueueClaimedPocketMonthMutations([
        for (final copy in prepared)
          (
            clientMutationId: copy.mutation.clientMutationId,
            entityId:
                '${scopeType.name}:${householdId ?? 'personal'}:'
                '$periodMonth:${copy.currency}',
            build: (existingMutations) {
              for (final row in existingMutations) {
                if (row.clientMutationId == copy.mutation.clientMutationId &&
                    isWaitingOutboxStatus(row.status)) {
                  throw _WaitingOutboxRow(row.status);
                }
              }
              return copy.payload;
            },
          ),
      ]);
    } on _WaitingOutboxRow catch (waiting) {
      throw _earlierChangeWaiting(waiting.status);
    }
  }

  /// Gives a claimed copy back to the outbox (queued).
  Future<void> _releaseClaimedCopy(
    MonekoDatabase database,
    _PreparedCurrencyCopy copy,
  ) async {
    final row = await _currentQueuedPocketsMutation(copy.mutation);
    if (row == null || row.status != localMutationStatusSyncing) return;
    await database.deferMutationIfPayloadMatches(
      clientMutationId: row.clientMutationId,
      expectedPayloadJson: row.payloadJson,
    );
  }

  /// After a copy reached the server: the month as the server has it.
  /// Best effort.
  Future<void> _reloadAfterCopy(String userId) async {
    if (!mounted) return;
    _prepareFreshMutationReload();
    try {
      await _load(bypassCache: true, force: true);
    } catch (_) {
      // The next read shows it.
    }
    if (!mounted || ref.read(authProvider).uid != userId) return;
    ref.read(analyticsProvider.notifier).refresh(userId);
    ref.read(widgetSyncVersionProvider.notifier).state++;
  }

  /// Reports a copy the server refused, once.
  void _reportCopyRefusal(Object? error) {
    if (error == null || !mounted || isReportedPocketsFailure(error)) return;
    final message = ErrorHandler.getUserFriendlyMessage(error);
    _emitPocketsFailure(message: _failureReportMessage(error));
    markPocketsFailureReported(error);
    _reportedFailure = message;
    state = state.copyWith(isLoading: false, error: message);
  }

  /// Reads one currency's copy: last month's Pockets in [currency], and
  /// the destination's revision. Null when there is nothing to copy. A
  /// source Pocket whose lineage the destination already has (an earlier
  /// copy whose answer was lost) is mapped to it, not copied again.
  Future<_PreparedCurrencyCopy?> _prepareCurrencyCopy({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required DateTime sourceMonthStart,
    required String sourcePeriodMonth,
    required DateTime targetMonthStart,
    required String targetPeriodMonth,
    required bool isHouseholdScope,
    required bool isScopedToHousehold,
    required String currency,
    required Map<String, String> copiedPocketIds,
    required Map<String, String?> sourceRolloverGroupIds,
  }) async {
    var sourceBudgetRow = await _findBudgetRowForPeriod(
      periodMonth: sourcePeriodMonth,
      isHousehold: isHouseholdScope,
      householdId: householdId,
      userId: userId,
      currency: currency,
    );
    sourceBudgetRow ??= await _findBudgetRowForPeriod(
      periodMonth: _formatDate(sourceMonthStart),
      isHousehold: isHouseholdScope,
      householdId: householdId,
      userId: userId,
      currency: currency,
    );
    final sourceBudgetId = sourceBudgetRow?['id'] as String?;
    final sourceTotalBudgetCents =
        (sourceBudgetRow?['total_budget_cents'] as num?)?.toInt() ?? 0;
    if (sourceBudgetId == null || sourceBudgetId.isEmpty) return null;

    List<Map<String, dynamic>> envRows;
    try {
      var envelopesQuery = supabase
          .from('budget_envelopes')
          .select(
            'id,name,budget_amount_cents,color,icon,logo_url,rollover_group_id,rollover_enabled,rollover_negative,rollover_cap_cents,opening_rollover_cents,currency_tracking',
          )
          .eq('currency', currency)
          .eq('budget_id', sourceBudgetId);
      envelopesQuery = _applyAccountScopeFilter(
        envelopesQuery,
        userId,
        scope: scopeType,
        householdId: householdId,
      );
      final envelopesRes = await envelopesQuery.order('name');
      envRows = (envelopesRes as List?)?.cast<Map<String, dynamic>>() ?? [];
    } catch (e) {
      if (!isMissingRolloverColumnError(e)) rethrow;

      var envelopesQuery = supabase
          .from('budget_envelopes')
          .select('id,name,budget_amount_cents,color,icon,logo_url')
          .eq('currency', currency)
          .eq('budget_id', sourceBudgetId);
      envelopesQuery = _applyAccountScopeFilter(
        envelopesQuery,
        userId,
        scope: scopeType,
        householdId: householdId,
      );
      final envelopesRes = await envelopesQuery.order('name');
      envRows = (envelopesRes as List?)?.cast<Map<String, dynamic>>() ?? [];
    }
    if (envRows.isEmpty) return null;
    for (final row in envRows) {
      final sourceId = row['id'];
      if (sourceId is String && sourceId.isNotEmpty) {
        sourceRolloverGroupIds[sourceId] = row['rollover_group_id'] as String?;
      }
    }

    var targetBudgetRow = await _findBudgetRowForPeriod(
      periodMonth: targetPeriodMonth,
      isHousehold: isHouseholdScope,
      householdId: householdId,
      userId: userId,
      currency: currency,
    );
    targetBudgetRow ??= await _findBudgetRowForPeriod(
      periodMonth: _formatDate(targetMonthStart),
      isHousehold: isHouseholdScope,
      householdId: householdId,
      userId: userId,
      currency: currency,
    );
    var targetBudgetId = (targetBudgetRow?['id'] as String?)?.trim();
    final targetTotalBudgetCents =
        (targetBudgetRow?['total_budget_cents'] as num?)?.toInt() ?? 0;

    final sourceEnvIds = envRows
        .map((row) => row['id'] as String?)
        .whereType<String>()
        .toList(growable: false);
    final allocationsRes = await supabase
        .from('envelope_allocations')
        .select('envelope_id,amount_cents')
        .eq('period_month', sourcePeriodMonth)
        .inFilter('envelope_id', sourceEnvIds);
    final allocationRows =
        (allocationsRes as List?)?.cast<Map<String, dynamic>>() ?? [];
    final allocationCentsByEnvelopeId = <String, int>{
      for (final row in allocationRows)
        if ((row['envelope_id'] as String?) != null)
          if (((row['amount_cents'] as num?)?.toInt() ?? 0) > 0)
            (row['envelope_id'] as String): (row['amount_cents'] as num?)!
                .toInt(),
    };

    final categoryLinksRes = await supabase
        .from('envelope_category_links')
        .select('envelope_id,category')
        .inFilter('envelope_id', sourceEnvIds);
    final categoryLinksRows =
        (categoryLinksRes as List?)?.cast<Map<String, dynamic>>() ?? [];
    final categoriesByEnvelopeId = <String, List<String>>{};
    for (final row in categoryLinksRows) {
      final envId = row['envelope_id'] as String?;
      final category = (row['category'] as String?)?.toLowerCase().trim();
      if (envId == null || envId.isEmpty) continue;
      if (category == null || category.isEmpty) continue;
      categoriesByEnvelopeId.putIfAbsent(envId, () => <String>[]).add(category);
    }

    final copiedAt = DateTime.now();
    final optimisticPockets = <PocketEnvelope>[];
    final sourceIdByOptimisticId = <String, String>{};
    final categoriesByOptimisticId = <String, List<String>>{};
    for (var index = 0; index < envRows.length; index++) {
      final row = envRows[index];
      final sourceEnvId = row['id'] as String?;
      if (sourceEnvId == null || sourceEnvId.isEmpty) continue;
      final name = row['name'] as String? ?? '';
      final amountCents =
          allocationCentsByEnvelopeId[sourceEnvId] ??
          (row['budget_amount_cents'] as num?)?.toInt() ??
          0;
      final optimisticId =
          'optimistic-pocket-${copiedAt.microsecondsSinceEpoch}-$index';
      optimisticPockets.add(
        PocketEnvelope(
          id: optimisticId,
          name: name,
          budgetAmountCents: amountCents,
          spent: 0,
          currency: currency,
          icon: row['icon']?.toString(),
          color: row['color'] as String?,
          logoUrl: row['logo_url'] as String?,
          householdId: isScopedToHousehold ? householdId : null,
          rolloverGroupId: row['rollover_group_id'] as String?,
          rolloverEnabled: row['rollover_enabled'] == true,
          rolloverNegative: row['rollover_negative'] == true,
          rolloverCapCents: (row['rollover_cap_cents'] as num?)?.toInt(),
          openingRolloverCents: 0,
          hasRolloverFields: _rowHasRolloverFields(row),
          lastUpdated: copiedAt,
          currencyTracking: row['currency_tracking'] as String?,
        ),
      );
      sourceIdByOptimisticId[optimisticId] = sourceEnvId;
      categoriesByOptimisticId[optimisticId] =
          categoriesByEnvelopeId[sourceEnvId] ?? const <String>[];
    }

    if (optimisticPockets.isEmpty) return null;

    final serverPayload = await supabase.rpc(
      'get_pockets_month_v4',
      params: <String, dynamic>{
        'p_user_id': userId,
        'p_scope': scopeType.name,
        'p_household_id': householdId,
        'p_budget_month': targetPeriodMonth,
        'p_currency': currency,
        'p_include_projected_recurring': true,
        'p_allow_currency_fallback': false,
      },
    );
    if (serverPayload is! Map ||
        (serverPayload['server_revision'] as num?) == null) {
      throw const PocketMonthRevisionUnavailable();
    }
    final expectedRevision = (serverPayload['server_revision'] as num).toInt();
    // Idempotent: a source Pocket whose lineage this month already has (an
    // earlier copy whose answer was lost) is mapped to it, not copied again.
    final existingIdByLineage = <String, String>{
      for (final envelope
          in (serverPayload['envelopes'] is List
                  ? serverPayload['envelopes'] as List
                  : const [])
              .whereType<Map>())
        if (envelope['rollover_group_id'] is String && envelope['id'] is String)
          envelope['rollover_group_id'] as String: envelope['id'] as String,
    };
    final pocketsToWrite = <PocketEnvelope>[];
    for (final pocket in optimisticPockets) {
      final existingId = existingIdByLineage[pocket.rolloverGroupId];
      if (pocket.rolloverGroupId != null && existingId != null) {
        copiedPocketIds[sourceIdByOptimisticId[pocket.id]!] = existingId;
      } else {
        pocketsToWrite.add(pocket);
      }
    }
    if (pocketsToWrite.isEmpty) return null;
    final effectiveTotalBudgetCents = targetTotalBudgetCents > 0
        ? targetTotalBudgetCents
        : sourceTotalBudgetCents;
    // Keyed like this month's own changes, so a waiting one is found.
    final mutation = _nextPocketsMutation(
      userId: userId,
      scopeType: scopeType,
      householdId: householdId,
      periodMonth: _formatDate(targetMonthStart),
      currency: currency,
    );
    final payload =
        buildPocketsMonthMutationPayload(
            userId: userId,
            scopeType: scopeType,
            householdId: householdId,
            periodMonth: targetPeriodMonth,
            currency: currency,
            budgetId: targetBudgetId,
            totalBudgetCents: effectiveTotalBudgetCents,
            pockets: pocketsToWrite,
            envelopeCategories: {
              for (final pocket in pocketsToWrite)
                pocket.id: categoriesByOptimisticId[pocket.id]!,
            },
            mutationRevision: mutation.revision,
            expectedServerRevision: expectedRevision,
            replaceCategories: false,
          )
          ..['replaceMissingPockets'] = false
          ..addAll({
            'selectedCurrencies': <String>[currency],
            'financialMonthStartDay': params.normalizedFinancialMonthStartDay,
            'includeUpcomingRecurring': params.includeUpcomingRecurring,
            'allowCurrencyFallback': false,
            pocketsCopyAcrossCurrenciesKey: true,
          });
    return _PreparedCurrencyCopy(
      currency: currency,
      mutation: mutation,
      expectedRevision: expectedRevision,
      payload: payload,
      pockets: pocketsToWrite,
      categories: {
        for (final pocket in pocketsToWrite)
          pocket.id: categoriesByOptimisticId[pocket.id]!,
      },
      sourceIdByOptimisticId: {
        for (final pocket in pocketsToWrite)
          pocket.id: sourceIdByOptimisticId[pocket.id]!,
      },
    );
  }

  static final Set<String> _capabilityRegisteredUsers = <String>{};

  /// Tells the server this client can represent Pockets V2 results, which
  /// admits V2 writes in shared Spaces once every member is capable.
  Future<void> _registerPocketClientCapability(String userId) async {
    if (_isPreview ||
        userId.isEmpty ||
        !_capabilityRegisteredUsers.add(userId)) {
      return;
    }
    final versionService = ref.read(versionServiceProvider);
    try {
      // The app version is diagnostic (minimum-version decisions); failing to
      // read it never blocks registration.
      final appVersion = await versionService.getCurrentVersion().catchError(
        (Object _) => '',
      );
      await supabase.rpc(
        'register_pocket_client_capability_v1',
        params: {
          'p_capability': PocketFeatures.clientCapability,
          'p_platform': foundation.defaultTargetPlatform.name,
          if (appVersion.trim().isNotEmpty) 'p_app_version': appVersion.trim(),
        },
      );
    } catch (_) {
      // Best effort: retried on the next load; never blocks Pockets.
      _capabilityRegisteredUsers.remove(userId);
    }
  }

  Future<void> _applyFastLocalOverlays() async {
    final legacyCategorySpendIsProjected =
        await _applyFastLocalPocketExpenseOverlay();
    if (mounted) {
      await _applyLocalV2PocketSpendOverlay(
        legacyCategorySpendIsProjected: legacyCategorySpendIsProjected,
      );
    }
  }

  Future<List<ExpenseEntry>> _loadPocketDecisionExpenses(
    List<PocketAssignment> pendingAssignments, {
    required String userId,
    required Set<String> knownExpenseIds,
    required String? householdId,
    required DateTime monthStart,
    required int financialMonthStartDay,
    Iterable<String> policyExpenseIds = const [],
  }) async {
    if (pendingAssignments.isEmpty && policyExpenseIds.isEmpty) {
      return const [];
    }
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) return const [];
    try {
      return await loadPocketDecisionExpenses(
        database,
        pendingAssignments: pendingAssignments,
        knownExpenseIds: knownExpenseIds,
        spendSnapshots: pocketDecisionSpendSnapshots(
          await database.getOutboxMutations(),
          userId: userId,
        ),
        tombstonedExpenseIds: await database.getActiveTransactionTombstoneIds(
          userId: userId,
          householdId: params.scope == PocketsScopeType.personal
              ? null
              : householdId,
        ),
        policyExpenseIds: policyExpenseIds,
        householdId: params.scope == PocketsScopeType.personal
            ? null
            : householdId,
        monthStart: monthStart,
        monthEnd: nextFinancialCycleStart(
          monthStart,
          startDay: financialMonthStartDay,
        ),
      );
    } catch (_) {
      return const [];
    }
  }

  /// Pockets V2 counterpart of the fast local overlay
  /// ([applyLocalV2PocketSpend]): explicit inclusions and offline saves show
  /// in V2 Pockets before the next backend read, also offline and after a
  /// restart from the persisted snapshot.
  Future<void> _applyLocalV2PocketSpendOverlay({
    bool preserveBudgetDraft = false,
    bool legacyCategorySpendIsProjected = false,
  }) async {
    if (!mounted ||
        (!preserveBudgetDraft && state.hasChanges) ||
        !state.hasDisplayData) {
      return;
    }
    if (![
      ...state.saved,
      ...state.editing,
    ].any((pocket) => pocket.serverSpentCents != null)) {
      return;
    }
    final householdId = params.scope == PocketsScopeType.personal
        ? null
        : params.householdId?.trim();
    if (params.scope != PocketsScopeType.personal &&
        householdId?.isNotEmpty != true) {
      return;
    }
    final userId = ref.read(authProvider).uid;
    if (userId.trim().isEmpty) return;
    final refreshRevision = _refreshRevision;
    final monthStart = state.periodMonth;
    final startDay = state.financialMonthStartDay;
    try {
      final database = await ref.read(localDatabaseProvider.future);
      final mutations = await database.getOutboxMutations();
      final pending = pendingPocketAssignmentsFromOutbox(
        mutations,
        userId: userId,
      );
      final pendingPolicies = pendingPocketPoliciesFromOutbox(
        mutations,
        userId: userId,
      );
      final cancelledRevisions = cancelledPocketDecisionRevisions(
        mutations,
        userId: userId,
      );
      final monthEnd = nextFinancialCycleStart(monthStart, startDay: startDay);
      final promoteEveryPocket =
          state.membershipPolicies.any(
            (policy) => !policy.isPending && policy.isExplicitOnly,
          ) ||
          pendingPolicies.any(
            (policy) =>
                policy.isExplicitOnly &&
                !policy.isHeld &&
                policy.belongsTo(
                  householdId: householdId,
                  start: monthStart,
                  end: monthEnd,
                ),
          );
      // Pending local rows under the backend read's currency filter;
      // explicit inclusions are read by id below, in any currency.
      final localRows = await database.getTransactionsFeedItems(
        LocalTransactionsFeedQuery(
          userId: userId,
          householdId: householdId,
          currency: state.currency,
          currencies: params.normalizedSelectedCurrencies,
          type: 'expense',
          startDate: monthStart,
          endDate: calendarDay(monthEnd, -1),
          pageSize: 500,
        ),
        syncStatus: localSyncStatusLocal,
      );
      final tombstonedExpenseIds = await database
          .getActiveTransactionTombstoneIds(
            userId: userId,
            householdId: householdId,
          );
      final decisionRows = await loadPocketDecisionExpenses(
        database,
        pendingAssignments: pending,
        spendSnapshots: pocketDecisionSpendSnapshots(mutations, userId: userId),
        tombstonedExpenseIds: tombstonedExpenseIds,
        knownExpenseIds: {for (final row in localRows) row.id},
        householdId: householdId,
        monthStart: monthStart,
        monthEnd: monthEnd,
        // Pending restores, and policies that just left the outbox.
        policyExpenseIds: {
          for (final policy in pendingPolicies)
            if (!policy.isExplicitOnly) policy.expenseId,
          for (final policy in state.membershipPolicies)
            if (policy.isPending) policy.expenseId,
          for (final assignment in state.assignments)
            if (assignment.isPending &&
                assignment.state == PocketAssignmentState.include)
              assignment.expenseId,
        },
      );
      final rates =
          ref.read(currencyRateTableProvider).valueOrNull?.rates ??
          const <String, double>{};
      if (!mounted ||
          (!preserveBudgetDraft && state.hasChanges) ||
          refreshRevision != _refreshRevision ||
          monthStart != state.periodMonth ||
          userId != ref.read(authProvider).uid) {
        return;
      }
      final updated = applyLocalV2PocketSpend(
        state: state,
        expenses: [...localRows, ...decisionRows],
        pendingAssignments: pending,
        pendingPolicies: pendingPolicies,
        selectedCurrencies: params.normalizedSelectedCurrencies,
        cancelledRevisions: cancelledRevisions,
        legacyCategorySpendIsProjected: legacyCategorySpendIsProjected,
        promoteEveryPocket: promoteEveryPocket,
        rates: rates,
      );
      state = _restoreCancelledUnassignedRows(
        updated,
        cancelledRevisions,
        tombstonedExpenseIds,
      );
    } catch (_) {
      // Retain the visible snapshot if SQLite cannot be read.
    }
  }

  Future<List<PocketMembershipPolicy>> _loadPendingPocketPolicies(
    String userId,
  ) async {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) return const [];
    try {
      return pendingPocketPoliciesFromOutbox(
        await database.getOutboxMutations(),
        userId: userId,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<List<PocketAssignment>> _loadPendingPocketAssignments(
    String userId,
  ) async {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) return const [];
    try {
      return pendingPocketAssignmentsFromOutbox(
        await database.getOutboxMutations(),
        userId: userId,
      );
    } catch (_) {
      return const [];
    }
  }

  /// Applies explicit Pocket membership decisions for one transaction
  /// (Pockets V2). An inclusion makes the expense belong to that one Pocket
  /// only (the server moves it out of every other Pocket). Decisions are
  /// written to the durable outbox first, shown immediately, then
  /// dispatched; a terminal rejection removes the pending decision so the
  /// previous membership returns exactly.
  Future<bool> setTransactionPocketMembership({
    required ExpenseEntry expense,
    required Map<String, PocketAssignmentState> statesByPocketId,
  }) async {
    if (_isPreview) {
      _showPreviewModeToast();
      return false;
    }
    if (!state.features.canAssignTransactions) return false;
    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty || expense.id.isEmpty || statesByPocketId.isEmpty) {
      return false;
    }
    final index = state.assignmentIndex;
    final changes = [
      for (final entry in statesByPocketId.entries)
        if (entry.value == PocketAssignmentState.include
            ? explicitPocketSelection(index, expense.id) != entry.key
            : index.stateFor(expense.id, entry.key) != entry.value)
          pocketDecisionChange(entry.key, entry.value),
    ];
    if (changes.isEmpty) return true;
    return _queuePocketMembershipChanges(
      userId: userId,
      expense: expense,
      changes: changes,
    );
  }

  int _assignmentMutationSequence = 0;
  final _unassignedBeforeDecision = <String, (String, Map<String, dynamic>)>{};

  PocketsState _restoreCancelledUnassignedRows(
    PocketsState updated,
    Map<String, int> cancelledRevisions,
    Set<String> tombstonedExpenseIds,
  ) {
    final included = updated.assignmentIndex;
    final rejected = state.assignments.where(
      (assignment) =>
          assignment.isPending &&
          cancelledRevisions[assignment.expenseId] == assignment.revision &&
          _unassignedBeforeDecision.containsKey(assignment.expenseId),
    );
    for (final assignment in rejected) {
      if (updated.assignments.any(
        (candidate) =>
            candidate.expenseId == assignment.expenseId &&
            included.stateFor(candidate.expenseId, candidate.pocketId) ==
                PocketAssignmentState.include,
      )) {
        continue;
      }
      final stored = _unassignedBeforeDecision.remove(assignment.expenseId);
      if (stored == null ||
          tombstonedExpenseIds.contains(assignment.expenseId)) {
        continue;
      }
      final (category, row) = stored;
      final rows = updated.uncategorizedExpenses[category] ?? const [];
      if (rows.any((item) => item['id'] == assignment.expenseId)) continue;
      final previousTotals = {
        for (final total in updated.uncategorized) total.category: total,
      };
      final restoredSpend =
          ((row[pocketUnassignedDisplayCentsKey] as num?) ??
              (row['amount_cents'] as num?) ??
              0) /
          100;
      previousTotals[category] = UncategorizedCategory(
        category: category,
        amount: (previousTotals[category]?.amount ?? 0) + restoredSpend,
      );
      updated = updated.copyWith(
        uncategorized: previousTotals.values.toList(),
        uncategorizedExpenses: {
          ...updated.uncategorizedExpenses,
          category: [...rows, row],
        },
        unallocatedSpend: updated.unallocatedSpend + restoredSpend,
      );
    }
    return updated;
  }

  /// Merges [changes] into the expense's durable membership batch (one slot
  /// per expense, see [pocketPolicyOutboxId]), shows them at once and
  /// dispatches the batch. Decisions of one expense are applied by the
  /// server in the order the user made them, whatever was queued offline.
  /// Returns false, writing nothing, when the server cannot resolve the
  /// transaction yet ([resolvePocketTransactionReference]).
  Future<bool> _queuePocketMembershipChanges({
    required String userId,
    required ExpenseEntry expense,
    required List<Map<String, dynamic>> changes,
  }) async {
    final database = await _readMutationDatabase();
    final outbox = await database.getOutboxMutations();
    final reference = resolvePocketTransactionReference(expense, outbox);
    if (reference == null || !mounted || userId != ref.read(authProvider).uid) {
      return false;
    }
    final outboxId = pocketPolicyOutboxId(
      userId: userId,
      expenseRef: expense.id,
    );
    var merged = _queuedPocketMembershipChanges(outbox, outboxId);
    for (final change in changes) {
      merged = mergePocketMembershipChanges(merged, change);
    }
    final localRevision =
        DateTime.now().microsecondsSinceEpoch + ++_assignmentMutationSequence;
    final payload = buildPocketMembershipPayload(
      userId: userId,
      expenseId: expense.id,
      clientSaveKey: reference.clientSaveKey,
      changes: merged,
      localRevision: localRevision,
      expense: expense,
    );
    await database.enqueueMutation(
      clientMutationId: outboxId,
      entityType: pocketAssignmentEntityType,
      entityId: '${expense.id}:policy',
      operation: pocketAssignmentOperation,
      payload: payload,
    );
    if (mounted && userId == ref.read(authProvider).uid) {
      final pendingIds = {
        for (final item in state.assignments)
          if (item.isPending) item.expenseId,
      };
      _unassignedBeforeDecision.removeWhere(
        (id, _) => !pendingIds.contains(id),
      );
      for (final entry in state.uncategorizedExpenses.entries) {
        for (final row in entry.value) {
          if (row['id'] == expense.id) {
            _unassignedBeforeDecision[expense.id] = (entry.key, row);
          }
        }
      }
      state = withoutIncludedUnassignedExpenses(
        state.copyWith(
          assignments: [
            ...state.assignments,
            for (final change in changes)
              if (parsePocketAssignmentState(change['state']) case final s?)
                PocketAssignment(
                  expenseId: expense.id,
                  pocketId: change['pocketId'].toString(),
                  state: s,
                  revision: localRevision,
                  isPending: true,
                ),
          ],
          membershipPolicies: [
            ...state.membershipPolicies,
            if (changes.any(
              (change) => change['membershipPolicy'] == 'automatic',
            ))
              PocketMembershipPolicy(
                expenseId: expense.id,
                isExplicitOnly: false,
                isPending: true,
                revision: localRevision,
              ),
          ],
        ),
      );
      await _applyLocalV2PocketSpendOverlay(preserveBudgetDraft: true);
    }
    if (!mounted || userId != ref.read(authProvider).uid) return true;
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
    unawaited(_dispatchQueuedPocketAssignment(database, outboxId, payload));
    return true;
  }

  /// Changes still queued in the expense's membership slot.
  List<Map<String, dynamic>> _queuedPocketMembershipChanges(
    List<LocalMutationOutboxData> outbox,
    String outboxId,
  ) {
    const pendingStatuses = {
      localMutationStatusQueued,
      localMutationStatusSyncing,
      localMutationStatusFailed,
    };
    for (final mutation in outbox) {
      if (mutation.clientMutationId != outboxId ||
          !pendingStatuses.contains(mutation.status)) {
        continue;
      }
      try {
        final decoded = jsonDecode(mutation.payloadJson);
        if (decoded is Map) {
          return pocketMembershipChangesOf(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        // An unreadable row is replaced by the new decision.
      }
    }
    return const [];
  }

  /// Restores automatic category tracking for an explicit-only expense
  /// ("Track automatically"): the server deletes the explicit-only policy
  /// and sets every explicit decision of the expense to automatic
  /// (`20261217120000`), so only the category rules apply. Locally the
  /// pending restore clears the expense's earlier decisions at once
  /// ([PocketAssignmentIndex.from]). Written to the outbox first (merged
  /// into the expense's membership batch), shown immediately, then
  /// dispatched; a terminal rejection drops the pending change.
  Future<bool> restoreAutomaticPocketTracking({
    required ExpenseEntry expense,
  }) async {
    if (_isPreview) {
      _showPreviewModeToast();
      return false;
    }
    if (!state.features.canAssignTransactions) return false;
    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty || expense.id.isEmpty) return false;
    if (!state.assignmentIndex.isExplicitOnly(expense.id)) return true;
    return _queuePocketMembershipChanges(
      userId: userId,
      expense: expense,
      changes: const [pocketRestoreChange],
    );
  }

  Future<void> _dispatchQueuedPocketAssignment(
    MonekoDatabase database,
    String outboxId,
    Map<String, dynamic> payload,
  ) async {
    final payloadJson = jsonEncode(payload);
    final claimed = await database.markMutationSyncingIfPayloadMatches(
      clientMutationId: outboxId,
      expectedPayloadJson: payloadJson,
    );
    if (!claimed) return;
    try {
      await dispatchPocketAssignmentMutation(supabase, payload);
      await database.markMutationSyncedIfPayloadMatches(
        clientMutationId: outboxId,
        expectedPayloadJson: payloadJson,
      );
      ref.read(pocketsRefreshSignalProvider.notifier).state++;
      ref.read(widgetSyncVersionProvider.notifier).state++;
    } on NonRetryableLocalMutationException catch (error) {
      final cancelled = await database.markMutationCancelledIfPayloadMatches(
        clientMutationId: outboxId,
        expectedPayloadJson: payloadJson,
        error: error,
      );
      if (cancelled && mounted) {
        ref.read(pocketsRefreshSignalProvider.notifier).state++;
        await _applyLocalV2PocketSpendOverlay(preserveBudgetDraft: true);
        if (!mounted) return;
        ref.read(appMutationErrorProvider.notifier).state =
            AppMutationErrorEvent(id: outboxId, feature: 'pockets');
      }
    } catch (error) {
      // Offline, deferred (transaction still pending) or transient server
      // failure: stays queued and visibly pending; the outbox retries it.
      await database.markMutationFailedIfPayloadMatches(
        clientMutationId: outboxId,
        expectedPayloadJson: payloadJson,
        error: error is DeferredLocalMutationException
            ? 'TRANSACTION_PENDING'
            : error,
        retryAfter: DateTime.now().add(const Duration(seconds: 30)),
      );
    }
  }

  bool assignCategoryToPocket(String pocketId, String category) {
    if (_isPreview) {
      _showPreviewModeToast();
      return false;
    }
    final normalizedCategory = category.trim().toLowerCase();
    final hasPocket = state.editing.any((pocket) => pocket.id == pocketId);
    if (pocketId.trim().isEmpty || normalizedCategory.isEmpty || !hasPocket) {
      return false;
    }
    final previousState = state;
    final entityKey = '$pocketId:$normalizedCategory';
    final assignmentRevision =
        (_categoryAssignmentRevisions[entityKey] ?? 0) + 1;
    _categoryAssignmentRevisions[entityKey] = assignmentRevision;
    final mutationSequence = ++_categoryAssignmentMutationSequence;
    final createdAtMicros = DateTime.now().microsecondsSinceEpoch;
    final mutationId =
        'mobile:pockets_category_${pocketId}_${normalizedCategory}_${createdAtMicros}_$mutationSequence'
            .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    _pendingCategoryAssignments[mutationId] = _PendingPocketCategoryAssignment(
      revision: assignmentRevision,
      pocketId: pocketId,
      category: normalizedCategory,
      previousState: previousState,
    );
    state = applyPocketCategoryAssignmentProjection(
      state: state,
      pocketId: pocketId,
      category: normalizedCategory,
      selectedCurrencies: params.normalizedSelectedCurrencies,
    );

    unawaited(
      _persistPocketCategoryAssignment(
        pocketId: pocketId,
        normalizedCategory: normalizedCategory,
        mutationId: mutationId,
      ),
    );
    return true;
  }

  Future<void> _persistPocketCategoryAssignment({
    required String pocketId,
    required String normalizedCategory,
    required String mutationId,
  }) async {
    MonekoDatabase? database;
    var wasQueued = false;
    try {
      final resolvedDatabase = await ref.read(localDatabaseProvider.future);
      database = resolvedDatabase;
      await resolvedDatabase.enqueueMutation(
        clientMutationId: mutationId,
        entityType: 'pocket_category',
        entityId: '$pocketId:$normalizedCategory',
        operation: 'assign_pocket_category',
        payload: {
          'userId': ref.read(authProvider).uid,
          'pocketId': pocketId,
          'category': normalizedCategory,
        },
      );
      wasQueued = true;
      await _persistCurrentStateSnapshot(
        userId: ref.read(authProvider).uid,
        scopeType: params.scope,
        householdId: params.householdId,
        periodMonth: _formatDate(state.periodMonth),
        currency: state.currency,
      );
      await supabase.from('envelope_category_links').upsert({
        'envelope_id': pocketId,
        'category': normalizedCategory,
        'created_at': DateTime.now().toIso8601String(),
      }, onConflict: 'envelope_id,category');
      await resolvedDatabase.markMutationSynced(mutationId);
      _pendingCategoryAssignments.remove(mutationId);
      _prepareFreshMutationReload();
      if (!state.hasChanges) {
        await _load(bypassCache: true, force: true);
      }

      if (!mounted) return;

      // Re-sync widgets so envelope/category changes affect envelope
      // spending and top-spending breakdowns immediately.
      final authUser = ref.read(authProvider);
      ref.read(analyticsProvider.notifier).refresh(authUser.uid);
      ref.read(widgetSyncVersionProvider.notifier).state++;
    } catch (e) {
      // Kept only once enqueued; otherwise nothing would ever sync it.
      if (wasQueued && _shouldKeepQueuedLocalMutation(e)) {
        final authUser = ref.read(authProvider);
        ref.read(analyticsProvider.notifier).refresh(authUser.uid);
        ref.read(widgetSyncVersionProvider.notifier).state++;
        return;
      }
      if (!mounted) return;
      try {
        await database?.markMutationCancelled(
          clientMutationId: mutationId,
          error: e,
        );
      } catch (_) {}
      final failedAssignment = _pendingCategoryAssignments.remove(mutationId);
      final message = ErrorHandler.getUserFriendlyMessage(e);
      final failedEntityKey = failedAssignment == null
          ? null
          : '${failedAssignment.pocketId}:${failedAssignment.category}';
      if (failedAssignment != null &&
          _categoryAssignmentRevisions[failedEntityKey] ==
              failedAssignment.revision) {
        state = rollbackPocketCategoryAssignmentProjection(
          current: state,
          previous: failedAssignment.previousState,
          pocketId: failedAssignment.pocketId,
          category: failedAssignment.category,
          selectedCurrencies: params.normalizedSelectedCurrencies,
        ).copyWith(error: message);
        unawaited(
          _persistCurrentStateSnapshot(
            userId: ref.read(authProvider).uid,
            scopeType: params.scope,
            householdId: params.householdId,
            periodMonth: _formatDate(state.periodMonth),
            currency: state.currency,
          ),
        );
      } else {
        state = state.copyWith(error: message);
        _prepareFreshMutationReload();
        if (!state.hasChanges) {
          unawaited(_load(bypassCache: true, force: true));
        }
      }
    }
  }

  Future<void> _persistCurrentStateSnapshot({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String currency,
  }) async {
    final cacheKey = (
      userId: userId,
      scope: scopeType,
      householdId: householdId,
      periodMonth: periodMonth,
      currency: currency,
      currenciesKey: _pocketsCurrenciesCacheKey(
        currency,
        params.normalizedSelectedCurrencies,
      ),
      financialMonthStartDay: params.normalizedFinancialMonthStartDay,
      includeUpcomingRecurring: params.includeUpcomingRecurring,
      allowCurrencyFallback: params.isBootstrapCurrency,
    );
    _pocketsMonthCache.set(
      cacheKey,
      state.copyWith(isLoading: false, clearError: true),
      DateTime.now(),
    );
    final key = pocketsPersistedCacheKey(
      userId: userId,
      scope: scopeType.name,
      householdId: householdId,
      periodMonth: periodMonth,
      currency: currency,
      currenciesKey: _pocketsCurrenciesCacheKey(
        currency,
        params.normalizedSelectedCurrencies,
      ),
      financialMonthStartDay: params.normalizedFinancialMonthStartDay,
      includeUpcomingRecurring: params.includeUpcomingRecurring,
      allowCurrencyFallback: params.isBootstrapCurrency,
    );
    await persistPocketsCache(
      ref,
      key: key,
      payload: {
        'cached_at': DateTime.now().toIso8601String(),
        'state': state.toCacheJson(),
      },
    );
  }

  Future<Map<String, dynamic>> _enqueuePocketsSaveMutation({
    required PocketsMutationHandle mutation,
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String currency,
    required String? budgetId,
    required int totalBudgetCents,
    required List<PocketEnvelope> pockets,
    List<String> deletedPocketIds = const [],
    Map<String, List<String>>? envelopeCategories,
    int? expectedServerRevision,
    bool replaceCategories = true,
    PocketsState? rollbackState,
    String? carryPocketId,
    List<Map>? carryOverrides,
    bool onlyIfNoWaitingChange = false,
    bool resolvesReview = false,
    bool isCopy = false,
  }) async {
    final database = await ref.read(localDatabaseProvider.future);
    if (!mounted || ref.read(authProvider).uid != userId) {
      throw StateError('The Pocket editor must reload before saving');
    }
    try {
      return await database.enqueuePocketMonthMutation(
        clientMutationId: mutation.clientMutationId,
        entityId:
            '${scopeType.name}:${householdId ?? 'personal'}:$periodMonth:$currency',
        build: (existingMutations) {
          // Checked in the same transaction as the write: a copy, template or
          // online-only step never replaces a change that has not synced, no
          // change but its own review replaces a copy of last month, and a
          // carry-over edit, which holds no plan of its own, never replaces a
          // plan held for review.
          for (final row in existingMutations) {
            if (row.clientMutationId == mutation.clientMutationId &&
                isWaitingOutboxStatus(row.status) &&
                (onlyIfNoWaitingChange ||
                    (carryPocketId != null &&
                        row.status == localMutationStatusNeedsReview) ||
                    (!(resolvesReview &&
                            row.status == localMutationStatusNeedsReview) &&
                        isQueuedPocketsCopy(row.payloadJson)))) {
              throw _WaitingOutboxRow(row.status);
            }
          }
          final effectiveRollbackState =
              rollbackState == null || carryOverrides != null
              ? rollbackState
              : resolvePocketsRollbackStateForReplacement(
                  existingMutations: existingMutations,
                  clientMutationId: mutation.clientMutationId,
                  currentRollbackState: rollbackState,
                );
          final effectiveDeletedPocketIds =
              resolvePocketsDeletedPocketIdsForReplacement(
                existingMutations: existingMutations,
                clientMutationId: mutation.clientMutationId,
                currentDeletedPocketIds: deletedPocketIds,
              );
          final payload =
              buildPocketsMonthMutationPayload(
                userId: userId,
                scopeType: scopeType,
                householdId: householdId,
                periodMonth: periodMonth,
                currency: currency,
                budgetId: budgetId,
                totalBudgetCents: totalBudgetCents,
                pockets: pockets,
                envelopeCategories:
                    envelopeCategories ?? state.envelopeCategories,
                deletedPocketIds: effectiveDeletedPocketIds,
                mutationRevision: mutation.revision,
                expectedServerRevision:
                    expectedServerRevision ?? state.serverRevision,
                replaceCategories: replaceCategories,
                rollbackState: effectiveRollbackState,
              )..addAll({
                'selectedCurrencies': params.normalizedSelectedCurrencies,
                'financialMonthStartDay':
                    params.normalizedFinancialMonthStartDay,
                'includeUpcomingRecurring': params.includeUpcomingRecurring,
                'allowCurrencyFallback': params.isBootstrapCurrency,
                if (isCopy) pocketsCopyKey: true,
              });
          final predecessor = existingMutations
              .where(
                (row) =>
                    row.clientMutationId == mutation.clientMutationId &&
                    const {
                      localMutationStatusQueued,
                      localMutationStatusFailed,
                      localMutationStatusSyncing,
                    }.contains(row.status),
              )
              .firstOrNull;
          Map<String, dynamic>? prior;
          if (predecessor != null) {
            try {
              final decoded = jsonDecode(predecessor.payloadJson);
              if (decoded is Map) prior = Map<String, dynamic>.from(decoded);
            } on FormatException {
              if (carryPocketId != null) rethrow;
            }
          }
          // It may show an empty list an older version stored unread.
          if (prior != null && prior[pocketEmptyCategoriesKnownKey] != true) {
            payload.remove(pocketEmptyCategoriesKnownKey);
          }
          if (carryOverrides != null) {
            payload.addAll({
              'carryOverridesOnly': true,
              'replaceCategories': false,
              'pockets': carryOverrides,
            });
          } else if (carryPocketId != null) {
            final carry = pockets.singleWhere(
              (pocket) => pocket.id == carryPocketId,
            );
            final previousPockets =
                (prior?['pockets'] as List?)?.cast<Map>() ?? [];
            final carryEdit = {
              'id': carry.id,
              'carryOverrideCents': carry.carryOverrideCents,
            };
            if (prior != null && prior['carryOverridesOnly'] != true) {
              // This is a replacement of an already authorized month save. Retain
              // its exact allocations and category intentions when combining it.
              final found = previousPockets.any(
                (pocket) => pocket['id'] == carry.id,
              );
              payload.addAll({
                'totalBudgetCents': prior['totalBudgetCents'],
                'replaceCategories': prior['replaceCategories'],
                'replaceMissingPockets': prior['replaceMissingPockets'],
                'pockets': [
                  for (final pocket in previousPockets)
                    pocket['id'] == carry.id
                        ? {...pocket, ...carryEdit}
                        : pocket,
                  if (!found)
                    (payload['pockets'] as List).cast<Map>().singleWhere(
                      (pocket) => pocket['id'] == carry.id,
                    ),
                ],
              });
            } else {
              payload.addAll({
                'carryOverridesOnly': true,
                'replaceCategories': false,
                'pockets': [
                  for (final pocket in previousPockets)
                    if (pocket['id'] != carry.id) pocket,
                  carryEdit,
                ],
              });
            }
          } else if (prior?['carryOverridesOnly'] == true) {
            final previousOverrides = <Object?, Object?>{
              for (final row in (prior!['pockets'] as List).cast<Map>())
                row['id']: row['carryOverrideCents'],
            };
            payload['pockets'] = [
              for (final row in (payload['pockets'] as List).cast<Map>())
                {
                  ...row,
                  if (previousOverrides.containsKey(row['id']))
                    'carryOverrideCents': previousOverrides[row['id']],
                },
            ];
          }
          return payload;
        },
      );
    } on _WaitingOutboxRow catch (waiting) {
      final refused = _earlierChangeWaiting(waiting.status);
      _refusedStepRevisions[refused] = mutation.revision;
      // The step that asked for the check reports it, or leaves it to its
      // caller.
      if (!onlyIfNoWaitingChange) _reportEarlierChangeWaiting(refused);
      throw refused;
    }
  }

  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) async {
    if (!mounted) throw const PocketMonthWriteDeferred();
    final isEnvelopeWrite = _envelopeSnapshotRevision == mutation.revision;
    final database = await _readMutationDatabase();
    final queued = await _currentQueuedPocketsMutation(mutation);
    if (queued == null) {
      throw StateError('Pocket save was replaced before server dispatch');
    }
    final decoded = jsonDecode(queued.payloadJson);
    if (decoded is! Map) {
      throw StateError('Queued Pocket snapshot is malformed');
    }
    final payload = Map<String, dynamic>.from(decoded);
    final userId = payload['userId']?.toString();
    final scope = payload['scope']?.toString();
    final periodMonth = payload['periodMonth']?.toString();
    final currency = payload['currency']?.toString();
    if (userId == null ||
        scope == null ||
        periodMonth == null ||
        currency == null) {
      throw StateError('Queued Pocket snapshot is missing its scope');
    }
    if (!mounted || ref.read(authProvider).uid != userId) {
      throw const PocketMonthWriteDeferred();
    }
    final expectedRevision = _parseOptionalInt(
      payload['expectedServerRevision'],
    );
    PocketMonthWriteResult result;
    try {
      result = await savePocketMonthSnapshot(
        userId: userId,
        scope: scope,
        householdId: payload['householdId']?.toString(),
        periodMonth: periodMonth,
        currency: currency,
        expectedRevision: expectedRevision,
        mutationId: '${mutation.clientMutationId}:${mutation.revision}',
        snapshot: withoutUnknownPocketCategories(payload),
      );
    } catch (error) {
      if (error is PocketMonthRevisionUnavailable ||
          error is PocketMonthRevisionResponseError) {
        final held = await database.markMutationNeedsReviewIfPayloadMatches(
          clientMutationId: queued.clientMutationId,
          expectedPayloadJson: queued.payloadJson,
          error: pocketMonthReviewError(error),
        );
        if (held &&
            mounted &&
            ref.read(authProvider).uid == userId &&
            _latestPocketsMutationRevision == mutation.revision) {
          final reviewed = await _withNeedsReviewPocketDraft(
            state,
            userId: userId,
          );
          if (mounted &&
              ref.read(authProvider).uid == userId &&
              _latestPocketsMutationRevision == mutation.revision) {
            state = state.copyWith(reviewMutations: reviewed.reviewMutations);
          }
        }
      } else if (!mounted || ref.read(authProvider).uid != userId) {
        // The request may have acquired a new session while dispatching. Let
        // the original actor's outbox establish authority before cancellation.
        throw const PocketMonthWriteDeferred();
      }
      rethrow;
    }
    // The server saved it: synced now, before anything below can fail.
    // (Only this payload; a newer one replacing it stays pending.)
    await database.markMutationSyncedIfPayloadMatches(
      clientMutationId: queued.clientMutationId,
      expectedPayloadJson: queued.payloadJson,
    );
    _claimedOwnChangeRevisions.remove(mutation.revision);
    if (result.carryRefused &&
        mounted &&
        ref.read(authProvider).uid == userId) {
      ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
        id: '${mutation.clientMutationId}:${mutation.revision}:carry',
        feature: pocketCarryNotSavedFeature,
        ownerId: userId,
      );
    }
    try {
      await _followUpPocketsWrite(
        mutation,
        queued: queued,
        result: result,
        database: database,
        userId: userId,
        currency: currency,
        expectedRevision: expectedRevision,
        isEnvelopeWrite: isEnvelopeWrite,
      );
    } catch (error, stackTrace) {
      // Never a failure of the save: show the month as the server has it.
      foundation.debugPrint(
        'Pocket save follow-up failed after the server saved it: '
        '$error\n$stackTrace',
      );
      if (mounted && ref.read(authProvider).uid == userId) {
        _prepareFreshMutationReload();
        try {
          await _load(bypassCache: true, force: true);
        } catch (_) {
          // Best effort; the next read shows it.
        }
      }
    }
    if (isEnvelopeWrite && mounted && ref.read(authProvider).uid == userId) {
      ref.read(pocketsRefreshSignalProvider.notifier).state++;
    }
    return result;
  }

  /// After the server saved [queued]: this view takes its canonical IDs and
  /// revision, or a newer queued change is retargeted onto them.
  Future<void> _followUpPocketsWrite(
    PocketsMutationHandle mutation, {
    required LocalMutationOutboxData queued,
    required PocketMonthWriteResult result,
    required MonekoDatabase database,
    required String userId,
    required String currency,
    required int? expectedRevision,
    required bool isEnvelopeWrite,
  }) async {
    final currentQueued = await _currentQueuedPocketsMutation(mutation);
    if (mounted &&
        ref.read(authProvider).uid == userId &&
        _latestPocketsMutationRevision == mutation.revision &&
        currentQueued?.payloadJson == queued.payloadJson) {
      _prepareFreshMutationReload();
      var reconciled = state;
      for (final entry in result.canonicalPocketIds.entries) {
        reconciled = rebindOptimisticPocketIdInState(
          reconciled,
          optimisticId: entry.key,
          canonicalId: entry.value,
        );
      }
      state = reconciled.copyWith(
        isLoading: false,
        budgetId: result.budgetId ?? state.budgetId,
        serverRevision: result.revision,
      );
      if (isEnvelopeWrite) {
        try {
          await _persistCurrentStateSnapshot(
            userId: userId,
            scopeType: params.scope,
            householdId: params.householdId,
            periodMonth: _formatDate(state.periodMonth),
            currency: currency,
          );
        } catch (_) {
          // A cache write failure cannot roll back a confirmed server save.
        }
      }
    } else {
      final advanced = await reconcilePocketsMonthWriteResult(
        database: database,
        completed: queued,
        result: result,
      );
      if (advanced &&
          mounted &&
          ref.read(authProvider).uid == userId &&
          state.serverRevision == expectedRevision) {
        var retargeted = state;
        for (final entry in result.canonicalPocketIds.entries) {
          retargeted = rebindOptimisticPocketIdInState(
            retargeted,
            optimisticId: entry.key,
            canonicalId: entry.value,
          );
        }
        state = retargeted.copyWith(
          budgetId: result.budgetId,
          serverRevision: result.revision,
        );
      }
    }
  }

  PocketsMutationHandle _nextPocketsMutation({
    required String userId,
    required PocketsScopeType scopeType,
    required String? householdId,
    required String periodMonth,
    required String currency,
  }) {
    final mutationId = pocketsMonthMutationId(
      userId: userId,
      scopeType: scopeType,
      householdId: householdId,
      periodMonth: periodMonth,
      currency: currency,
    );
    final revision =
        '${DateTime.now().microsecondsSinceEpoch}_${++_pocketsMutationSequence}';
    _latestPocketsMutationRevision = revision;
    return PocketsMutationHandle(
      clientMutationId: mutationId,
      revision: revision,
    );
  }

  /// Copies, templates and online-only steps do not start while an earlier
  /// change to the same month is still waiting to sync: their outbox row
  /// would replace it, and the earlier change would be lost. [report] says so
  /// app-wide; online-only steps leave it to their caller.
  Future<void> _requireNoWaitingPocketsChange({
    required String periodMonth,
    required String currency,
    bool report = false,
  }) async {
    final mutationId = pocketsMonthMutationId(
      userId: ref.read(authProvider).uid,
      scopeType: params.scope,
      householdId: params.householdId,
      periodMonth: periodMonth,
      currency: currency,
    );
    final database = await _readMutationDatabase();
    for (final row in await database.getOutboxMutations()) {
      if (row.clientMutationId == mutationId &&
          isWaitingOutboxStatus(row.status)) {
        final waiting = _earlierChangeWaiting(row.status);
        if (report) _reportEarlierChangeWaiting(waiting);
        throw waiting;
      }
    }
  }

  void _reportEarlierChangeWaiting(PocketsEarlierChangeWaiting waiting) {
    if (!mounted) return;
    final l10n = _l10n;
    _emitPocketsFailure(
      message: waiting.needsReview
          ? l10n.pocketsEarlierChangeNeedsReview(l10n.pocketPlanNeedsReview)
          : l10n.pocketsEarlierChangeSyncing,
    );
    markPocketsFailureReported(waiting);
  }

  /// A queued earlier change is synced now, as MainShell's silent resync
  /// does, unless the device is known to be offline; not awaited.
  PocketsEarlierChangeWaiting _earlierChangeWaiting(String status) {
    if (status == localMutationStatusQueued &&
        ref.read(networkReachabilityProvider).valueOrNull != false) {
      unawaited(
        ref
            .read(mobileOutboxDrainerProvider)
            .drain()
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    return PocketsEarlierChangeWaiting(
      needsReview: status == localMutationStatusNeedsReview,
    );
  }

  /// How an online-only step ends after a failure, decided from its own
  /// outbox row. The step cancels the row only when it holds the row's
  /// claim; when the outbox drain holds it, the step waits (bounded) for the
  /// drain's result instead. Then, by the row's status:
  /// - cancelled by the step: no connection -> the screen restored,
  ///   unreported [PocketsOfflineUnavailable]; a server answer -> returns
  ///   false, and the caller restores and reports it;
  /// - cancelled by the outbox: it restored and reported it; rethrown as
  ///   reported;
  /// - synced: applied, the step succeeded -> returns true;
  /// - held for review -> [PocketsChangeNeedsReview], the screen kept;
  /// - still the outbox's after waiting -> [PocketsChangeStillSyncing];
  /// - replaced by a newer change -> [PocketsChangeSuperseded], the screen
  ///   left to that change.
  /// A write deferred to the original actor's outbox goes back to it.
  Future<bool> _endOnlineOnlyFailure(
    Object error,
    StackTrace stackTrace, {
    required PocketsState previousState,
    PocketsMutationHandle? mutation,
    bool useDurableRollback = false,
    required bool isCopy,
    Map<String, String?> sourceRolloverGroupIds = const {},
  }) async {
    if (error is PocketMonthWriteDeferred) {
      if (mutation != null) await _releaseOwnChange(mutation);
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (mutation != null) {
      // Not sent because the drain held it: already waited for.
      final own = error is _OwnChangeHeldByOutbox
          ? (claimed: false, status: error.status)
          : await _claimOwnChange(mutation);
      _claimedOwnChangeRevisions.remove(mutation.revision);
      if (own.claimed) await cancelQueuedPocketsSnapshot(mutation, error);
      final status = own.claimed
          ? (await _currentQueuedPocketsMutation(mutation))?.status
          : own.status;
      if (status == localMutationStatusSynced) return true;
      if (status == localMutationStatusNeedsReview) {
        if (mounted) {
          ref.read(widgetSyncVersionProvider.notifier).state++;
        }
        Error.throwWithStackTrace(
          PocketsChangeNeedsReview(
            error,
            isCopy: isCopy,
            mutation: mutation,
            sourceRolloverGroupIds: sourceRolloverGroupIds,
          ),
          stackTrace,
        );
      }
      // Still the outbox's (sending, or given back but claimed again by it):
      // kept as it is, never cancelled or called superseded.
      if (!own.claimed &&
          (status == localMutationStatusSyncing ||
              status == localMutationStatusQueued ||
              status == localMutationStatusFailed)) {
        Error.throwWithStackTrace(
          PocketsChangeStillSyncing(
            isCopy: isCopy,
            sourceRolloverGroupIds: sourceRolloverGroupIds,
          ),
          stackTrace,
        );
      }
      if (status == localMutationStatusCancelled && !own.claimed) {
        // The outbox rejected it, restored the month and reported it.
        markPocketsFailureReported(error);
        Error.throwWithStackTrace(error, stackTrace);
      }
      if (status != localMutationStatusCancelled) {
        Error.throwWithStackTrace(PocketsChangeSuperseded(error), stackTrace);
      }
    }
    if (_isConnectionFailure(error)) {
      await _failOnlineOnly(
        error,
        stackTrace,
        previousState: previousState,
        mutation: mutation,
        useDurableRollback: useDurableRollback,
      );
    }
    return false;
  }

  /// Revisions of own changes an online-only step has claimed for sending.
  final _claimedOwnChangeRevisions = <String>{};

  /// Claims an online-only step's own change before it is sent, so the outbox
  /// drain cannot send (or the step cancel) a change the other is sending.
  /// Throws [_OwnChangeHeldByOutbox] when the drain holds it.
  Future<void> _claimOwnChangeForSend(PocketsMutationHandle mutation) async {
    final own = await _claimOwnChange(mutation);
    if (!own.claimed) throw _OwnChangeHeldByOutbox(own.status);
  }

  /// The step's claim on its own change. A change the drain is sending is
  /// waited for (bounded); if the drain gives it back for a retry, the step
  /// claims it. A crash leaves a claimed change `syncing`; the outbox
  /// requeues it once its lease expires.
  Future<({bool claimed, String? status})> _claimOwnChange(
    PocketsMutationHandle mutation,
  ) async {
    if (_claimedOwnChangeRevisions.contains(mutation.revision)) {
      return (claimed: true, status: localMutationStatusSyncing);
    }
    var waited = false;
    // Bounded: claim, or wait once for the drain and claim what it gives back.
    for (var attempt = 0; attempt < 4; attempt++) {
      final row = await _currentQueuedPocketsMutation(mutation);
      if (row == null) return (claimed: false, status: null);
      if (row.status == localMutationStatusQueued ||
          row.status == localMutationStatusFailed) {
        final database = await _readMutationDatabase();
        await debugBeforeOwnChangeClaim?.call();
        if (await database.markMutationSyncingIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
        )) {
          _claimedOwnChangeRevisions.add(mutation.revision);
          return (claimed: true, status: localMutationStatusSyncing);
        }
        continue; // The drain claimed it meanwhile.
      }
      if (row.status == localMutationStatusSyncing && !waited) {
        waited = true;
        await _awaitOutboxDrain();
        continue;
      }
      return (claimed: false, status: row.status);
    }
    final row = await _currentQueuedPocketsMutation(mutation);
    return (claimed: false, status: row?.status);
  }

  /// Test seam: runs just before a step claims its own change.
  @foundation.visibleForTesting
  Future<void> Function()? debugBeforeOwnChangeClaim;

  /// Gives a claimed own change back to the outbox (queued).
  Future<void> _releaseOwnChange(PocketsMutationHandle mutation) async {
    if (!_claimedOwnChangeRevisions.remove(mutation.revision)) return;
    final row = await _currentQueuedPocketsMutation(mutation);
    if (row == null || row.status != localMutationStatusSyncing) return;
    final database = await _readMutationDatabase();
    await database.deferMutationIfPayloadMatches(
      clientMutationId: row.clientMutationId,
      expectedPayloadJson: row.payloadJson,
    );
  }

  /// Joins the outbox drain in progress (or runs one), bounded.
  Future<void> _awaitOutboxDrain() async {
    if (!mounted) return;
    try {
      await ref
          .read(mobileOutboxDrainerProvider)
          .drain()
          .timeout(ref.read(pocketsOwnChangeOutboxWaitProvider));
    } catch (_) {
      // Bounded and best effort: the change's status afterwards decides.
    }
  }

  /// After the outbox applied an online-only step's own change: the month
  /// as the server has it. Best effort; true when it was reloaded.
  Future<bool> _reloadAfterOutboxApplied(String userId) async {
    if (!mounted) return false;
    _prepareFreshMutationReload();
    try {
      await _load(bypassCache: true, force: true);
    } catch (_) {
      return false;
    }
    if (!mounted || ref.read(authProvider).uid != userId) return false;
    ref.read(analyticsProvider.notifier).refresh(userId);
    ref.read(widgetSyncVersionProvider.notifier).state++;
    return true;
  }

  /// A copy the outbox applied: its source-to-copy IDs come from the
  /// reloaded month by lineage. Incomplete -> [PocketsCopiedApplyAgain].
  Future<Map<String, String>> _copyAppliedByOutbox(
    Map<String, String?> sourceRolloverGroupIds,
    String userId,
  ) async {
    final reloaded = await _reloadAfterOutboxApplied(userId);
    final copiedPocketIds = reloaded
        ? copiedPocketIdsByLineage(
            sourceRolloverGroupIds: sourceRolloverGroupIds,
            pockets: state.saved,
          )
        : const <String, String>{};
    if (copiedPocketIds.length < sourceRolloverGroupIds.length) {
      throw PocketsCopiedApplyAgain(
        copiedPocketIds: copiedPocketIds,
        sourceRolloverGroupIds: sourceRolloverGroupIds,
      );
    }
    return copiedPocketIds;
  }

  /// Reads the month from the server now, past caches. False when it failed.
  Future<bool> reloadFromServer() async {
    if (!mounted) return false;
    _prepareFreshMutationReload();
    try {
      await _load(bypassCache: true, force: true);
    } catch (_) {
      return false;
    }
    return mounted && state.error == null;
  }

  /// Whether a held change is still waiting for the user's review.
  Future<bool> isPocketsChangeHeldForReview(
    PocketsChangeNeedsReview held,
  ) async {
    final mutation = held.mutation;
    if (mutation == null) return false;
    return (await _currentQueuedPocketsMutation(mutation))?.status ==
        localMutationStatusNeedsReview;
  }

  /// Ends an online-only step that could not reach the server, after its
  /// own claimed change was cancelled: the screen is restored, without a
  /// report.
  Future<Never> _failOnlineOnly(
    Object error,
    StackTrace stackTrace, {
    required PocketsState previousState,
    PocketsMutationHandle? mutation,
    bool useDurableRollback = false,
  }) async {
    if (mounted) {
      await _restoreOptimisticPockets(
        previousState.copyWith(isLoading: false, clearError: true),
        mutation: mutation,
        useDurableRollback: useDurableRollback,
        silent: true,
      );
    }
    Error.throwWithStackTrace(PocketsOfflineUnavailable(error), stackTrace);
  }

  void _showPreviewModeToast() {
    if (!mounted) return;
  }
}

@foundation.visibleForTesting
TransactionsFeedQuery buildPocketsTransactionsRefreshQuery({
  required String userId,
  required PocketsScopeParams params,
  required PocketsState state,
}) {
  final monthStart = state.periodMonth;
  final monthEnd = calendarDay(
    nextFinancialCycleStart(monthStart, startDay: state.financialMonthStartDay),
    -1,
  );
  final selectedCurrency = params.normalizedCurrency ?? state.currency.trim();
  return TransactionsFeedQuery(
    userId: userId,
    householdId: params.scope == PocketsScopeType.personal
        ? null
        : params.householdId,
    selectedCurrency: selectedCurrency,
    selectedCurrencies: params.normalizedSelectedCurrencies,
    selectedCategory: null,
    selectedType: 'expense',
    searchQuery: '',
    startDate: monthStart,
    endDate: monthEnd,
    pageSize: 500,
  );
}

Future<DateTime?> loadLatestPreviousPocketMonth({
  required SupabaseClient client,
  required String userId,
  required PocketsScopeParams params,
}) async {
  if (userId.isEmpty ||
      (params.scope != PocketsScopeType.personal &&
          params.householdId == null)) {
    return null;
  }
  final target = params.normalizedPeriodMonth;
  if (target == null) throw ArgumentError('A destination month is required');
  final currencies =
      params.normalizedSelectedCurrencies ??
      [if (params.normalizedCurrency != null) params.normalizedCurrency!];
  if (currencies.isEmpty) throw ArgumentError('A currency is required');
  // The inner relation excludes budget-only/empty months before limiting the
  // result, so gaps of any length do not hide the nearest usable setup.
  var query = client
      .from('budgets')
      .select('period_month,budget_envelopes!inner(id,currency)')
      .lt('period_month', _formatBudgetMonth(target))
      .inFilter('currency', currencies)
      .inFilter('budget_envelopes.currency', currencies);
  query = switch (params.scope) {
    PocketsScopeType.personal =>
      query.eq('user_id', userId).isFilter('household_id', null),
    PocketsScopeType.portfolio =>
      query.eq('user_id', userId).eq('household_id', params.householdId!),
    PocketsScopeType.household => query.eq('household_id', params.householdId!),
  };
  final rows = await query.order('period_month', ascending: false).limit(1);
  if (rows.isEmpty) return null;
  final source = DateTime.parse(rows.first['period_month'] as String);
  return addFinancialCycles(
    target,
    (source.year - target.year) * 12 + source.month - target.month,
    startDay: params.normalizedFinancialMonthStartDay,
  );
}

final latestPreviousPocketMonthProvider = FutureProvider.autoDispose
    .family<DateTime?, PocketsScopeParams>((ref, params) {
      final userId = ref.watch(authProvider).uid;
      ref.watch(pocketsRefreshSignalProvider);
      if (ref.watch(previewModeProvider).isActive) return null;
      return loadLatestPreviousPocketMonth(
        client: supabase,
        userId: userId,
        params: params,
      );
    });

final pocketsProvider =
    StateNotifierProvider.family<
      PocketsNotifier,
      PocketsState,
      PocketsScopeParams
    >((ref, params) {
      // Ensure we always have the latest selected household id when in household scope
      if (params.scope == PocketsScopeType.household &&
          params.householdId == null) {
        final selected = ref.read(selectedHouseholdProvider);
        return PocketsNotifier(
          ref,
          PocketsScopeParams(
            scope: PocketsScopeType.household,
            householdId: selected.householdId,
            periodMonth: params.periodMonth,
            currency: params.currency,
            selectedCurrencies: params.selectedCurrencies,
            financialMonthStartDay: params.normalizedFinancialMonthStartDay,
            isBootstrapCurrency: params.isBootstrapCurrency,
            includeUpcomingRecurring: params.includeUpcomingRecurring,
          ),
        );
      }
      return PocketsNotifier(ref, params);
    });

bool _shouldKeepQueuedLocalMutation(Object error) {
  if (error is PocketMonthWriteRejected ||
      isTerminalPocketDatabaseError(error)) {
    return false;
  }
  return error is PocketMonthRevisionUnavailable ||
      error is PocketMonthWriteDeferred ||
      error is PocketMonthRevisionResponseError ||
      isTransientPocketDatabaseError(error) ||
      ErrorHandler.isRetryable(error);
}

bool shouldKeepQueuedPocketsMutation(Object error) =>
    _shouldKeepQueuedLocalMutation(error);

/// A Pockets change that is saved on this device and queued, and will sync:
/// the server was unreachable only after the change was queued. Thrown in
/// place of that failure, so callers can say "will sync" from the fact that
/// it was queued, never from the type of the error.
class PocketsChangeQueued implements Exception {
  const PocketsChangeQueued(this.cause);

  final Object cause;

  @override
  String toString() => 'PocketsChangeQueued($cause)';
}

/// An online-only Pockets action (`allowQueue: false`, or a copy whose
/// reads failed) could not reach the server. Nothing of it is queued and the
/// screen shows only what the server confirmed. Thrown unreported for
/// `allowQueue: false`, so the caller says what could not be done.
class PocketsOfflineUnavailable implements Exception {
  const PocketsOfflineUnavailable(this.cause);

  final Object cause;

  @override
  String toString() => 'PocketsOfflineUnavailable';
}

/// One currency of a copy across currencies, read and ready to queue.
class _PreparedCurrencyCopy {
  const _PreparedCurrencyCopy({
    required this.currency,
    required this.mutation,
    required this.expectedRevision,
    required this.payload,
    required this.pockets,
    required this.categories,
    required this.sourceIdByOptimisticId,
  });

  final String currency;
  final PocketsMutationHandle mutation;
  final int expectedRevision;
  final Map<String, dynamic> payload;

  /// The new Pockets in [payload], and their categories.
  final List<PocketEnvelope> pockets;
  final Map<String, List<String>> categories;

  /// Each new Pocket's ID in [payload] -> its source Pocket's ID.
  final Map<String, String> sourceIdByOptimisticId;
}

/// An online-only Pockets step did not start: an earlier change to the same
/// month has not synced yet, and [needsReview] when it is held for the
/// user's review. Nothing was changed or queued. Thrown unreported, so the
/// caller says so instead of an offline message.
class PocketsEarlierChangeWaiting implements Exception {
  const PocketsEarlierChangeWaiting({required this.needsReview});

  final bool needsReview;

  @override
  String toString() => 'PocketsEarlierChangeWaiting';
}

/// A template did not start: the month already has Pockets or a budget, which
/// it would replace. Nothing was changed or queued.
class PocketsMonthAlreadyPlanned implements Exception {
  @override
  String toString() => 'PocketsMonthAlreadyPlanned';
}

/// An online-only Pockets step reached the server, but the server could not
/// confirm the write's revision: the change is kept on this device, held for
/// the user's review (the Pockets page's review banner). Not offline, and
/// not reported: the caller points to the review.
class PocketsChangeNeedsReview implements Exception {
  const PocketsChangeNeedsReview(
    this.cause, {
    this.isCopy = false,
    this.mutation,
    this.sourceRolloverGroupIds = const {},
  });

  final Object cause;

  /// The held step was a copy of last month's Pockets, not a plan's amounts.
  final bool isCopy;

  /// The held step's own change, to tell when its review is resolved.
  final PocketsMutationHandle? mutation;

  /// For a held copy: each source Pocket's lineage, to find its copy later.
  final Map<String, String?> sourceRolloverGroupIds;

  @override
  String toString() => 'PocketsChangeNeedsReview';
}

/// An online-only copy of last month's Pockets was applied (by the outbox,
/// while the step failed), but not every copy could be matched to its source
/// Pocket. Nothing else is applied; the caller asks to apply again. Unreported.
class PocketsCopiedApplyAgain implements Exception {
  const PocketsCopiedApplyAgain({
    required this.copiedPocketIds,
    required this.sourceRolloverGroupIds,
  });

  /// The copies that could be matched, by source Pocket ID.
  final Map<String, String> copiedPocketIds;
  final Map<String, String?> sourceRolloverGroupIds;

  @override
  String toString() => 'PocketsCopiedApplyAgain';
}

/// An online-only step's own change is still being sent by the outbox (it
/// held the change first) after waiting for it: kept, not cancelled, its
/// outcome not known yet. Unreported.
class PocketsChangeStillSyncing implements Exception {
  const PocketsChangeStillSyncing({
    this.isCopy = false,
    this.sourceRolloverGroupIds = const {},
  });

  final bool isCopy;
  final Map<String, String?> sourceRolloverGroupIds;

  @override
  String toString() => 'PocketsChangeStillSyncing';
}

/// How long an online-only step waits for the outbox to finish sending the
/// step's own change when the outbox took it first.
final pocketsOwnChangeOutboxWaitProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 60),
);

/// The outbox held an online-only step's own change, so the step did not
/// send it; [status] is the change's status after waiting.
class _OwnChangeHeldByOutbox implements Exception {
  const _OwnChangeHeldByOutbox(this.status);

  final String? status;

  @override
  String toString() => 'Pocket change is being sent by the outbox ($status)';
}

/// An online-only step failed after a newer change to the same month
/// replaced it: the screen is the newer change's. Unreported.
class PocketsChangeSuperseded implements Exception {
  const PocketsChangeSuperseded(this.cause);

  final Object cause;

  @override
  String toString() => 'PocketsChangeSuperseded';
}

/// Matches source Pockets to their copies in a month by lineage
/// (`rollover_group_id`): source Pocket ID -> copied Pocket ID. Sources
/// without a lineage, or whose copy is not there, are left out.
Map<String, String> copiedPocketIdsByLineage({
  required Map<String, String?> sourceRolloverGroupIds,
  required Iterable<PocketEnvelope> pockets,
}) {
  final copyByLineage = <String, String>{};
  for (final pocket in pockets) {
    final lineage = pocket.rolloverGroupId;
    if (lineage != null) copyByLineage.putIfAbsent(lineage, () => pocket.id);
  }
  return {
    for (final MapEntry(key: sourceId, value: lineage)
        in sourceRolloverGroupIds.entries)
      if (lineage != null && copyByLineage[lineage] != null)
        sourceId: copyByLineage[lineage]!,
  };
}

/// A gateway's 502/504 answer: the write may have been committed behind it.
bool _mayHideCommittedWrite(Object error) =>
    error is PostgrestException && const {'502', '504'}.contains(error.code);

/// The step whose queue write was refused, by its mutation revision.
final _refusedStepRevisions = Expando<String>('refusedPocketsStepRevisions');

/// A failure to reach the server at all (no response), as opposed to an
/// answer the server gave. Only this makes an online-only step "offline".
/// A PostgrestException is a server-coded answer (a statement timeout too),
/// never a connection failure, whatever its text says.
bool _isConnectionFailure(Object error) =>
    error is! PostgrestException && ErrorHandler.isTransportFailure(error);

/// The outbox row of one Pocket month. [periodMonth] is the first day of its
/// financial cycle.
String pocketsMonthMutationId({
  required String userId,
  required PocketsScopeType scopeType,
  required String? householdId,
  required String periodMonth,
  required String currency,
}) =>
    'mobile:pockets_${userId}_${scopeType.name}_${householdId ?? 'personal'}_${periodMonth}_$currency'
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');

/// Every outbox status but synced and cancelled is still waiting to sync.
bool isWaitingOutboxStatus(String status) =>
    status != localMutationStatusSynced &&
    status != localMutationStatusCancelled;

/// Found inside the queue transaction; converted outside it.
class _WaitingOutboxRow implements Exception {
  const _WaitingOutboxRow(this.status);

  final String status;
}

final _reportedPocketsFailures = Expando<bool>('reportedPocketsFailures');

/// Whether [error], thrown by a Pockets change, was already shown app-wide
/// by its rollback, so whoever catches it must not show it again. Errors
/// that cannot carry the mark (strings, numbers) are never reported.
bool isReportedPocketsFailure(Object error) {
  try {
    return _reportedPocketsFailures[error] ?? false;
  } on ArgumentError {
    return false;
  }
}

/// Records that the rollback of [error] reported it app-wide.
void markPocketsFailureReported(Object error) {
  try {
    _reportedPocketsFailures[error] = true;
  } on ArgumentError {
    // Not markable; its catcher reports it instead.
  }
}

/// `p_budget_month` of a financial period: the first of its calendar month.
String _budgetMonthForPeriod(String periodMonth) {
  final periodStart = DateTime.parse(periodMonth);
  return _formatDate(DateTime(periodStart.year, periodStart.month, 1));
}

String _formatDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _formatBudgetMonth(DateTime financialPeriodStart) {
  return _formatDate(
    DateTime(financialPeriodStart.year, financialPeriodStart.month, 1),
  );
}
