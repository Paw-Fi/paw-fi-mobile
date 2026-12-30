import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_config.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_repository.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_state.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('dashboard repository is available synchronously from injected services',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
    );
    addTearDown(container.dispose);

    expect(
      container.read(dashboardRepositoryProvider),
      isA<DashboardRepository>(),
    );
    expect(
      () => container.read(personalDashboardProvider('user-1')),
      returnsNormally,
    );
  });

  test('a layout stored by an earlier version is shown again', () async {
    String stored(String type) => jsonEncode([
          {'id': 'card', 'type': type, 'isVisible': true, 'order': 0},
        ]);
    SharedPreferences.setMockInitialValues({
      'personal_dashboard_layoutuser-1':
          stored('categoryBreakdown'),
      'personal_dashboard_layoutuser-1:customized': true,
      'household_dashboard_layout_space-1':
          stored('householdFairness'),
      'household_dashboard_layout_space-1:customized': true,
    });
    final repository =
        DashboardRepository(await SharedPreferences.getInstance());

    final personal = await repository.loadLayout('user-1', isHousehold: false);
    final space = await repository.loadLayout('space-1', isHousehold: true);
    // Its name before the card was renamed.
    expect(personal!.single.type, DashboardWidgetType.recentTransactions);
    expect(space!.single.type, DashboardWidgetType.householdFairness);
    expect(repository.isLayoutCustomized('user-1', isHousehold: false), isTrue);
    expect(repository.isLayoutCustomized('space-1', isHousehold: true), isTrue);
    expect(await repository.loadLayout('user-2', isHousehold: false), isNull);
    expect(await repository.loadLayout('user-1', isHousehold: true), isNull);
  });
}
