import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_feature_hint_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/transaction_pocket_membership_section.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

void main() {
  final month = DateTime(2026, 12, 1);
  PocketEnvelope pocket(
    String id,
    String lineage, {
    String currency = 'USD',
    String? tracking,
  }) => PocketEnvelope(
    id: id,
    name: id,
    budgetAmountCents: 10000,
    spent: 0,
    currency: currency,
    rolloverGroupId: lineage,
    currencyTracking: tracking,
    lastUpdated: month,
  );
  final groceries = pocket('Groceries', 'g');
  final fun = pocket('Fun', 'f');
  final travelEur = pocket('Travel', 't', currency: 'EUR', tracking: 'all');
  final rentEur = pocket('Rent', 'r', currency: 'EUR');
  ExpenseEntry expense({
    String category = 'groceries',
    String currency = 'USD',
  }) => ExpenseEntry(
    id: 'e1',
    date: DateTime(2026, 12, 5),
    createdAt: month,
    amountCents: 2500,
    currency: currency,
    category: category,
  );
  PocketsState stateWith(List<PocketAssignment> assignments) =>
      PocketsState.initial().copyWith(
        saved: [groceries, fun, travelEur, rentEur],
        envelopeCategories: const {
          'Groceries': ['groceries'],
          'Fun': ['games'],
        },
        assignments: assignments,
      );

  group('single explicit Pocket picker', () {
    PocketMembershipPolicy explicit() =>
        const PocketMembershipPolicy(expenseId: 'e1', isExplicitOnly: true);
    PocketAssignment included(String pocketId) => PocketAssignment(
      expenseId: 'e1',
      pocketId: pocketId,
      state: PocketAssignmentState.include,
    );

    test('an automatically tracked expense has no explicit choice yet', () {
      final index = stateWith(const []).assignmentIndex;
      expect(explicitPocketSelection(index, 'e1'), isNull);
      // Choosing the Pocket it already matches is still an explicit choice.
      expect(pocketSelectionChanges(index, 'e1', 'g'), {
        'g': PocketAssignmentState.include,
      });
    });

    test('choosing another Pocket is one inclusion; the same one nothing', () {
      final index = PocketAssignmentIndex.from(
        [included('f')],
        policies: [explicit()],
      );
      expect(explicitPocketSelection(index, 'e1'), 'f');
      expect(pocketSelectionChanges(index, 'e1', 'f'), isEmpty);
      expect(pocketSelectionChanges(index, 'e1', 'r'), {
        'r': PocketAssignmentState.include,
      });
    });

    test('No Pocket removes the explicit inclusion', () {
      final index = PocketAssignmentIndex.from(
        [included('f')],
        policies: [explicit()],
      );
      expect(pocketSelectionChanges(index, 'e1', noPocketSelection), {
        'f': PocketAssignmentState.automatic,
      });
      final none = PocketAssignmentIndex.from(const [], policies: [explicit()]);
      expect(explicitPocketSelection(none, 'e1'), noPocketSelection);
    });

    test('data from before the rule (two Pockets) shows no single choice', () {
      final index = PocketAssignmentIndex.from(
        [included('f'), included('r')],
        policies: [explicit()],
      );
      expect(explicitPocketSelection(index, 'e1'), isNull);
      expect(pocketSelectionChanges(index, 'e1', 'f'), {
        'f': PocketAssignmentState.include,
      });
    });
  });

  test(
    'every Pocket of the cycle is offered; manual adds convert any currency',
    () {
      final offered = assignablePocketsFor(
        stateWith(const []),
        expense(),
      ).map((pocket) => pocket.id);
      expect(offered, ['Groceries', 'Fun', 'Travel', 'Rent']);
    },
  );

  testWidgets('hidden without loading Pockets while decisions are inactive', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TransactionPocketMembershipSection(expense: expense()),
          ),
        ),
      ),
    );
    expect(find.byType(InkWell), findsNothing);
    expect(find.text('Groceries'), findsNothing);
  });

  group('rows a Pocket decision can name', () {
    const seriesId = '3f1a7c52-9d4e-4b8a-a1c2-6e0f9b8d7c11';
    final admitted = stateWith(const []).copyWith(
      isLoading: false,
      features: const PocketFeatures(
        transactionAssignments: true,
        membersCapable: true,
      ),
    );

    Future<void> pumpSection(WidgetTester tester, ExpenseEntry row) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            householdScopeProvider.overrideWithValue(
              const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: {},
              ),
            ),
            financialMonthStartDayProvider.overrideWithValue(1),
            selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
            homeFilterProvider.overrideWith((ref) => HomeFilterNotifier()),
            pocketAssignmentsAvailableHintProvider.overrideWith((ref) => true),
            pocketsProvider.overrideWith(
              (ref, params) => _FakePockets(admitted),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: TransactionPocketMembershipSection(expense: row),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    ExpenseEntry row(String id) => ExpenseEntry(
      id: id,
      date: DateTime(2026, 12, 5),
      createdAt: month,
      amountCents: 2500,
      currency: 'USD',
      category: 'groceries',
    );

    testWidgets('a stored transaction shows the Pockets row', (tester) async {
      await pumpSection(tester, row('8b2d4f60-7a1c-4e3b-9f5d-2c1e0a9b8d33'));
      expect(find.byKey(const ValueKey('pockets-visible')), findsOneWidget);
    });

    testWidgets('a projected recurring row hides the Pockets row', (
      tester,
    ) async {
      await pumpSection(
        tester,
        row(buildProjectedRecurringExpenseId(seriesId, DateTime(2026, 12, 5))),
      );
      expect(find.byKey(const ValueKey('pockets-visible')), findsNothing);
      expect(find.byKey(const ValueKey('pockets-hidden')), findsOneWidget);
    });
  });

  testWidgets(
    'the Pocket picker scrolls many Pockets on a small screen and keeps Done reachable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final many = [
        for (var index = 0; index < 18; index++)
          pocket('Pocket $index', 'lineage-$index'),
      ];
      final admitted = PocketsState.initial().copyWith(
        saved: many,
        isLoading: false,
        features: const PocketFeatures(
          transactionAssignments: true,
          membersCapable: true,
        ),
      );
      final row = ExpenseEntry(
        id: '8b2d4f60-7a1c-4e3b-9f5d-2c1e0a9b8d33',
        date: DateTime(2026, 12, 5),
        createdAt: month,
        amountCents: 2500,
        currency: 'USD',
        category: 'groceries',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            householdScopeProvider.overrideWithValue(
              const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: {},
              ),
            ),
            financialMonthStartDayProvider.overrideWithValue(1),
            selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
            homeFilterProvider.overrideWith((ref) => HomeFilterNotifier()),
            pocketAssignmentsAvailableHintProvider.overrideWith((ref) => true),
            pocketsProvider.overrideWith(
              (ref, params) => _FakePockets(admitted),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: TransactionPocketMembershipSection(expense: row),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('pockets-visible')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final screen = tester.getRect(find.byType(Scaffold).first);
      final done = find.widgetWithText(PrimaryAdaptiveButton, 'Done');
      expect(done, findsOneWidget);
      expect(screen.contains(tester.getRect(done).bottomCenter), isTrue);

      final last = find.text('Pocket 17');
      await tester.dragUntilVisible(
        last,
        find.byKey(const ValueKey('pocket-picker-list')),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      expect(screen.contains(tester.getCenter(last)), isTrue);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.ancestor(of: last, matching: find.byType(Row)).first,
          matching: find.byIcon(Icons.radio_button_checked_rounded),
        ),
        findsOneWidget,
      );
      expect(screen.contains(tester.getRect(done).bottomCenter), isTrue);
    },
  );
}

class _FakePockets extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _FakePockets(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
