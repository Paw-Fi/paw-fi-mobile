import 'dart:convert';

import 'package:flutter/foundation.dart' as foundation;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

import 'dashboard_config.dart';
import 'dashboard_layout_defaults.dart';
import 'dashboard_repository.dart';

// ============================================================================
// REPOSITORY PROVIDER
// ============================================================================

final dashboardRepositoryProvider = Provider<DashboardRepository>((ref) {
  return DashboardRepository(ref.watch(sharedPreferencesProvider));
});

// ============================================================================
// EDIT MODE STATE
// ============================================================================

final isEditModeProvider = StateProvider<bool>((ref) => false);

bool _dashboardLayoutsMatch(
    List<DashboardWidgetConfig>? saved, List<DashboardWidgetConfig> resolved) {
  if (saved == null) return false;
  return foundation.listEquals(
    saved.map((config) => jsonEncode(config.toJson())).toList(),
    resolved.map((config) => jsonEncode(config.toJson())).toList(),
  );
}

// ============================================================================
// DASHBOARD CONTROLLER
// ============================================================================

/// The cards of Home: Personal of the user [_id], or the Space [_id].
class DashboardLayoutController
    extends StateNotifier<AsyncValue<List<DashboardWidgetConfig>>> {
  final DashboardRepository _repository;
  final String _id;
  final bool _isHousehold;

  DashboardLayoutController(
    this._repository,
    this._id, {
    required bool isHousehold,
  })  : _isHousehold = isHousehold,
        super(const AsyncValue.loading()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final saved =
          await _repository.loadLayout(_id, isHousehold: _isHousehold);
      if (!mounted) return;
      final configs = resolveDashboardLayout(
        saved,
        isHousehold: _isHousehold,
        isCustomized:
            _repository.isLayoutCustomized(_id, isHousehold: _isHousehold),
      );
      state = AsyncValue.data(configs);
      // Defaults and automatic migrations are not user customization.
      if (!_dashboardLayoutsMatch(saved, configs)) {
        await _repository.saveLayout(_id, configs, isHousehold: _isHousehold);
      }
    } catch (e, st) {
      if (!mounted) return;
      // A persistence error must not hide an already resolved layout.
      if (!state.hasValue) state = AsyncValue.error(e, st);
    }
  }

  Future<void> save(List<DashboardWidgetConfig> configs) async {
    if (!mounted) return;
    state = AsyncValue.data(configs);
    await _repository.markLayoutCustomized(_id, isHousehold: _isHousehold);
    await _repository.saveLayout(_id, configs, isHousehold: _isHousehold);
  }

  void toggleVisibility(String id) {
    state.whenData((configs) {
      final newConfigs = configs.map((c) {
        if (c.id == id) return c.copyWith(isVisible: !c.isVisible);
        return c;
      }).toList();
      save(newConfigs);
    });
  }

  void updateConfig(String id,
      {DateRangeFilter? dateRange,
      DashboardWidgetViewMode? viewMode,
      DateTime? start,
      DateTime? end}) {
    state.whenData((configs) {
      final newConfigs = configs.map((c) {
        if (c.id == id) {
          return c.copyWith(
            dateRange: dateRange,
            viewMode: viewMode,
            customStartDate: start,
            customEndDate: end,
          );
        }
        return c;
      }).toList();
      save(newConfigs);
    });
  }

  void reorder(int oldIndex, int newIndex) {
    state.whenData((configs) {
      if (oldIndex < newIndex) {
        newIndex -= 1;
      }
      final reorderedConfigs = List<DashboardWidgetConfig>.from(configs);
      final item = reorderedConfigs.removeAt(oldIndex);
      reorderedConfigs.insert(newIndex, item);

      // Update order index in objects
      final reordered = reorderedConfigs.asMap().entries.map((e) {
        return e.value.copyWith(order: e.key);
      }).toList();

      save(reordered);
    });
  }
}

final personalDashboardProvider = StateNotifierProvider.family<
    DashboardLayoutController,
    AsyncValue<List<DashboardWidgetConfig>>,
    String>((ref, userId) {
  final repo = ref.watch(dashboardRepositoryProvider);
  return DashboardLayoutController(repo, userId, isHousehold: false);
});

final householdDashboardProvider = StateNotifierProvider.family<
    DashboardLayoutController,
    AsyncValue<List<DashboardWidgetConfig>>,
    String>((ref, householdId) {
  final repo = ref.watch(dashboardRepositoryProvider);
  return DashboardLayoutController(repo, householdId, isHousehold: true);
});
