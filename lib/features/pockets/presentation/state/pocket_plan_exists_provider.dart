import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_cache_store.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Whether a Pocket plan is already stored for the period of [params]: a
/// budget of that scope, in one of its currencies, with a total or at least
/// one Pocket. A plain read of saved plans; unlike a Pocket month read it
/// never continues (creates) a month.
Future<bool> loadPocketPlanExists({
  required SupabaseClient client,
  required String userId,
  required PocketsScopeParams params,
}) async {
  final period = params.normalizedPeriodMonth;
  final currencies =
      params.normalizedSelectedCurrencies ??
      [if (params.normalizedCurrency != null) params.normalizedCurrency!];
  if (userId.isEmpty ||
      period == null ||
      currencies.isEmpty ||
      (params.scope != PocketsScopeType.personal &&
          params.householdId == null)) {
    return false;
  }
  // Plans are keyed by the first day of the calendar month a cycle starts in.
  final budgetMonth = DateTime(period.year, period.month);
  var query = client
      .from('budgets')
      .select('total_budget_cents,budget_envelopes(id)')
      .eq(
        'period_month',
        '${budgetMonth.year.toString().padLeft(4, '0')}-'
            '${budgetMonth.month.toString().padLeft(2, '0')}-01',
      )
      .inFilter('currency', currencies);
  query = switch (params.scope) {
    PocketsScopeType.personal =>
      query.eq('user_id', userId).isFilter('household_id', null),
    PocketsScopeType.portfolio =>
      query.eq('user_id', userId).eq('household_id', params.householdId!),
    PocketsScopeType.household => query.eq('household_id', params.householdId!),
  };
  final rows = await query.limit(currencies.length);
  return rows.any(
    (row) =>
        ((row['total_budget_cents'] as num?) ?? 0) > 0 ||
        ((row['budget_envelopes'] as List?)?.isNotEmpty ?? false),
  );
}

/// Local cache key of the last known answer, under the user's Pocket month
/// prefix so signing out clears it with the months.
String pocketPlanExistsCacheKey({
  required String userId,
  required PocketsScopeParams params,
}) {
  final period = params.normalizedPeriodMonth;
  final currencies =
      params.normalizedSelectedCurrencies ??
      [if (params.normalizedCurrency != null) params.normalizedCurrency!];
  final month = period == null
      ? 'none'
      : '${period.year.toString().padLeft(4, '0')}-'
            '${period.month.toString().padLeft(2, '0')}';
  return 'pockets:month:v2:$userId:planExists:${params.scope.name}:'
      '${params.householdId ?? 'personal'}:$month:${currencies.join(',')}';
}

/// The server read behind [pocketPlanExistsProvider]; replaceable in tests.
final pocketPlanExistsLoaderProvider =
    Provider<Future<bool> Function(String userId, PocketsScopeParams params)>(
      (ref) =>
          (userId, params) => loadPocketPlanExists(
            client: supabase,
            userId: userId,
            params: params,
          ),
    );

/// How long [pocketPlanExistsProvider] waits for the server before it
/// settles on what it knows; replaceable in tests.
final pocketPlanExistsTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 10),
);

/// Whether a period has a saved plan, and whether that is the server's
/// current answer ([isSettled]) or only the last known one from this device.
@immutable
class PocketPlanExistence {
  const PocketPlanExistence({required this.exists, required this.isSettled});

  final bool exists;

  /// The server answered, or could not be reached, during this read. A
  /// cached answer alone is not settled: it may be out of date.
  final bool isSettled;

  @override
  bool operator ==(Object other) =>
      other is PocketPlanExistence &&
      other.exists == exists &&
      other.isSettled == isSettled;

  @override
  int get hashCode => Object.hash(exists, isSettled);
}

/// Whether the period of [params] has a saved plan. Emits the last known
/// answer from the local cache first (not settled), then, only while the
/// Pockets tab is visible, the server's (settled). Hidden, it neither reads
/// the server nor reacts to Pocket refresh signals; it reads again when the
/// tab is shown. A failed or timed-out read keeps the last known answer, now
/// settled, so the period stays reachable offline; without one it is an
/// error.
final pocketPlanExistsProvider = StreamProvider.autoDispose
    .family<PocketPlanExistence, PocketsScopeParams>((ref, params) async* {
      final userId = ref.watch(authProvider).uid;
      if (ref.watch(previewModeProvider).isActive || userId.isEmpty) {
        yield const PocketPlanExistence(exists: false, isSettled: true);
        return;
      }
      final isVisible = ref.watch(
        mainShellTabIndexProvider.select((index) => index == 2),
      );
      if (isVisible) ref.watch(pocketsRefreshSignalProvider);
      final load = ref.watch(pocketPlanExistsLoaderProvider);
      final timeout = ref.watch(pocketPlanExistsTimeoutProvider);
      final key = pocketPlanExistsCacheKey(userId: userId, params: params);

      final cached = (await readPersistedPocketsCache(
        ref,
        key: key,
      ))?['exists'];
      if (cached is bool) {
        yield PocketPlanExistence(exists: cached, isSettled: false);
      }
      if (!isVisible) return;

      final bool exists;
      try {
        exists = await load(userId, params).timeout(timeout);
      } catch (_) {
        if (cached is bool) {
          yield PocketPlanExistence(exists: cached, isSettled: true);
          return;
        }
        rethrow;
      }
      if (exists != cached) {
        await persistPocketsCache(
          ref,
          key: key,
          payload: {
            'cached_at': DateTime.now().toIso8601String(),
            'exists': exists,
          },
        );
      }
      yield PocketPlanExistence(exists: exists, isSettled: true);
    });
