import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';

class HomePeriodSelectionState {
  const HomePeriodSelectionState({
    required this.mode,
    required this.selectedDate,
    required this.isHydrated,
  });

  final HomePeriodMode mode;
  final DateTime selectedDate;
  final bool isHydrated;

  HomePeriodSelectionState copyWith({
    HomePeriodMode? mode,
    DateTime? selectedDate,
    bool? isHydrated,
  }) {
    return HomePeriodSelectionState(
      mode: mode ?? this.mode,
      selectedDate: selectedDate ?? this.selectedDate,
      isHydrated: isHydrated ?? this.isHydrated,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HomePeriodSelectionState &&
      other.mode == mode &&
      other.selectedDate == selectedDate &&
      other.isHydrated == isHydrated;

  @override
  int get hashCode => Object.hash(mode, selectedDate, isHydrated);
}

class HomePeriodSelectionStore {
  static const _keyPrefix = 'home_period_selection_v1_';

  Future<HomePeriodSelectionState?> load(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = prefs.getString('$_keyPrefix$userId');
      if (encoded == null) return null;
      final value = jsonDecode(encoded) as Map<String, dynamic>;
      final mode = HomePeriodMode.values.firstWhere(
        (candidate) => candidate.name == value['mode'],
        orElse: () => HomePeriodMode.monthly,
      );
      final date = DateTime.tryParse(value['selectedDate'] as String? ?? '');
      if (date == null) return null;
      return HomePeriodSelectionState(
        mode: mode,
        selectedDate: normalizeHomePeriodDate(date),
        isHydrated: true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String userId, HomePeriodSelectionState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_keyPrefix$userId',
      jsonEncode({
        'mode': state.mode.name,
        'selectedDate': state.selectedDate.toIso8601String().split('T').first,
      }),
    );
  }
}

final homePeriodSelectionStoreProvider = Provider<HomePeriodSelectionStore>(
  (ref) => HomePeriodSelectionStore(),
);

final homePeriodNowProvider = Provider<DateTime>((ref) => DateTime.now());
final homePeriodClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The user's today in their profile time zone. [WidgetSyncManager]'s
/// foreground tick reads it again, so an open app passes midnight.
final homeTodayProvider = Provider<DateTime>(
  (ref) => normalizeHomePeriodDate(
    toEffectiveWallTime(
      utcOrLocalInstant: ref.watch(homePeriodClockProvider)(),
      preferredTimezone: ref.watch(appPreferredTimezoneProvider),
    ),
  ),
);

/// Home's spending totals stop at the user's today, like Desktop's overview: an
/// entry dated later counts from its own day. The calendar and the lists still
/// show it.
List<ExpenseEntry> homeEntriesUntilToday(
  List<ExpenseEntry> entries,
  DateTime today,
) => entries
    .where((entry) => !normalizeHomePeriodDate(entry.date).isAfter(today))
    .toList(growable: false);

/// The last day a Home figure counts, for the list that opens from it.
DateTime homeEndUntilToday(DateTime end, DateTime today) =>
    end.isAfter(today) ? today : end;

final homePeriodFinancialMonthStartDayProvider = Provider<int>(
  (ref) => ref.watch(financialMonthStartDayProvider),
);

/// The account whose preference [homePeriodFinancialMonthStartDayProvider]
/// currently reports.
final homePeriodActiveUserIdProvider = Provider<String>((ref) {
  if (ref.watch(previewModeProvider.select((mode) => mode.isActive))) {
    return PreviewMockData.contact.userId ?? 'preview-user';
  }
  return ref.watch(authProvider.select((user) => user.uid));
});

class HomePeriodSelectionNotifier
    extends StateNotifier<HomePeriodSelectionState> {
  HomePeriodSelectionNotifier({
    required this.userId,
    required HomePeriodSelectionStore store,
    required DateTime Function() now,
    required int financialMonthStartDay,
    required bool isPreviewMode,
  }) : _store = store,
       _now = now,
       _initialDate = now(),
       _financialMonthStartDay = financialMonthStartDay,
       _isPreviewMode = isPreviewMode,
       super(_defaultState(now(), financialMonthStartDay)) {
    _hydrate();
  }

  final String userId;
  final HomePeriodSelectionStore _store;
  final DateTime Function() _now;
  final DateTime _initialDate;
  int _financialMonthStartDay;
  final bool _isPreviewMode;
  bool _hasUserSelection = false;

  static HomePeriodSelectionState _defaultState(DateTime now, int startDay) {
    return HomePeriodSelectionState(
      mode: HomePeriodMode.monthly,
      selectedDate: normalizeHomePeriodSelection(
        now,
        mode: HomePeriodMode.monthly,
        now: now,
        financialMonthStartDay: startDay,
      ),
      isHydrated: false,
    );
  }

  Future<void> _hydrate() async {
    if (_isPreviewMode) {
      state = state.copyWith(isHydrated: true);
      return;
    }
    final stored = await _store.load(userId);
    if (!mounted || _hasUserSelection) return;
    final mode = stored?.mode ?? HomePeriodMode.monthly;
    // Restore the view mode, not the date from the previous app session.
    state = state.copyWith(
      mode: mode,
      selectedDate: mode == HomePeriodMode.daily
          ? normalizeHomePeriodDate(_initialDate)
          : _defaultState(_initialDate, _financialMonthStartDay).selectedDate,
      isHydrated: true,
    );
  }

  void _updateFinancialMonthStartDay(int startDay) {
    _financialMonthStartDay = startDay;
    if (state.mode == HomePeriodMode.daily) return;
    final selectedDate = _hasUserSelection
        ? normalizeHomePeriodSelection(
            state.selectedDate,
            mode: state.mode,
            now: _now(),
            financialMonthStartDay: startDay,
          )
        : _defaultState(_initialDate, startDay).selectedDate;
    if (selectedDate != state.selectedDate) {
      state = state.copyWith(selectedDate: selectedDate);
    }
  }

  Future<void> select(DateTime date) =>
      _setSelection(mode: state.mode, selectedDate: date);

  Future<void> setMode(HomePeriodMode mode) {
    return _setSelection(
      mode: mode,
      selectedDate: convertHomePeriodMode(
        mode: state.mode,
        selectedDate: state.selectedDate,
        nextMode: mode,
        now: _now(),
        financialMonthStartDay: _financialMonthStartDay,
      ),
    );
  }

  Future<void> _setSelection({
    required HomePeriodMode mode,
    required DateTime selectedDate,
  }) async {
    final normalized = normalizeHomePeriodSelection(
      selectedDate,
      mode: mode,
      now: _now(),
      financialMonthStartDay: _financialMonthStartDay,
    );
    final next = HomePeriodSelectionState(
      mode: mode,
      selectedDate: normalized,
      isHydrated: true,
    );
    _hasUserSelection = true;
    state = next;
    if (!_isPreviewMode) {
      await _store.save(userId, next);
    }
  }
}

final homePeriodSelectionProvider =
    StateNotifierProvider.family<
      HomePeriodSelectionNotifier,
      HomePeriodSelectionState,
      String
    >((ref, userId) {
      final notifier = HomePeriodSelectionNotifier(
        userId: userId,
        store: ref.read(homePeriodSelectionStoreProvider),
        now: ref.read(homePeriodClockProvider),
        financialMonthStartDay: ref.read(
          homePeriodFinancialMonthStartDayProvider,
        ),
        isPreviewMode: ref.watch(
          previewModeProvider.select((mode) => mode.isActive),
        ),
      );
      ref.listen(homePeriodFinancialMonthStartDayProvider, (_, startDay) {
        // A kept-alive selection must not adopt another account's calendar.
        if (ref.read(homePeriodActiveUserIdProvider) != userId) return;
        notifier._updateFinancialMonthStartDay(startDay);
      });
      return notifier;
    });

final homePeriodDateRangeProvider =
    Provider.family<HomePeriodDateRange, String>(
  (ref, userId) {
    final selection = ref.watch(homePeriodSelectionProvider(userId));
    return resolveHomePeriodRange(
      mode: selection.mode,
      selectedDate: selection.selectedDate,
      financialMonthStartDay:
          ref.watch(homePeriodFinancialMonthStartDayProvider),
    );
  },
);
