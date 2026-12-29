import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_suggestion.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract class RecurringReadRemoteDataSource {
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  });
}

class SupabaseRecurringReadRemoteDataSource
    implements RecurringReadRemoteDataSource {
  const SupabaseRecurringReadRemoteDataSource(this._client);

  final SupabaseClient _client;

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    final actor = body['userId'];
    final session = _client.auth.currentSession;
    if (actor is! String || session == null || session.user.id != actor) {
      throw const RecurringReadException('The active account changed');
    }
    final response = await _client.functions.invoke(
      functionName,
      body: body,
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
    );
    if (_client.auth.currentSession?.user.id != actor) {
      throw const RecurringReadException('The active account changed');
    }
    return response.data;
  }
}

class RecurringReadException implements Exception {
  const RecurringReadException(this.message);

  final String message;

  @override
  String toString() => message;
}

class RecurringReadRepository {
  const RecurringReadRepository({
    required MonekoDatabase database,
    required RecurringReadRemoteDataSource remote,
  }) : _database = database,
       _remote = remote;

  static const _badgeNamespace = 'recurring_badge_v1';
  static const _seriesPageNamespace = 'recurring_series_page_v1';
  static const _seriesDetailNamespace = 'recurring_series_detail_v1';
  static const _occurrencePageNamespace = 'recurring_occurrence_page_v2';
  static const _occurrenceDetailNamespace = 'recurring_occurrence_detail_v1';
  static const _suggestionsNamespace = 'recurring_suggestions_v1';

  final MonekoDatabase _database;
  final RecurringReadRemoteDataSource _remote;

  /// See [MonekoDatabase.reopenedRecurringSlots].
  List<LocalReopenedRecurringSlot> reopenedSlots({DateTime? asOf}) =>
      _database.reopenedRecurringSlots(asOf: asOf, includePaidAgain: true);

  Set<String> deletedTransactionIds(Iterable<String> transactionIds) =>
      _database.deletedTransactionIds(transactionIds);

  Future<bool?> readCachedBadge(RecurringReadScope scope) async {
    final cached = await _database.getJsonCache(
      namespace: _badgeNamespace,
      cacheKey: _scopeKey(scope),
    );
    final value = cached?.payload['value'];
    return value is bool ? value : null;
  }

  Future<bool> fetchBadge(RecurringReadScope scope) async {
    final data = await _invokeData(
      'recurring-read',
      body: {'operation': 'badge', ..._scopeBody(scope)},
    );
    if (data is! bool) {
      throw const RecurringReadException('Invalid recurring badge response');
    }
    await _database.upsertJsonCache(
      namespace: _badgeNamespace,
      cacheKey: _scopeKey(scope),
      payload: {'value': data},
    );
    return data;
  }

  Future<RecurringSeriesPage?> readCachedSeriesPage({
    required RecurringReadScope scope,
    RecurringSeriesCursor? cursor,
    int limit = 50,
  }) async {
    final cached = await _database.getJsonCache(
      namespace: _seriesPageNamespace,
      cacheKey: _seriesPageKey(scope, cursor, limit),
    );
    return cached == null
        ? null
        : _overlayPendingSeries(
            scope,
            RecurringSeriesPage.fromJson(
              cached.payload,
              cachedAt: cached.cachedAt,
            ),
          );
  }

  Future<RecurringSeriesPage> fetchSeriesPage({
    required RecurringReadScope scope,
    RecurringSeriesCursor? cursor,
    int limit = 50,
  }) async {
    // Changes the server confirms while it answers may not be in the answer.
    final requestedAt = DateTime.now().toUtc();
    final data = _requireMap(
      await _invokeData(
        'recurring-read',
        body: {
          'operation': 'listSeries',
          ..._scopeBody(scope),
          if (cursor != null)
            'afterNextOccurrenceDate': formatDateOnlyYmd(
              cursor.nextOccurrenceDate,
            ),
          if (cursor != null) 'afterId': cursor.id,
          'limit': limit,
        },
      ),
    );
    await _database.upsertJsonCache(
      namespace: _seriesPageNamespace,
      cacheKey: _seriesPageKey(scope, cursor, limit),
      payload: data,
      cachedAt: requestedAt,
    );
    return _overlayPendingSeries(
      scope,
      RecurringSeriesPage.fromJson(data, cachedAt: requestedAt),
    );
  }

  Future<RecurringTransaction?> readCachedSeriesDetail({
    required String userId,
    required String recurringId,
  }) async {
    final cached = await _database.getJsonCache(
      namespace: _seriesDetailNamespace,
      cacheKey: '$userId|$recurringId',
    );
    return cached == null
        ? null
        : RecurringTransaction.fromJson(cached.payload);
  }

  Future<RecurringTransaction> fetchSeriesDetail({
    required String userId,
    required String recurringId,
  }) async {
    final requestedAt = DateTime.now().toUtc();
    final data = _requireMap(
      await _invokeData(
        'recurring-read',
        body: {
          'operation': 'getSeries',
          'userId': userId,
          'recurringId': recurringId,
        },
      ),
    );
    await _database.upsertJsonCache(
      namespace: _seriesDetailNamespace,
      cacheKey: '$userId|$recurringId',
      payload: data,
      cachedAt: requestedAt,
    );
    return RecurringTransaction.fromJson(data);
  }

  /// When the cached series detail was requested from the server.
  Future<DateTime?> seriesDetailReadAt({
    required String userId,
    required String recurringId,
  }) async => (await _database.getJsonCache(
    namespace: _seriesDetailNamespace,
    cacheKey: '$userId|$recurringId',
  ))?.cachedAt;

  Future<({int? remainingCount, DateTime firstStartDate})>
  fetchReplacementBudget({
    required String userId,
    required String recurringId,
  }) async {
    final data = _requireMap(
      await _invokeData(
        'recurring-read',
        body: {
          'operation': 'getReplacementBudget',
          'userId': userId,
          'recurringId': recurringId,
        },
      ).timeout(const Duration(seconds: 5)),
    );
    final date = DateTime.tryParse(data['first_start_date']?.toString() ?? '');
    final count = data['remaining_count'];
    if (date == null || (count != null && (count is! int || count < 0))) {
      throw const RecurringReadException(
        'Invalid recurring replacement budget',
      );
    }
    return (remainingCount: count as int?, firstStartDate: date);
  }

  Future<RecurringOccurrencePage?> readCachedOccurrencePage({
    required String userId,
    required String recurringId,
    DateTime? beforeScheduledDate,
    int limit = 50,
  }) async {
    final cached = await _database.getJsonCache(
      namespace: _occurrencePageNamespace,
      cacheKey: _occurrencePageKey(
        userId,
        recurringId,
        beforeScheduledDate,
        limit,
      ),
    );
    return cached == null
        ? null
        : RecurringOccurrencePage.fromJson(cached.payload);
  }

  /// Every occurrence of a series in the pages read before, newest page first.
  Future<List<RecurringOccurrenceSummary>> readKnownOccurrences({
    required String userId,
    required String recurringId,
  }) async => [
    for (final page in await _database.getJsonCachesByPrefix(
      namespace: _occurrencePageNamespace,
      cacheKeyPrefix: '$userId|$recurringId|',
    ))
      ...RecurringOccurrencePage.fromJson(page).items,
  ];

  Future<RecurringOccurrencePage> fetchOccurrencePage({
    required String userId,
    required String recurringId,
    DateTime? beforeScheduledDate,
    int limit = 50,
  }) async {
    final data = _requireMap(
      await _invokeData(
        'list-recurring-occurrences',
        body: {
          'userId': userId,
          'recurringId': recurringId,
          if (beforeScheduledDate != null)
            'beforeScheduledDate': formatDateOnlyYmd(beforeScheduledDate),
          'reminderHistoryVersion': 1,
          'limit': limit,
        },
      ),
    );
    await _database.upsertJsonCache(
      namespace: _occurrencePageNamespace,
      cacheKey: _occurrencePageKey(
        userId,
        recurringId,
        beforeScheduledDate,
        limit,
      ),
      payload: data,
    );
    return RecurringOccurrencePage.fromJson(data);
  }

  /// Every occurrence of a series from the server, newest first.
  Future<List<RecurringOccurrenceSummary>> fetchAllOccurrences({
    required String userId,
    required String recurringId,
  }) async {
    final items = <RecurringOccurrenceSummary>[];
    DateTime? before;
    while (true) {
      final page = await fetchOccurrencePage(
        userId: userId,
        recurringId: recurringId,
        beforeScheduledDate: before,
        limit: 100,
      );
      items.addAll(page.items);
      if (!page.hasMore) return items;
      final next = page.nextCursor;
      if (next == null || (before != null && !next.isBefore(before))) {
        throw const RecurringReadException('Invalid recurring occurrence page');
      }
      before = next;
    }
  }

  Future<RecurringOccurrenceDetail?> readCachedOccurrenceDetail({
    required String userId,
    required String occurrenceId,
  }) async {
    final cached = await _database.getJsonCache(
      namespace: _occurrenceDetailNamespace,
      cacheKey: '$userId|$occurrenceId',
    );
    return cached == null
        ? null
        : RecurringOccurrenceDetail.fromJson(cached.payload);
  }

  Future<RecurringOccurrenceDetail> fetchOccurrenceDetail({
    required String userId,
    required String occurrenceId,
  }) async {
    final data = _requireMap(
      await _invokeData(
        'recurring-read',
        body: {
          'operation': 'getOccurrence',
          'userId': userId,
          'occurrenceId': occurrenceId,
        },
      ),
    );
    await _database.upsertJsonCache(
      namespace: _occurrenceDetailNamespace,
      cacheKey: '$userId|$occurrenceId',
      payload: data,
    );
    return RecurringOccurrenceDetail.fromJson(data);
  }

  /// The server refused to delete one of [recurringIds] because the series
  /// has due or recorded occurrences (RECURRING_HAS_HISTORY). Its cached list
  /// rows and detail are marked established, so the next read already hides
  /// Delete and offers Stop. History is never removed, so the mark cannot go
  /// stale; the cache keeps its age and the next fetch replaces it.
  Future<void> markSeriesHasHistory({
    required String userId,
    required Set<String> recurringIds,
  }) async {
    if (recurringIds.isEmpty) return;
    bool isUnmarked(Object? item) =>
        item is Map &&
        recurringIds.contains(item['id']) &&
        (item['has_history'] != true || item['can_delete'] == true);
    const mark = {'has_history': true, 'can_delete': false};
    await _database.rewriteJsonCacheByPrefix(
      namespace: _seriesPageNamespace,
      cacheKeyPrefix: '$userId|',
      rewrite: (page) {
        final items = page['items'];
        if (items is! List || !items.any(isUnmarked)) return null;
        return {
          ...page,
          'items': [
            for (final item in items)
              isUnmarked(item) ? {...item as Map, ...mark} : item,
          ],
        };
      },
    );
    await _database.rewriteJsonCacheByPrefix(
      namespace: _seriesDetailNamespace,
      cacheKeyPrefix: '$userId|',
      rewrite: (detail) => isUnmarked(detail) ? {...detail, ...mark} : null,
    );
  }

  /// The suggestions read last, without the ones dismissed here since.
  Future<List<RecurringSuggestion>?> readCachedSuggestions(
    RecurringSuggestionScope scope,
  ) async {
    final cached = await _database.getJsonCache(
      namespace: _suggestionsNamespace,
      cacheKey: _suggestionsKey(scope),
    );
    if (cached == null) return null;
    final dismissed = <String>{};
    final accepted = <String>{};
    for (final row in await _database.getActiveOutboxMutations()) {
      final answer = RecurringSuggestionAnswer.of(row);
      if (answer == null || answer.scope != scope) continue;
      (answer.isAccept ? accepted : dismissed).addAll(answer.transactionIds);
    }
    return [
          for (final item in cached.payload['items'] as List)
            RecurringSuggestion.fromJson(
              Map<String, dynamic>.from(item as Map),
            ),
        ]
        .where((item) => !item.sharesPayment(dismissed))
        .map((item) {
          return item.sharesPayment(accepted) ? item.asPending() : item;
        })
        .toList(growable: false);
  }

  Future<List<RecurringSuggestion>> fetchSuggestions(
    RecurringSuggestionScope scope,
  ) async {
    final requestedAt = DateTime.now().toUtc();
    final data = _requireMap(
      await _invokeData(
        'recurring-read',
        body: {
          'operation': 'listSuggestions',
          'userId': scope.userId,
          if (scope.householdId != null) 'householdId': scope.householdId,
        },
      ),
    );
    final key = _suggestionsKey(scope);
    final cached = await _database.getJsonCache(
      namespace: _suggestionsNamespace,
      cacheKey: key,
    );
    // An answer given while this was on its way may not be in it.
    if (cached == null || cached.cachedAt.isBefore(requestedAt)) {
      await _database.upsertJsonCache(
        namespace: _suggestionsNamespace,
        cacheKey: key,
        payload: data,
        cachedAt: requestedAt,
      );
    }
    return (await readCachedSuggestions(scope))!;
  }

  /// The server settled the user's answer: the suggestion is gone.
  Future<void> removeSuggestion(RecurringSuggestionAnswer answer) async {
    final key = _suggestionsKey(answer.scope);
    final cached = await _database.getJsonCache(
      namespace: _suggestionsNamespace,
      cacheKey: key,
    );
    if (cached == null) return;
    await _database.upsertJsonCache(
      namespace: _suggestionsNamespace,
      cacheKey: key,
      payload: {
        ...cached.payload,
        'items': [
          for (final item in cached.payload['items'] as List)
            if (!(item['transaction_ids'] as List).any(
              answer.transactionIds.contains,
            ))
              item,
        ],
      },
    );
  }

  Future<void> invalidateScope(RecurringReadScope scope) async {
    final scopeKey = _scopeKey(scope);
    await _database.deleteJsonCacheByPrefix(
      namespace: _badgeNamespace,
      cacheKeyPrefix: scopeKey,
    );
    await _database.deleteJsonCacheByPrefix(
      namespace: _seriesPageNamespace,
      cacheKeyPrefix: scopeKey,
    );
  }

  Future<dynamic> _invokeData(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    // This app understands recurring reminders; without the version the
    // server shows them as released apps expect.
    final response = await _remote.invoke(
      functionName,
      body: {...body, 'reminderHistoryVersion': 1},
    );
    if (response is! Map || response['success'] != true) {
      final message = response is Map ? response['error']?.toString() : null;
      throw RecurringReadException(
        message ?? 'Unable to load recurring transactions',
      );
    }
    return response['data'];
  }

  Future<RecurringSeriesPage> _overlayPendingSeries(
    RecurringReadScope scope,
    RecurringSeriesPage page,
  ) async {
    final overlay = await _database.getPendingRecurringMutationOverlay(
      userId: scope.userId,
      householdId: scope.householdId,
    );
    if (overlay.upserts.isEmpty && overlay.deletedIds.isEmpty) return page;

    final byId = <String, RecurringSeriesSummary>{
      for (final item in page.items)
        if (!overlay.deletedIds.contains(item.transaction.id))
          item.transaction.id: item,
    };
    for (final entry in overlay.upserts) {
      final currency = entry.currency?.trim().toUpperCase();
      if (currency == null ||
          !scope.normalizedCurrencies.contains(currency) ||
          overlay.deletedIds.contains(entry.id)) {
        continue;
      }
      final previous = byId[entry.id];
      // A pending local edit does not carry the server's history flag, and
      // an edit never removes history: keep a known one.
      final transaction = _recurringTransactionFromEntry(
        entry,
        hasHistory: previous?.transaction.hasHistory == true ? true : null,
        canDelete: previous?.transaction.canDelete,
      );
      final sameRule = mapEquals(
        previous?.transaction.recurrenceRule?.toJson(),
        transaction.recurrenceRule?.toJson(),
      );
      byId[entry.id] = RecurringSeriesSummary(
        transaction: transaction,
        nextOccurrenceDate: sameRule
            ? previous?.nextOccurrenceDate
            : transaction.getNextOccurrence(DateTime.now()),
        latestActionableOccurrenceDate: sameRule
            ? previous?.latestActionableOccurrenceDate
            : null,
        actionableCount: sameRule ? previous?.actionableCount ?? 0 : 0,
        beforeEdit: previous,
      );
    }
    final items = byId.values.toList(growable: false)
      ..sort((left, right) {
        final leftDate = left.nextOccurrenceDate ?? DateTime(9999);
        final rightDate = right.nextOccurrenceDate ?? DateTime(9999);
        final byDate = leftDate.compareTo(rightDate);
        return byDate != 0
            ? byDate
            : left.transaction.id.compareTo(right.transaction.id);
      });
    return RecurringSeriesPage(
      items: items,
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
      cachedAt: page.cachedAt,
    );
  }

  RecurringTransaction _recurringTransactionFromEntry(
    ExpenseEntry entry, {
    bool? hasHistory,
    bool? canDelete,
  }) {
    final rawRule = entry.recurrenceRuleJson;
    return RecurringTransaction(
      id: entry.id,
      userId: entry.userId,
      date: entry.date,
      category: entry.category ?? 'Uncategorized',
      description: entry.rawText,
      merchant: entry.merchant,
      merchantId: entry.merchantId,
      merchantDomain: entry.merchantDomain,
      merchantLogoUrl: entry.merchantLogoUrl,
      merchantStructuredName: entry.merchantStructuredName,
      amount: entry.amount,
      currency: entry.currency ?? 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      householdId: entry.householdId,
      splitGroupId: entry.splitGroupId,
      accountId: entry.walletId,
      providerRecurring: entry.providerRecurring,
      recurrenceRule: rawRule == null ? null : RecurrenceRule.fromJson(rawRule),
      type: entry.type ?? 'expense',
      attachments: const [],
      createdAt: entry.createdAt,
      updatedAt: entry.updatedAt,
      analyticsClass: entry.analyticsClass,
      analyticsIsFinal: entry.analyticsIsFinal,
      analyticsSpendingMultiplier: entry.analyticsSpendingMultiplier,
      analyticsCountsTowardIncome: entry.analyticsCountsTowardIncome,
      hasHistory: hasHistory,
      canDelete: canDelete,
    );
  }

  Map<String, dynamic> _requireMap(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const RecurringReadException('Invalid recurring read response');
  }

  Map<String, dynamic> _scopeBody(RecurringReadScope scope) => {
    'userId': scope.userId,
    if (scope.householdId != null) 'householdId': scope.householdId,
    'currencies': scope.normalizedCurrencies,
  };

  String _scopeKey(RecurringReadScope scope) => [
    scope.userId,
    scope.householdId ?? 'personal',
    scope.normalizedCurrencies.join(','),
  ].join('|');

  String _suggestionsKey(RecurringSuggestionScope scope) =>
      '${scope.userId}|${scope.householdId ?? 'personal'}';

  String _seriesPageKey(
    RecurringReadScope scope,
    RecurringSeriesCursor? cursor,
    int limit,
  ) =>
      '${_scopeKey(scope)}|${cursor == null ? 'first' : '${formatDateOnlyYmd(cursor.nextOccurrenceDate)}:${cursor.id}'}|$limit';

  String _occurrencePageKey(
    String userId,
    String recurringId,
    DateTime? beforeScheduledDate,
    int limit,
  ) =>
      '$userId|$recurringId|${beforeScheduledDate == null ? 'first' : formatDateOnlyYmd(beforeScheduledDate)}|$limit';
}

/// The user's answer to a suggestion while it is queued.
@immutable
class RecurringSuggestionAnswer {
  const RecurringSuggestionAnswer({
    required this.scope,
    required this.isAccept,
    required this.transactionIds,
  });

  final RecurringSuggestionScope scope;
  final bool isAccept;
  final Set<String> transactionIds;

  /// The answer a queued command carries, or null for any other one.
  static RecurringSuggestionAnswer? of(LocalMutationOutboxData mutation) {
    if (mutation.entityType != 'recurring_occurrence' ||
        mutation.operation != 'invoke_function') {
      return null;
    }
    return switch (jsonDecode(mutation.payloadJson)) {
      {
        'userId': final String userId,
        'householdId': final String? householdId,
        'requestBody': {
          'operation':
              final String operation &&
              ('acceptSuggestion' || 'dismissSuggestion'),
          'transactionIds': final List<dynamic> transactionIds,
        },
      } =>
        RecurringSuggestionAnswer(
          scope: (userId: userId, householdId: householdId),
          isAccept: operation == 'acceptSuggestion',
          transactionIds: Set<String>.from(transactionIds),
        ),
      _ => null,
    };
  }

  Map<String, dynamic> toPayload() => {
    'userId': scope.userId,
    'householdId': scope.householdId,
    'functionName': 'recurring-lifecycle',
    'requestBody': {
      'operation': isAccept ? 'acceptSuggestion' : 'dismissSuggestion',
      if (scope.householdId != null) 'householdId': scope.householdId,
      'transactionIds': transactionIds.toList(),
    },
  };
}
