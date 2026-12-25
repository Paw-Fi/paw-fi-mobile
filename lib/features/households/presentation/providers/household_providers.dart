import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'dart:async';
import 'dart:convert';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/household.dart';
import '../../domain/entities/household_summary.dart';
import '../../domain/entities/expense_split.dart';
import '../../domain/entities/settlement_v2.dart';
import '../../domain/entities/shared_budget.dart';
import '../../domain/utils/settlement_net_calculator.dart';
import '../utils/pending_settlement_payment.dart';
import '../utils/optimistic_split_group_builder.dart';
import '../utils/queued_split.dart';
import '../utils/space_default_split.dart';
import '../../domain/repositories/household_repository.dart';
import '../../data/repositories/household_repository_impl.dart';
import '../../data/services/household_service.dart';
import '../../data/services/shared_budget_identity.dart';
import '../../data/services/device_registration_service.dart';
import '../../../home/presentation/models/expense_entry.dart';

import '../../../home/presentation/state/dashboard_lazy_providers.dart';
import '../../../profile/presentation/providers/avatar_urls_provider.dart';
import 'cached_providers.dart';
import 'household_optimistic_providers.dart';

const _householdEntityCacheTtl = Duration(minutes: 30);
const _householdTransactionCacheTtl = Duration(minutes: 10);
const _householdExpenseBaseFields =
    'id, contact_id, user_id, household_id, date, amount_cents, currency, category, category_icon_key, raw_text, merchant, merchant_id, merchant_structured_name, breakdown, receipt_image_url, created_at, updated_at, split_group_id, parent_recurring_id, type, is_recurring, account_id';
const _householdOccurrenceFields =
    ', scheduled_occurrence_date, recurring_confirmed_at, recurring_confirmation_source';
const _householdMerchantRelation = ', merchants(domain, logo_identifier)';

bool isMissingRecurringOccurrenceColumnError(Object error) {
  if (error is! PostgrestException || error.code != '42703') return false;
  final message =
      '${error.message} ${error.details} ${error.hint}'.toLowerCase();
  return message.contains('scheduled_occurrence_date') ||
      message.contains('recurring_confirmed_at') ||
      message.contains('recurring_confirmation_source');
}

@visibleForTesting
Future<({List<Map<String, dynamic>> rows, bool includesMerchantMetadata})>
    fetchHouseholdExpensesWithCompatibility({
  required Future<List<Map<String, dynamic>>> Function(String selectFields)
      fetchExpenses,
  required bool Function() ownsRead,
}) async {
  var includeOccurrenceFields = true;
  var includeMerchantRelation = true;
  while (ownsRead()) {
    final selectFields = _householdExpenseBaseFields +
        (includeOccurrenceFields ? _householdOccurrenceFields : '') +
        (includeMerchantRelation ? _householdMerchantRelation : '');
    try {
      return (
        rows: await fetchExpenses(selectFields),
        includesMerchantMetadata: includeMerchantRelation,
      );
    } on PostgrestException catch (error) {
      if (includeOccurrenceFields &&
          isMissingRecurringOccurrenceColumnError(error)) {
        includeOccurrenceFields = false;
      } else if (includeMerchantRelation &&
          error.code == 'PGRST200' &&
          error.message.contains(
            "relationship between 'expenses' and 'merchants'",
          )) {
        includeMerchantRelation = false;
      } else {
        rethrow;
      }
    }
  }
  return (rows: const <Map<String, dynamic>>[], includesMerchantMetadata: false);
}

String _userHouseholdsCacheKey(String userId) =>
    'households:user-list:v1:$userId';

String _householdMembersCacheKey(String householdId) =>
    'households:members:v1:$householdId';

String _householdBudgetsCacheKey(String householdId) =>
    'households:budgets:v1:$householdId';

String _householdSplitsCacheKey(HouseholdSplitsParams params, String userId) =>
    'households:splits:v3:${params.householdId}:$userId:${params.dateRange ?? '<all>'}';

String _householdExpensesCacheKey(
        HouseholdExpensesParams params, String userId) =>
    'households:expenses:v2:${params.householdId}:$userId:${params.limit}:${params.startDate?.toIso8601String() ?? '<none>'}:${params.endDate?.toIso8601String() ?? '<none>'}';

String _householdSummaryCacheKey(
        HouseholdSummaryParams params, String userId) =>
    'households:summary:v2:${params.householdId}:$userId:${params.currency}:${params.startDate}:${params.endDate}';

String _householdSettlementPaymentsCacheKey(
        String householdId, String userId) =>
    'households:settlement-payments:v2:$householdId:$userId';

Future<SharedPreferences?> _householdPrefsOrNull() async {
  try {
    return await SharedPreferences.getInstance();
  } catch (_) {
    return null;
  }
}

DateTime? _cachedAtFromPayload(Map<String, dynamic> payload) {
  final raw = payload['cached_at'] as String?;
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

Map<String, dynamic>? _statePayload(Map<String, dynamic> payload) {
  final state = payload['state'];
  if (state is Map) return Map<String, dynamic>.from(state);
  return payload;
}

Future<({DateTime? cachedAt, List<T> items})?> _readHouseholdCachedList<T>(
  String key,
  T Function(Map<String, dynamic>) decode,
) async {
  final prefs = await _householdPrefsOrNull();
  final raw = prefs?.getString(key);
  if (raw == null || raw.isEmpty) return null;

  try {
    final payload = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final state = _statePayload(payload);
    final rawItems = state?['items'];
    if (rawItems is! List) return null;
    final items = rawItems
        .whereType<Map>()
        .map((row) => decode(Map<String, dynamic>.from(row)))
        .toList(growable: false);
    return (cachedAt: _cachedAtFromPayload(payload), items: items);
  } catch (_) {
    return null;
  }
}

Future<T?> _readHouseholdCachedObject<T>(
  String key,
  T Function(Map<String, dynamic>) decode,
) async {
  final prefs = await _householdPrefsOrNull();
  final raw = prefs?.getString(key);
  if (raw == null || raw.isEmpty) return null;

  try {
    final payload = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final state = _statePayload(payload);
    final rawItem = state?['item'];
    if (rawItem is! Map) return null;
    return decode(Map<String, dynamic>.from(rawItem));
  } catch (_) {
    return null;
  }
}

Future<void> _writeHouseholdCachedList<T>(
  String key,
  List<T> items,
  Map<String, dynamic> Function(T) encode, {
  bool Function()? shouldWrite,
}) async {
  final prefs = await _householdPrefsOrNull();
  if (prefs == null || shouldWrite?.call() == false) return;
  await prefs.setString(
    key,
    jsonEncode({
      'cached_at': DateTime.now().toIso8601String(),
      'state': {
        'items': items.map(encode).toList(growable: false),
      },
    }),
  );
}

Future<void> cacheHouseholdSplitsSnapshot({
  required String userId,
  required HouseholdSplitsParams params,
  required List<ExpenseSplitGroup> splits,
}) {
  if (userId.trim().isEmpty) return Future<void>.value();
  return _writeHouseholdCachedList(
    _householdSplitsCacheKey(params, userId),
    splits,
    (split) => split.toJson(),
  );
}

Future<void> clearHouseholdPersistentCacheForHousehold(
    String householdId) async {
  final prefs = await _householdPrefsOrNull();
  if (prefs == null) return;

  final prefixes = [
    'households:members:v1:$householdId',
    'households:budgets:v1:$householdId',
    ...householdTransactionCachePrefixes(householdId),
  ];

  final keys = prefs.getKeys().where(
        (key) => prefixes.any(key.startsWith),
      );
  await Future.wait(keys.map(prefs.remove));
}

/// Clears only data derived from household transactions.
///
/// Expense create/edit/delete cannot alter the household roster or its budget
/// definitions. Keeping those independent caches intact is what lets their
/// dashboard cards continue rendering during transaction reconciliation.
Future<void> clearHouseholdTransactionPersistentCacheForHousehold(
    String householdId) async {
  final prefs = await _householdPrefsOrNull();
  if (prefs == null) return;

  final prefixes = householdTransactionCachePrefixes(householdId);
  final keys = prefs.getKeys().where(
        (key) => prefixes.any(key.startsWith),
      );
  await Future.wait(keys.map(prefs.remove));
}

Future<void> clearHouseholdSettlementPaymentsPersistentCache(
    String householdId) async {
  final prefs = await _householdPrefsOrNull();
  if (prefs == null) return;

  final prefix = 'households:settlement-payments:v1:$householdId:';
  final currentPrefix = 'households:settlement-payments:v2:$householdId:';
  final keys = prefs
      .getKeys()
      .where((key) => key.startsWith(prefix) || key.startsWith(currentPrefix));
  await Future.wait(keys.map(prefs.remove));
}

Future<void> _writeHouseholdCachedObject<T>(
  String key,
  T item,
  Map<String, dynamic> Function(T) encode,
) async {
  final prefs = await _householdPrefsOrNull();
  if (prefs == null) return;
  await prefs.setString(
    key,
    jsonEncode({
      'cached_at': DateTime.now().toIso8601String(),
      'state': {'item': encode(item)},
    }),
  );
}

bool _isFresh(DateTime? cachedAt, Duration ttl) {
  if (cachedAt == null) return false;
  return DateTime.now().difference(cachedAt) <= ttl;
}

SettlementPaymentRecord _settlementPaymentRecordFromJson(
  Map<String, dynamic> json,
) {
  return SettlementPaymentRecord(
    eventId: json['id'] as String?,
    clientMutationId: json['client_mutation_id'] as String?,
    actorUserId: json['actor_user_id'] as String?,
    payerUserId: json['payer_user_id'] as String? ?? '',
    participantUserId: json['participant_user_id'] as String? ?? '',
    amountCents: (json['amount_cents'] as num?)?.toInt() ?? 0,
    currency: json['currency'] as String?,
  );
}

// ============================================================================
// CORE PROVIDERS
// ============================================================================

/// Supabase client provider
final supabaseClientProvider = Provider<SupabaseClient>((ref) {
  return Supabase.instance.client;
});

/// Household service provider
final householdServiceProvider = Provider<HouseholdService>((ref) {
  final supabase = ref.watch(supabaseClientProvider);
  return HouseholdService(supabase);
});

/// Household repository provider
final householdRepositoryProvider = Provider<HouseholdRepository>((ref) {
  final service = ref.watch(householdServiceProvider);
  return HouseholdRepositoryImpl(service);
});

/// Device registration service provider
final deviceRegistrationServiceProvider =
    Provider<DeviceRegistrationService>((ref) {
  final supabase = ref.watch(supabaseClientProvider);
  final messaging = FirebaseMessaging.instance;
  final localNotifications = FlutterLocalNotificationsPlugin();
  return DeviceRegistrationService(
    ref,
    supabase,
    messaging,
    localNotifications,
  );
});

// ============================================================================
// STATE NOTIFIERS
// ============================================================================

final preloadedUserHouseholdsProvider =
    StateProvider.family<List<Household>?, String>((ref, userId) => null);

/// User households state notifier
class UserHouseholdsNotifier
    extends StateNotifier<AsyncValue<List<Household>>> {
  final HouseholdRepository _repository;
  final String _userId;
  final Ref _ref;
  Future<void>? _inFlightLoad;
  int _revision = 0;
  bool _hasCurrentList = false;

  int get revision => _revision;

  UserHouseholdsNotifier(
    this._repository,
    this._userId,
    this._ref, {
    bool deferInitialLoad = false,
    List<Household>? initialHouseholds,
  }) : super(_initialHouseholdsState(_userId, initialHouseholds)) {
    if (!state.hasValue) {
      if (deferInitialLoad) {
        _scheduleDeferredInitialLoad();
      } else {
        load();
      }
    }
  }

  static AsyncValue<List<Household>> _initialHouseholdsState(
    String userId,
    List<Household>? initialHouseholds,
  ) {
    if (userId.isEmpty) {
      return const AsyncValue.data(<Household>[]);
    }

    if (initialHouseholds != null) {
      return AsyncValue.data(_withoutOptimisticHouseholds(initialHouseholds));
    }

    return const AsyncValue.loading();
  }

  static List<Household> _withoutOptimisticHouseholds(
    Iterable<Household> households,
  ) =>
      households
          .where((household) => !isOptimisticHouseholdId(household.id))
          .toList(growable: false);

  Future<void> _scheduleDeferredInitialLoad() async {
    final cached = await _readHouseholdCachedList<Household>(
      _userHouseholdsCacheKey(_userId),
      Household.fromJson,
    );
    if (mounted && cached != null && !state.hasValue) {
      state = AsyncValue.data(_withoutOptimisticHouseholds(cached.items));
    }

    await Future.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    // The start of the app brings the server's list along.
    await runningStartOf(_ref, _userId);
    if (!mounted || _inFlightLoad != null || _hasCurrentList) {
      return;
    }
    await load();
  }

  Future<void> load() async {
    if (!mounted) return;
    if (_inFlightLoad != null) {
      return _inFlightLoad!;
    }

    final completer = Completer<void>();
    _inFlightLoad = completer.future;
    final requestRevision = _revision;

    try {
      final preview = _ref.read(previewModeProvider);
      if (preview.isActive) {
        state = AsyncValue.data(PreviewMockData.households);
        return;
      }
      final cacheKey = _userHouseholdsCacheKey(_userId);
      final cached = await _readHouseholdCachedList<Household>(
        cacheKey,
        Household.fromJson,
      );
      if (!mounted) return;
      if (cached != null && !state.hasValue) {
        state = AsyncValue.data(_withoutOptimisticHouseholds(cached.items));
      } else if (!state.hasValue) {
        state = const AsyncValue.loading();
      }

      if (_ref.read(networkReachabilityProvider).valueOrNull == false) {
        if (!mounted) return;
        if (!state.hasValue) {
          state = AsyncValue.data(cached?.items ?? const <Household>[]);
        }

        return;
      }

      final result =
          await AsyncValue.guard(() async => _withoutOptimisticHouseholds(
                await _repository.getUserHouseholds(_userId),
              ));
      if (!mounted || requestRevision != _revision) return;
      if (result.hasValue) {
        _publishCatalog(result.requireValue);
      } else if (!state.hasValue) {
        state = result;
      }
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
      _inFlightLoad = null;
    }
  }

  /// [isCurrent]: the server sent [households] just now.
  bool hydrate(List<Household> households,
      {int? expectedRevision, bool isCurrent = true}) {
    if (!mounted ||
        (expectedRevision != null && expectedRevision != _revision)) {
      return false;
    }
    _hasCurrentList = isCurrent;
    _publishCatalog(_withoutOptimisticHouseholds(households));
    return true;
  }

  void _publishCatalog(List<Household> households) {
    final revision = ++_revision;
    state = AsyncValue.data(households);
    // The bootstrap list seeds new instances; it must not recreate this one.
    _ref.read(preloadedUserHouseholdsProvider(_userId).notifier).state =
        households;
    if (_userId.isNotEmpty) {
      unawaited(_persistCatalog(households, revision));
    }
  }

  Future<void> _persistCatalog(List<Household> households, int revision) async {
    final prefs = await _householdPrefsOrNull();
    if (prefs == null || !mounted || revision != _revision) return;
    await prefs.setString(
        _userHouseholdsCacheKey(_userId),
        jsonEncode({
          'cached_at': DateTime.now().toIso8601String(),
          'state': {
            'items': households.map((household) => household.toJson()).toList()
          },
        }));
  }

  void addOrReplaceHousehold(Household household) {
    if (!mounted) return;
    if (isOptimisticHouseholdId(household.id)) return;
    final current = state.valueOrNull ?? const <Household>[];
    final updated = current
        .map((existing) => existing.id == household.id ? household : existing)
        .toList(growable: true);

    if (!current.any((existing) => existing.id == household.id)) {
      updated.add(household);
    }

    _publishCatalog(updated);
  }

  void removeHousehold(String householdId) {
    if (!mounted) return;
    final current = state.valueOrNull ?? const <Household>[];
    _publishCatalog(
      current
          .where((household) => household.id != householdId)
          .toList(growable: false),
    );
  }

  Future<void> createHousehold({
    required String name,
    required String currency,
    String? coverImageUrl,
    String? themeColor,
  }) async {
    try {
      final created = await _repository.createHousehold(
        name: name,
        currency: currency,
        coverImageUrl: coverImageUrl,
        themeColor: themeColor,
      );
      addOrReplaceHousehold(created);
      unawaited(load());
    } catch (_) {
      rethrow;
    }
  }
}

/// User households provider
final userHouseholdsProvider = StateNotifierProvider.family<
    UserHouseholdsNotifier, AsyncValue<List<Household>>, String>(
  (ref, userId) {
    final repository = ref.watch(householdRepositoryProvider);
    final seededHouseholds = ref.read(preloadedUserHouseholdsProvider(userId));
    final deferInitialLoad = seededHouseholds == null;
    final notifier = UserHouseholdsNotifier(
      repository,
      userId,
      ref,
      deferInitialLoad: deferInitialLoad,
      initialHouseholds: seededHouseholds,
    );

    return notifier;
  },
);

// ============================================================================
// HOUSEHOLD MEMBERS
// ============================================================================

/// Household members state notifier
class HouseholdMembersNotifier
    extends StateNotifier<AsyncValue<List<HouseholdMember>>> {
  final HouseholdRepository _repository;
  final String _householdId;
  final Ref? _ref;

  HouseholdMembersNotifier(this._repository, this._householdId, [this._ref])
      : super(const AsyncValue.loading()) {
    load();
  }

  Future<void> load() async {
    if (!mounted) return;
    if (!isBackendHouseholdId(_householdId)) {
      state = const AsyncValue.data(<HouseholdMember>[]);
      return;
    }
    final cacheKey = _householdMembersCacheKey(_householdId);
    final cached = await _readHouseholdCachedList<HouseholdMember>(
      cacheKey,
      HouseholdMember.fromJson,
    );
    if (!mounted) return;
    if (cached != null && !state.hasValue) {
      state = AsyncValue.data(cached.items);
    } else if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    if (_ref?.read(networkReachabilityProvider).valueOrNull == false) {
      if (!mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.data(cached?.items ?? const <HouseholdMember>[]);
      }
      return;
    }
    final result = await AsyncValue.guard(() async {
      final members = await _repository.getHouseholdMembers(_householdId);
      unawaited(_writeHouseholdCachedList(
        cacheKey,
        members,
        (member) => member.toJson(),
      ));
      return members;
    });
    if (!mounted) return;
    if (result.hasValue || !state.hasValue) {
      state = result;
    }
    _rememberAvatars(result.valueOrNull ?? const []);
  }

  /// The pictures come along with the members, so nobody asks for them again.
  /// The own one follows the own profile, which knows a new one first.
  void _rememberAvatars(List<HouseholdMember> members) {
    final ref = _ref;
    if (ref == null || members.isEmpty) return;
    final ownId = ref.read(currentUserIdProvider);
    if (ownId == null) return;
    ref.read(avatarUrlsProvider.notifier).remember({
      for (final member in members)
        if (member.userId != ownId) member.userId: member.avatarUrl,
    });
  }

  Future<void> removeMember(String memberId) async {
    await _repository.removeMember(memberId);
    if (!mounted) return;
    // The server turned the Space's reusable invite links off with the removal.
    final invites = householdInvitesProvider(_householdId);
    if (_ref?.exists(invites) ?? false) {
      unawaited(_ref!.read(invites.notifier).load());
    }
    await load();
  }

  Future<void> updateRole(String memberId, HouseholdRole role) async {
    try {
      await _repository.updateMemberRole(memberId, role);
    } catch (error) {
      // The server refused (no row changed, or 42501): show the roles it holds
      // now. A request that never reached it changed nothing worth reloading.
      final refused = error is HouseholdMemberRoleNotChangedException ||
          (error is PostgrestException && error.code == '42501');
      if (refused && mounted) await load();
      rethrow;
    }
    if (!mounted) return;
    await load();
  }
}

/// Household members provider
final householdMembersProvider = StateNotifierProvider.family<
    HouseholdMembersNotifier, AsyncValue<List<HouseholdMember>>, String>(
  (ref, householdId) {
    final repository = ref.watch(householdRepositoryProvider);
    return HouseholdMembersNotifier(repository, householdId, ref);
  },
);

// ============================================================================
// HOUSEHOLD BUDGETS
// ============================================================================

/// Household budgets state notifier
class HouseholdBudgetsNotifier
    extends StateNotifier<AsyncValue<List<SharedBudget>>> {
  final HouseholdRepository _repository;
  final String _householdId;
  final Ref? _ref;

  HouseholdBudgetsNotifier(this._repository, this._householdId, [this._ref])
      : super(const AsyncValue.loading()) {
    load();
  }

  Future<void> load() async {
    if (!mounted) return;
    final cacheKey = _householdBudgetsCacheKey(_householdId);
    final cached = await _readHouseholdCachedList<SharedBudget>(
      cacheKey,
      SharedBudget.fromJson,
    );
    if (!mounted) return;
    if (cached != null && !state.hasValue) {
      state = AsyncValue.data(cached.items);
    } else if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    if (_ref?.read(networkReachabilityProvider).valueOrNull == false) {
      if (!mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.data(cached?.items ?? const <SharedBudget>[]);
      }
      return;
    }
    final result = await AsyncValue.guard(() async {
      final budgets = await _repository.getHouseholdBudgets(_householdId);
      unawaited(_writeHouseholdCachedList(
        cacheKey,
        budgets,
        (budget) => budget.toJson(),
      ));
      return budgets;
    });
    if (!mounted) return;
    if (result.hasValue || !state.hasValue) {
      state = result;
    }
  }

  Future<void> createBudget({
    required String name,
    required String period,
    required String currency,
    required int amountCents,
    double? warnThreshold,
    double? alertThreshold,
    String? budgetType,
    bool? countSplitPortionOnly,
  }) async {
    final now = DateTime.now();
    final optimisticId =
        'optimistic-shared-budget-${now.microsecondsSinceEpoch}';
    final optimistic = SharedBudget(
      id: optimisticId,
      householdId: _householdId,
      name: name,
      period: BudgetPeriod.fromJson(period),
      currency: currency,
      amountCents: amountCents,
      warnThreshold: warnThreshold ?? 0.8,
      alertThreshold: alertThreshold ?? 1.0,
      isActive: true,
      budgetType: BudgetType.fromJson(budgetType ?? 'household'),
      countSplitPortionOnly: countSplitPortionOnly ?? false,
      createdAt: now,
      updatedAt: now,
    );
    final previous = state;
    state = AsyncValue.data([
      optimistic,
      ...(state.valueOrNull ?? const <SharedBudget>[]),
    ]);
    unawaited(_writeHouseholdCachedList(
      _householdBudgetsCacheKey(_householdId),
      state.valueOrNull ?? const <SharedBudget>[],
      (budget) => budget.toJson(),
    ));

    final actorUserId = _ref?.read(authProvider).uid ?? '';
    final mutationId = actorUserId.isEmpty
        ? null
        : sharedBudgetMutationId(
            householdId: _householdId,
            userId: actorUserId,
            budgetType: budgetType,
            currency: currency,
            period: period,
          );
    String? queuedPayloadJson;
    try {
      final ref = _ref;
      if (ref != null && mutationId != null) {
        final database = await ref.read(localDatabaseProvider.future);
        final payload = {
          'userId': actorUserId,
          'householdId': _householdId,
          'name': name,
          'period': period,
          'currency': currency,
          'amountCents': amountCents,
          'warnThreshold': warnThreshold,
          'alertThreshold': alertThreshold,
          'budgetType': budgetType,
          'countSplitPortionOnly': countSplitPortionOnly,
        };
        await database.enqueueMutation(
          clientMutationId: mutationId,
          entityType: 'shared_budget',
          entityId: optimisticId,
          operation: 'save_shared_budget',
          payload: payload,
        );
        queuedPayloadJson = jsonEncode(payload);
      }
    } catch (_) {}

    try {
      await _repository.createBudget(
        householdId: _householdId,
        name: name,
        period: period,
        currency: currency,
        amountCents: amountCents,
        warnThreshold: warnThreshold,
        alertThreshold: alertThreshold,
        budgetType: budgetType,
        countSplitPortionOnly: countSplitPortionOnly,
      );
      final ref = _ref;
      if (ref != null && mutationId != null && queuedPayloadJson != null) {
        final database = await ref.read(localDatabaseProvider.future);
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: mutationId,
          expectedPayloadJson: queuedPayloadJson,
        );
      }
      if (!mounted) return;
      await load();
    } catch (error) {
      if (_shouldKeepQueuedLocalMutation(error)) {
        return;
      }
      if (!mounted) return;
      state = previous;
      rethrow;
    }
  }
}

/// Household budgets provider
final householdBudgetsProvider = StateNotifierProvider.family<
    HouseholdBudgetsNotifier, AsyncValue<List<SharedBudget>>, String>(
  (ref, householdId) {
    final repository = ref.watch(householdRepositoryProvider);
    return HouseholdBudgetsNotifier(repository, householdId, ref);
  },
);

// ============================================================================
// HOUSEHOLD INVITES
// ============================================================================

/// Household invites state notifier
class HouseholdInvitesNotifier
    extends StateNotifier<AsyncValue<List<HouseholdInvite>>> {
  final HouseholdRepository _repository;
  final String _householdId;

  HouseholdInvitesNotifier(this._repository, this._householdId)
      : super(const AsyncValue.loading()) {
    load();
  }

  Future<void> load() async {
    if (!mounted) return;
    final previous = state;
    state = previous.hasValue
        ? const AsyncLoading<List<HouseholdInvite>>().copyWithPrevious(previous)
        : const AsyncValue.loading();
    final result = await AsyncValue.guard(
        () => _repository.getHouseholdInvites(_householdId));
    if (!mounted) return;
    state = result.hasError && previous.hasValue ? previous : result;
  }

  Future<String> createInvite({
    String? invitedEmail,
    String? personalMessage,
    String? inviterName,
    String? householdName,
    int expiresInDays = 7,
    bool isReusable = false,
    HouseholdRole invitedRole = HouseholdRole.admin,
  }) async {
    final token = await _repository.createInvite(
      householdId: _householdId,
      invitedEmail: invitedEmail,
      personalMessage: personalMessage,
      inviterName: inviterName,
      householdName: householdName,
      expiresInDays: expiresInDays,
      isReusable: isReusable,
      invitedRole: invitedRole,
    );
    if (!mounted) return token;
    await load();
    return token;
  }

  Future<void> revokeInvite({String? inviteId, String? token}) async {
    await _repository.revokeInvite(inviteId: inviteId, token: token);
    if (!mounted) return;
    await load();
  }
}

/// Household invites provider
final householdInvitesProvider = StateNotifierProvider.family<
    HouseholdInvitesNotifier, AsyncValue<List<HouseholdInvite>>, String>(
  (ref, householdId) {
    ref.watch(currentUserIdProvider);
    final repository = ref.watch(householdRepositoryProvider);
    return HouseholdInvitesNotifier(repository, householdId);
  },
);

// ============================================================================
// SHARING PREFERENCES
// ============================================================================

/// Parameter class for sharing preferences provider
class SharingPrefsParams {
  final String userId;
  final String householdId;

  const SharingPrefsParams({
    required this.userId,
    required this.householdId,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SharingPrefsParams &&
          runtimeType == other.runtimeType &&
          userId == other.userId &&
          householdId == other.householdId;

  @override
  int get hashCode => userId.hashCode ^ householdId.hashCode;
}

/// Sharing preferences state notifier
class SharingPrefsNotifier
    extends StateNotifier<AsyncValue<SharingPreferences?>> {
  final HouseholdRepository _repository;
  final String _userId;
  final String _householdId;

  SharingPrefsNotifier(this._repository, this._userId, this._householdId)
      : super(const AsyncValue.loading()) {
    load();
  }

  Future<void> load() async {
    if (!mounted) return;
    final previous = state;
    state = previous.hasValue
        ? const AsyncLoading<SharingPreferences?>().copyWithPrevious(previous)
        : const AsyncValue.loading();
    final result =
        await AsyncValue.guard(() => _repository.getSharingPreferences(
              userId: _userId,
              householdId: _householdId,
            ));
    if (!mounted) return;
    state = result.hasError && previous.hasValue ? previous : result;
  }

  Future<void> updatePreferences({
    ShareScope? defaultTransactionShareScope,
    ShareScope? defaultAccountShareScope,
    Map<String, String>? perCategoryOverrides,
    bool? enableNudges,
    String? nudgeQuietHoursStart,
    String? nudgeQuietHoursEnd,
  }) async {
    await _repository.updateSharingPreferences(
      userId: _userId,
      householdId: _householdId,
      defaultTransactionShareScope: defaultTransactionShareScope,
      defaultAccountShareScope: defaultAccountShareScope,
      perCategoryOverrides: perCategoryOverrides,
      enableNudges: enableNudges,
      nudgeQuietHoursStart: nudgeQuietHoursStart,
      nudgeQuietHoursEnd: nudgeQuietHoursEnd,
    );
    if (!mounted) return;
    await load();
  }
}

/// Sharing preferences provider
final sharingPrefsProvider = StateNotifierProvider.family<SharingPrefsNotifier,
    AsyncValue<SharingPreferences?>, SharingPrefsParams>(
  (ref, params) {
    final repository = ref.watch(householdRepositoryProvider);
    return SharingPrefsNotifier(repository, params.userId, params.householdId);
  },
);

// ============================================================================
// HOUSEHOLD SUMMARY
// ============================================================================

/// Parameter class for household summary provider
class HouseholdSummaryParams {
  final String householdId;
  final String currency;
  final String startDate;
  final String endDate;

  const HouseholdSummaryParams({
    required this.householdId,
    required this.currency,
    required this.startDate,
    required this.endDate,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HouseholdSummaryParams &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          currency == other.currency &&
          startDate == other.startDate &&
          endDate == other.endDate;

  @override
  int get hashCode =>
      householdId.hashCode ^
      currency.hashCode ^
      startDate.hashCode ^
      endDate.hashCode;
}

/// Household summary provider with currency and date range support
final householdSummaryProvider =
    FutureProvider.family<HouseholdSummary?, HouseholdSummaryParams>(
  (ref, params) async {
    if (!isBackendHouseholdId(params.householdId)) {
      return null;
    }
    // The summary includes the actor's own private rows: never share a
    // device cache entry between accounts.
    final userId = ref.watch(authProvider.select((user) => user.uid));
    if (userId.isEmpty) return null;

    ref.watch(dashboardRefreshSignalProvider);
    final repository = ref.watch(householdRepositoryProvider);
    final cacheKey = _householdSummaryCacheKey(params, userId);
    final cached = await _readHouseholdCachedObject(
      cacheKey,
      HouseholdSummary.fromJson,
    );
    if (ref.watch(networkReachabilityProvider).valueOrNull == false) {
      if (cached != null) {
        return cached;
      }

      return null;
    }

    // Use a tighter timeout so dashboard widgets fail fast instead of
    // appearing to load forever when the backend is slow/unresponsive.
    const timeout = Duration(seconds: 10);
    const maxAttempts = 1;
    Exception? lastError;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (attempt > 1) {
        // Simple backoff between retries
        await Future.delayed(Duration(milliseconds: 250 * attempt));
      }

      try {
        final summary = await repository
            .getHouseholdSummary(
              householdId: params.householdId,
              currency: params.currency,
              startDate: params.startDate,
              endDate: params.endDate,
            )
            .timeout(timeout);
        unawaited(_writeHouseholdCachedObject(
          cacheKey,
          summary,
          (value) => value.toJson(),
        ));

        return summary;
      } on TimeoutException catch (e) {
        lastError = e;

        FirebaseCrashlytics.instance.log(
            '⚠️ householdSummaryProvider timeout (attempt $attempt/$maxAttempts) for ${params.householdId} ${params.currency}');
      } on FunctionException catch (e) {
        lastError = e;

        FirebaseCrashlytics.instance.log(
            '⚠️ householdSummaryProvider function error ${e.status} (attempt $attempt/$maxAttempts) for ${params.householdId} ${params.currency}');
        // For auth/permission issues, do not keep retrying
        if (e.status == 401 || e.status == 403) break;
      } catch (e) {
        lastError = e is Exception ? e : Exception(e.toString());

        FirebaseCrashlytics.instance.log(
            '⚠️ householdSummaryProvider error (attempt $attempt/$maxAttempts) for ${params.householdId} ${params.currency}: $e');
      }
    }

    if (cached != null) {
      return cached;
    }

    throw lastError ?? Exception('Unknown household summary error');
  },
);

// ============================================================================
// HOUSEHOLD SPLITS
// ============================================================================

/// Parameter class for household splits provider
class HouseholdSplitsParams {
  final String householdId;
  final String? dateRange;

  const HouseholdSplitsParams({
    required this.householdId,
    this.dateRange,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HouseholdSplitsParams &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          dateRange == other.dateRange;

  @override
  int get hashCode => householdId.hashCode ^ (dateRange?.hashCode ?? 0);
}

class HouseholdHomeSplitGroupsParams {
  HouseholdHomeSplitGroupsParams({
    required this.userId,
    required this.householdId,
    required Iterable<String> splitGroupIds,
  }) : splitGroupIds = _normalizeIds(splitGroupIds);

  final String userId;
  final String householdId;
  final List<String> splitGroupIds;

  static List<String> _normalizeIds(Iterable<String> values) {
    final normalized = values
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false)
      ..sort();
    return List<String>.unmodifiable(normalized);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! HouseholdHomeSplitGroupsParams ||
        userId != other.userId ||
        householdId != other.householdId ||
        splitGroupIds.length != other.splitGroupIds.length) {
      return false;
    }
    for (var index = 0; index < splitGroupIds.length; index++) {
      if (splitGroupIds[index] != other.splitGroupIds[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        userId,
        householdId,
        Object.hashAll(splitGroupIds),
      );
}

const _householdHomeSplitCacheNamespace = 'household_home_split_snapshot';
const _householdHomeSplitCacheSchemaVersion = 1;
const _householdHomeSplitCacheMaxAge = Duration(days: 2);
const _householdHomeSplitCacheFreshness = Duration(minutes: 5);
const _householdHomeSplitCacheMaxEntries = 128;

String _householdHomeSplitCacheKey(HouseholdHomeSplitGroupsParams params) {
  var idsHash = 0x811c9dc5;
  for (final codeUnit in params.splitGroupIds.join('|').codeUnits) {
    idsHash ^= codeUnit;
    idsHash = (idsHash * 0x01000193) & 0xffffffff;
  }
  return 'u=${Uri.encodeComponent(params.userId)}:'
      'v$_householdHomeSplitCacheSchemaVersion:'
      'h=${Uri.encodeComponent(params.householdId)}:'
      'ids=${idsHash.toRadixString(16)}:${params.splitGroupIds.length}';
}

({
  List<ExpenseSplitGroup> items,
  DateTime cachedAt,
  String generation,
})? _decodeHouseholdHomeSplitCache(
  LocalJsonCacheEntry entry,
  HouseholdHomeSplitGroupsParams params,
) {
  if (DateTime.now().difference(entry.cachedAt) >
      _householdHomeSplitCacheMaxAge) {
    return null;
  }
  final payload = entry.payload;
  if (payload['schema_version'] != _householdHomeSplitCacheSchemaVersion ||
      payload['complete'] != true ||
      payload['user_id'] != params.userId ||
      payload['household_id'] != params.householdId) {
    return null;
  }
  final cachedIds = ((payload['split_group_ids'] as List?) ?? const <dynamic>[])
      .map((value) => value.toString())
      .toList(growable: false);
  if (cachedIds.length != params.splitGroupIds.length) return null;
  for (var index = 0; index < cachedIds.length; index++) {
    if (cachedIds[index] != params.splitGroupIds[index]) return null;
  }
  final rawItems = payload['items'];
  if (rawItems is! List) return null;
  if (rawItems.any((item) => item is! Map)) return null;
  try {
    return (
      items: rawItems
          .cast<Map>()
          .map((row) =>
              ExpenseSplitGroup.fromJson(Map<String, dynamic>.from(row)))
          .toList(growable: false),
      cachedAt: entry.cachedAt,
      generation: payload['generation']?.toString() ?? '',
    );
  } catch (_) {
    return null;
  }
}

final householdHomeSplitGroupsProvider = FutureProvider.autoDispose
    .family<List<ExpenseSplitGroup>, HouseholdHomeSplitGroupsParams>(
  (ref, params) async {
    if (!isBackendHouseholdId(params.householdId)) {
      return const <ExpenseSplitGroup>[];
    }
    final dashboardGeneration = ref.watch(dashboardRefreshSignalProvider);
    final transactionGeneration =
        ref.watch(transactionsFeedRefreshSignalProvider);
    final generation = '$dashboardGeneration:$transactionGeneration';
    var disposed = false;
    ref.onDispose(() => disposed = true);

    if (params.userId.isEmpty ||
        params.householdId.isEmpty ||
        params.splitGroupIds.isEmpty) {
      return const <ExpenseSplitGroup>[];
    }

    final cacheKey = _householdHomeSplitCacheKey(params);
    MonekoDatabase? database;
    LocalJsonCacheEntry? cacheEntry;
    try {
      final resolvedDatabase = await ref.watch(localDatabaseProvider.future);
      database = resolvedDatabase;
      cacheEntry = await resolvedDatabase.getJsonCache(
        namespace: _householdHomeSplitCacheNamespace,
        cacheKey: cacheKey,
      );
    } catch (_) {
      database = null;
      cacheEntry = null;
    }
    if (disposed || ref.read(authProvider).uid != params.userId) {
      return const <ExpenseSplitGroup>[];
    }
    final cached = cacheEntry == null
        ? null
        : _decodeHouseholdHomeSplitCache(cacheEntry, params);

    Future<List<ExpenseSplitGroup>> fetchAndPersist() async {
      final service = ref.read(householdServiceProvider);
      final rows = await service.getHouseholdSplitsByIds(
        householdId: params.householdId,
        splitGroupIds: params.splitGroupIds,
      );
      final items =
          rows.map(ExpenseSplitGroup.fromJson).toList(growable: false);
      if (disposed || ref.read(authProvider).uid != params.userId) {
        return const <ExpenseSplitGroup>[];
      }
      final localDatabase = database;
      if (localDatabase != null) {
        try {
          await localDatabase.upsertJsonCache(
            namespace: _householdHomeSplitCacheNamespace,
            cacheKey: cacheKey,
            payload: <String, dynamic>{
              'schema_version': _householdHomeSplitCacheSchemaVersion,
              'complete': true,
              'user_id': params.userId,
              'household_id': params.householdId,
              'split_group_ids': params.splitGroupIds,
              'generation': generation,
              'items':
                  items.map((item) => item.toJson()).toList(growable: false),
            },
          );
          await localDatabase.pruneJsonCacheNamespace(
            namespace: _householdHomeSplitCacheNamespace,
            maxEntries: _householdHomeSplitCacheMaxEntries,
            olderThan: DateTime.now().toUtc().subtract(
                  _householdHomeSplitCacheMaxAge,
                ),
          );
        } catch (_) {
          // A cache write/prune failure must not turn a valid remote result
          // into a dashboard error.
        }
      }
      return items;
    }

    if (cached != null) {
      final shouldRefresh = cached.generation != generation ||
          DateTime.now().difference(cached.cachedAt) >
              _householdHomeSplitCacheFreshness;
      if (shouldRefresh) {
        unawaited(() async {
          try {
            await fetchAndPersist();
            if (!disposed && ref.read(authProvider).uid == params.userId) {
              ref.invalidateSelf();
            }
          } catch (_) {
            // A complete cached split snapshot remains valid on refresh failure.
          }
        }());
      }
      return cached.items;
    }

    return fetchAndPersist();
  },
);

/// The local split copies none of whose changes still waits: nothing of their
/// expense is queued, being sent, failed or held for review, and no save is
/// about to queue one. Without the outbox nothing says so, and all keep
/// winning.
Future<List<ExpenseSplitGroup>> _sentLocalSplits(
  Ref ref,
  List<ExpenseSplitGroup> local,
) async {
  if (local.isEmpty) return const <ExpenseSplitGroup>[];
  final database = ref.read(localDatabaseProvider).valueOrNull;
  if (database == null) return const <ExpenseSplitGroup>[];
  try {
    final waiting = await database.entityIdsWithWaitingMutations(
      local.map((group) => group.expenseId),
    );
    final notifier = ref.read(householdOptimisticSplitsProvider.notifier);
    return [
      for (final group in local)
        if (!waiting.contains(group.expenseId) &&
            !notifier.isHeld(group.expenseId))
          group,
    ];
  } catch (_) {
    return const <ExpenseSplitGroup>[];
  }
}

/// Household splits provider
final householdSplitsProvider =
    StreamProvider.family<List<ExpenseSplitGroup>, HouseholdSplitsParams>(
  (ref, params) async* {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    var disposed = false;
    ref.onDispose(() => disposed = true);
    bool ownsRead() => !disposed && ref.read(authProvider).uid == userId;
    final remoteGeneration = ref.watch(
      householdRemoteMutationRefreshSignalProvider(params.householdId),
    );
    final feedGeneration = ref.watch(transactionsFeedRefreshSignalProvider);
    if (userId.isEmpty || !isBackendHouseholdId(params.householdId)) {
      yield const <ExpenseSplitGroup>[];
      return;
    }
    final repository = ref.watch(householdRepositoryProvider);
    final isOffline =
        ref.watch(networkReachabilityProvider).valueOrNull == false;
    final optimistic = ref.watch(
      householdOptimisticSplitsProvider
          .select((state) => state[params.householdId] ?? const []),
    );
    final deletedIds = await ref.watch(
      householdDeletedExpenseIdsProvider(params.householdId).future,
    );
    if (!ownsRead()) return;
    final cacheKey = _householdSplitsCacheKey(params, userId);
    final cached = await _readHouseholdCachedList<ExpenseSplitGroup>(
      cacheKey,
      ExpenseSplitGroup.fromJson,
    );
    if (!ownsRead()) return;
    List<ExpenseSplitGroup> project(
      List<ExpenseSplitGroup> splits, [
      List<ExpenseSplitGroup>? local,
    ]) =>
        mergeHouseholdSplits(splits, local ?? optimistic)
            .where((split) => !deletedIds.contains(split.expenseId))
            .toList(growable: false);
    if (cached != null) {
      yield project(cached.items);
      if (isOffline ||
          (optimistic.isEmpty &&
              remoteGeneration == 0 &&
              feedGeneration == 0 &&
              _isFresh(cached.cachedAt, _householdEntityCacheTtl))) {
        return;
      }
    } else if (isOffline) {
      yield project(const <ExpenseSplitGroup>[]);
      return;
    }

    if (!ownsRead()) return;
    // A local copy wins while its change waits to be sent. The copies whose
    // change the server already has before this read starts are given up for
    // what it returns: a later change by another member is not hidden.
    final sentLocalSplits = await _sentLocalSplits(ref, optimistic);
    if (!ownsRead()) return;
    late final List<ExpenseSplitGroup> splits;
    try {
      splits = await repository.getHouseholdSplits(
        householdId: params.householdId,
      );
    } catch (_) {
      if (cached != null || !ownsRead()) return;
      rethrow;
    }
    if (!ownsRead()) return;
    final cacheWrite = _writeHouseholdCachedList(
      cacheKey,
      splits,
      (split) => split.toJson(),
      shouldWrite: ownsRead,
    );

    var local = optimistic;
    if (sentLocalSplits.isEmpty) {
      unawaited(cacheWrite);
    } else {
      // Giving up a copy runs this provider again: by then the cache has to
      // hold this list, not the one from before the change.
      try {
        await cacheWrite;
      } catch (_) {}
      if (!ownsRead()) return;
      // Read before a copy is given up: that change of what this provider
      // watches ends the use of `ref` for this run.
      final dashboardRefresh =
          ref.read(dashboardRefreshSignalProvider.notifier);
      final dropped = ref
          .read(householdOptimisticSplitsProvider.notifier)
          .dropSent(params.householdId, sentLocalSplits, splits);
      if (dropped.isNotEmpty) {
        local = [
          for (final group in optimistic)
            if (!dropped.contains(group)) group,
        ];
        // Home keeps its own list of split groups: it has to be read again.
        dashboardRefresh.state++;
      }
    }

    // Publish the refresh, not just its disk write. Mounted settlement totals
    // can otherwise keep using the first (cached) emission indefinitely.
    yield project(splits, local);
  },
);

/// The split of one entry of a Space as its changes that still wait to be sent
/// leave it: a result without a split when it stays unsplit, null when none of
/// them concerns the split and the stored one counts.
final waitingExpenseSplitProvider = FutureProvider.autoDispose.family<
    ({ExpenseSplitGroup? split})?, ({String householdId, String expenseId})>(
  (ref, entry) async {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    // Bumped when one of them was sent.
    ref.watch(transactionsFeedRefreshSignalProvider);
    final database = ref.watch(localDatabaseProvider).valueOrNull;
    if (database == null) return null;
    final queued = QueuedSplit.read(
      await database.getWaitingTransactionRequests(
        userId: userId,
        entityId: entry.expenseId,
      ),
    );
    if (queued == null) return null;
    final row = await database.getTransactionByIdOrClientRecordId(
      entry.expenseId,
    );
    if (row == null || row.householdId != entry.householdId) return null;
    // The server gives a reminder none.
    if (row.recurrenceRuleJson?['is_reminder'] == true) return (split: null);

    // Only looked up when it counts: offline it may be unknown.
    final stored = queued.isNew ||
            queued.chosen != null && queued.payerUserId != null
        ? null
        : await _readStoredSplit(
            ref,
            householdId: entry.householdId,
            expenseId: entry.expenseId,
            isStored: [row.splitGroupId, queued.storedGroupId]
                .any(isCanonicalHouseholdSplitGroupId),
          );
    final isFirstSplit = stored == null && queued.chosen == null;
    if (isFirstSplit && queued.firstChosen == null && !queued.getsDefault) {
      return (split: null);
    }

    Household? space;
    var members = const <HouseholdMember>[];
    if (queued.isNew || isFirstSplit) {
      try {
        (space, members) = await ref.watch(
          currentHouseholdProvider(entry.householdId).future,
        );
      } catch (_) {
        // Offline, as last read.
        final spaces = ref.read(userHouseholdsProvider(userId)).valueOrNull;
        space = spaces
            ?.where((candidate) => candidate.id == entry.householdId)
            .firstOrNull;
        final lastRead = householdMembersProvider(entry.householdId);
        await ref.read(lastRead.notifier).load();
        members = ref.read(lastRead).valueOrNull ?? const [];
      }
    }
    if (isFirstSplit &&
        queued.firstChosen == null &&
        space?.autoSplitEnabled == false) {
      return (split: null);
    }
    var payerUserId = queued.payerUserId ?? stored?.payerUserId;
    if (payerUserId == null &&
        isFirstSplit &&
        !queued.isNew &&
        members.isNotEmpty) {
      payerUserId = resolveMovedEntryPayer(
        previousPayerUserId: null,
        creatorUserId: row.userId,
        editorUserId: userId,
        memberIds: members.map((member) => member.userId),
      );
    }
    final split = payerUserId == null
        ? null
        : queued.groupFor(
            row,
            payerUserId: payerUserId,
            stored: stored,
            space: space,
            members: members,
          );
    if (split == null) throw StateError('The waiting split cannot be read');
    return (split: split);
  },
);

/// The split of one entry of a Space, null when it has none: as this device's
/// waiting changes leave it, else the stored one.
final storedExpenseSplitProvider = FutureProvider.autoDispose.family<
    ExpenseSplitGroup?,
    ({String householdId, String expenseId, String? splitGroupId})>(
  (ref, entry) async {
    final waiting = await ref.watch(
      waitingExpenseSplitProvider(
        (householdId: entry.householdId, expenseId: entry.expenseId),
      ).future,
    );
    if (waiting != null) return waiting.split;
    return _readStoredSplit(
      ref,
      householdId: entry.householdId,
      expenseId: entry.expenseId,
      isStored: entry.splitGroupId != null,
    );
  },
);

/// The split stored for one entry of a Space, null when it has none. One this
/// device does not have yet although there is one ([isStored]) is asked from
/// the server.
Future<ExpenseSplitGroup?> _readStoredSplit(
  Ref ref, {
  required String householdId,
  required String expenseId,
  required bool isStored,
}) async {
  final repository = ref.watch(householdRepositoryProvider);
  ExpenseSplitGroup? newest(List<ExpenseSplitGroup> splits) {
    ExpenseSplitGroup? found;
    for (final split in splits) {
      if (split.expenseId != expenseId) continue;
      if (found == null || split.createdAt.isAfter(found.createdAt)) {
        found = split;
      }
    }
    return found;
  }

  bool hasLines(ExpenseSplitGroup? split) =>
      split?.splitLines?.isNotEmpty ?? false;

  final known = newest(
    await ref.watch(
      householdSplitsProvider(
        HouseholdSplitsParams(householdId: householdId),
      ).future,
    ),
  );
  if (known == null && !isStored) return null;
  if (hasLines(known)) return known;
  final stored = newest(
    await repository.getHouseholdSplits(householdId: householdId),
  );
  if (hasLines(stored)) return stored;
  throw StateError('The stored split cannot be read');
}

// ============================================================================
// HOUSEHOLD EXPENSES
// ============================================================================

/// Parameter class for household expenses provider
class HouseholdExpensesParams {
  final String householdId;
  final int limit;
  final DateTime? startDate; // NEW: Date filter
  final DateTime? endDate; // NEW: Date filter

  const HouseholdExpensesParams({
    required this.householdId,
    this.limit = 1000, // Increased default from 500 to 1000 for better UX
    this.startDate,
    this.endDate,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HouseholdExpensesParams &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          limit == other.limit &&
          startDate == other.startDate &&
          endDate == other.endDate;

  @override
  int get hashCode =>
      householdId.hashCode ^
      limit.hashCode ^
      (startDate?.hashCode ?? 0) ^
      (endDate?.hashCode ?? 0);
}

/// Household expenses provider
/// NOTE: Uses direct database query instead of backend endpoint because:
/// 1. Needs user_id and contact_id for user enrichment (not returned by backend)
/// 2. Needs to fetch and join with users table for display names
/// 3. Backend endpoint is optimized for simple lists, not joined data
/// Actual activity excludes recurring templates. Confirmed occurrences are
/// materialized non-recurring rows and remain visible here.
final householdExpensesProvider = FutureProvider.autoDispose
    .family<List<ExpenseEntry>, HouseholdExpensesParams>(
  (ref, params) async {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    var disposed = false;
    ref.onDispose(() => disposed = true);
    bool ownsRead() => !disposed && ref.read(authProvider).uid == userId;
    ref.watch(
      householdRemoteMutationRefreshSignalProvider(params.householdId),
    );
    ref.watch(transactionsFeedRefreshSignalProvider);
    if (userId.isEmpty || !isBackendHouseholdId(params.householdId)) {
      return const <ExpenseEntry>[];
    }
    final supabase = ref.watch(supabaseClientProvider);
    final isOffline =
        ref.watch(networkReachabilityProvider).valueOrNull == false;
    final optimistic = ref.watch(
      householdOptimisticExpensesProvider
          .select((state) => state[params.householdId] ?? const []),
    );
    final deletedIds = await ref.watch(
      householdDeletedExpenseIdsProvider(params.householdId).future,
    );
    if (!ownsRead()) return const <ExpenseEntry>[];
    final cacheKey = _householdExpensesCacheKey(params, userId);
    final cached = await _readHouseholdCachedList<ExpenseEntry>(
      cacheKey,
      ExpenseEntry.fromJson,
    );
    if (!ownsRead()) return const <ExpenseEntry>[];
    if (cached != null &&
        _isFresh(cached.cachedAt, _householdTransactionCacheTtl)) {
      return mergeHouseholdExpenses(
        _withoutRecurringTemplates(cached.items),
        _withoutRecurringTemplates(optimistic),
        deletedIds: deletedIds,
      );
    }
    if (isOffline) {
      return mergeHouseholdExpenses(
        _withoutRecurringTemplates(cached?.items ?? const <ExpenseEntry>[]),
        _withoutRecurringTemplates(optimistic),
        deletedIds: deletedIds,
      );
    }
    // Reduce timeout so the UI can surface an error state quickly rather than
    // waiting ~25s before giving up on a stuck query.
    const timeout = Duration(seconds: 10);
    try {
      // Fetch expenses (RLS allows: own or any with same household membership)
      // Include ALL expenses with this household_id, regardless of split_group_id.
      // Expenses logged via WhatsApp AI bot may not have a split group yet.
      dynamic buildExpensesQuery(String selectFields) {
        var query = supabase
            .from('expenses')
            .select(selectFields)
            .eq('household_id', params.householdId)
            .or('is_recurring.eq.false,is_recurring.is.null')
            .isFilter('deleted_at', null);

        if (params.startDate != null) {
          query = query.gte('date', formatDateOnlyYmd(params.startDate!));
        }
        if (params.endDate != null) {
          query = query.lte('date', formatDateOnlyYmd(params.endDate!));
        }

        return query;
      }

      Future<List<Map<String, dynamic>>> fetchExpenses(
          String selectFields) async {
        if (params.limit <= 0) {
          const pageSize = 1000;
          const maxPages = 200;
          final allRows = <Map<String, dynamic>>[];
          var offset = 0;
          var reachedMaxPages = true;

          for (var page = 0; page < maxPages; page++) {
            if (!ownsRead()) return const <Map<String, dynamic>>[];
            final response = await buildExpensesQuery(selectFields)
                .order('date', ascending: false)
                .order('created_at', ascending: false)
                .order('id', ascending: false)
                .range(offset, offset + pageSize - 1)
                .timeout(timeout);
            final batch = (response as List).cast<Map<String, dynamic>>();
            if (batch.isEmpty) {
              reachedMaxPages = false;
              break;
            }

            allRows.addAll(batch);
            if (batch.length < pageSize) {
              reachedMaxPages = false;
              break;
            }
            offset += pageSize;
          }

          if (reachedMaxPages && allRows.isNotEmpty) {
            FirebaseCrashlytics.instance.log(
              '⚠️ householdExpensesProvider reached max pages '
              '(household=${params.householdId}, pages=$maxPages, pageSize=$pageSize)',
            );
          }

          return allRows;
        }

        final response = await buildExpensesQuery(selectFields)
            .order('date', ascending: false)
            .order('created_at', ascending: false)
            .order('id', ascending: false)
            .limit(params.limit)
            .timeout(timeout);
        return (response as List).cast<Map<String, dynamic>>();
      }

      final result = await fetchHouseholdExpensesWithCompatibility(
        fetchExpenses: fetchExpenses,
        ownsRead: ownsRead,
      );
      final expensesList = result.rows;
      if (!ownsRead()) return const <ExpenseEntry>[];

      if (expensesList.isEmpty) {
        unawaited(_writeHouseholdCachedList<ExpenseEntry>(
          cacheKey,
          const <ExpenseEntry>[],
          (entry) => entry.toJson(),
        ));
        return mergeHouseholdExpenses(
          const <ExpenseEntry>[],
          _withoutRecurringTemplates(optimistic),
          deletedIds: deletedIds,
        );
      }

      // Collect userIds to enrich display (optional)
      final userIds = expensesList
          .map((e) => e['user_id'] as String?)
          .where((id) => id != null)
          .cast<String>()
          .toSet()
          .toList();
      FirebaseCrashlytics.instance
          .log('🔍 Found ${userIds.length} unique user IDs');

      Map<String, Map<String, dynamic>> usersMap = {};
      if (userIds.isNotEmpty) {
        try {
          const chunkSize = 200;
          for (var i = 0; i < userIds.length; i += chunkSize) {
            if (!ownsRead()) return const <ExpenseEntry>[];
            final end = (i + chunkSize < userIds.length)
                ? i + chunkSize
                : userIds.length;
            final chunk = userIds.sublist(i, end);
            final usersData = await supabase
                .from('users')
                .select('id, full_name, email, avatar_url')
                .inFilter('id', chunk);
            for (var user in (usersData as List).cast<Map<String, dynamic>>()) {
              String? displayName = user['full_name'] as String?;
              final email = user['email'] as String?;
              if (displayName == null || displayName.isEmpty) {
                displayName = (email != null && email.isNotEmpty)
                    ? email.split('@').first
                    : 'User';
              }
              user['full_name'] = displayName;
              usersMap[user['id'] as String] = user;
            }
          }
        } catch (e) {
          appLog('Error fetching users: $e',
              name: 'HouseholdProviders', error: e);
        }
      }

      final cachedExpensesById = <String, ExpenseEntry>{
        if (!result.includesMerchantMetadata && cached != null)
          for (final expense in cached.items) expense.id: expense,
      };
      for (final expense in expensesList) {
        final userId = expense['user_id'] as String?;
        if (userId != null && usersMap.containsKey(userId)) {
          expense['users'] = usersMap[userId];
        }
        final cachedExpense = cachedExpensesById[expense['id']];
        if (cachedExpense != null &&
            cachedExpense.merchantId != null &&
            cachedExpense.merchantId == expense['merchant_id']) {
          expense['merchant_domain'] = cachedExpense.merchantDomain;
          expense['merchant_logo_url'] = cachedExpense.merchantLogoUrl;
        }
      }

      final entries = expensesList.map(ExpenseEntry.fromJson).toList();
      if (!ownsRead()) return const <ExpenseEntry>[];
      unawaited(_writeHouseholdCachedList(
        cacheKey,
        entries,
        (entry) => entry.toJson(),
      ));
      if (optimistic.isNotEmpty) {
        ref
            .read(householdOptimisticExpensesProvider.notifier)
            .pruneIfInServer(params.householdId, entries);
      }
      return mergeHouseholdExpenses(
        entries,
        _withoutRecurringTemplates(optimistic),
        deletedIds: deletedIds,
      );
    } on TimeoutException catch (e, st) {
      if (!ownsRead()) return const <ExpenseEntry>[];
      FirebaseCrashlytics.instance.log(
        '⚠️ householdExpensesProvider timeout for '
        '${params.householdId} (limit=${params.limit}): $e',
      );
      FirebaseCrashlytics.instance
          .log('❌ Error loading household expenses (timeout): $e\n$st');
      if (cached != null) {
        return mergeHouseholdExpenses(
          _withoutRecurringTemplates(cached.items),
          _withoutRecurringTemplates(optimistic),
          deletedIds: deletedIds,
        );
      }
      // Bubble up to UI to show consistent error state
      rethrow;
    } catch (e, st) {
      if (!ownsRead()) return const <ExpenseEntry>[];
      FirebaseCrashlytics.instance
          .log('❌ Error loading household expenses: $e\n$st');
      if (cached != null) {
        return mergeHouseholdExpenses(
          _withoutRecurringTemplates(cached.items),
          _withoutRecurringTemplates(optimistic),
          deletedIds: deletedIds,
        );
      }
      // Bubble up to UI to show consistent error state
      rethrow;
    }
  },
);

List<ExpenseEntry> _withoutRecurringTemplates(Iterable<ExpenseEntry> entries) =>
    entries.where((entry) => !entry.isRecurring).toList(growable: false);

// ============================================================================
// COVER IMAGES
// ============================================================================

/// Provider for available household cover images
/// Hardcoded list of all available cover images
final coverImagesProvider = FutureProvider<List<String>>((ref) async {
  const baseUrl =
      'https://pbopcsmrcykdzbilpilf.supabase.co/storage/v1/object/public/group-cover-photos/';

  final images = [
    '${baseUrl}balloons.png',
    '${baseUrl}basket.png',
    '${baseUrl}car.png',
    '${baseUrl}circle.png',
    '${baseUrl}coffees.png',
    '${baseUrl}hands.png',
    '${baseUrl}heart.png',
    '${baseUrl}house.png',
    '${baseUrl}notebook.png',
    '${baseUrl}piggy-bank.png',
    '${baseUrl}pizza.png',
    '${baseUrl}rings.png',
    '${baseUrl}shoes.png',
    '${baseUrl}shopping_bag.png',
  ];

  appLog('Household cover images loaded: count=${images.length}',
      name: 'HouseholdProviders');
  appLog('First image URL: ${images.first}', name: 'HouseholdProviders');
  appLog('Last image URL: ${images.last}', name: 'HouseholdProviders');

  return images;
});

// ============================================================================
// SINGLE HOUSEHOLD
// ============================================================================

/// Single household provider
final householdProvider =
    FutureProvider.family<Household?, String>((ref, householdId) async {
  final repository = ref.watch(householdRepositoryProvider);
  return repository.getHousehold(householdId);
});

/// A Space and its members as the server has them now, not as last read.
final currentHouseholdProvider = FutureProvider.autoDispose
    .family<(Household?, List<HouseholdMember>), String>((ref, householdId) {
  final repository = ref.watch(householdRepositoryProvider);
  return (
    repository.getHousehold(householdId),
    repository.getHouseholdMembers(householdId),
  ).wait;
});

/// Whether this device still has unsent work for the Space, read when the
/// user is about to leave it. A local database that cannot be read counts as
/// unsent work so the warning is never skipped on a guess.
final householdHasUnsyncedWorkProvider =
    FutureProvider.autoDispose.family<bool, String>((ref, householdId) async {
  try {
    final database = await ref.read(localDatabaseProvider.future);
    return await database.hasPendingMutationsForHousehold(householdId);
  } catch (_) {
    return true;
  }
});

// ============================================================================
// HOUSEHOLD SETTLEMENT PAYMENTS (for settlement suggestions card)
// ============================================================================

/// Settlement payment records provider — watched by SettlementSuggestionsCard
/// for reactive updates. Invalidated after settlement via
/// cacheInvalidatorProvider or explicit ref.invalidate().
///
/// Keyed by householdId only (no currency). This ensures exactly one cache
/// entry per household so invalidation after settlement always hits the
/// correct instance regardless of which currency the UI is displaying.
/// Currency filtering is done client-side by the net calculator.
final householdSettlementEventsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, householdId) async {
  var disposed = false;
  ref.onDispose(() => disposed = true);
  final remoteRevision = ref.watch(
    householdRemoteMutationRefreshSignalProvider(householdId),
  );
  final transactionRevision = ref.watch(transactionsFeedRefreshSignalProvider);
  ref.watch(authProvider.select((user) => user.uid));
  final supabase = ref.watch(supabaseClientProvider);
  final currentUserId = supabase.auth.currentUser?.id;
  if (currentUserId == null) return const <Map<String, dynamic>>[];
  final service = ref.watch(householdServiceProvider);
  final waitingPayments = ref.watch(
    pendingHouseholdSettlementPaymentsProvider(householdId).future,
  );
  bool ownsRead() =>
      !disposed && supabase.auth.currentUser?.id == currentUserId;
  final cacheKey = _householdSettlementPaymentsCacheKey(
    householdId,
    currentUserId,
  );
  final cached = await _readHouseholdCachedList<Map<String, dynamic>>(
    cacheKey,
    (row) => row,
  );
  if (remoteRevision == 0 &&
      transactionRevision == 0 &&
      cached != null &&
      _isFresh(cached.cachedAt, _householdEntityCacheTtl) &&
      // A payment waiting on this device may be recorded already: a stored
      // ledger without it, beside a balance that counts it, would take it off
      // twice. Without the local database, ask the server too.
      await waitingPayments.then(
        (payments) => payments.isEmpty,
        onError: (_) => false,
      )) {
    return cached.items;
  }

  try {
    if (!ownsRead()) throw StateError('Settlement read ownership changed');
    final rows = await service.getHouseholdSettlementEvents(householdId);
    if (!ownsRead()) return rows;
    for (final row in rows) {
      final payer = row['payer_user_id'] as String?;
      final participant = row['participant_user_id'] as String?;
      if (payer == null ||
          payer.isEmpty ||
          participant == null ||
          participant.isEmpty ||
          payer == participant ||
          (payer != currentUserId && participant != currentUserId) ||
          row['amount_cents'] is! int ||
          (row['amount_cents'] as int) <= 0 ||
          DateTime.tryParse(row['created_at']?.toString() ?? '') == null) {
        throw const FormatException('Invalid settlement event snapshot');
      }
    }
    await _writeHouseholdCachedList(
      cacheKey,
      rows,
      (row) => row,
      shouldWrite: ownsRead,
    );
    if (!ownsRead()) return rows;
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database != null) {
      final acknowledgedIds =
          (await database.getHouseholdSettlementAcknowledgements(
        actorUserId: currentUserId,
        householdId: householdId,
      ))
              .map((row) => row['client_mutation_id'])
              .toSet();
      var retired = false;
      for (final row in rows) {
        if (row['actor_user_id'] == currentUserId &&
            acknowledgedIds.contains(row['client_mutation_id'])) {
          await database.deleteJsonCache(
            namespace: localHouseholdSettlementAcknowledgementNamespace,
            cacheKey:
                '$currentUserId|$householdId|${row['client_mutation_id']}',
          );
          retired = true;
        }
      }
      if (retired) {
        ref.invalidate(pendingHouseholdSettlementPaymentsProvider(householdId));
      }
    }
    return rows;
  } catch (e) {
    if (cached != null) return cached.items;
    rethrow;
  }
});

final householdSettlementPaymentsProvider = FutureProvider.autoDispose
    .family<List<SettlementPaymentRecord>, String>((ref, householdId) async {
  final events =
      await ref.watch(householdSettlementEventsProvider(householdId).future);
  return events.map(_settlementPaymentRecordFromJson).toList(growable: false);
});

class OptimisticSettlementPaymentsNotifier
    extends StateNotifier<Map<String, List<SettlementPaymentRecord>>> {
  OptimisticSettlementPaymentsNotifier() : super(const {});

  void addPayment(String householdId, SettlementPaymentRecord payment) {
    state = {
      ...state,
      householdId: mergeSettlementPayments(
          confirmed: state[householdId] ?? const [], pending: [payment]),
    };
  }

  void removePayment(String householdId, SettlementPaymentRecord payment) {
    final existing = state[householdId] ?? const <SettlementPaymentRecord>[];
    final index = existing.lastIndexWhere((candidate) {
      return payment.mutationIdentity != null
          ? candidate.mutationIdentity == payment.mutationIdentity
          : identical(candidate, payment);
    });
    if (index < 0) return;
    final updated = [
      ...existing.take(index),
      ...existing.skip(index + 1),
    ];
    state = {
      for (final entry in state.entries)
        if (entry.key != householdId) entry.key: entry.value,
      if (updated.isNotEmpty) householdId: updated,
    };
  }

  void clearHousehold(String householdId) {
    if (!state.containsKey(householdId)) return;
    state = {...state}..remove(householdId);
  }
}

final optimisticSettlementPaymentsProvider = StateNotifierProvider<
    OptimisticSettlementPaymentsNotifier,
    Map<String, List<SettlementPaymentRecord>>>(
  (ref) {
    ref.watch(authProvider.select((user) => user.uid));
    return OptimisticSettlementPaymentsNotifier();
  },
);

/// Durable pending-settlement overlay. Unlike the in-memory notifier, this is
/// rebuilt from SQLite after process death so a queued directional settlement
/// cannot briefly reveal the pre-settlement balance on restart.
final pendingHouseholdSettlementPaymentsProvider = FutureProvider.autoDispose
    .family<List<SettlementPaymentRecord>, String>((ref, householdId) async {
  ref.watch(householdRemoteMutationRefreshSignalProvider(householdId));
  final currentUserId = ref.watch(authProvider).uid;
  if (currentUserId.isEmpty) return const <SettlementPaymentRecord>[];
  final database = await ref.watch(localDatabaseProvider.future);
  final mutations = await database.getPendingHouseholdSettlementMutations(
    householdId: householdId,
  );
  final payments = (await database.getHouseholdSettlementAcknowledgements(
    actorUserId: currentUserId,
    householdId: householdId,
  ))
      .map(_settlementPaymentRecordFromJson)
      .toList();
  for (final mutation in mutations) {
    try {
      final payload = LocalHouseholdSettlementMutationPayload.fromJson(
        jsonDecode(mutation.payloadJson) as Map<String, dynamic>,
      );
      final payment = pendingSettlementPaymentRecord(
        currentUserId: currentUserId,
        memberUserId: payload.memberUserId,
        mode: payload.mode,
        amountCents: payload.amountCents,
        currency: payload.currency,
        clientMutationId: payload.clientMutationId,
      );
      if (payment != null) payments.add(payment);
    } catch (_) {
      // The database layer still blocks a malformed durable attempt. Do not
      // fabricate a payment direction that its payload cannot prove.
    }
  }
  return payments;
});

// ============================================================================
// HOUSEHOLD SETTLEMENT HISTORY (from household_settlement_events)
// ============================================================================

class SettlementHistoryParams {
  final String householdId;
  final int limit;
  const SettlementHistoryParams({required this.householdId, this.limit = 200});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettlementHistoryParams &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          limit == other.limit;

  @override
  int get hashCode => householdId.hashCode ^ limit.hashCode;
}

class PairwiseSettlementBalancesParams {
  final String householdId;
  final String? currency;

  PairwiseSettlementBalancesParams({
    required this.householdId,
    String? currency,
  }) : currency = currency?.trim().toUpperCase();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PairwiseSettlementBalancesParams &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          currency == other.currency;

  @override
  int get hashCode => householdId.hashCode ^ (currency?.hashCode ?? 0);
}

class SettlementBreakdownV2Params {
  final String householdId;
  final String memberUserId;
  final String? currency;

  SettlementBreakdownV2Params({
    required this.householdId,
    required this.memberUserId,
    String? currency,
  }) : currency = currency?.trim().toUpperCase();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettlementBreakdownV2Params &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          memberUserId == other.memberUserId &&
          currency == other.currency;

  @override
  int get hashCode =>
      householdId.hashCode ^ memberUserId.hashCode ^ (currency?.hashCode ?? 0);
}

final householdDeletedExpenseIdsProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, householdId) async {
  final optimisticIds = ref.watch(
    householdOptimisticDeletedExpenseIdsProvider.select(
      (state) => state[householdId] ?? const <String>{},
    ),
  );
  String userId;
  try {
    userId = ref.watch(authProvider.select((user) => user.uid));
  } catch (_) {
    return optimisticIds;
  }
  if (userId.isEmpty) return optimisticIds;

  try {
    final database = await ref.watch(localDatabaseProvider.future);
    final persistedIds = await database.getActiveTransactionTombstoneIds(
      userId: userId,
      householdId: householdId,
    );
    return {...persistedIds, ...optimisticIds};
  } catch (_) {
    return optimisticIds;
  }
});

/// Deletes that still need a local financial overlay.
///
/// Synced tombstones remain in [householdDeletedExpenseIdsProvider] to keep
/// stale cached feeds from showing a deleted transaction again. Settlement
/// RPCs are authoritative and already exclude synced deletes, so applying
/// those cache guards to their result would subtract the same obligation a
/// second time.
final householdPendingDeletedExpenseIdsProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, householdId) async {
  final optimisticIds = ref.watch(
    householdOptimisticDeletedExpenseIdsProvider.select(
      (state) => state[householdId] ?? const <String>{},
    ),
  );
  String userId;
  try {
    userId = ref.watch(authProvider.select((user) => user.uid));
  } catch (_) {
    return optimisticIds;
  }
  if (userId.isEmpty) return optimisticIds;

  try {
    final database = await ref.watch(localDatabaseProvider.future);
    final persistedIds = await database.getPendingTransactionTombstoneIds(
      userId: userId,
      householdId: householdId,
    );
    return {...persistedIds, ...optimisticIds};
  } catch (_) {
    return optimisticIds;
  }
});

final householdPairwiseSettlementBalancesV2Provider = FutureProvider.autoDispose
    .family<List<SettlementPairwiseBalance>, PairwiseSettlementBalancesParams>(
  (ref, params) async {
    ref.watch(householdRemoteMutationRefreshSignalProvider(params.householdId));
    ref.watch(transactionsFeedRefreshSignalProvider);
    if (!isBackendHouseholdId(params.householdId)) {
      return const <SettlementPairwiseBalance>[];
    }
    final optimisticSplits = ref.watch(
      householdOptimisticSplitsProvider.select(
        (state) => state[params.householdId] ?? const <ExpenseSplitGroup>[],
      ),
    );
    final deletedExpenseIds = await ref.watch(
      householdPendingDeletedExpenseIdsProvider(params.householdId).future,
    );

    if (optimisticSplits.isNotEmpty || deletedExpenseIds.isNotEmpty) {
      final splitsFuture = ref.watch(
        cachedHouseholdSplitsProvider(
          HouseholdSplitsParams(householdId: params.householdId),
        ).future,
      );
      final paymentsFuture = ref.watch(
        householdSettlementPaymentsProvider(params.householdId).future,
      );
      final currentUserId = ref.watch(authProvider.select((user) => user.uid));
      if (currentUserId.isEmpty) {
        return const <SettlementPairwiseBalance>[];
      }

      // The optimistic calculator must not publish partial financial values.
      // Both canonical split groups and settlement payments are required; the
      // two futures have already started and are awaited together here.
      final canonicalSplits = await splitsFuture;
      final payments = await paymentsFuture;
      final splits = mergeHouseholdSplits(
        canonicalSplits,
        optimisticSplits,
      )
          .where((split) => !deletedExpenseIds.contains(split.expenseId))
          .toList(growable: false);
      final nets = computeSettlementNets(
        splits: splits,
        currentUserId: currentUserId,
        currencyFilter: params.currency,
        settlementPayments: payments,
      );

      return nets.entries.map((entry) {
        final result = entry.value;
        return SettlementPairwiseBalance(
          otherUserId: entry.key,
          currency: params.currency ??
              splits
                  .map((split) => split.currency.trim().toUpperCase())
                  .firstWhere((currency) => currency.isNotEmpty,
                      orElse: () => 'USD'),
          splitToCents: result.splitToCents,
          splitFromCents: result.splitFromCents,
          paidToCents: result.paidToCents,
          paidFromCents: result.paidFromCents,
          netCents: result.netCents,
        );
      }).toList(growable: false);
    }

    final service = ref.watch(householdServiceProvider);
    final rows = await service.getPairwiseSettlementBalancesV2(
      householdId: params.householdId,
      currency: params.currency,
    );

    return rows.map(SettlementPairwiseBalance.fromJson).toList();
  },
);

final householdSettlementCalculationV3Provider = FutureProvider.autoDispose
    .family<SettlementCalculationV3, SettlementBreakdownV2Params>(
  (ref, params) async {
    ref.watch(householdRemoteMutationRefreshSignalProvider(params.householdId));
    ref.watch(transactionsFeedRefreshSignalProvider);
    if (!isBackendHouseholdId(params.householdId)) {
      return SettlementCalculationV3(
        netCents: 0,
        rows: const <SettlementBreakdownRowV2>[],
      );
    }

    final service = ref.watch(householdServiceProvider);
    final results = await Future.wait<Object>(
      [
        service.getSettlementCalculationV3(
          householdId: params.householdId,
          memberUserId: params.memberUserId,
          currency: params.currency,
        ),
        ref.watch(
          householdPendingDeletedExpenseIdsProvider(params.householdId).future,
        ),
      ],
      eagerError: true,
    );
    final response = results[0] as Map<String, dynamic>;
    final deletedExpenseIds = results[1] as Set<String>;

    return SettlementCalculationV3.fromJson(response)
        .excludingExpenseIds(deletedExpenseIds);
  },
);

// Keep the previous provider identifier as an alias so every existing
// invalidation site also refreshes the atomic v3 net-and-rows snapshot.
final householdSettlementBreakdownV2Provider =
    householdSettlementCalculationV3Provider;

class SettlementLine {
  final String splitGroupId;
  final int amountCents;
  final DateTime settledAt;
  final String? expenseId;
  final String? expenseDescription;
  final String? expenseCategory;
  final String? expenseRawText;
  final String? settledByUserId;
  final String? payerUserId;
  final String? participantUserId;
  final String? settlementNote;

  const SettlementLine({
    required this.splitGroupId,
    required this.amountCents,
    required this.settledAt,
    this.expenseId,
    this.expenseDescription,
    this.expenseCategory,
    this.expenseRawText,
    this.settledByUserId,
    this.payerUserId,
    this.participantUserId,
    this.settlementNote,
  });
}

class SettlementEvent {
  final DateTime settledAt;
  final String payerUserId;
  final String participantUserId;
  final String currency;
  final int amountCents;
  final int lineCount;
  final String? splitGroupId;
  final List<SettlementLine> lines;
  final String? settledByUserId;
  final bool isExpressNetting;
  final int payerToParticipantCents; // total participant owes payer
  final int participantToPayerCents; // total payer owes participant
  final String? settlementNote;

  const SettlementEvent({
    required this.settledAt,
    required this.payerUserId,
    required this.participantUserId,
    required this.currency,
    required this.amountCents,
    required this.lineCount,
    this.splitGroupId,
    this.lines = const [],
    this.settledByUserId,
    this.isExpressNetting = false,
    this.payerToParticipantCents = 0,
    this.participantToPayerCents = 0,
    this.settlementNote,
  });
}

/// Settlements timeline provider (newest first)
final householdSettlementHistoryProvider = FutureProvider.autoDispose
    .family<List<SettlementEvent>, SettlementHistoryParams>(
        (ref, params) async {
  ref.watch(householdRemoteMutationRefreshSignalProvider(params.householdId));
  final currentUserId = ref.watch(authProvider.select((user) => user.uid));
  if (currentUserId.isEmpty) return const <SettlementEvent>[];
  final rows = await ref
      .watch(householdSettlementEventsProvider(params.householdId).future);
  final byId = <String, Map<String, dynamic>>{};
  for (final row in rows) {
    final id = row['id'] as String?;
    if (id != null && id.isNotEmpty) {
      byId[id] = row;
    }
  }

  final events = <SettlementEvent>[];
  for (final row in byId.values) {
    final createdAtStr = row['created_at'] as String?;
    final settledAt =
        createdAtStr != null ? DateTime.tryParse(createdAtStr) : null;
    if (settledAt == null) {
      throw const FormatException('Invalid settlement history date');
    }

    final payerUserId = row['payer_user_id'] as String?;
    final participantUserId = row['participant_user_id'] as String?;
    if (payerUserId == null || payerUserId.isEmpty) continue;
    if (participantUserId == null || participantUserId.isEmpty) continue;

    final currency = (row['currency'] as String? ?? '').toUpperCase();
    final amount = (row['amount_cents'] as int? ?? 0).abs();
    if (amount <= 0) continue;

    final isExpressNetting = row['is_express_netting'] as bool? ?? false;

    events.add(
      SettlementEvent(
        settledAt: settledAt,
        payerUserId: payerUserId,
        participantUserId: participantUserId,
        currency: currency,
        amountCents: amount,
        lineCount: 1,
        splitGroupId: null,
        lines: const <SettlementLine>[],
        settledByUserId: row['actor_user_id'] as String?,
        isExpressNetting: isExpressNetting,
        payerToParticipantCents: 0,
        participantToPayerCents: amount,
        settlementNote: row['settlement_note'] as String?,
      ),
    );
  }

  events.sort((a, b) => b.settledAt.compareTo(a.settledAt));
  final limited =
      params.limit > 0 ? events.take(params.limit).toList() : events;
  return limited;
});

bool _shouldKeepQueuedLocalMutation(Object error) {
  return ErrorHandler.isRetryable(error);
}
