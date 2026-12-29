import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

/// The latest review of the signed-in user.
class YearReviewStatus {
  const YearReviewStatus({
    required this.year,
    required this.isOpened,
    required this.isOnHome,
  });

  /// Null: there is no review.
  static YearReviewStatus? fromJson(Object? json) => switch (json) {
    {
      'year': final int year,
      'isOpened': final bool isOpened,
      'isOnHome': final bool isOnHome,
    } =>
      YearReviewStatus(year: year, isOpened: isOpened, isOnHome: isOnHome),
    _ => null,
  };

  final int year;
  final bool isOpened;

  /// Prominent on Home until the end of January, or until it is put away.
  final bool isOnHome;

  Map<String, Object> toJson() => {
    'year': year,
    'isOpened': isOpened,
    'isOnHome': isOnHome,
  };

  @override
  bool operator ==(Object other) =>
      other is YearReviewStatus &&
      other.year == year &&
      other.isOpened == isOpened &&
      other.isOnHome == isOnHome;

  @override
  int get hashCode => Object.hash(year, isOpened, isOnHome);
}

/// What the app asks the server about the review.
class YearReviewApi {
  const YearReviewApi(this._client);

  final SupabaseClient _client;

  Future<YearReviewStatus?> loadStatus() async =>
      YearReviewStatus.fromJson(await _client.rpc('year_review_status_v1'));

  /// For totals only: it says that a card was put away, not by what amount.
  Future<void> markDismissed(int year) => _client.functions.invoke(
    'year-review',
    body: {'action': 'mark', 'event': 'dismissed', 'year': year},
  );
}

final yearReviewApiProvider = Provider<YearReviewApi>(
  (ref) => YearReviewApi(ref.watch(supabaseClientProvider)),
);

/// The latest review, or null while there is none or none is known.
///
/// What was known last is kept on the device, so the card on Home is there at
/// once instead of pushing the page down a moment later. It is asked for again
/// when the app starts, comes back or is online again, and after the review.
class YearReviewStatusNotifier extends Notifier<YearReviewStatus?> {
  static const _pause = Duration(hours: 1);

  DateTime? _askedAt;
  String _uid = '';

  String get _statusKey => 'year_review_status_v1:$_uid';
  String get _dismissedKey => 'year_review_dismissed_v1:$_uid';

  @override
  YearReviewStatus? build() {
    _askedAt = null;
    _uid = ref.watch(authProvider.select((user) => user.uid));
    final isDemo = ref.watch(
      previewModeProvider.select((mode) => mode.isActive),
    );
    if (_uid.isEmpty || isDemo) return null;

    ref.listen(networkReachabilityProvider, (before, now) {
      if (before?.valueOrNull == false && now.valueOrNull == true) {
        unawaited(refresh());
      }
    });
    unawaited(Future.microtask(refresh));
    final stored = ref.read(sharedPreferencesProvider).getString(_statusKey);
    return stored == null
        ? null
        : YearReviewStatus.fromJson(jsonDecode(stored));
  }

  Future<void> refresh() async {
    final uid = _uid;
    if (uid.isEmpty) return;
    _askedAt = DateTime.now();
    final YearReviewStatus? found;
    try {
      found = await ref.read(yearReviewApiProvider).loadStatus();
    } catch (_) {
      // What was known stays. The next start asks again.
      _askedAt = null;
      return;
    }
    if (uid != _uid) return;
    final prefs = ref.read(sharedPreferencesProvider);
    if (found != null &&
        found.isOnHome &&
        prefs.getInt(_dismissedKey) == found.year) {
      // Put away on this device, and the server has not heard of it.
      unawaited(_tellDismissed(found.year));
      return _keep(_putAway(found));
    }
    _keep(found);
  }

  /// When the app comes back to the front.
  Future<void> refreshAfterPause() async {
    final askedAt = _askedAt;
    if (askedAt == null || DateTime.now().difference(askedAt) > _pause) {
      await refresh();
    }
  }

  /// Takes the card off Home. The review stays in Browse.
  void dismiss() {
    final status = state;
    if (status == null) return;
    unawaited(
      ref.read(sharedPreferencesProvider).setInt(_dismissedKey, status.year),
    );
    _keep(_putAway(status));
    unawaited(_tellDismissed(status.year));
  }

  Future<void> _tellDismissed(int year) async {
    try {
      await ref.read(yearReviewApiProvider).markDismissed(year);
    } catch (_) {
      // Told again with the next refresh.
    }
  }

  static YearReviewStatus _putAway(YearReviewStatus status) => YearReviewStatus(
    year: status.year,
    isOpened: status.isOpened,
    isOnHome: false,
  );

  void _keep(YearReviewStatus? status) {
    state = status;
    final prefs = ref.read(sharedPreferencesProvider);
    unawaited(
      status == null
          ? prefs.remove(_statusKey)
          : prefs.setString(_statusKey, jsonEncode(status)),
    );
  }
}

final yearReviewStatusProvider =
    NotifierProvider<YearReviewStatusNotifier, YearReviewStatus?>(
      YearReviewStatusNotifier.new,
    );
