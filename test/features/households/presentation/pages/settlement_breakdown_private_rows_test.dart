import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/presentation/pages/settlement_calculation_breakdown_page.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';

const _householdId = '00000000-0000-0000-0000-000000000001';

SettlementBreakdownRowV2 _privateRow({int amountCents = 4000}) =>
    SettlementBreakdownRowV2(
      direction: SettlementBreakdownDirectionV2.youOwe,
      splitGroupId: 'group-private',
      splitLineId: 'line-private',
      expenseDate: DateTime.utc(2025, 12, 2),
      totalAmountCents: amountCents,
      remainingAmountCents: amountCents,
    );

SettlementBreakdownRowV2 _visibleRow({
  required String id,
  required int totalCents,
  required int shareCents,
}) => SettlementBreakdownRowV2(
  direction: SettlementBreakdownDirectionV2.theyOweYou,
  expenseId: id,
  splitGroupId: 'group-$id',
  splitLineId: 'line-$id',
  expenseDate: DateTime.utc(2025, 12, 1),
  expenseDescription: id,
  expenseCategory: 'groceries',
  expenseRawText: id,
  expenseType: 'expense',
  totalAmountCents: totalCents,
  remainingAmountCents: shareCents,
);

Future<void> _pumpPage(
  WidgetTester tester,
  SettlementCalculationV3 calculation,
) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        cachedHouseholdExpensesProvider.overrideWith(
          (ref, params) async => const <ExpenseEntry>[],
        ),
        householdSettlementCalculationV3Provider.overrideWith(
          (ref, params) async => calculation,
        ),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettlementCalculationBreakdownPage(
          householdId: _householdId,
          currentUserId: 'me',
          memberUserId: 'owner',
          memberDisplayName: 'Alex',
          currencyCode: 'CAD',
          netCents: 0,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 220));
}

TransactionListTile _tileFor(WidgetTester tester, String title) =>
    tester.widget<TransactionListTile>(
      find.ancestor(
        of: find.text(title),
        matching: find.byType(TransactionListTile),
      ),
    );

void main() {
  testWidgets(
    'a private row shows a neutral label, its day and the share only',
    (tester) async {
      await _pumpPage(
        tester,
        SettlementCalculationV3(netCents: 4000, rows: [_privateRow()]),
      );

      expect(find.text('Private transaction'), findsOneWidget);
      expect(find.text('Dec 2, 2025'), findsOneWidget);
      expect(find.text(r'-C$40'), findsOneWidget);
      expect(find.textContaining('of '), findsNothing);
      final tile = _tileFor(tester, 'Private transaction');
      expect(tile.date, isNull, reason: 'no time of day is shown');
      expect(tile.onTap, isNull, reason: 'there is no transaction to open');
    },
  );

  testWidgets('"of total" appears only when the total differs from the share', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      SettlementCalculationV3(
        netCents: -4500,
        rows: [
          _visibleRow(id: 'Dinner', totalCents: 9000, shareCents: 3000),
          _visibleRow(id: 'Taxi', totalCents: 1500, shareCents: 1500),
        ],
      ),
    );

    expect(find.text(r'of C$90'), findsOneWidget);
    expect(find.text(r'of C$15'), findsNothing);
    expect(_tileFor(tester, 'Dinner').trailingWidget, isNotNull);
    expect(_tileFor(tester, 'Taxi').trailingWidget, isNull);
  });
}
