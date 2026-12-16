import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// The rows of a Space on this device that an import is compared against.
///
/// Both reads keep the transactions feed's rules (no recurring templates, no
/// deleted or failed rows, local rows while their change is queued) and leave
/// out transfers. Personal Space reads also leave out split rows, as the
/// analytics history they replace did. In a shared Space split rows are its
/// ordinary transactions, as in the Space's own transaction list.
class ImportExistingRows {
  ImportExistingRows(this._database);

  static const int _historyPageSize = 500;

  final Future<MonekoDatabase> Function() _database;

  /// The Space's rows dated [first] to [last], both included. The duplicate
  /// key includes the date, so these are all the rows an imported row dated
  /// in that range can duplicate.
  Future<List<ExpenseEntry>> datedBetween({
    required String userId,
    required String? householdId,
    required DateTime first,
    required DateTime last,
  }) async {
    final database = await _database();
    final rows = await database.getFeedTransactionsDatedBetween(
      userId: userId,
      householdId: householdId,
      first: first,
      last: last,
    );
    return rows
        .where((entry) => _isCompared(entry, personal: householdId == null))
        .toList(growable: false);
  }

  /// The ids of the rows [datedBetween] returns that are only on this device:
  /// their change is still queued.
  Future<Set<String>> queuedIdsDatedBetween({
    required String userId,
    required String? householdId,
    required DateTime first,
    required DateTime last,
  }) async {
    final database = await _database();
    return database.getQueuedTransactionIdsDatedBetween(
      userId: userId,
      householdId: householdId,
      first: first,
      last: last,
    );
  }

  /// Every Personal Space row, newest first, for recurring inference. Stops
  /// reading when [isCurrent] turns false.
  Future<List<ExpenseEntry>> personalHistory({
    required String userId,
    required bool Function() isCurrent,
  }) async {
    final database = await _database();
    final query = LocalTransactionsFeedQuery(
      userId: userId,
      householdId: null,
      pageSize: _historyPageSize,
    );
    final items = <ExpenseEntry>[];
    LocalTransactionFeedCursor? cursor;
    while (isCurrent()) {
      final page = await database.getTransactionsFeedPage(
        query.copyWith(cursor: cursor),
      );
      items.addAll(
        page.items.where((entry) => _isCompared(entry, personal: true)),
      );
      if (!page.hasMore || page.items.isEmpty) break;
      cursor = page.nextCursor;
      // SQLite reads run on this isolate. Give the frame a turn per page.
      await Future<void>.delayed(Duration.zero);
    }
    return items;
  }
}

bool _isCompared(ExpenseEntry entry, {required bool personal}) =>
    !entry.id.startsWith('transfer:') &&
    (!personal || entry.splitGroupId?.trim().isNotEmpty != true);

/// Read only by the import wizard, while it is open.
final importExistingRowsProvider = Provider<ImportExistingRows>(
  (ref) => ImportExistingRows(() => ref.read(localDatabaseProvider.future)),
);
