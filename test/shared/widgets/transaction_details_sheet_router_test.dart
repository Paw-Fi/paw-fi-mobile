import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

const _signedInUserId = '11111111-1111-4111-8111-111111111111';
const _otherMemberId = '33333333-3333-4333-8333-333333333333';
const _recurringId = '22222222-2222-4222-8222-222222222222';
const _couldNotOpen =
    "Couldn't open this recurring payment. Check your connection and try "
    'again.';
const _noLongerExists = 'This recurring payment no longer exists.';

void main() {
  late MonekoDatabase database;
  late _Remote remote;
  late List<(TransactionDetailsSheetKind, RecurringTransaction?)> opened;

  setUp(() {
    database = MonekoDatabase.inMemory();
    remote = _Remote();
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

  Future<void> route(
    WidgetTester tester,
    ExpenseEntry expense, {
    Map<String, RecurringTransaction> recurringTransactionsById = const {},
    RecurringOccurrenceTimelineItem? recurringOccurrence,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => database),
          currentUserIdProvider.overrideWithValue(_signedInUserId),
          recurringReadRepositoryProvider.overrideWith(
            (ref) async =>
                RecurringReadRepository(database: database, remote: remote),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showTransactionDetailsSheet(
                  context,
                  expense: expense,
                  recurringTransactionsById: recurringTransactionsById,
                  recurringOccurrence: recurringOccurrence,
                  recurringIdForOccurrence: recurringOccurrence == null
                      ? null
                      : _recurringId,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('open'));
      for (var index = 0; index < 10; index++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
  }

  Future<void> dismissToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets('projected row in the caller map opens the recurring editor', (
    tester,
  ) async {
    final template = _template();
    await route(
      tester,
      _projectedRow(),
      recurringTransactionsById: {_recurringId: template},
    );

    expect(opened, [(TransactionDetailsSheetKind.recurringEditor, template)]);
    expect(remote.bodies, isEmpty);
  });

  testWidgets(
    'projected row missing from the map opens the editor from local SQLite',
    (tester) async {
      await database.upsertTransactions([
        ExpenseEntry(
          id: _recurringId,
          userId: _signedInUserId,
          date: DateTime(2026, 1, 15),
          amountCents: 2500,
          currency: 'USD',
          type: 'expense',
          category: 'Subscriptions',
          createdAt: DateTime(2026, 1, 1),
          isRecurring: true,
          recurrenceRuleJson: _rule().toJson(),
        ),
      ]);

      await route(tester, _projectedRow());

      expect(opened, hasLength(1));
      expect(opened.single.$1, TransactionDetailsSheetKind.recurringEditor);
      expect(opened.single.$2?.id, _recurringId);
      expect(remote.bodies, isEmpty);
      expect(
        opened.map((entry) => entry.$1),
        isNot(contains(TransactionDetailsSheetKind.transaction)),
      );
    },
  );

  testWidgets(
    'projected row missing locally opens the editor from the series read',
    (tester) async {
      remote.response = {'success': true, 'data': _template().toJson()};

      await route(tester, _projectedRow());

      expect(opened, hasLength(1));
      expect(opened.single.$1, TransactionDetailsSheetKind.recurringEditor);
      expect(opened.single.$2?.id, _recurringId);
      expect(remote.bodies.single['operation'], 'getSeries');
      expect(remote.bodies.single['userId'], _signedInUserId);
      expect(remote.bodies.single['recurringId'], _recurringId);
    },
  );

  testWidgets(
    'offline and uncached projected row shows an error and opens nothing',
    (tester) async {
      remote.error = const RecurringReadException('offline');

      await route(tester, _projectedRow());

      expect(opened, isEmpty);
      expect(find.text(_couldNotOpen), findsOneWidget);
      await dismissToast(tester);
    },
  );

  testWidgets('a projected row whose template is gone says so', (tester) async {
    remote.error = const FunctionException(status: 404);

    await route(tester, _projectedRow());

    expect(opened, isEmpty);
    expect(find.text(_noLongerExists), findsOneWidget);
    await dismissToast(tester);
  });

  testWidgets(
    "another member's recurring row reads the series as the signed-in user",
    (tester) async {
      remote.response = {
        'success': true,
        'data': _template(userId: _otherMemberId).toJson(),
      };

      await route(
        tester,
        ExpenseEntry(
          id: '44444444-4444-4444-8444-444444444444',
          userId: _otherMemberId,
          date: DateTime(2026, 2, 15),
          amountCents: 2500,
          currency: 'USD',
          type: 'expense',
          category: 'Subscriptions',
          createdAt: DateTime(2026, 2, 15),
          parentRecurringId: _recurringId,
          scheduledOccurrenceDate: DateTime(2026, 2, 15),
        ),
      );

      expect(remote.bodies.single['userId'], _signedInUserId);
      expect(opened, hasLength(1));
      expect(
        opened.single.$1,
        TransactionDetailsSheetKind.confirmRecurringOccurrence,
      );
    },
  );

  testWidgets(
    'a paid occurrence whose template cannot load opens as a transaction',
    (tester) async {
      remote.error = const RecurringReadException('offline');

      await route(
        tester,
        ExpenseEntry(
          id: '44444444-4444-4444-8444-444444444444',
          userId: _signedInUserId,
          date: DateTime(2026, 2, 15),
          amountCents: 2500,
          currency: 'USD',
          type: 'expense',
          category: 'Subscriptions',
          createdAt: DateTime(2026, 2, 15),
          parentRecurringId: _recurringId,
          scheduledOccurrenceDate: DateTime(2026, 2, 15),
        ),
      );

      // A real transaction stays reachable (pre-6.0.1 behaviour).
      expect(opened.map((entry) => entry.$1), [
        TransactionDetailsSheetKind.transaction,
      ]);
      expect(find.text(_couldNotOpen), findsNothing);
    },
  );

  // Paid before the series existed: an ordinary transaction, whether the row
  // or only the ledger says so.
  for (final (source, opensAs, opensAsFromLedger) in [
    (
      'user',
      TransactionDetailsSheetKind.confirmRecurringOccurrence,
      TransactionDetailsSheetKind.recurringOccurrence,
    ),
    (
      'linked',
      TransactionDetailsSheetKind.transaction,
      TransactionDetailsSheetKind.transaction,
    ),
  ]) {
    testWidgets('a $source payment opens as ${opensAs.name}', (tester) async {
      final date = DateTime(2026, 2, 15);
      final row = ExpenseEntry(
        id: '66666666-6666-4666-8666-666666666666',
        userId: _signedInUserId,
        date: date,
        amountCents: 2500,
        currency: 'USD',
        type: 'expense',
        category: 'Subscriptions',
        createdAt: date,
      );
      final templates = {_recurringId: _template()};
      await route(
        tester,
        row.copyWith(
          parentRecurringId: _recurringId,
          scheduledOccurrenceDate: date,
          recurringConfirmationSource: source,
        ),
        recurringTransactionsById: templates,
      );
      await route(
        tester,
        row,
        recurringTransactionsById: templates,
        recurringOccurrence: RecurringOccurrenceTimelineItem(
          actualTransactionId: row.id,
          actualTransaction: row,
          scheduledOccurrenceDate: date,
          status: 'confirmed',
          confirmationSource: source,
        ),
      );

      expect(opened.map((entry) => entry.$1), [opensAs, opensAsFromLedger]);
    });
  }

  testWidgets('an ordinary row still opens the transaction sheet', (
    tester,
  ) async {
    await route(
      tester,
      ExpenseEntry(
        id: '55555555-5555-4555-8555-555555555555',
        userId: _signedInUserId,
        date: DateTime(2026, 2, 15),
        amountCents: 1000,
        currency: 'USD',
        type: 'expense',
        category: 'Groceries',
        createdAt: DateTime(2026, 2, 15),
      ),
    );

    expect(opened.single.$1, TransactionDetailsSheetKind.transaction);
    expect(remote.bodies, isEmpty);
  });
}

class _Remote implements RecurringReadRemoteDataSource {
  final List<Map<String, dynamic>> bodies = [];
  Object? error;
  dynamic response;

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    bodies.add(body);
    if (error != null) throw error!;
    return response;
  }
}

RecurrenceRule _rule() =>
    RecurrenceRule(frequency: 'monthly', anchorDate: DateTime(2026, 1, 15));

RecurringTransaction _template({String userId = _signedInUserId}) =>
    RecurringTransaction(
      id: _recurringId,
      userId: userId,
      date: DateTime(2026, 1, 15),
      category: 'Subscriptions',
      amount: 25,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: _rule(),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

ExpenseEntry _projectedRow() => ExpenseEntry(
  id: buildProjectedRecurringExpenseId(_recurringId, DateTime(2026, 3, 15)),
  userId: _otherMemberId,
  date: DateTime(2026, 3, 15),
  amountCents: 2500,
  currency: 'USD',
  type: 'expense',
  category: 'Subscriptions',
  createdAt: DateTime(2026, 3, 15),
);
