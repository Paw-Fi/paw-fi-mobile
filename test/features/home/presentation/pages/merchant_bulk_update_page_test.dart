import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/pages/merchant_bulk_update_page.dart';
import 'package:moneko/features/home/presentation/pages/merchant_selection_page.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _space = '22222222-2222-4222-8222-222222222222';

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

class _Member extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'member', email: 'member@test.com');
}

class _LoadedMembersNotifier extends HouseholdMembersNotifier {
  _LoadedMembersNotifier(String householdId)
    : super(_MockHouseholdRepository(), householdId);

  @override
  Future<void> load() async {
    final now = DateTime(2026);
    state = AsyncValue.data([
      for (final (userId, role) in [
        ('creator', HouseholdRole.owner),
        ('member', HouseholdRole.member),
      ])
        HouseholdMember(
          id: 'membership_$userId',
          householdId: _space,
          userId: userId,
          role: role,
          joinedAt: now,
          createdAt: now,
          updatedAt: now,
        ),
    ]);
  }
}

class _FeedService extends EmptyTransactionsFeedService {
  const _FeedService(this.rows);

  final List<ExpenseEntry> rows;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    return TransactionsFeedPageResult(
      items: rows,
      hasMore: false,
      nextCursor: null,
    );
  }
}

void main() {
  final row = ExpenseEntry(
    id: '11111111-1111-4111-8111-111111111111',
    userId: 'creator',
    householdId: _space,
    date: DateTime(2026, 5, 7),
    amountCents: 1200,
    currency: 'EUR',
    category: 'food',
    merchant: 'Bäckerei',
    createdAt: DateTime(2026, 5, 7, 10),
    type: 'expense',
  );

  Future<void> pump(WidgetTester tester, List<ExpenseEntry> rows) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_Member.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          localDatabaseProvider.overrideWith((ref) async => database),
          householdMembersProvider.overrideWith(
            (ref, householdId) => _LoadedMembersNotifier(householdId),
          ),
          transactionsFeedServiceProvider.overrideWithValue(_FeedService(rows)),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MerchantBulkUpdatePage(
            scope: MerchantBulkScope(
              userId: 'member',
              householdId: _space,
              selectedCurrency: 'EUR',
              selectedCurrencies: null,
            ),
            selection: MerchantSelection.customText('Brotladen'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a payment made before its series is listed by itself', (
    tester,
  ) async {
    ExpenseEntry payment(String id, String merchant, String source) =>
        row.copyWith(
          id: id,
          merchant: merchant,
          parentRecurringId: '44444444-4444-4444-8444-444444444444',
          scheduledOccurrenceDate: row.date,
          recurringConfirmationSource: source,
        );
    await pump(tester, [
      payment('22222222-2222-4222-8222-222222222222', 'Linked', 'linked'),
      payment('33333333-3333-4333-8333-333333333333', 'Confirmed', 'user'),
      payment('55555555-5555-4555-8555-555555555555', 'Linked too', 'linked'),
    ]);

    expect(find.text('Linked'), findsOneWidget);
    expect(find.text('Linked too'), findsOneWidget);
    // Changed with its series.
    expect(find.text('Confirmed'), findsNothing);
  });

  testWidgets('a refused bulk merchant change says why and stays open', (
    tester,
  ) async {
    await pump(tester, [row]);

    await tester.tap(find.text('Bäckerei'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PrimaryAdaptiveButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('Space admin'), findsOneWidget);
    expect(find.byType(MerchantBulkUpdatePage), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Let the message go away by itself.
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });
}
