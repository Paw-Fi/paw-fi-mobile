import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/income/domain/models/income_entry.dart'
    as income_entry;
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';

RecurringTransaction _series({
  required RecurrenceRule rule,
  double amount = 100,
  String currency = 'EUR',
  String? accountId = 'wallet-eur',
}) => RecurringTransaction(
  id: 'series-1',
  userId: 'user-1',
  date: rule.anchorDate,
  category: 'rent',
  description: 'Rent',
  amount: amount,
  currency: currency,
  accountId: accountId,
  ownerType: 'me',
  privacyScope: 'full',
  recurrenceRule: rule,
  type: 'expense',
  attachments: const [],
  createdAt: rule.anchorDate,
);

void main() {
  group('slot calendar matches the server', () {
    test('month ends and leap days clamp like the SQL enumerator', () {
      final anchor = DateTime(2024, 1, 31);
      expect(
        [
          1,
          2,
          3,
          13,
        ].map((n) => RecurrenceRule.finalSlotDate(anchor, 'monthly', 1, n)),
        [
          DateTime(2024, 1, 31),
          DateTime(2024, 2, 29),
          DateTime(2024, 3, 31),
          DateTime(2025, 1, 31),
        ],
      );
      expect(
        RecurrenceRule.finalSlotDate(DateTime(2024, 2, 29), 'yearly', 1, 2),
        DateTime(2025, 2, 28),
      );
      // Biweekly ignores the interval, as the server enumerator does.
      expect(
        RecurrenceRule.finalSlotDate(DateTime(2026, 3, 1), 'biweekly', 3, 3),
        DateTime(2026, 3, 29),
      );
    });

    test('latest slot honors the end date and the anchor', () {
      final rule = RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 1, 31),
        endDate: DateTime(2026, 4, 30),
      );
      expect(
        rule.latestSlotOnOrBefore(DateTime(2026, 3, 30)),
        DateTime(2026, 2, 28),
      );
      expect(
        rule.latestSlotOnOrBefore(DateTime(2026, 3, 31)),
        DateTime(2026, 3, 31),
      );
      expect(
        rule.latestSlotOnOrBefore(DateTime(2026, 12, 1)),
        DateTime(2026, 4, 30),
      );
      expect(rule.latestSlotOnOrBefore(DateTime(2026, 1, 30)), isNull);
      final weekly = RecurrenceRule(
        frequency: 'weekly',
        interval: 2,
        anchorDate: DateTime(2026, 3, 1),
      );
      // Across the March DST change in most northern time zones.
      expect(
        weekly.latestSlotOnOrBefore(DateTime(2026, 3, 28)),
        DateTime(2026, 3, 15),
      );
    });

    test('semi-monthly schedules only their anchor, like the server', () {
      final anchor = DateTime(2026, 1, 10);
      expect(
        RecurrenceRule.lifecycleFrequencies,
        isNot(contains('semi_monthly')),
      );
      expect(
        RecurrenceRule.finalSlotDate(anchor, 'semi_monthly', 1, 1),
        anchor,
      );
      expect(
        RecurrenceRule.finalSlotDate(anchor, 'semi_monthly', 1, 2),
        isNull,
      );
      final rule = RecurrenceRule(
        frequency: 'semi_monthly',
        anchorDate: anchor,
      );
      expect(rule.latestSlotOnOrBefore(DateTime(2026, 3, 1)), anchor);
      final projected = projectRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [_series(rule: rule)],
        rangeStart: DateTime(2026, 1, 1),
        rangeEnd: DateTime(2026, 3, 31),
        includeUnconfirmedOccurrences: true,
      );
      expect(projected.map((entry) => entry.date), [anchor]);
    });
  });

  test('a stored semi-monthly series is daily x 15 from its start date', () {
    for (final (interval, step) in [(null, 15), (1, 15), (2, 30)]) {
      final json = {
        'frequency': 'semi_monthly',
        'interval': interval,
        'anchor_date': '2026-01-31',
        'end_date': '2026-12-31',
        'excluded_dates': ['2026-01-31'],
      };
      final rule = RecurrenceRule.fromJson({
        ...json,
        'effective_terms': [
          {
            'through_date': '2026-01-31',
            'amount_cents': 900,
            'currency': 'EUR',
            'category': 'rent',
            'account_id': null,
            'recurrence_rule': json,
          },
        ],
      });
      expect((rule.frequency, rule.interval), ('daily', step));
      final terms = rule.effectiveTerms.single.rule;
      expect((terms.frequency, terms.interval), ('daily', step));
      final income = income_entry.RecurrenceRule.fromJson(json);
      expect((income.frequency, income.interval), ('daily', step));

      final projected = projectRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [_series(rule: RecurrenceRule.fromJson(json))],
        rangeStart: DateTime(2026, 1, 1),
        rangeEnd: DateTime(2027, 3, 1),
        includeUnconfirmedOccurrences: true,
      );
      // Start date + n x 15 days, across both clock changes.
      expect(projected.map((entry) => entry.date), [
        for (var n = 1; n * step <= 334; n++) DateTime(2026, 1, 31 + n * step),
      ]);
    }
  });

  group('optimistic conversion keeps due slots on their previous terms', () {
    final rule = RecurrenceRule(
      frequency: 'monthly',
      anchorDate: DateTime(2026, 1, 15),
      occurrenceCount: 6,
      endDate: DateTime(2026, 6, 15),
    );

    test('financial to reminder records the due boundary locally', () {
      final converted = optimisticRecurringSeriesRule(
        original: _series(rule: rule),
        rule: {
          'frequency': 'monthly',
          'anchor_date': '2026-01-15',
          'is_reminder': true,
          'projection_enabled': false,
          'occurrence_count': 6,
          'end_date': '2026-06-15',
        },
        now: DateTime(2026, 2, 20, 10),
      );
      expect(converted.isReminder, isTrue);
      expect(converted.hasDatedTerms, isTrue);
      final terms = converted.termsOn(DateTime(2026, 2, 15))!;
      expect(terms.throughDate, DateTime(2026, 2, 15));
      expect(terms.amountCents, 10000);
      expect(terms.accountId, 'wallet-eur');
      expect(terms.rule.isReminder, isFalse);
      expect(converted.termsOn(DateTime(2026, 3, 15)), isNull);

      final projected = projectRecurringTransactionsAsExpenseEntries(
        recurringTransactions: [
          _series(rule: converted, amount: 0, accountId: null),
        ],
        rangeStart: DateTime(2026, 1, 1),
        rangeEnd: DateTime(2026, 6, 30),
        includeUnconfirmedOccurrences: true,
      );
      expect(projected.map((entry) => entry.date), [
        DateTime(2026, 1, 15),
        DateTime(2026, 2, 15),
      ]);
      expect(projected.every((entry) => entry.amountCents == 10000), isTrue);
    });

    test('a due time later today keeps today on the new terms', () {
      final daily = RecurrenceRule(
        frequency: 'daily',
        anchorDate: DateTime(2026, 2, 18),
        dueTime: '18:00:00',
      );
      final converted = optimisticRecurringSeriesRule(
        original: _series(rule: daily),
        rule: {
          'frequency': 'daily',
          'anchor_date': '2026-02-18',
          'is_reminder': true,
        },
        now: DateTime(2026, 2, 20, 10),
      );
      expect(
        converted.effectiveTerms.single.throughDate,
        DateTime(2026, 2, 19),
      );
    });

    test('an edit that omits the type keeps a reminder a reminder', () {
      final reminder = RecurrenceRule.fromJson({
        'frequency': 'monthly',
        'anchor_date': '2026-01-15',
        'is_reminder': true,
        'projection_enabled': false,
      });
      final edited = optimisticRecurringSeriesRule(
        original: _series(rule: reminder, amount: 0, accountId: null),
        rule: {'frequency': 'monthly', 'anchor_date': '2026-01-15'},
        now: DateTime(2026, 2, 20, 10),
      );
      expect(edited.isReminder, isTrue);
      expect(edited.hasDatedTerms, isFalse);
    });

    test(
      'an amount, category and wallet edit keeps due slots on old terms',
      () {
        final monthly = RecurrenceRule(
          frequency: 'monthly',
          anchorDate: DateTime(2026, 1, 15),
        );
        final ruleJson = {'frequency': 'monthly', 'anchor_date': '2026-01-15'};
        final edited = optimisticRecurringSeriesRule(
          original: _series(rule: monthly),
          rule: ruleJson,
          now: DateTime(2026, 3, 20, 10),
          amount: 120,
          category: 'housing',
          accountId: 'wallet-new',
        );
        expect(edited.hasDatedTerms, isTrue);
        final terms = edited.effectiveTerms.single;
        expect(terms.throughDate, DateTime(2026, 3, 15));
        expect(terms.amountCents, 10000);
        expect(terms.category, 'rent');
        expect(terms.accountId, 'wallet-eur');

        final projected = projectRecurringTransactionsAsExpenseEntries(
          recurringTransactions: [
            RecurringTransaction(
              id: 'series-1',
              userId: 'user-1',
              date: monthly.anchorDate,
              category: 'housing',
              description: 'Rent',
              amount: 120,
              currency: 'EUR',
              accountId: 'wallet-new',
              ownerType: 'me',
              privacyScope: 'full',
              recurrenceRule: edited,
              type: 'expense',
              attachments: const [],
              createdAt: monthly.anchorDate,
            ),
          ],
          rangeStart: DateTime(2026, 2, 1),
          rangeEnd: DateTime(2026, 5, 31),
          includeUnconfirmedOccurrences: true,
        );
        expect(
          projected.map(
            (entry) => [
              entry.date,
              entry.amountCents,
              entry.category,
              entry.walletId,
            ],
          ),
          [
            [DateTime(2026, 2, 15), 10000, 'rent', 'wallet-eur'],
            [DateTime(2026, 3, 15), 10000, 'rent', 'wallet-eur'],
            [DateTime(2026, 4, 15), 12000, 'housing', 'wallet-new'],
            [DateTime(2026, 5, 15), 12000, 'housing', 'wallet-new'],
          ],
        );

        // A second edit before another slot falls due keeps the first terms.
        final again = optimisticRecurringSeriesRule(
          original: _series(rule: edited, amount: 120, accountId: 'wallet-new'),
          rule: ruleJson,
          now: DateTime(2026, 4, 1, 9),
          amount: 130,
        );
        expect(again.effectiveTerms.single.amountCents, 10000);
      },
    );

    test('currency, type and wallet removal also record the boundary', () {
      final monthly = RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 1, 15),
      );
      final rule = {'frequency': 'monthly', 'anchor_date': '2026-01-15'};
      for (final edited in [
        optimisticRecurringSeriesRule(
          original: _series(rule: monthly),
          rule: rule,
          now: DateTime(2026, 2, 20),
          currency: 'USD',
        ),
        optimisticRecurringSeriesRule(
          original: _series(rule: monthly),
          rule: rule,
          now: DateTime(2026, 2, 20),
          type: 'income',
        ),
        optimisticRecurringSeriesRule(
          original: _series(rule: monthly),
          rule: rule,
          now: DateTime(2026, 2, 20),
          accountId: null,
        ),
      ]) {
        expect(edited.effectiveTerms.single.throughDate, DateTime(2026, 2, 15));
        expect(edited.effectiveTerms.single.currency, 'EUR');
      }
    });

    test('unchanged terms or a not-yet-due series record no boundary', () {
      final monthly = RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 1, 15),
      );
      final rule = {'frequency': 'monthly', 'anchor_date': '2026-01-15'};
      final unchanged = optimisticRecurringSeriesRule(
        original: _series(rule: monthly),
        rule: rule,
        now: DateTime(2026, 2, 20),
        amount: 100,
        currency: 'eur',
        category: 'rent',
        type: 'expense',
        accountId: 'wallet-eur',
      );
      expect(unchanged.hasDatedTerms, isFalse);
      final early = optimisticRecurringSeriesRule(
        original: _series(rule: monthly),
        rule: rule,
        now: DateTime(2026, 1, 10),
        amount: 120,
      );
      expect(early.hasDatedTerms, isFalse);
    });

    test('no boundary is recorded before the first slot is due', () {
      final converted = optimisticRecurringSeriesRule(
        original: _series(rule: rule),
        rule: {
          'frequency': 'monthly',
          'anchor_date': '2026-01-15',
          'is_reminder': true,
        },
        now: DateTime(2026, 1, 10),
      );
      expect(converted.hasDatedTerms, isFalse);
    });
  });

  test('a converted series without loaded terms forecasts only future slots', () {
    final now = DateTime.now();
    final anchor = DateTime(now.year, now.month - 3, 1);
    final dated = RecurrenceRule.fromJson({
      'frequency': 'monthly',
      'anchor_date':
          '${anchor.year.toString().padLeft(4, '0')}-${anchor.month.toString().padLeft(2, '0')}-01',
      'has_dated_terms': true,
    });
    final projected = projectRecurringTransactionsAsExpenseEntries(
      recurringTransactions: [_series(rule: dated)],
      rangeStart: anchor,
      rangeEnd: DateTime(now.year, now.month + 3, 1),
      includeUnconfirmedOccurrences: true,
    );
    final today = DateTime(now.year, now.month, now.day);
    expect(projected, isNotEmpty);
    expect(projected.every((entry) => entry.date.isAfter(today)), isTrue);
  });
}
