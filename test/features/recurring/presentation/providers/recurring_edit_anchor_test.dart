import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The stored anchor_date moves only when the user moves the start date
// (the row `date`). A drifted anchor (anchor != date) is a legal state; an
// unrelated edit that rebuilt it from `date` was refused by the server's
// series guard once the series had history.
void main() {
  late Future<http.Response> Function(http.Request request) requestHandler;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) => requestHandler(request)),
    );
  });

  group('recurringEditAnchorDateYmd', () {
    test('an edit that keeps the start date keeps a drifted anchor', () {
      expect(
        recurringEditAnchorDateYmd(
          original: _recurring(),
          startDate: DateTime(2026, 2, 2),
        ),
        '2026-02-01',
      );
    });

    test('keeps the anchor when the start date carries a time of day', () {
      expect(
        recurringEditAnchorDateYmd(
          original: _recurring(),
          startDate: DateTime(2026, 2, 2, 18, 30),
        ),
        '2026-02-01',
      );
    });

    test('a changed start date moves the anchor to the new start', () {
      expect(
        recurringEditAnchorDateYmd(
          original: _recurring(),
          startDate: DateTime(2026, 2, 10),
        ),
        '2026-02-10',
      );
    });

    test('without a known stored rule the anchor is the start date', () {
      expect(
        recurringEditAnchorDateYmd(
          original: null,
          startDate: DateTime(2026, 2, 2),
        ),
        '2026-02-02',
      );
      expect(
        recurringEditAnchorDateYmd(
          original: _recurring(withRule: false),
          startDate: DateTime(2026, 2, 2),
        ),
        '2026-02-02',
      );
    });
  });

  test(
    'Space template amount and split edit keeps the stored anchor in the '
    'request, queued outbox payload, SQLite copy and optimistic row',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(
        householdId: 'household_1',
        splitGroupId: 'split_1',
      );
      await database.upsertTransactions([_entry(original)]);
      Map<String, dynamic>? capturedBody;
      requestHandler = (request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        throw const SocketException('offline');
      };
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider('household_1').notifier)
          .addRecurring(original);

      await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateRecurringExpense(
            userId: 'user_1',
            expenseId: original.id,
            amount: 150,
            category: original.category,
            currency: 'USD',
            startDate: DateTime(2026, 2, 2),
            frequency: 'monthly',
            householdId: 'household_1',
            previousHouseholdId: 'household_1',
            customSplitType: SplitType.percentage,
            customSplits: _percentageSplits(),
            payerUserId: 'user_1',
            reSplitRequested: true,
            accountId: 'wallet_usd',
          );

      final requestUpdates = capturedBody?['updates'] as Map<String, dynamic>;
      expect(requestUpdates['date'], '2026-02-02');
      expect(
        (requestUpdates['recurrence_rule'] as Map)['anchor_date'],
        '2026-02-01',
      );

      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      final queuedUpdates = payload['updates'] as Map<String, dynamic>;
      expect(queuedUpdates['date'], '2026-02-02');
      expect(
        (queuedUpdates['recurrence_rule'] as Map)['anchor_date'],
        '2026-02-01',
      );

      final localRow = (await database.getRecurringTransactions(
        userId: 'user_1',
        householdId: 'household_1',
      )).single;
      expect(localRow.amountCents, 15000);
      expect(localRow.recurrenceRuleJson?['anchor_date'], '2026-02-01');

      final optimistic = container
          .read(recurringTransactionsProvider('household_1'))
          .data
          .valueOrNull
          ?.singleWhere((row) => row.id == original.id);
      expect(optimistic?.amount, 150);
      expect(optimistic?.date, DateTime(2026, 2, 2));
      expect(optimistic?.recurrenceRule?.anchorDate, DateTime(2026, 2, 1));
    },
  );

  test('frequency and interval edits do not move the anchor', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final original = _recurring();
    await database.upsertTransactions([_entry(original)]);
    Map<String, dynamic>? capturedBody;
    requestHandler = (request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _successResponse(request, capturedBody!);
    };
    final container = _container(database);
    addTearDown(container.dispose);
    container
        .read(recurringTransactionsProvider(null).notifier)
        .addRecurring(original);

    final saved = await container
        .read(recurringTransactionSaveProvider.notifier)
        .updateRecurringExpense(
          userId: 'user_1',
          expenseId: original.id,
          amount: 100,
          category: original.category,
          currency: 'USD',
          startDate: DateTime(2026, 2, 2),
          frequency: 'custom',
          interval: 2,
          accountId: 'wallet_usd',
        );

    final rule = (capturedBody?['updates'] as Map)['recurrence_rule'] as Map;
    expect(rule['frequency'], 'custom');
    expect(rule['interval'], 2);
    expect(rule['anchor_date'], '2026-02-01');
    expect(saved?.recurrenceRule?.anchorDate, DateTime(2026, 2, 1));
  });

  test(
    'income start-date change sends anchor_date = date = new start',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final original = _recurring(type: 'income', category: 'income:salary');
      await database.upsertTransactions([_entry(original)]);
      Map<String, dynamic>? capturedBody;
      requestHandler = (request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        throw const SocketException('offline');
      };
      final container = _container(database);
      addTearDown(container.dispose);
      container
          .read(recurringTransactionsProvider(null).notifier)
          .addRecurring(original);

      await container
          .read(recurringTransactionSaveProvider.notifier)
          .updateRecurringIncome(
            userId: 'user_1',
            expenseId: original.id,
            amount: 100,
            category: 'income:salary',
            currency: 'USD',
            startDate: DateTime(2026, 2, 15),
            frequency: 'monthly',
            accountId: 'wallet_usd',
          );

      final requestUpdates = capturedBody?['updates'] as Map<String, dynamic>;
      expect(requestUpdates['date'], '2026-02-15');
      expect(
        (requestUpdates['recurrence_rule'] as Map)['anchor_date'],
        '2026-02-15',
      );
      final mutation = (await database.getOutboxMutations()).single;
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      expect(
        ((payload['updates'] as Map)['recurrence_rule'] as Map)['anchor_date'],
        '2026-02-15',
      );
      final optimistic = container
          .read(recurringTransactionsProvider(null))
          .data
          .valueOrNull
          ?.singleWhere((row) => row.id == original.id);
      expect(optimistic?.recurrenceRule?.anchorDate, DateTime(2026, 2, 15));
    },
  );

  test('income amount edit keeps a drifted anchor', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final original = _recurring(type: 'income', category: 'income:salary');
    await database.upsertTransactions([_entry(original)]);
    Map<String, dynamic>? capturedBody;
    requestHandler = (request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _successResponse(request, capturedBody!);
    };
    final container = _container(database);
    addTearDown(container.dispose);
    container
        .read(recurringTransactionsProvider(null).notifier)
        .addRecurring(original);

    await container
        .read(recurringTransactionSaveProvider.notifier)
        .updateRecurringIncome(
          userId: 'user_1',
          expenseId: original.id,
          amount: 250,
          category: 'income:salary',
          currency: 'USD',
          startDate: DateTime(2026, 2, 2),
          frequency: 'monthly',
          accountId: 'wallet_usd',
        );

    final requestUpdates = capturedBody?['updates'] as Map<String, dynamic>;
    expect(requestUpdates['date'], '2026-02-02');
    expect(
      (requestUpdates['recurrence_rule'] as Map)['anchor_date'],
      '2026-02-01',
    );
  });

  test('a new template still anchors on its start date', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    Map<String, dynamic>? capturedBody;
    requestHandler = (request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _successResponse(request, capturedBody!);
    };
    final container = _container(database);
    addTearDown(container.dispose);

    await container
        .read(recurringTransactionSaveProvider.notifier)
        .saveRecurringExpense(
          userId: 'user_1',
          amount: 120,
          category: 'housing',
          currency: 'USD',
          startDate: DateTime(2026, 2, 7),
          frequency: 'monthly',
          accountId: 'wallet_usd',
        );

    expect(
      (capturedBody?['recurrence_rule'] as Map)['anchor_date'],
      '2026-02-07',
    );
  });
}

ProviderContainer _container(MonekoDatabase database) {
  return ProviderContainer(
    overrides: [
      authProvider.overrideWith(_TestAuth.new),
      localDatabaseProvider.overrideWith((ref) async => database),
      householdScopeProvider.overrideWithValue(
        const HouseholdScope(
          viewMode: ViewMode.household,
          selected: SelectedHouseholdState(householdId: 'household_1'),
          portfolioHouseholdIds: {},
        ),
      ),
    ],
  );
}

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'user@example.com');
}

List<MemberSplit> _percentageSplits() => [
  MemberSplit(member: _member('user_1'), percentage: 60),
  MemberSplit(member: _member('user_2'), percentage: 40),
];

HouseholdMember _member(String userId) {
  final now = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: 'member_$userId',
    householdId: 'household_1',
    userId: userId,
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

/// A template whose stored anchor (Feb 1) drifted one day from its `date`
/// (Feb 2).
RecurringTransaction _recurring({
  String? householdId,
  String type = 'expense',
  String category = 'housing',
  String? splitGroupId,
  bool withRule = true,
}) {
  final date = DateTime(2026, 2, 2);
  return RecurringTransaction(
    id: 'recurring_1',
    userId: 'user_1',
    date: date,
    category: category,
    description: 'Rent',
    amount: 100,
    currency: 'USD',
    ownerType: 'me',
    privacyScope: 'full',
    householdId: householdId,
    payerUserId: householdId == null ? null : 'user_1',
    splitGroupId: splitGroupId,
    accountId: 'wallet_usd',
    recurrenceRule: withRule
        ? RecurrenceRule(frequency: 'monthly', anchorDate: DateTime(2026, 2, 1))
        : null,
    type: type,
    attachments: const [],
    createdAt: date,
    updatedAt: date,
  );
}

ExpenseEntry _entry(RecurringTransaction recurring) {
  return ExpenseEntry(
    id: recurring.id,
    userId: recurring.userId!,
    householdId: recurring.householdId,
    date: recurring.date,
    amountCents: (recurring.amount * 100).round(),
    currency: recurring.currency,
    category: recurring.category,
    createdAt: recurring.createdAt,
    rawText: recurring.description,
    walletId: recurring.accountId,
    type: recurring.type,
    isRecurring: true,
    recurrenceRuleJson: recurring.recurrenceRule?.toJson(),
  );
}

http.Response _successResponse(
  http.Request request,
  Map<String, dynamic> body,
) {
  final updates = body['updates'] as Map<String, dynamic>?;
  final amount = updates == null
      ? (body['amount'] as num).toDouble()
      : (updates['amount_cents'] as num).toDouble() / 100;
  final category = updates?['category'] ?? body['category'];
  return http.Response(
    jsonEncode({
      'success': true,
      'data': {
        'id': body['expenseId'] ?? body['clientRecordId'],
        'user_id': body['userId'],
        'date': updates?['date'] ?? body['date'],
        'category': category,
        'amount': amount,
        'currency': updates?['currency'] ?? body['currency'],
        'owner_type': 'me',
        'privacy_scope': 'full',
        'household_id': updates?['household_id'] ?? body['householdId'],
        'account_id': updates?['account_id'] ?? body['accountId'],
        'recurrence_rule':
            updates?['recurrence_rule'] ?? body['recurrence_rule'],
        'type': category.toString().startsWith('income:')
            ? 'income'
            : 'expense',
        'created_at': '2026-02-01T00:00:00.000Z',
        'updated_at': '2026-02-02T00:00:00.000Z',
      },
    }),
    200,
    headers: {'content-type': 'application/json'},
    request: request,
  );
}
