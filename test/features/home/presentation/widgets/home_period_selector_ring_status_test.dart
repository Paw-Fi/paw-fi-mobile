import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_selector.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

void main() {
  final colors = ThemeData.light().colorScheme;
  final loaded = PocketsState.initial().copyWith(
    isLoading: false,
    periodMonth: DateTime(2026, 10),
    totalBudget: 1000,
    aggregateTotalSpent: 250,
  );

  test('a month still loading is unknown, not 0 %', () {
    final status = homeBudgetRingStatusForPockets(
      colors,
      PocketsState.initial(),
    );
    expect(status.isUnknown, isTrue);
    expect(status.percentage, isNull);
  });

  test('a month whose read failed is unknown, not 0 %', () {
    final status = homeBudgetRingStatusForPockets(
      colors,
      PocketsState.initial().copyWith(
        isLoading: false,
        error: 'Request timed out. Please try again.',
      ),
    );
    expect(status.isUnknown, isTrue);
    expect(status.percentage, isNull);
  });

  test('a loaded month shows its spent share', () {
    final status = homeBudgetRingStatusForPockets(colors, loaded);
    expect(status.isUnknown, isFalse);
    expect(status.percentage, 25);
  });

  test('a loaded month keeps its share while a refresh fails', () {
    final status = homeBudgetRingStatusForPockets(
      colors,
      loaded.copyWith(error: 'Request timed out. Please try again.'),
    );
    expect(status.isUnknown, isFalse);
    expect(status.percentage, 25);
  });

  test('a loaded month without a budget is a real 0 %', () {
    final status = homeBudgetRingStatusForPockets(
      colors,
      loaded.copyWith(totalBudget: 0),
    );
    expect(status.isUnknown, isFalse);
    expect(status.percentage, 0);
  });
}
