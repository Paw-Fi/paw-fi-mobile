import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/pages/category_details_page.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _userId = 'user_1';
const _recurringId = '22222222-2222-4222-8222-222222222222';

class _MockAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: 'test@example.com');
}

class _ProjectedRowFeedService extends EmptyTransactionsFeedService {
  const _ProjectedRowFeedService(this.row);

  final ExpenseEntry row;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    return TransactionsFeedPageResult(
      items: [row],
      hasMore: false,
      nextCursor: null,
    );
  }
}

void main() {
  late MonekoDatabase database;
  late List<(TransactionDetailsSheetKind, RecurringTransaction?)> opened;

  setUp(() {
    database = MonekoDatabase.inMemory();
    opened = [];
    debugTransactionDetailsSheetOpener = (kind, recurring) async {
      opened.add((kind, recurring));
      return false;
    };
  });

  tearDown(() async {
    debugTransactionDetailsSheetOpener = null;
    await database.close();
  });

  testWidgets('tapping a projected recurring row opens its recurring editor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final date = DateTime(2025, 1, 10);
    await database.upsertTransactions([
      ExpenseEntry(
        id: _recurringId,
        userId: _userId,
        date: date,
        amountCents: 2500,
        currency: 'USD',
        type: 'expense',
        category: 'groceries',
        rawText: 'Veg box',
        createdAt: date,
        isRecurring: true,
        recurrenceRuleJson: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: date,
        ).toJson(),
      ),
    ]);
    final projected = ExpenseEntry(
      id: buildProjectedRecurringExpenseId(_recurringId, date),
      userId: _userId,
      date: date,
      amountCents: 2500,
      currency: 'USD',
      type: 'expense',
      category: 'groceries',
      rawText: 'Veg box',
      createdAt: date,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_MockAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          localDatabaseProvider.overrideWith((ref) async => database),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
          transactionsFeedServiceProvider.overrideWithValue(
            _ProjectedRowFeedService(projected),
          ),
        ],
        child: const MaterialApp(
          home: CategoryDetailsPage(
            categoryKey: 'groceries',
            initialDateFilter: DateRangeFilter.allTime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byType(TransactionListTile);
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      for (var index = 0; index < 10; index++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();

    expect(opened, hasLength(1));
    expect(opened.single.$1, TransactionDetailsSheetKind.recurringEditor);
    expect(opened.single.$2?.id, _recurringId);
  });
}
