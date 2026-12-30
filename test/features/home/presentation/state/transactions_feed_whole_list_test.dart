import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

// Until a Space was compared with the server, Home reads the whole list of a
// month, and the Pocket month of the same Space reads its expenses.

const _user = 'user-1';
const _space = 'space-1';

TransactionsFeedQuery _query(
  String type, {
  int month = 12,
  String currency = 'EUR',
  String? space,
  int pageSize = 500,
  String? granularity,
}) => TransactionsFeedQuery(
  userId: _user,
  householdId: space,
  selectedCurrency: currency,
  selectedCategory: null,
  selectedType: type,
  searchQuery: '',
  startDate: DateTime(2026, month),
  endDate: DateTime(2026, month + 1, 0),
  pageSize: pageSize,
  summaryIntervalGranularity: granularity,
);

ExpenseEntry _entry(
  String id, {
  String type = 'expense',
  int month = 12,
  String currency = 'EUR',
  String? space,
}) => ExpenseEntry(
  id: id,
  userId: _user,
  householdId: space,
  date: DateTime(2026, month, 5),
  createdAt: DateTime.utc(2026, month, 5, 12),
  updatedAt: DateTime.utc(2026, month, 5, 12),
  amountCents: 1000,
  currency: currency,
  category: type == 'income' ? 'salary' : 'food',
  type: type,
);

class _Server extends TransactionsFeedService {
  final entries = [
    _entry('coffee'),
    _entry('salary', type: 'income'),
    _entry('dollars', currency: 'USD'),
    _entry('november', month: 11),
    _entry('shared', space: _space),
  ];
  final asked = <TransactionsFeedQuery>[];
  bool isDown = false;
  int running = 0;
  final runningAtOnce = <int>[];

  List<String> get askedTypes => [
    for (final query in asked) query.selectedType,
  ];

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    asked.add(query);
    runningAtOnce.add(++running);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    running--;
    if (isDown) throw Exception('connection lost');
    return TransactionsFeedPageResult(
      items: [
        for (final entry in entries)
          if (entry.householdId == query.householdId &&
              entry.currency == query.selectedCurrency &&
              !entry.date.isBefore(query.startDate!) &&
              !entry.date.isAfter(query.endDate!) &&
              (query.selectedType == 'all' || entry.type == query.selectedType))
            entry,
      ],
      hasMore: false,
      nextCursor: null,
    );
  }

  @override
  Future<TransactionsFeedSummary> fetchSummary(TransactionsFeedQuery query) =>
      throw UnimplementedError();
}

void main() {
  late MonekoDatabase database;
  late _Server server;
  late LocalFirstTransactionsFeedService service;

  setUp(() {
    database = MonekoDatabase.inMemory();
    server = _Server();
    service = LocalFirstTransactionsFeedService(
      database: database,
      remote: server,
    );
  });

  tearDown(() => database.close());

  Future<List<String>> read(TransactionsFeedQuery query) async => [
    for (final entry in await service.fetchAllPages(query)) entry.id,
  ];

  test('the expenses of a month are part of the list Home has read', () async {
    expect(
      await read(_query('all', granularity: 'daily')),
      unorderedEquals(['coffee', 'salary']),
    );
    expect(await read(_query('expense')), ['coffee']);
    expect(await read(_query('income')), ['salary']);
    expect(server.askedTypes, ['all']);

    // The newest entries, too, and the page that shows what is on the device.
    final newest = await service.fetchPage(_query('expense', pageSize: 5));
    expect(newest.items.map((entry) => entry.id), ['coffee']);
    expect(await service.fetchCachedSnapshot(_query('expense')), isNotNull);
    expect(await service.fetchLedger(_query('expense')), hasLength(1));
    expect(server.askedTypes, ['all']);

    // And an entry of the sync is in it from then on.
    await database.upsertTransactions([_entry('tea')]);
    expect(await read(_query('expense')), unorderedEquals(['coffee', 'tea']));
  });

  test('it counts as read for whoever asks the device itself', () async {
    TransactionsFeedQuery query(String type) =>
        _query(type).copyWith(selectedCurrencies: ['EUR', 'USD']);
    await read(query('all'));
    expect(await read(query('expense')), ['coffee']);
    expect(server.askedTypes, ['all']);
    // What Pockets in two currencies ask before they count from this list.
    expect(
      await database.isTransactionsFeedCacheComplete(
        LocalTransactionsFeedQuery(
          userId: _user,
          householdId: null,
          currency: 'EUR',
          currencies: const ['EUR', 'USD'],
          type: 'expense',
          startDate: DateTime(2026, 12),
          endDate: DateTime(2026, 12, 31),
          pageSize: 500,
        ),
      ),
      isTrue,
    );
  });

  test('who asks while that list is on its way waits for it', () async {
    final whole = read(_query('all'));
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final expenses = read(_query('expense'));
    final again = read(_query('all', pageSize: 60));
    expect(await expenses, ['coffee']);
    expect(await again, unorderedEquals(['coffee', 'salary']));
    expect(await whole, hasLength(2));
    expect(server.askedTypes, ['all']);
  });

  test('when that list fails, the expenses are read on their own', () async {
    server.isDown = true;
    final whole = read(_query('all'));
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final expenses = read(_query('expense'));
    expect(await whole, isEmpty);
    server.isDown = false;
    expect(await expenses, ['coffee']);
    expect(server.askedTypes, ['all', 'expense']);

    // It is not taken for read: the next one asks.
    expect(await read(_query('all')), hasLength(2));
    expect(server.askedTypes, ['all', 'expense', 'all']);
  });

  test('a dead connection makes nobody wait for more than one other', () async {
    server.isDown = true;
    await Future.wait([
      for (final granularity in [null, 'daily', 'weekly', 'monthly'])
        read(_query('all', granularity: granularity)),
      read(_query('expense')),
    ]);
    expect(server.runningAtOnce, [1, 1, 2, 3, 4]);
  });

  test('it answers for its own month, currency and Space only', () async {
    await read(_query('all'));
    expect(await read(_query('expense', month: 11)), ['november']);
    expect(await read(_query('expense', currency: 'USD')), ['dollars']);
    expect(await read(_query('expense', space: _space)), ['shared']);
    expect(server.askedTypes, ['all', 'expense', 'expense', 'expense']);
  });

  test('expenses do not answer for the whole list', () async {
    await read(_query('expense'));
    expect(await read(_query('all')), hasLength(2));
    expect(server.askedTypes, ['expense', 'all']);
  });

  test('the lists of a Space that was left are read again', () async {
    await read(_query('all', space: _space));
    await read(_query('all'));
    server.asked.clear();

    await database.deleteSyncedScope(
      localScopeKey(userId: _user, householdId: _space),
    );
    expect(await read(_query('expense', space: _space)), ['shared']);
    expect(await read(_query('expense')), ['coffee']);
    expect(server.asked.map((query) => query.householdId), [_space]);
  });
}
