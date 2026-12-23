import 'package:flutter_test/flutter_test.dart';

import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';

void main() {
  test('projects historical cadence and native terms, then current terms', () {
    final rule = RecurrenceRule.fromJson({
      'frequency': 'monthly',
      'anchor_date': '2026-01-20',
      'effective_terms': [
        {
          'through_date': '2026-02-28',
          'amount_cents': 1250,
          'currency': 'EUR',
          'category': 'housing',
          'account_id': null,
          'recurrence_rule': {
            'frequency': 'monthly',
            'anchor_date': '2026-01-31',
          },
        },
      ],
    });
    final transaction = RecurringTransaction(
      id: 'changed-terms',
      date: DateTime(2026, 1, 20),
      category: 'utilities',
      accountId: 'usd-wallet',
      amount: 25,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule.fromJson(rule.copyWith().toJson()),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 1, 1),
    );

    List<ExpenseEntry> project(List<String> currencies) =>
        projectRecurringTransactionsAsExpenseEntries(
          recurringTransactions: [transaction],
          rangeStart: DateTime(2026, 2, 1),
          rangeEnd: DateTime(2026, 3, 31),
          selectedCurrencies: currencies,
          includeUnconfirmedOccurrences: true,
        );
    final rows = project(['EUR', 'USD']);
    expect(rows.map((row) => row.date), [
      DateTime(2026, 2, 28),
      DateTime(2026, 3, 20),
    ]);
    expect(rows.map((row) => row.amountCents), [1250, 2500]);
    expect(rows.map((row) => row.currency), ['EUR', 'USD']);
    expect(rows.map((row) => row.category), ['housing', 'utilities']);
    expect(rows.map((row) => row.walletId), [null, 'usd-wallet']);
    expect(project(['EUR']).single.date, DateTime(2026, 2, 28));
  });

  test('marks a materialized recurring occurrence as recurring', () {
    final occurrence = ExpenseEntry(
      id: 'actual-occurrence',
      date: DateTime(2026, 8, 23),
      createdAt: DateTime(2026, 8, 23),
      amountCents: 1000,
      parentRecurringId: 'recurring-template',
      scheduledOccurrenceDate: DateTime(2026, 8, 26),
    );

    expect(shouldShowRecurringChipForExpense(occurrence), isTrue);
  });

  test(
    'projects occurrences for a series that ended after the selected period',
    () {
      final transaction = RecurringTransaction(
        id: 'ended-rent',
        date: DateTime(2026, 1, 10),
        category: 'housing',
        description: 'Ended rent',
        amount: 900,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 1, 10),
          endDate: DateTime(2026, 6, 30),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 1, 1),
      );

      final projected = projectRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [transaction],
        rangeStart: DateTime(2026, 6, 1),
        rangeEnd: DateTime(2026, 6, 30),
        selectedCurrency: 'USD',
        includeUnconfirmedOccurrences: true,
      );

      expect(projected.map((entry) => entry.date), [DateTime(2026, 6, 10)]);
    },
  );

  test('projects biweekly occurrences every 14 days', () {
    final transaction = RecurringTransaction(
      id: 'biweekly-pay',
      date: DateTime(2026, 5, 29),
      category: 'income',
      amount: 1000,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'biweekly',
        anchorDate: DateTime(2026, 5, 29),
      ),
      type: 'income',
      attachments: const [],
      createdAt: DateTime(2026, 5, 1),
    );

    final projected = projectRecurringTransactionsAsExpenseEntries(
      recurringTransactions: [transaction],
      rangeStart: DateTime(2026, 6, 1),
      rangeEnd: DateTime(2026, 6, 30),
      selectedCurrency: 'USD',
      includeUnconfirmedOccurrences: true,
    );

    expect(projected.map((entry) => entry.date), [
      DateTime(2026, 6, 12),
      DateTime(2026, 6, 26),
    ]);
  });

  test('projected occurrences preserve analytics classification', () {
    final transaction = RecurringTransaction(
      id: 'cash-movement',
      date: DateTime(2026, 6, 5),
      category: 'transfer',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 6, 5),
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 6, 1),
      analyticsClass: 'cash_movement',
      analyticsIsFinal: true,
      analyticsSpendingMultiplier: 0,
      analyticsCountsTowardIncome: false,
    );

    final projected = projectRecurringTransactionsAsExpenseEntries(
      recurringTransactions: [transaction],
      rangeStart: DateTime(2026, 6, 1),
      rangeEnd: DateTime(2026, 6, 30),
      includeUnconfirmedOccurrences: true,
    );

    expect(projected.single.analyticsClass, 'cash_movement');
    expect(projected.single.effectiveSpendingMultiplier, 0);
    expect(projected.single.countsTowardIncome, isFalse);
  });

  test(
    'projects every 6 month recurring transactions and preserves source id',
    () {
      final transaction = RecurringTransaction(
        id: 'rec_source',
        date: DateTime(2026, 1, 10),
        category: 'insurance',
        description: 'Insurance renewal',
        amount: 120.0,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 1, 10),
          interval: 6,
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 1, 1),
      );

      final projected = projectRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [transaction],
        rangeStart: DateTime(2026, 7, 1),
        rangeEnd: DateTime(2026, 7, 31),
        selectedCurrency: 'USD',
        includeUnconfirmedOccurrences: true,
      );

      expect(projected, hasLength(1));
      expect(projected.single.date, DateTime(2026, 7, 10));
      expect(
        extractRecurringTransactionIdFromProjectedExpenseId(
          projected.single.id,
        ),
        'rec_source',
      );
    },
  );

  test(
    'projects only upcoming recurring expense occurrences for current month',
    () {
      final recurringExpense = RecurringTransaction(
        id: 'rent',
        date: DateTime(2026, 3, 28),
        category: 'housing',
        description: 'Flat rent',
        amount: 950.0,
        currency: 'GBP',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 1, 28),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 1, 1),
      );
      final recurringIncome = RecurringTransaction(
        id: 'salary',
        date: DateTime(2026, 3, 25),
        category: 'income',
        description: 'Salary',
        amount: 2500.0,
        currency: 'GBP',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 1, 25),
        ),
        type: 'income',
        attachments: const [],
        createdAt: DateTime(2026, 1, 1),
      );

      final projected = projectUpcomingRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [recurringExpense, recurringIncome],
        monthStart: DateTime(2026, 3, 1),
        now: DateTime(2026, 3, 20),
        selectedCurrency: 'GBP',
      );

      expect(projected, hasLength(1));
      expect(
        projected.single.id,
        buildProjectedRecurringExpenseId('rent', DateTime(2026, 3, 28)),
      );
      expect(projected.single.amountCents, 95000);
    },
  );

  test(
    'projects upcoming recurring expenses inside the current financial cycle',
    () {
      final inCycleExpense = RecurringTransaction(
        id: 'rent',
        date: DateTime(2026, 8, 10),
        category: 'housing',
        description: 'Flat rent',
        amount: 950.0,
        currency: 'GBP',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 8, 10),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 1, 1),
      );
      final nextCycleExpense = RecurringTransaction(
        id: 'loan',
        date: DateTime(2026, 8, 25),
        category: 'debt',
        description: 'Loan payment',
        amount: 200.0,
        currency: 'GBP',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 8, 25),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 1, 1),
      );

      final projected = projectUpcomingRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [inCycleExpense, nextCycleExpense],
        monthStart: DateTime(2026, 7, 1),
        now: DateTime(2026, 8, 10),
        financialMonthStartDay: 25,
        selectedCurrency: 'GBP',
      );

      expect(projected, hasLength(1));
      expect(
        projected.single.id,
        buildProjectedRecurringExpenseId('rent', DateTime(2026, 8, 10)),
      );
    },
  );

  test('does not project future recurring spending for past months', () {
    final transaction = RecurringTransaction(
      id: 'rent',
      date: DateTime(2026, 2, 28),
      category: 'housing',
      description: 'Flat rent',
      amount: 950.0,
      currency: 'GBP',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 1, 28),
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 1, 1),
    );

    final projected = projectUpcomingRecurringTransactionsAsExpenseEntries(
      recurringTransactions: [transaction],
      monthStart: DateTime(2026, 2, 1),
      now: DateTime(2026, 3, 20),
      selectedCurrency: 'GBP',
    );

    expect(projected, isEmpty);
  });

  test(
    'projects overdue current-month recurring occurrence when anchor day already passed',
    () {
      final transaction = RecurringTransaction(
        id: 'utilities',
        date: DateTime(2026, 4, 1),
        category: 'utilities',
        description: 'Monthly utilities',
        amount: 120.0,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 4, 1),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 4, 3),
      );

      final projected = projectUpcomingRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [transaction],
        monthStart: DateTime(2026, 4, 1),
        now: DateTime(2026, 4, 3),
        selectedCurrency: 'USD',
      );

      expect(projected, hasLength(1));
      expect(
        projected.single.id,
        buildProjectedRecurringExpenseId('utilities', DateTime(2026, 4, 1)),
      );
      expect(projected.single.amountCents, 12000);
    },
  );

  test(
    'dedupes projected recurring entries when actual expense already exists',
    () {
      final projected = ExpenseEntry(
        id: buildProjectedRecurringExpenseId('rent', DateTime(2026, 3, 28)),
        userId: 'user_1',
        date: DateTime(2026, 3, 28),
        amountCents: 95000,
        currency: 'GBP',
        category: 'housing',
        createdAt: DateTime(2026, 3, 20),
        rawText: 'Flat rent',
        type: 'expense',
      );
      final actual = ExpenseEntry(
        id: 'actual_rent_payment',
        userId: 'user_1',
        date: DateTime(2026, 3, 28),
        amountCents: 95000,
        currency: 'GBP',
        category: 'housing',
        createdAt: DateTime(2026, 3, 28),
        rawText: 'Flat rent',
        type: 'expense',
      );

      final deduped = dedupeProjectedRecurringExpenseEntries(
        projectedExpenses: [projected],
        actualExpenses: [actual],
      );

      expect(deduped, isEmpty);
    },
  );

  test(
    'mergeActualExpensesWithProjectedRecurring counts only overdue occurrences when future entries are disabled',
    () {
      final overdue = RecurringTransaction(
        id: 'rent',
        date: DateTime(2026, 4, 10),
        category: 'housing',
        description: 'Rent',
        amount: 950.0,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 4, 10),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 4, 1),
      );
      final upcoming = RecurringTransaction(
        id: 'internet',
        date: DateTime(2026, 4, 25),
        category: 'bills',
        description: 'Internet',
        amount: 50.0,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 4, 25),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 4, 1),
      );

      final merged = mergeActualExpensesWithProjectedRecurring(
        actualExpenses: const [],
        recurringTransactions: [overdue, upcoming],
        rangeStart: DateTime(2026, 4, 1),
        rangeEnd: DateTime(2026, 4, 30),
        selectedCurrency: 'USD',
        includeFutureOccurrences: false,
        includeUnconfirmedOccurrences: true,
        now: DateTime(2026, 4, 15),
      );

      expect(merged, hasLength(1));
      expect(
        merged.single.id,
        buildProjectedRecurringExpenseId('rent', DateTime(2026, 4, 10)),
      );
    },
  );

  test(
    'mergeActualExpensesWithProjectedRecurring keeps actual recurring rows and dedupes matching projections',
    () {
      final recurring = RecurringTransaction(
        id: 'rent',
        userId: 'user_1',
        date: DateTime(2026, 4, 10),
        category: 'housing',
        description: 'Rent',
        amount: 950.0,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 4, 10),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 4, 1),
      );
      final actualRecurringExpense = ExpenseEntry(
        id: 'expense_1',
        userId: 'user_1',
        date: DateTime(2026, 4, 10),
        amountCents: 95000,
        currency: 'USD',
        category: 'housing',
        createdAt: DateTime(2026, 4, 10),
        rawText: 'Rent',
        type: 'expense',
        isRecurring: true,
      );

      final merged = mergeActualExpensesWithProjectedRecurring(
        actualExpenses: [actualRecurringExpense],
        recurringTransactions: [recurring],
        rangeStart: DateTime(2026, 4, 1),
        rangeEnd: DateTime(2026, 4, 30),
        selectedCurrency: 'USD',
        includeFutureOccurrences: false,
        now: DateTime(2026, 4, 15),
      );

      expect(merged, hasLength(1));
      expect(merged.single.id, actualRecurringExpense.id);
      expect(merged.single.isRecurring, isTrue);
    },
  );

  test(
    'mergeActualExpensesWithProjectedRecurring does not count future-dated actual recurring rows before they are due',
    () {
      final actualFutureRecurringExpense = ExpenseEntry(
        id: 'expense_future',
        userId: 'user_1',
        date: DateTime(2026, 4, 25),
        amountCents: 95000,
        currency: 'USD',
        category: 'housing',
        createdAt: DateTime(2026, 4, 1),
        rawText: 'Rent',
        type: 'expense',
        isRecurring: true,
      );

      final merged = mergeActualExpensesWithProjectedRecurring(
        actualExpenses: [actualFutureRecurringExpense],
        recurringTransactions: const [],
        rangeStart: DateTime(2026, 4, 1),
        rangeEnd: DateTime(2026, 4, 30),
        selectedCurrency: 'USD',
        includeFutureOccurrences: false,
        now: DateTime(2026, 4, 15),
      );

      expect(merged, isEmpty);
    },
  );

  test(
    'dedupes projected recurring income entries when actual income already exists',
    () {
      final projectedIncome = ExpenseEntry(
        id: buildProjectedRecurringExpenseId('salary', DateTime(2026, 4, 10)),
        userId: 'user_1',
        date: DateTime(2026, 4, 10),
        amountCents: 250000,
        currency: 'USD',
        category: 'income',
        createdAt: DateTime(2026, 4, 1),
        rawText: 'Salary',
        type: 'income',
      );
      final actualIncome = ExpenseEntry(
        id: 'income_1',
        userId: 'user_1',
        date: DateTime(2026, 4, 10),
        amountCents: 250000,
        currency: 'USD',
        category: 'income',
        createdAt: DateTime(2026, 4, 10),
        rawText: 'Salary',
        type: 'income',
        isRecurring: true,
      );

      final deduped = dedupeProjectedRecurringExpenseEntries(
        projectedExpenses: [projectedIncome],
        actualExpenses: [actualIncome],
      );

      expect(deduped, isEmpty);
    },
  );

  test(
    'mergeActualExpensesWithProjectedRecurring includes personal monthly anchor-day occurrence through today',
    () {
      final recurring = RecurringTransaction(
        id: 'personal-rent',
        userId: 'user_1',
        date: DateTime(2026, 1, 12),
        category: 'rent',
        description: '',
        amount: 12000.0,
        currency: 'INR',
        ownerType: 'me',
        privacyScope: 'full',
        householdId: null,
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 1, 12),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 1, 12),
      );

      final merged = mergeActualExpensesWithProjectedRecurring(
        actualExpenses: const [],
        recurringTransactions: [recurring],
        rangeStart: DateTime(2026, 4, 1),
        rangeEnd: DateTime(2026, 4, 30),
        selectedCurrency: 'INR',
        includeFutureOccurrences: false,
        includeUnconfirmedOccurrences: true,
        now: DateTime(2026, 4, 15),
      );

      expect(merged, hasLength(1));
      expect(merged.single.date, DateTime(2026, 4, 12));
      expect(
        extractRecurringTransactionIdFromProjectedExpenseId(merged.single.id),
        'personal-rent',
      );
    },
  );

  test(
    'mergeActualExpensesWithProjectedRecurring dedupes household monthly anchor-day projection when actual exists',
    () {
      final recurring = RecurringTransaction(
        id: 'household-rent',
        userId: 'user_1',
        date: DateTime(2026, 3, 10),
        category: 'rent',
        description: '',
        amount: 12000.0,
        currency: 'INR',
        ownerType: 'me',
        privacyScope: 'full',
        householdId: 'house-1',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 3, 10),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 3, 10),
      );
      final actual = ExpenseEntry(
        id: 'actual-house-rent',
        userId: 'user_1',
        householdId: 'house-1',
        date: DateTime(2026, 4, 10),
        amountCents: 1200000,
        currency: 'INR',
        category: 'rent',
        rawText: '',
        type: 'expense',
        createdAt: DateTime(2026, 4, 10),
        isRecurring: true,
      );

      final merged = mergeActualExpensesWithProjectedRecurring(
        actualExpenses: [actual],
        recurringTransactions: [recurring],
        rangeStart: DateTime(2026, 4, 1),
        rangeEnd: DateTime(2026, 4, 30),
        selectedCurrency: 'INR',
        includeFutureOccurrences: false,
        now: DateTime(2026, 4, 15),
      );

      expect(merged, hasLength(1));
      expect(merged.single.id, 'actual-house-rent');
    },
  );

  test(
    'does not collapse distinct recurring expenses that share date and amount',
    () {
      final projected = ExpenseEntry(
        id: buildProjectedRecurringExpenseId('internet', DateTime(2026, 3, 28)),
        userId: 'user_1',
        householdId: 'household_1',
        date: DateTime(2026, 3, 28),
        amountCents: 5000,
        currency: 'GBP',
        category: 'bills',
        createdAt: DateTime(2026, 3, 20),
        rawText: 'Internet',
        type: 'expense',
      );
      final actual = ExpenseEntry(
        id: 'actual_phone_bill',
        userId: 'user_1',
        householdId: 'household_1',
        date: DateTime(2026, 3, 28),
        amountCents: 5000,
        currency: 'GBP',
        category: 'bills',
        createdAt: DateTime(2026, 3, 28),
        rawText: 'Phone',
        type: 'expense',
      );

      final deduped = dedupeProjectedRecurringExpenseEntries(
        projectedExpenses: [projected],
        actualExpenses: [actual],
      );

      expect(deduped, hasLength(1));
      expect(deduped.single.id, projected.id);
    },
  );

  test('parent recurring link replaces projection despite edited metadata', () {
    final projected = ExpenseEntry(
      id: buildProjectedRecurringExpenseId(
        'rent-series',
        DateTime(2026, 6, 10),
      ),
      userId: 'user_1',
      date: DateTime(2026, 6, 10),
      amountCents: 95000,
      currency: 'USD',
      category: 'housing',
      createdAt: DateTime(2026, 6, 1),
      rawText: 'Projected rent',
      type: 'expense',
    );
    final actual = ExpenseEntry(
      id: 'actual-rent',
      parentRecurringId: 'rent-series',
      userId: 'user_1',
      date: DateTime(2026, 6, 10),
      amountCents: 97500,
      currency: 'USD',
      category: 'rent',
      createdAt: DateTime(2026, 6, 10),
      rawText: 'Rent with fee',
      type: 'expense',
    );

    final deduped = dedupeProjectedRecurringExpenseEntries(
      projectedExpenses: [projected],
      actualExpenses: [actual],
    );

    expect(deduped, isEmpty);
  });

  test('linked actual on the scheduled date replaces only that projection', () {
    final scheduledDate = DateTime(2026, 8, 10);
    final matchingProjection = ExpenseEntry(
      id: buildProjectedRecurringExpenseId('rent-series', scheduledDate),
      userId: 'user_1',
      date: scheduledDate,
      amountCents: 95000,
      currency: 'USD',
      category: 'housing',
      createdAt: DateTime(2026, 8, 1),
      type: 'expense',
    );
    final laterProjection = ExpenseEntry(
      id: buildProjectedRecurringExpenseId(
        'rent-series',
        DateTime(2026, 9, 10),
      ),
      userId: 'user_1',
      date: DateTime(2026, 9, 10),
      amountCents: 95000,
      currency: 'USD',
      category: 'housing',
      createdAt: DateTime(2026, 8, 1),
      type: 'expense',
    );
    final actual = ExpenseEntry(
      id: 'actual-rent-august',
      parentRecurringId: 'rent-series',
      userId: 'user_1',
      date: scheduledDate,
      amountCents: 95000,
      currency: 'USD',
      category: 'housing',
      createdAt: scheduledDate,
      type: 'expense',
    );

    final deduped = dedupeProjectedRecurringExpenseEntries(
      projectedExpenses: [matchingProjection, laterProjection],
      actualExpenses: [actual],
    );

    expect(deduped, [laterProjection]);
  });

  test(
    'linked actual replaces its scheduled projection when paid date moves',
    () {
      final scheduledDate = DateTime(2026, 8, 10);
      final projection = ExpenseEntry(
        id: buildProjectedRecurringExpenseId('rent-series', scheduledDate),
        userId: 'user_1',
        date: scheduledDate,
        amountCents: 95000,
        currency: 'USD',
        category: 'housing',
        createdAt: DateTime(2026, 8, 1),
        type: 'expense',
      );
      final movedActual = ExpenseEntry(
        id: 'actual-rent-paid-late',
        parentRecurringId: 'rent-series',
        scheduledOccurrenceDate: scheduledDate,
        userId: 'user_1',
        date: DateTime(2026, 8, 13),
        amountCents: 95000,
        currency: 'USD',
        category: 'housing',
        createdAt: DateTime(2026, 8, 13),
        type: 'expense',
      );

      final deduped = dedupeProjectedRecurringExpenseEntries(
        projectedExpenses: [projection],
        actualExpenses: [movedActual],
      );

      expect(deduped, isEmpty);
    },
  );

  test('linked actual does not fuzzy-match a different occurrence', () {
    final augustProjection = ExpenseEntry(
      id: buildProjectedRecurringExpenseId(
        'rent-series',
        DateTime(2026, 8, 10),
      ),
      userId: 'user_1',
      date: DateTime(2026, 8, 10),
      amountCents: 95000,
      currency: 'USD',
      category: 'housing',
      createdAt: DateTime(2026, 8, 1),
      rawText: 'Rent',
      type: 'expense',
    );
    final actual = ExpenseEntry(
      id: 'actual-rent-september',
      parentRecurringId: 'rent-series',
      scheduledOccurrenceDate: DateTime(2026, 9, 10),
      userId: 'user_1',
      date: DateTime(2026, 8, 10),
      amountCents: 95000,
      currency: 'USD',
      category: 'housing',
      createdAt: DateTime(2026, 8, 10),
      rawText: 'Rent',
      type: 'expense',
    );

    final deduped = dedupeProjectedRecurringExpenseEntries(
      projectedExpenses: [augustProjection],
      actualExpenses: [actual],
    );

    expect(deduped, [augustProjection]);
  });

  test(
    'counts a confirmed occurrence in the period it was paid',
    () {
      final recurring = RecurringTransaction(
        id: 'rent-series',
        userId: 'user_1',
        date: DateTime(2026, 8, 10),
        category: 'housing',
        description: 'Rent',
        amount: 950,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 8, 10),
        ),
        type: 'expense',
        attachments: const [],
        createdAt: DateTime(2026, 8, 1),
      );
      final movedActual = ExpenseEntry(
        id: 'actual-rent-paid-late',
        parentRecurringId: 'rent-series',
        scheduledOccurrenceDate: DateTime(2026, 8, 10),
        userId: 'user_1',
        date: DateTime(2026, 9, 2),
        amountCents: 95000,
        currency: 'USD',
        category: 'housing',
        createdAt: DateTime(2026, 9, 2),
        type: 'expense',
      );

      List<ExpenseEntry> merge(DateTime from, DateTime to) =>
          mergeActualExpensesWithProjectedRecurring(
            actualExpenses: [movedActual],
            recurringTransactions: [recurring],
            rangeStart: from,
            rangeEnd: to,
            selectedCurrency: 'USD',
          );

      // The due month shows neither the payment nor its open slot.
      expect(merge(DateTime(2026, 8), DateTime(2026, 8, 31)), isEmpty);
      final paid = merge(DateTime(2026, 9), DateTime(2026, 9, 30));
      expect(paid.single.id, 'actual-rent-paid-late');
      expect(paid.single.amountCents, 95000);
    },
  );

  test(
    'linked actual replacement ignores changed amount, merchant, and wallet',
    () {
      final scheduledDate = DateTime(2026, 8, 10);
      final projection = ExpenseEntry(
        id: buildProjectedRecurringExpenseId('rent-series', scheduledDate),
        userId: 'user_1',
        date: scheduledDate,
        amountCents: 95000,
        currency: 'USD',
        category: 'housing',
        merchant: 'Original landlord',
        walletId: 'wallet-original',
        createdAt: DateTime(2026, 8, 1),
        type: 'expense',
      );
      final actual = ExpenseEntry(
        id: 'actual-rent-with-fee',
        parentRecurringId: 'rent-series',
        userId: 'user_1',
        date: scheduledDate,
        amountCents: 97500,
        currency: 'USD',
        category: 'housing',
        merchant: 'Replacement landlord',
        walletId: 'wallet-replacement',
        createdAt: scheduledDate,
        type: 'expense',
      );

      final deduped = dedupeProjectedRecurringExpenseEntries(
        projectedExpenses: [projection],
        actualExpenses: [actual],
      );

      expect(deduped, isEmpty);
    },
  );

  test(
    'confirmed occurrence suppression replaces a legacy feed row projection',
    () {
      final scheduledDate = DateTime(2026, 8, 10);
      final projection = ExpenseEntry(
        id: buildProjectedRecurringExpenseId('income-series', scheduledDate),
        userId: 'user_1',
        date: scheduledDate,
        amountCents: 500000,
        currency: 'USD',
        category: 'income',
        createdAt: scheduledDate,
        type: 'income',
      );
      // Older cached feed rows can lack recurrence columns even though the
      // occurrence ledger already identifies the materialized transaction.
      final legacyFeedRow = ExpenseEntry(
        id: 'actual-income',
        userId: 'user_1',
        date: scheduledDate,
        amountCents: 485000,
        currency: 'USD',
        category: 'income',
        createdAt: scheduledDate,
        type: 'income',
      );

      final deduped = dedupeProjectedRecurringExpenseEntries(
        projectedExpenses: [projection],
        actualExpenses: [
          legacyFeedRow,
          ...buildConfirmedOccurrenceSuppressionEntries(
            recurringId: 'income-series',
            confirmedScheduledDates: [scheduledDate],
          ),
        ],
      );

      expect(deduped, isEmpty);
    },
  );

  test('shared merge suppresses a legacy confirmed occurrence projection', () {
    final scheduledDate = DateTime(2026, 8, 10);
    final recurring = RecurringTransaction(
      id: 'income-series',
      userId: 'user_1',
      date: scheduledDate,
      category: 'income',
      amount: 5000,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: scheduledDate,
      ),
      type: 'income',
      attachments: const [],
      createdAt: scheduledDate,
    );
    final legacyActual = ExpenseEntry(
      id: 'actual-income',
      userId: 'user_1',
      date: scheduledDate,
      amountCents: 485000,
      currency: 'USD',
      category: 'income',
      createdAt: scheduledDate,
      type: 'income',
    );

    final merged = mergeActualExpensesWithProjectedRecurring(
      actualExpenses: [legacyActual],
      recurringTransactions: [recurring],
      rangeStart: DateTime(2026, 8, 1),
      rangeEnd: DateTime(2026, 8, 31),
      selectedCurrency: 'USD',
      confirmedOccurrenceSuppressionEntries:
          buildConfirmedOccurrenceSuppressionEntries(
            recurringId: recurring.id,
            confirmedScheduledDates: [scheduledDate],
          ),
    );

    expect(merged, [legacyActual]);
  });

  group('identical series', () {
    final day = DateTime(2026, 8, 10);
    ExpenseEntry slot(String series, {String type = 'expense'}) => ExpenseEntry(
      id: buildProjectedRecurringExpenseId(series, day),
      parentRecurringId: series,
      scheduledOccurrenceDate: day,
      userId: 'user_1',
      date: day,
      amountCents: 2000,
      currency: 'USD',
      category: 'allowance',
      createdAt: DateTime(2026, 8, 1),
      rawText: 'Allowance',
      type: type,
    );
    ExpenseEntry payment(
      String id, {
      String? series,
      String type = 'expense',
    }) => ExpenseEntry(
      id: id,
      parentRecurringId: series,
      scheduledOccurrenceDate: series == null ? null : day,
      userId: 'user_1',
      date: day,
      amountCents: 2000,
      currency: 'USD',
      category: 'allowance',
      createdAt: day,
      rawText: 'Allowance',
      type: type,
    );
    List<String?> open(List<ExpenseEntry> actual) =>
        dedupeProjectedRecurringExpenseEntries(
          // Not in id order: the server numbers identical slots by series id.
          projectedExpenses: [slot('child-b'), slot('child-a')],
          actualExpenses: actual,
        ).map((entry) => entry.parentRecurringId).toList();

    test('one unlinked payment hides one slot, the first by series id', () {
      expect(open([payment('cash')]), ['child-b']);
    });

    test('two unlinked payments hide two slots', () {
      expect(open([payment('cash-1'), payment('cash-2')]), isEmpty);
    });

    test('a linked payment hides only its own slot', () {
      expect(open([payment('paid', series: 'child-a')]), ['child-b']);
      expect(open([payment('paid', series: 'child-b')]), ['child-a']);
    });

    test('an unlinked payment pairs with a slot that is still open', () {
      expect(
        open([payment('paid', series: 'child-a'), payment('cash')]),
        isEmpty,
      );
    });

    test('a payment listed twice still hides one slot', () {
      expect(open([payment('cash'), payment('cash')]), ['child-b']);
    });

    test('an income does not hide an expense slot', () {
      expect(open([payment('cash', type: 'income')]), ['child-b', 'child-a']);
    });
  });
}
