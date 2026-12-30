import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/core/sync/derived_cache_purge.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Brings what changed on the server to the device, once for every view.
final serverChangesProvider = Provider<ServerChanges>(
  (ref) => ServerChanges(
    // Not the read of `ref`: a pull can end after the account changed.
    ref.container.read,
    ref.watch(authProvider.select((user) => user.uid)),
  ),
);

class ServerChanges {
  ServerChanges(this._read, this._userId, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final ReadProvider _read;
  final String _userId;
  final DateTime Function() _now;

  static const _staysCurrentFor = Duration(minutes: 5);

  /// When each view last asked, for as long as that keeps it current.
  final _askedAt = <String, DateTime>{};

  int _entriesStep = 0;
  final _spaceSteps = <String, int>{};

  /// How many passes had begun when the last news was noticed.
  int _passesBeforeNews = 0;
  MobileSyncResult? _announced;
  Future<void> _announcement = Future.value();

  /// How many pulls brought all the server had. What was new is announced.
  int get completedPulls => _completedPulls;
  int _completedPulls = 0;

  /// Pulls, unless a pass that began after the last news is running: then that
  /// one is shared. What came is announced once.
  Future<MobileSyncResult> pull() {
    _noticeNews(null);
    return _pullAfterNews();
  }

  /// Keeps [view], which shows a Space from the device's verified copy, as
  /// current as if it read the server itself. It pulls when the view opens or
  /// comes back online, when the server may have news, and when the view is
  /// built again after five minutes. What a pull brings reaches every view, so
  /// views that hear of the same news share one.
  void keepCurrent(String view, {String? householdId, bool isOnline = true}) {
    if (!isOnline) {
      _askedAt.remove(view);
      return;
    }
    final hasNews = _noticeNews(householdId);
    final now = _now();
    _askedAt.removeWhere((_, at) => now.difference(at) > _staysCurrentFor);
    if (!hasNews && _askedAt.containsKey(view)) return;
    _askedAt[view] = now;
    unawaited(() async {
      try {
        await _pullAfterNews();
      } catch (_) {
        // Nothing arrived: whoever is built next asks again.
        _askedAt.clear();
      }
    }());
  }

  /// Whether the server may have changed since the last call: entries, or
  /// [householdId], whose members announce their changes by push.
  bool _noticeNews(String? householdId) {
    final entries = serverEntriesStep(_read);
    final space = householdId == null
        ? 0
        : _read(householdRemoteMutationRefreshSignalProvider(householdId));
    final entriesRose = entries > _entriesStep;
    final spaceRose = space > (_spaceSteps[householdId] ?? 0);
    if (!entriesRose && !spaceRose) return false;
    if (entriesRose) _entriesStep = entries;
    if (spaceRose) _spaceSteps[householdId!] = space;
    _passesBeforeNews =
        _read(mobileSyncServiceProvider).valueOrNull?.begunPasses ?? 0;
    return true;
  }

  Future<MobileSyncResult> _pullAfterNews() async {
    final begun = _passesBeforeNews;
    final service = await _read(mobileSyncServiceProvider.future);
    final result = await service.syncAfter(begun, userId: _userId);
    if (!identical(result, _announced)) {
      _announced = result;
      _announcement = _announce(result);
    }
    await _announcement;
    if (result.finished) _completedPulls++;
    return result;
  }

  Future<void> _announce(MobileSyncResult result) async {
    if (!_isSignedIn) return;
    await _dropDerivedCopies(result);
    if (!result.changedLocally || !_isSignedIn) return;
    announceReceivedEntries(_read);
    // The recurring list, badge and history read only this one.
    _read(recurringReadRefreshSignalProvider.notifier).state++;
    // The bank may have reported payments to ask about.
    unawaited(_read(bankPaymentQuestionsProvider.notifier).refreshAfterSync());
  }

  bool get _isSignedIn => _read(authProvider).uid == _userId;

  Future<void> _dropDerivedCopies(MobileSyncResult result) async {
    if (result.purged) {
      // Whatever was derived from other members' rows goes with them.
      await _read(
        userFinancialCacheCleanupProvider,
      ).clearDerivedCaches(userId: _userId);
      return;
    }
    if (result.affectedHouseholds.isEmpty) return;
    // A Space was left, or a row another member owned was deleted or
    // restricted: stored views of those Spaces may still show it.
    final preferences = await SharedPreferences.getInstance();
    for (final householdId in result.affectedHouseholds) {
      await purgeTransactionDerivedCachesForHousehold(preferences, householdId);
      await clearHouseholdTransactionPersistentCacheForHousehold(householdId);
    }
  }
}
