import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';

class FakeAnalyticsNotifier extends AnalyticsNotifier {
  FakeAnalyticsNotifier(super.ref) {
    state = AnalyticsData();
  }

  /// Rows this device wrote that SQLite does not hold yet.
  void setPendingExpenses(List<ExpenseEntry> expenses) {
    state = state.copyWith(pendingExpenses: expenses);
  }
}

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@test.com');
}

ExpenseEntry _existing(
  String id, {
  required DateTime date,
  required int amountCents,
  required String description,
  String? householdId,
  String? splitGroupId,
  bool isRecurring = false,
}) {
  return ExpenseEntry(
    id: id,
    userId: 'user-1',
    householdId: householdId,
    splitGroupId: splitGroupId,
    isRecurring: isRecurring,
    date: date,
    amountCents: amountCents,
    currency: 'TRY',
    category: 'food',
    createdAt: date,
    type: 'expense',
    rawText: description,
  );
}

ImportParsedRow _parsed(
  int index, {
  required DateTime date,
  required int amountCents,
  required String description,
}) {
  return ImportParsedRow(
    index: index,
    date: date,
    amountCents: amountCents,
    category: 'food',
    description: description,
    currency: 'TRY',
    type: 'expense',
    errors: const [],
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-anon-key',
    );
  });

  group('resolveImportAccountIdForCurrency', () {
    test('keeps a selected wallet for rows in the wallet currency', () {
      expect(
        resolveImportAccountIdForCurrency(
          accountId: ' wallet-usd ',
          accountCurrency: 'usd',
          transactionCurrency: 'USD',
        ),
        'wallet-usd',
      );
    });

    test('omits a selected wallet for rows in another currency', () {
      expect(
        resolveImportAccountIdForCurrency(
          accountId: 'wallet-usd',
          accountCurrency: 'USD',
          transactionCurrency: 'EUR',
        ),
        isNull,
      );
    });

    test('omits a wallet when its currency cannot be established', () {
      expect(
        resolveImportAccountIdForCurrency(
          accountId: 'wallet-usd',
          accountCurrency: null,
          transactionCurrency: 'USD',
        ),
        isNull,
      );
    });
  });

  group('resolveImportTargetWalletCurrency', () {
    test('uses the file currency for a single-currency import', () {
      expect(
        resolveImportTargetWalletCurrency(
          rows: const [
            ImportParsedRow(
              index: 0,
              date: null,
              amountCents: null,
              category: null,
              description: null,
              currency: 'eur',
              type: null,
              errors: [],
            ),
          ],
          primaryCurrency: 'USD',
        ),
        'EUR',
      );
    });

    test('uses the primary currency for a mixed-currency import', () {
      expect(
        resolveImportTargetWalletCurrency(
          rows: const [
            ImportParsedRow(
              index: 0,
              date: null,
              amountCents: null,
              category: null,
              description: null,
              currency: 'USD',
              type: null,
              errors: [],
            ),
            ImportParsedRow(
              index: 1,
              date: null,
              amountCents: null,
              category: null,
              description: null,
              currency: 'EUR',
              type: null,
              errors: [],
            ),
          ],
          primaryCurrency: 'usd',
        ),
        'USD',
      );
    });
  });

  // Owner decision (2026-12-16): identical rows in one file are separate
  // transactions; only rows already stored are duplicates.
  test('updateParsedRow revalidates and re-marks rows; identical rows in the file stay importable', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    final row0 = ImportParsedRow(
      index: 0,
      date: DateTime(2024, 1, 1),
      amountCents: 1200,
      category: 'food',
      description: 'Lunch',
      currency: 'USD',
      type: 'expense',
      errors: const [],
    );
    final row1 = ImportParsedRow(
      index: 1,
      date: DateTime(2024, 1, 2),
      amountCents: 2200,
      category: 'food',
      description: 'Dinner',
      currency: 'USD',
      type: 'expense',
      errors: const [],
    );

    notifier.state = notifier.state.copyWith(parsedRows: [row0, row1]);

    notifier.updateParsedRow(
      row0.copyWith(
        date: DateTime(2024, 1, 2),
        amountCents: 2200,
        category: 'food',
        description: 'Dinner',
        currency: 'USD',
        type: 'expense',
      ),
    );

    final updated = container.read(importWizardProvider).parsedRows;
    expect(updated[0].description, 'Dinner');
    expect(updated[0].amountCents, 2200);
    expect(updated.map((row) => row.isValid), [true, true]);
    expect(updated.map((row) => row.isDuplicate), [false, false]);
    expect(updated.map((row) => row.duplicateReason),
        everyElement(DuplicateReason.none));
  });

  // Owner decision 2026-12-22: text the amount cell holds besides the amount
  // ("лв") leaves the row's currency for the user to state. Correcting the
  // amount does not settle it; stating a currency does.
  test(
    'updateParsedRow keeps an unrecognized amount notation for review after the amount is edited',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
        ],
      );
      addTearDown(container.dispose);

      const headers = ['Date', 'Description', 'Amount'];
      final parsed = parseImportTableRows(
        const ImportTable(
          headers: headers,
          rows: [
            ['2026-12-16', 'Магазин', '-250,00 лв'],
          ],
        ),
        autoMapFields(headers),
        defaultCurrency: 'EUR',
      );
      expect(parsed.single.currency, 'ЛВ');
      expect(parsed.single.errors, contains('invalid_currency'));

      final notifier = container.read(importWizardProvider.notifier);
      notifier.state = notifier.state.copyWith(parsedRows: parsed);

      notifier.updateParsedRow(
        parsed.single.copyWith(amountCents: 30000, type: 'expense'),
      );
      final edited = container.read(importWizardProvider).parsedRows.single;
      expect(edited.amountCents, 30000);
      expect(edited.currency, 'ЛВ');
      expect(edited.errors, contains('invalid_currency'));
      expect(edited.isValid, isFalse);

      notifier.updateParsedRow(edited.copyWith(currency: 'EUR'));
      final stated = container.read(importWizardProvider).parsedRows.single;
      expect(stated.currency, 'EUR');
      expect(stated.isValid, isTrue);
      expect(stated.errors, isNot(contains('invalid_currency')));
    },
  );

  test('updateParsedRow applies validation errors', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    final row = ImportParsedRow(
      index: 0,
      date: DateTime(2024, 1, 1),
      amountCents: 1200,
      category: 'food',
      description: 'Lunch',
      currency: 'USD',
      type: 'expense',
      errors: const [],
    );

    notifier.state = notifier.state.copyWith(parsedRows: [row]);
    notifier.updateParsedRow(
      const ImportParsedRow(
        index: 0,
        date: null,
        amountCents: 1200,
        category: 'food',
        description: 'Lunch',
        currency: 'USD',
        type: 'expense',
        errors: [],
      ),
    );

    final updated = container.read(importWizardProvider).parsedRows.first;
    expect(updated.errors, contains('invalid_date'));
  });

  test('updateParsedRow rejects transaction types unsupported by batch save',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    final row = ImportParsedRow(
      index: 0,
      date: DateTime(2024, 1, 1),
      amountCents: 1200,
      category: 'food',
      description: 'Lunch',
      currency: 'USD',
      type: 'expense',
      errors: const [],
    );

    notifier.state = notifier.state.copyWith(parsedRows: [row]);
    notifier.updateParsedRow(row.copyWith(type: 'transfer'));

    final updated = container.read(importWizardProvider).parsedRows.first;
    expect(updated.errors, contains('unknown_type'));
    expect(updated.isValid, isFalse);
  });

  test('deleteParsedRow is safe when row is missing', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(parsedRows: const []);

    expect(() => notifier.deleteParsedRow(999), returnsNormally);
  });

  test('setTargetFinancialWallet recalculates duplicates for selected account',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    // Existing rows are read from SQLite, no longer from analytics.
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([
      ExpenseEntry(
        id: 'existing-1',
        userId: 'user-1',
        date: DateTime(2024, 1, 1),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime(2024, 1, 1),
        type: 'expense',
        rawText: 'Lunch',
        walletId: 'wallet-a',
      ),
    ]);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_TestAuth.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);
    final keepAlive = container.listen(importWizardProvider, (_, __) {});
    addTearDown(keepAlive.close);

    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(
      parsedRows: [
        const ImportParsedRow(
          index: 0,
          date: null,
          amountCents: null,
          category: null,
          description: null,
          currency: null,
          type: null,
          errors: [],
        ).copyWith(
          date: DateTime(2024, 1, 1),
          amountCents: 1200,
          category: 'food',
          description: 'Lunch',
          currency: 'USD',
          type: 'expense',
          errors: const [],
        ),
      ],
    );

    notifier.setTargetFinancialWallet('wallet-a', currency: 'usd');
    // The SQLite read finishes on a later turn and marks the rows again.
    await pumpEventQueue();

    final updatedState = container.read(importWizardProvider);
    final updated = updatedState.parsedRows.single;
    expect(updated.isDuplicate, isTrue);
    expect(updated.duplicateReason, DuplicateReason.inDb);
    expect(updatedState.targetAccountCurrency, 'USD');
  });

  group('existing Personal Space rows', () {
    late MonekoDatabase database;

    setUp(() {
      database = MonekoDatabase.inMemory();
      addTearDown(database.close);
    });

    Future<ProviderContainer> wizardContainer({
      bool databaseAvailable = true,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authProvider.overrideWith(_TestAuth.new),
          localDatabaseProvider.overrideWith(
            (ref) async => databaseAvailable
                ? database
                : throw StateError('database unavailable'),
          ),
          analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
        ],
      );
      addTearDown(container.dispose);
      final keepAlive = container.listen(importWizardProvider, (_, __) {});
      addTearDown(keepAlive.close);
      return container;
    }

    /// Any edit makes the wizard mark duplicates against the existing rows.
    Future<List<ImportParsedRow>> markDuplicates(
      ProviderContainer container,
      List<ImportParsedRow> rows,
    ) async {
      final notifier = container.read(importWizardProvider.notifier);
      notifier.state = notifier.state.copyWith(parsedRows: rows);
      notifier.updateParsedRow(rows.first);
      await pumpEventQueue();
      return container.read(importWizardProvider).parsedRows;
    }

    test('are read from SQLite in full, across pages', () async {
      // Three pages of history. The match is the oldest row, on the last.
      final firstDay = DateTime(2020, 1, 1);
      await database.upsertTransactions([
        for (var index = 0; index < 1300; index++)
          _existing(
            'row-$index',
            date: firstDay.add(Duration(days: index)),
            amountCents: 100000 + index,
            description: 'market $index',
          ),
      ]);
      final container = await wizardContainer();

      final rows = await markDuplicates(container, [
        _parsed(0,
            date: firstDay, amountCents: 100000, description: 'market 0'),
        _parsed(1,
            date: firstDay.add(const Duration(days: 1299)),
            amountCents: 101299,
            description: 'market 1299'),
        _parsed(2,
            date: DateTime(2019, 6, 1),
            amountCents: 555,
            description: 'yeni kayıt'),
      ]);

      expect(rows[0].isDuplicate, isTrue);
      expect(rows[0].duplicateReason, DuplicateReason.inDb);
      expect(rows[1].isDuplicate, isTrue);
      expect(rows[1].duplicateReason, DuplicateReason.inDb);
      expect(rows[2].isDuplicate, isFalse);
    });

    test('leave out templates, split rows, transfers and other Spaces',
        () async {
      final day = DateTime(2024, 3, 1);
      await database.upsertTransactions([
        _existing('posted',
            date: day, amountCents: 1000, description: 'kira'),
        _existing('template',
            date: day,
            amountCents: 2000,
            description: 'abonelik',
            isRecurring: true),
        _existing('split',
            date: day,
            amountCents: 3000,
            description: 'ortak',
            splitGroupId: 'group-1'),
        _existing('transfer:00000001-0000-4000-8000-000000000000:in',
            date: day, amountCents: 4000, description: 'aktarım'),
        _existing('shared',
            date: day,
            amountCents: 5000,
            description: 'ev',
            householdId: 'space-1'),
      ]);
      final container = await wizardContainer();

      final rows = await markDuplicates(container, [
        _parsed(0, date: day, amountCents: 1000, description: 'kira'),
        _parsed(1, date: day, amountCents: 2000, description: 'abonelik'),
        _parsed(2, date: day, amountCents: 3000, description: 'ortak'),
        _parsed(3, date: day, amountCents: 4000, description: 'aktarım'),
        _parsed(4, date: day, amountCents: 5000, description: 'ev'),
      ]);

      expect(rows.map((row) => row.isDuplicate),
          [true, false, false, false, false]);
    });

    test('include pending rows SQLite does not hold yet', () async {
      final day = DateTime(2024, 3, 1);
      await database.upsertTransactions([
        _existing('stored', date: day, amountCents: 1000, description: 'kira'),
      ]);
      final container = await wizardContainer();
      (container.read(analyticsProvider.notifier) as FakeAnalyticsNotifier)
          .setPendingExpenses([
        _existing('optimistic_new',
            date: day, amountCents: 2000, description: 'kahve'),
      ]);

      final rows = await markDuplicates(container, [
        _parsed(0, date: day, amountCents: 1000, description: 'kira'),
        _parsed(1, date: day, amountCents: 2000, description: 'kahve'),
      ]);

      expect(rows.map((row) => row.isDuplicate), [true, true]);
    });

    test('fall back to the pending rows when SQLite cannot be read',
        () async {
      final day = DateTime(2024, 3, 1);
      final container = await wizardContainer(databaseAvailable: false);
      (container.read(analyticsProvider.notifier) as FakeAnalyticsNotifier)
          .setPendingExpenses([
        _existing('optimistic_new',
            date: day, amountCents: 2000, description: 'kahve'),
      ]);

      final rows = await markDuplicates(container, [
        _parsed(0, date: day, amountCents: 1000, description: 'kira'),
        _parsed(1, date: day, amountCents: 2000, description: 'kahve'),
      ]);

      expect(rows.map((row) => row.isDuplicate), [false, true]);
    });

    test('are read once per wizard session and again after a reset',
        () async {
      final day = DateTime(2024, 3, 1);
      await database.upsertTransactions([
        _existing('stored', date: day, amountCents: 1000, description: 'kira'),
      ]);
      final container = await wizardContainer();
      final parsed = [
        _parsed(0, date: day, amountCents: 1000, description: 'kira'),
        _parsed(1, date: day, amountCents: 2000, description: 'kahve'),
      ];
      var marked = await markDuplicates(container, parsed);
      expect(marked.map((row) => row.isDuplicate), [true, false]);

      // A row that arrives mid-session is not read again...
      await database.upsertTransactions([
        _existing('later', date: day, amountCents: 2000, description: 'kahve'),
      ]);
      marked = await markDuplicates(container, parsed);
      expect(marked.map((row) => row.isDuplicate), [true, false]);

      // ...until the wizard starts over.
      container.read(importWizardProvider.notifier).reset();
      marked = await markDuplicates(container, parsed);
      expect(marked.map((row) => row.isDuplicate), [true, true]);
    });
  });

  test('deleted rows stay removed after reparse', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    const table = ImportTable(
      headers: ['date', 'amount', 'description'],
      rows: [
        ['2024-01-01', '-12.00', 'Lunch'],
        ['2024-01-02', '-5.50', 'Coffee'],
      ],
    );
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.description: 2,
      },
    );

    notifier.state = notifier.state.copyWith(
      table: table,
      mapping: mapping,
      parsedRows: [
        const ImportParsedRow(
          index: 0,
          date: null,
          amountCents: null,
          category: null,
          description: 'Lunch',
          currency: 'USD',
          type: 'expense',
          errors: [],
        ),
        const ImportParsedRow(
          index: 1,
          date: null,
          amountCents: null,
          category: null,
          description: 'Coffee',
          currency: 'USD',
          type: 'expense',
          errors: [],
        ),
      ],
    );

    notifier.deleteParsedRow(0);
    notifier.updateMapping(ImportField.description, 2);

    final rows = container.read(importWizardProvider).parsedRows;
    expect(rows.any((row) => row.index == 0), isFalse);
    expect(rows.any((row) => row.index == 1), isTrue);
  });

  test('reparse falls back to selected home currency when file has none',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    container.read(homeFilterProvider.notifier).setSelectedCurrency('PKR');

    const table = ImportTable(
      headers: ['date', 'amount', 'description'],
      rows: [
        ['2024-01-01', '12.00', 'Lunch'],
      ],
    );
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.description: 2,
      },
    );

    notifier.state = notifier.state.copyWith(
      table: table,
      mapping: mapping,
    );

    notifier.updateMapping(ImportField.amount, 1);

    final row = container.read(importWizardProvider).parsedRows.single;
    expect(row.currency, 'PKR');
    expect(row.issues, isNot(contains(RowIssue.missingCurrency)));
  });

  test("a time with its UTC offset is dated in the profile's time zone",
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
        appPreferredTimezoneProvider.overrideWithValue('Pacific/Kiritimati'),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(
      table: const ImportTable(
        headers: ['date', 'amount'],
        rows: [
          ['2026-10-31T23:30:00Z', '-12.00'],
        ],
      ),
      mapping: const ImportMapping(
        fieldToColumnIndex: {ImportField.date: 0, ImportField.amount: 1},
      ),
    );
    notifier.updateMapping(ImportField.date, 0);

    expect(container.read(importWizardProvider).parsedRows.single.date,
        DateTime(2026, 11, 1));
  });

  test('summary footer rows are excluded from parsed import rows', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    const table = ImportTable(
      headers: ['Item', 'Date', 'Expenses'],
      rows: [
        ['Resend', '10/01/2025', r'$20'],
        ['', 'TOTAL:', r'$20'],
      ],
    );
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.description: 0,
        ImportField.date: 1,
        ImportField.debit: 2,
      },
    );

    notifier.state = notifier.state.copyWith(
      table: table,
      mapping: mapping,
    );

    notifier.updateMapping(ImportField.debit, 2);

    final updated = container.read(importWizardProvider).parsedRows;
    expect(updated, hasLength(1));
    expect(updated.single.description, 'Resend');
  });

  group('the order of the file dates', () {
    const table = ImportTable(
      headers: ['Date', 'Description', 'Amount', 'Currency'],
      rows: [
        ['05/01/2026', 'Synthetic shop', '-12.00', 'EUR'],
        ['07/01/2026', 'Synthetic cafe', '-3.00', 'EUR'],
        ['07/01/2026', 'Synthetic cafe', '-3.00', 'EUR'],
        ['08/01/2026', 'Synthetic bar', '-9.00', 'EUR'],
      ],
    );

    Future<ProviderContainer> open(ImportTable table) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
        ],
      );
      addTearDown(container.dispose);
      container.listen(importWizardProvider, (_, __) {});
      final notifier = container.read(importWizardProvider.notifier);
      notifier.state = notifier.state.copyWith(availableSheets: [
        ImportSheetResult(sheetName: 'One', table: table),
        ImportSheetResult(sheetName: 'Two', table: table),
      ]);
      notifier.selectSheet(0);
      return container;
    }

    test('is asked once and holds the import until it is answered', () async {
      final container = await open(table);
      final notifier = container.read(importWizardProvider.notifier);
      ImportWizardState state() => container.read(importWizardProvider);

      expect(state().ambiguousDate, '05/01/2026');
      expect(state().needsAnswer, isTrue);
      expect(state().validRows, 0);
      await notifier.importRows();
      expect(state().errorMessage, isNull);
      expect(state().isImporting, isFalse);

      notifier.setDateOrder(ImportDateOrderHint.dayMonthYear);
      expect(state().needsAnswer, isFalse);
      expect(state().validRows, 4);
      expect([for (final row in state().parsedRows) row.date], [
        DateTime(2026, 1, 5),
        DateTime(2026, 1, 7),
        DateTime(2026, 1, 7),
        DateTime(2026, 1, 8),
      ]);

      // The answer can be changed and outlives another column mapping.
      notifier.setDateOrder(ImportDateOrderHint.monthDayYear);
      notifier.updateMapping(ImportField.description, null);
      expect(state().needsAnswer, isFalse);
      expect(state().parsedRows.first.date, DateTime(2026, 5, 1));

      // Another sheet is another set of dates.
      notifier.selectSheet(1);
      expect(state().needsAnswer, isTrue);
    });

    test('keeps what the user edited and deleted in the preview', () async {
      final container = await open(table);
      final notifier = container.read(importWizardProvider.notifier);
      List<ImportParsedRow> rows() =>
          container.read(importWizardProvider).parsedRows;

      notifier.updateParsedRow(
        rows()[0].copyWith(date: DateTime(2025, 12, 24), description: 'Mine'),
      );
      notifier.deleteParsedRow(1);
      notifier.setDateOrder(ImportDateOrderHint.dayMonthYear);
      notifier.setDateOrder(ImportDateOrderHint.monthDayYear);

      expect([for (final row in rows()) row.index], [0, 2, 3]);
      expect(rows()[0].date, DateTime(2025, 12, 24));
      expect(rows()[0].description, 'Mine');
      expect(rows()[1].date, DateTime(2026, 7, 1));
      expect(rows().every((row) => row.isValid), isTrue);
    });

    test('is not asked when the file shows it', () async {
      final container = await open(ImportTable(
        headers: table.headers,
        rows: [
          ...table.rows,
          const ['13/01/2026', 'Synthetic shop', '-1.00', 'EUR'],
        ],
      ));
      final state = container.read(importWizardProvider);
      expect(state.ambiguousDate, isNull);
      expect(state.needsAnswer, isFalse);
      expect(state.parsedRows.first.date, DateTime(2026, 1, 5));
    });
  });

  group('the type of rows the file does not show', () {
    Future<ProviderContainer> open(List<List<String>> rows) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
        ],
      );
      addTearDown(container.dispose);
      container.listen(importWizardProvider, (_, __) {});
      final notifier = container.read(importWizardProvider.notifier);
      notifier.state = notifier.state.copyWith(availableSheets: [
        ImportSheetResult(
          sheetName: 'One',
          table: ImportTable(
            headers: const [
              'Date',
              'Type',
              'Description',
              'Amount',
              'Currency',
            ],
            rows: [
              for (final row in rows) [...row, 'EUR'],
            ],
          ),
        ),
      ]);
      notifier.selectSheet(0);
      return container;
    }

    test('is asked once and holds the import until it is answered', () async {
      final container = await open(const [
        ['2026-01-05', 'Direct Debit', 'GitHub', '12.00'],
        ['2026-01-06', 'Income', 'Synthetic employer', '900.00'],
        ['2026-01-07', 'POS', 'Synthetic cafe', '3.00'],
        ['2026-01-08', 'POS', 'Synthetic refund', '4.00'],
      ]);
      final notifier = container.read(importWizardProvider.notifier);
      ImportWizardState state() => container.read(importWizardProvider);
      List<String?> types() =>
          [for (final row in state().parsedRows) row.type];

      expect(state().unknownType, 'Direct Debit');
      expect(state().needsAnswer, isTrue);
      expect(state().validRows, 1);
      await notifier.importRows();
      expect(state().isImporting, isFalse);

      // What the user edited stays.
      notifier.updateParsedRow(state().parsedRows[3].copyWith(type: 'income'));
      notifier.setUnknownType('expense');
      expect(state().needsAnswer, isFalse);
      expect(state().validRows, 4);
      expect(types(), ['expense', 'income', 'expense', 'income']);
      expect(state().parsedRows.first.category, 'software tools');

      // The answer can be changed and outlives another column mapping.
      notifier.setUnknownType('income');
      expect(state().parsedRows.first.category, 'uncategorized');
      notifier.updateMapping(ImportField.description, null);
      expect(state().needsAnswer, isFalse);
      expect(types(), everyElement('income'));
    });

    test('is not asked when a minus shows it', () async {
      final container = await open(const [
        ['2026-01-05', 'Direct Debit', 'GitHub', '-12.00'],
        ['2026-01-07', 'Transfer in', 'Synthetic employer', '900.00'],
      ]);
      final state = container.read(importWizardProvider);
      expect(state.needsAnswer, isFalse);
      expect([for (final row in state.parsedRows) row.type],
          ['expense', 'income']);
    });
  });

  test('reset clears wizard state back to initial step', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsProvider.overrideWith((ref) => FakeAnalyticsNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(
      step: ImportStep.preview,
      fileName: 'sample.csv',
      parsedRows: const [
        ImportParsedRow(
          index: 0,
          date: null,
          amountCents: null,
          category: null,
          description: null,
          currency: null,
          type: null,
          errors: [],
        ),
      ],
      errorMessage: 'bad file',
    );

    notifier.reset();

    final state = container.read(importWizardProvider);
    expect(state.step, ImportStep.selectFile);
    expect(state.fileName, isNull);
    expect(state.parsedRows, isEmpty);
    expect(state.errorMessage, isNull);
  });
}
