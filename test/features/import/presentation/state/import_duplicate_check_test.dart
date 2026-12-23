import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@test.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }

  /// Rows this device wrote that SQLite does not hold yet.
  void setPendingExpenses(List<ExpenseEntry> expenses) {
    state = state.copyWith(pendingExpenses: expenses);
  }
}

typedef _Range = ({String? householdId, DateTime first, DateTime last});

/// The SQLite reads, recorded, each held until its gate opens.
class _ExistingRows extends ImportExistingRows {
  _ExistingRows(MonekoDatabase database) : super(() async => database);

  final ranges = <_Range>[];
  final rangeReadIds = <String>{};
  var historyReads = 0;
  Completer<void>? rangeGate;
  Completer<void>? historyGate;

  @override
  Future<List<ExpenseEntry>> datedBetween({
    required String userId,
    required String? householdId,
    required DateTime first,
    required DateTime last,
  }) async {
    ranges.add((householdId: householdId, first: first, last: last));
    final gate = rangeGate;
    if (gate != null) await gate.future;
    final rows = await super.datedBetween(
      userId: userId,
      householdId: householdId,
      first: first,
      last: last,
    );
    rangeReadIds.addAll(rows.map((row) => row.id));
    return rows;
  }

  @override
  Future<List<ExpenseEntry>> personalHistory({
    required String userId,
    required bool Function() isCurrent,
  }) async {
    historyReads++;
    final gate = historyGate;
    if (gate != null) await gate.future;
    return super.personalHistory(userId: userId, isCurrent: isCurrent);
  }
}

class _CsvPicker extends FilePickerPlatform {
  String csv = '';

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    return _CsvFile(utf8.encode(csv));
  }
}

final class _CsvFile extends PlatformFile {
  _CsvFile(this._bytes);

  final Uint8List _bytes;

  @override
  String get name => 'statement.csv';

  @override
  Uri get uri => Uri.file('/fixtures/statement.csv');

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int lengthSync() => _bytes.length;

  @override
  Future<int> length() async => lengthSync();

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  Stream<Uint8List> readAsByteStream() async* {
    yield _bytes;
  }
}

ExpenseEntry _stored(
  String id, {
  required DateTime date,
  required int amountCents,
  required String description,
  String? householdId,
  String? splitGroupId,
}) {
  return ExpenseEntry(
    id: id,
    userId: 'user-1',
    householdId: householdId,
    splitGroupId: splitGroupId,
    date: date,
    amountCents: amountCents,
    currency: 'TRY',
    // The import parser's name for the file's 'food'.
    category: 'food & drinks',
    createdAt: date,
    type: 'expense',
    rawText: description,
  );
}

const _headers = [
  'date',
  'description',
  'amount',
  'category',
  'currency',
  'type',
];

const _mapping = ImportMapping(
  fieldToColumnIndex: {
    ImportField.date: 0,
    ImportField.description: 1,
    ImportField.amount: 2,
    ImportField.category: 3,
    ImportField.currency: 4,
    ImportField.type: 5,
  },
);

List<String> _line(String date, String description, String amount) => [
  date,
  description,
  amount,
  'food',
  'TRY',
  'expense',
];

Future<void> _until(bool Function() condition) async {
  for (var turn = 0; turn < 400 && !condition(); turn++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}

void main() {
  late Future<http.Response> Function(http.Request) handler;
  late _CsvPicker picker;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(fileInput: '');
    picker = _CsvPicker();
    FilePickerPlatform.instance = picker;
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) => handler(request)),
    );
    handler = (request) async => http.Response(
      jsonEncode({
        'access_token':
            'e30.${base64Url.encode(utf8.encode(jsonEncode({'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})))}.signature',
        'refresh_token': 'refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': 'user-1',
          'aud': 'authenticated',
          'app_metadata': {},
          'user_metadata': {},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'user@test.com',
      password: 'fixture-password',
    );
  });

  late MonekoDatabase database;
  late _ExistingRows existing;
  late List<Map<String, dynamic>> sent;
  late List<Map<String, dynamic>> sentBodies;
  // The rows the server holds, by description.
  late List<String> serverStored;

  setUp(() {
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    existing = _ExistingRows(database);
    sent = [];
    sentBodies = [];
    serverStored = [];
    handler = (request) async {
      expect(request.url.path, '/functions/v1/save-transactions-batch');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      sentBodies.add(body);
      final rows = (body['transactions'] as List).cast<Map<String, dynamic>>();
      sent.addAll(rows);
      // As save-transactions-batch: with skipSemanticDuplicates, a row
      // matching a stored row is skipped, once per stored row.
      final stored = [...serverStored];
      final results = [
        for (final (index, row) in rows.indexed)
          if (body['skipSemanticDuplicates'] == true &&
              stored.remove(row['description']))
            {
              'index': index,
              'success': false,
              'duplicate': true,
              'duplicateKind': 'semantic',
            }
          else
            {'index': index, 'success': true, 'id': 'saved-$index'},
      ];
      return http.Response(
        jsonEncode({'success': true, 'results': results}),
        200,
        headers: {'content-type': 'application/json'},
      );
    };
  });

  Future<ProviderContainer> wizard({
    List<Override> overrides = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        authProvider.overrideWith(_Auth.new),
        analyticsProvider.overrideWith(_Analytics.new),
        importExistingRowsProvider.overrideWithValue(existing),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    final keepAlive = container.listen(importWizardProvider, (_, __) {});
    addTearDown(keepAlive.close);
    return container;
  }

  /// Loads a file's rows the way a mapping change does.
  void loadRows(ProviderContainer container, List<List<String>> lines) {
    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(
      table: ImportTable(headers: _headers, rows: lines),
      mapping: _mapping,
    );
    notifier.updateMapping(ImportField.date, 0);
  }

  ImportWizardState stateOf(ProviderContainer container) =>
      container.read(importWizardProvider);

  test(
    'the preview opens with rows that duplicate stored rows marked',
    () async {
      await database.upsertTransactions([
        _stored(
          'kira',
          date: DateTime(2024, 3, 1),
          amountCents: 1000,
          description: 'kira',
        ),
      ]);
      final container = await wizard();
      final shown = <ImportWizardState>[];
      final listener = container.listen(
        importWizardProvider,
        (_, next) => shown.add(next),
      );
      addTearDown(listener.close);
      final gate = existing.rangeGate = Completer<void>();
      picker.csv =
          'date,description,amount,category,currency,type\n'
          '2024-03-01,kira,10.00,food,TRY,expense\n'
          '2024-03-02,kahve,20.00,food,TRY,expense\n';

      final picking = container
          .read(importWizardProvider.notifier)
          .pickFile(allowedExtensions: ['csv']);
      await _until(() => existing.ranges.isNotEmpty);

      // The file is read, its rows are not shown until the comparison ends.
      expect(existing.ranges, [
        (
          householdId: null,
          first: DateTime(2024, 3, 1),
          last: DateTime(2024, 3, 2),
        ),
      ]);
      expect(stateOf(container).isParsing, isTrue);
      expect(stateOf(container).parsedRows, isEmpty);

      gate.complete();
      await picking;

      final state = stateOf(container);
      expect(state.errorMessage, isNull);
      expect(state.isCheckingDuplicates, isFalse);
      expect(state.parsedRows.map((row) => row.description), ['kira', 'kahve']);
      expect(state.parsedRows.map((row) => row.isDuplicate), [true, false]);
      expect(state.parsedRows.first.duplicateReason, DuplicateReason.inDb);
      // By default duplicates are left out.
      expect(state.skipDuplicates, isTrue);
      expect(
        prepareImportTransactions(
          state.parsedRows,
          skipDuplicates: state.skipDuplicates,
          defaultCurrency: 'TRY',
        ).transactions.map((transaction) => transaction['description']),
        ['kahve'],
      );
      // No state ever showed the duplicate as a confirmed new row.
      for (final published in shown) {
        if (published.isCheckingDuplicates) continue;
        for (final row in published.parsedRows) {
          if (row.description == 'kira') expect(row.isDuplicate, isTrue);
        }
      }
    },
  );

  // Owner decision (2026-12-16): the server is authoritative for stored
  // duplicates, per occurrence; the device marking is a preview. Every row
  // is sent with skipSemanticDuplicates.
  test('while the comparison runs nothing is sent, and an immediate import '
      'has the server skip the duplicate', () async {
    serverStored = ['kira'];
    await database.upsertTransactions([
      _stored(
        'kira',
        date: DateTime(2024, 3, 1),
        amountCents: 1000,
        description: 'kira',
      ),
    ]);
    final container = await wizard();
    final notifier = container.read(importWizardProvider.notifier);
    final gate = existing.rangeGate = Completer<void>();

    loadRows(container, [
      _line('2024-03-01', 'kira', '10.00'),
      _line('2024-03-02', 'kahve', '20.00'),
    ]);
    await pumpEventQueue();
    expect(stateOf(container).isCheckingDuplicates, isTrue);

    // The user confirms before the slow read has finished.
    final importing = notifier.importRows();
    await pumpEventQueue();
    expect(stateOf(container).isImporting, isTrue);
    expect(sent, isEmpty);

    gate.complete();
    await importing;

    expect(sent.map((transaction) => transaction['description']),
        ['kira', 'kahve']);
    expect(sentBodies.single['skipSemanticDuplicates'], isTrue);
    final state = stateOf(container);
    expect(state.importedCount, 1);
    expect(state.isCheckingDuplicates, isFalse);
    expect(state.parsedRows.first.isDuplicate, isTrue);
  });

  test(
    'only the file\'s dates are read, and its first and last day compare',
    () async {
      await database.upsertTransactions([
        _stored(
          'before',
          date: DateTime(2024, 2, 29),
          amountCents: 1000,
          description: 'kira',
        ),
        _stored(
          'on-first',
          date: DateTime(2024, 3, 1),
          amountCents: 1000,
          description: 'kira',
        ),
        _stored(
          'on-last',
          date: DateTime(2024, 3, 31),
          amountCents: 1000,
          description: 'kira',
        ),
        _stored(
          'after',
          date: DateTime(2024, 4, 1),
          amountCents: 1000,
          description: 'kira',
        ),
      ]);
      final container = await wizard();

      loadRows(container, [
        _line('2024-03-01', 'kira', '10.00'),
        _line('2024-03-15', 'kahve', '20.00'),
        _line('2024-03-31', 'kira', '10.00'),
      ]);
      await pumpEventQueue();

      expect(existing.ranges, [
        (
          householdId: null,
          first: DateTime(2024, 3, 1),
          last: DateTime(2024, 3, 31),
        ),
      ]);
      expect(existing.rangeReadIds, {'on-first', 'on-last'});
      expect(stateOf(container).parsedRows.map((row) => row.isDuplicate), [
        true,
        false,
        true,
      ]);

      // Edits inside the dates read do not read again.
      final notifier = container.read(importWizardProvider.notifier);
      notifier.updateParsedRow(
        stateOf(container).parsedRows[1].copyWith(date: DateTime(2024, 3, 20)),
      );
      await pumpEventQueue();
      expect(existing.ranges, hasLength(1));
      expect(stateOf(container).isCheckingDuplicates, isFalse);
    },
  );

  test('rows this device has not synced yet count as existing', () async {
    // Written locally, its change still queued.
    await database.writeOptimisticTransaction(
      entry: _stored(
        'local-kira',
        date: DateTime(2024, 3, 1),
        amountCents: 1000,
        description: 'kira',
      ),
      clientMutationId: 'mutation-kira',
      operation: 'create',
      payload: const {},
    );
    final container = await wizard();
    // Not in SQLite yet at all.
    (container.read(analyticsProvider.notifier) as _Analytics)
        .setPendingExpenses([
          _stored(
            'optimistic_kahve',
            date: DateTime(2024, 3, 2),
            amountCents: 2000,
            description: 'kahve',
          ),
        ]);

    loadRows(container, [
      _line('2024-03-01', 'kira', '10.00'),
      _line('2024-03-02', 'kahve', '20.00'),
      _line('2024-03-03', 'yeni', '30.00'),
    ]);
    await pumpEventQueue();
    expect(stateOf(container).parsedRows.map((row) => row.isDuplicate), [
      true,
      true,
      false,
    ]);

    // Lead decision (2026-12-16): a row matching a transaction only pending
    // on this device is not sent; that transaction syncs by itself.
    await container.read(importWizardProvider.notifier).importRows();
    expect(sent.map((transaction) => transaction['description']), ['yeni']);
    expect(sentBodies.single['skipSemanticDuplicates'], isTrue);
  });

  // One file with two identical purchases. The first row is always the one
  // the first attempt did not store: it must be stored by the next, never be
  // taken for its stored twin.
  group('identical rows, the first one not stored at first', () {
    const space = 'space-left';
    final file = [
      _line('2024-03-01', 'kahve', '3.00'),
      _line('2024-03-01', 'kahve', '3.00'),
      _line('2024-03-02', 'cay', '2.00'),
    ];
    late List<({String key, String? space, String content})> stored;
    late http.Response Function() firstReply;

    http.Response json(int status, Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

    setUp(() {
      stored = [];
      var attempt = 0;
      // As save-transactions-batch: keyed rows once per user; with
      // skipSemanticDuplicates, stored rows of the same Space whose key is not
      // in this request are skipped once each.
      handler = (request) async {
        if (!request.url.path.endsWith('/save-transactions-batch')) {
          return json(200, {});
        }
        attempt++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentBodies.add(body);
        final target = body['householdId'] as String?;
        final rows = (body['transactions'] as List)
            .cast<Map<String, dynamic>>();
        String keyOf(int index) =>
            rows[index]['idempotencyKey'] as String? ??
            '${body['debugTraceId']}:$index';
        String contentOf(int index) =>
            '${rows[index]['date']}|${rows[index]['amount']}|'
            '${rows[index]['description']}';
        final keys = {for (var i = 0; i < rows.length; i++) keyOf(i)};
        final twins = [
          if (body['skipSemanticDuplicates'] == true)
            for (final row in stored)
              if (row.space == target && !keys.contains(row.key)) row.content,
        ];
        final results = <Map<String, dynamic>>[];
        for (var index = 0; index < rows.length; index++) {
          if (stored.any((row) => row.key == keyOf(index))) {
            results.add({
              'index': index,
              'success': false,
              'duplicate': true,
              'duplicateKind': 'request',
            });
          } else if (twins.remove(contentOf(index))) {
            results.add({
              'index': index,
              'success': false,
              'duplicate': true,
              'duplicateKind': 'semantic',
            });
          } else if (attempt == 1 && index == 0) {
            results.add({'index': index, 'success': false, 'error': 'failed'});
          } else {
            stored.add((
              key: keyOf(index),
              space: target,
              content: contentOf(index),
            ));
            results.add({
              'index': index,
              'success': true,
              'data': {
                'id': 'saved-${stored.length}',
                'user_id': 'user-1',
                'household_id': target,
                'amount_cents': ((rows[index]['amount'] as num) * 100).round(),
                'currency': 'TRY',
                'category': 'food',
                'date': rows[index]['date'],
                'created_at': rows[index]['clientCreatedAt'],
                'type': 'expense',
              },
            });
          }
        }
        return attempt == 1
            ? firstReply()
            : json(200, {
                'success': results.every(
                  (result) =>
                      result['success'] == true || result['duplicate'] == true,
                ),
                'results': results,
              });
      };
    });

    void expectEachRowStoredOnce() => expect(
      [for (final row in stored) row.content]..sort(),
      ['2024-03-01|3.0|kahve', '2024-03-01|3.0|kahve', '2024-03-02|2.0|cay'],
    );

    Future<ProviderContainer> open() => wizard(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async => database),
        aiInputCaptureRepositoryProvider.overrideWith(
          (ref) async => AiInputCaptureRepository(
            database,
            directory: () async => Directory.systemTemp,
          ),
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );

    Future<void> importFile(ProviderContainer container, {String? to}) async {
      final notifier = container.read(importWizardProvider.notifier);
      notifier.setTargetWallet(householdId: to, isPortfolio: false);
      loadRows(container, file);
      await pumpEventQueue();
      await notifier.importRows();
    }

    test('an unanswered request is repeated whole', () async {
      firstReply = () => throw http.ClientException('Connection closed');
      final container = await open();
      await importFile(container);
      expect(sentBodies, hasLength(2));
      expect(sentBodies.last['transactions'], hasLength(3));
      expectEachRowStoredOnce();
      expect(stateOf(container).importedCount, 3);
    });

    test('the file is imported again after a restart', () async {
      firstReply = () => json(200, {
        'success': false,
        'results': [
          {'index': 0, 'success': false, 'error': 'failed'},
          {'index': 1, 'success': true},
          {'index': 2, 'success': true},
        ],
      });
      final container = await open();
      await importFile(container);
      expect(stateOf(container).failedCount, 1);
      container.dispose();
      await importFile(await open());
      expectEachRowStoredOnce();
    });

    test('a batch its Space refuses is held through a restart and goes to '
        'Personal whole, with the same keys', () async {
      firstReply = () => json(403, {
        'success': false,
        'code': 'UNAUTHORIZED',
        'error': 'Forbidden household scope',
      });
      final first = await open();
      await importFile(first, to: space);
      expect(
        stateOf(first).errorMessage,
        "Not saved yet: you're no longer a member of this Space.",
      );
      expect(stateOf(first).failedCount, 3);
      // What the page does once an import ends.
      first.read(importWizardProvider.notifier).resetAfterImport();
      await pumpEventQueue();
      first.dispose();

      final container = await open();
      final activity = await container.read(
        expenseActivityProvider('user-1').future,
      );
      expect(activity.values.single.status, ExpenseActivityStatus.review);
      expect(activity.values.single.source, ExpenseActivitySource.file);
      final review = container.read(pocketSaveReviewProvider);
      final held = (await review.find(
        clientMutationId: activity.keys.single,
      ))!;
      expect(held.lastError, spaceAccessRevokedCode);
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await coordinator.drainOutbox();
      expect(sentBodies, hasLength(1), reason: 'waits for the user');

      expect(
        await review.retry(
          held,
          date: DateTime(2024, 3, 1),
          pocket: null,
          toPersonal: true,
        ),
        isTrue,
      );
      await coordinator.drainOutbox();
      final [before, after] = sentBodies;
      expect(after.containsKey('householdId'), isFalse);
      expect(after['skipSemanticDuplicates'], before['skipSemanticDuplicates']);
      expect(
        [
          for (final row in after['transactions'] as List)
            (row as Map)['idempotencyKey'],
        ],
        [for (var i = 0; i < 3; i++) '${before['debugTraceId']}:$i'],
      );
      expectEachRowStoredOnce();
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
    });

    test('rows a reviewed batch could not save are held alone and are never '
        'taken for their stored twin', () async {
      firstReply = () => json(403, {'success': false, 'code': 'UNAUTHORIZED'});
      final server = handler;
      final container = await open();
      await importFile(container, to: space);
      final review = container.read(pocketSaveReviewProvider);
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      Future<LocalMutationOutboxData> held() async =>
          (await database.getReviewedTransactionCreates('user-1')).single;
      Future<void> saveToPersonal() async {
        await review.retry(
          await held(),
          date: DateTime(2024, 3, 1),
          pocket: null,
          toPersonal: true,
        );
        await coordinator.drainOutbox();
      }

      // Nothing was stored in the Space. In Personal only the first row fails.
      stored.clear();
      handler = (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final rows = body['transactions'] as List;
        for (final row in rows.skip(1).cast<Map<String, dynamic>>()) {
          stored.add((
            key: row['idempotencyKey'] as String,
            space: null,
            content: '${row['date']}|${row['amount']}|${row['description']}',
          ));
        }
        return json(200, {
          'success': false,
          'results': [
            for (var i = 0; i < rows.length; i++)
              {'index': i, 'success': i > 0},
          ],
        });
      };
      await saveToPersonal();
      final left = jsonDecode((await held()).payloadJson)['requestBody'] as Map;
      expect(left['transactions'], hasLength(1));
      expect(left['skipSemanticDuplicates'], isFalse);
      expect(
        container.read(appMutationErrorProvider)?.code,
        spaceAccessRevokedCode,
      );

      handler = server;
      await saveToPersonal();
      expectEachRowStoredOnce();
      expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
    });

    test('an import waiting to be sent stays visible and is announced when it '
        'keeps failing', () async {
      firstReply = () => json(403, {'success': false, 'code': 'UNAUTHORIZED'});
      final container = await open();
      await importFile(container, to: space);
      final review = container.read(pocketSaveReviewProvider);
      await review.retry(
        (await database.getReviewedTransactionCreates('user-1')).single,
        date: DateTime(2024, 3, 1),
        pocket: null,
        toPersonal: true,
      );
      container.invalidate(expenseActivityProvider('user-1'));
      final rows = await container.read(
        expenseActivityProvider('user-1').future,
      );
      expect(rows.values.single.status, ExpenseActivityStatus.saving);
      expect(rows.values.single.source, ExpenseActivitySource.file);

      handler = (_) async => json(503, {'success': false});
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      var clock = DateTime.now();
      for (var i = 0; i < transactionSyncAttentionAttempts; i++) {
        clock = clock.add(const Duration(minutes: 5));
        await SyncCoordinator(
          database: database,
          now: () => clock,
          dispatchMutation: live.dispatchMutation,
          onMutationSyncDelayed: live.onMutationSyncDelayed,
        ).drainOutbox();
      }
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusFailed,
      );
      expect(
        container.read(appMutationErrorProvider)?.feature,
        transactionSyncDelayedFeature,
      );
    });

    test('rows already stored in Personal are reported', () async {
      firstReply = () => json(403, {'success': false, 'code': 'UNAUTHORIZED'});
      final container = await open();
      await importFile(container, to: space);
      handler = (_) async => json(200, {
        'success': true,
        'results': [
          {
            'index': 0,
            'success': false,
            'duplicate': true,
            'duplicateKind': 'semantic',
          },
          {'index': 1, 'success': true},
          {'index': 2, 'success': true},
        ],
      });
      await container
          .read(pocketSaveReviewProvider)
          .retry(
            (await database.getReviewedTransactionCreates('user-1')).single,
            date: DateTime(2024, 3, 1),
            pocket: null,
            toPersonal: true,
          );
      await (await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      )).drainOutbox();
      final notice = container.read(appMutationErrorProvider);
      expect(notice?.feature, importDuplicatesSkippedFeature);
      expect(notice?.message, '1');
    });

    test('a batch refused again is held again, and can be discarded', () async {
      firstReply = () => json(403, {'success': false, 'code': 'UNAUTHORIZED'});
      final container = await open();
      await importFile(container, to: space);
      final review = container.read(pocketSaveReviewProvider);
      Future<LocalMutationOutboxData> held() async =>
          (await database.getReviewedTransactionCreates('user-1')).single;
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      for (final (status, body) in [
        (400, {'success': false, 'code': 'VALIDATION_ERROR'}),
        (
          200,
          {
            'success': false,
            'results': [
              for (var i = 0; i < 3; i++) {'index': i, 'success': false},
            ],
          },
        ),
      ]) {
        handler = (_) async => json(status, body);
        await review.retry(
          await held(),
          date: DateTime(2024, 3, 1),
          pocket: null,
          toPersonal: true,
        );
        await coordinator.drainOutbox();
        expect((await held()).lastError, spaceAccessRevokedCode);
      }
      // Stored after all, in the Space.
      handler = (_) async =>
          json(403, {'success': false, 'code': savedNotAccessibleCode});
      final batch = await held();
      await review.retry(
        batch,
        date: DateTime(2024, 3, 1),
        pocket: null,
        toPersonal: true,
      );
      await coordinator.drainOutbox();
      expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
      expect(
        container.read(appMutationErrorProvider)?.code,
        savedNotAccessibleCode,
      );

      await database.holdImportBatch(
        requestBody: sentBodies.first,
        reason: spaceAccessRevokedCode,
      );
      expect(await review.discard(await held()), isTrue);
      expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
    });
  });

  test('a batch stored before the user left the Space counts as saved and '
      'says so', () async {
    var attempts = 0;
    handler = (request) async {
      attempts++;
      return http.Response(
        jsonEncode({
          'success': false,
          'code': 'SAVED_NOT_ACCESSIBLE',
          'error': 'This was already saved in a Space you can no longer access.',
        }),
        403,
        headers: {'content-type': 'application/json'},
      );
    };
    final container = await wizard();
    loadRows(container, [_line('2024-03-01', 'kira', '10.00')]);
    await pumpEventQueue();
    await container.read(importWizardProvider.notifier).importRows();
    final state = stateOf(container);
    expect(attempts, 1);
    expect(state.importedCount, 1);
    expect(state.failedCount, 0);
    expect(state.errorMessage, startsWith('Already saved in the Space'));
  });

  // Owner rule: identical rows in one file are all imported. The wizard
  // starts over after an import, so a corrected twin comes with its whole
  // file again and the server skips only the rows stored before.
  test('the corrected twin of a row imported before is imported', () async {
    final container = await wizard();
    final notifier = container.read(importWizardProvider.notifier);
    final file = [
      _line('2024-03-01', 'kahve', '10.00'),
      _line('2024-03-01', 'kahve', '1,0,0'),
    ];
    loadRows(container, file);
    await pumpEventQueue();
    await notifier.importRows();
    expect(stateOf(container).importedCount, 1);
    expect(stateOf(container).failedCount, 1);
    serverStored = ['kahve'];
    notifier.resetAfterImport();

    loadRows(container, file);
    await pumpEventQueue();
    final twin = stateOf(container).parsedRows[1];
    notifier.updateParsedRow(twin.copyWith(amountCents: 1000));
    await pumpEventQueue();
    sent.clear();
    await notifier.importRows();
    expect(sentBodies.last['skipSemanticDuplicates'], isTrue);
    expect(sent.map((row) => row['amount']), [10, 10]);
    expect(stateOf(container).importedCount, 1);
    expect(stateOf(container).failedCount, 0);
  });

  test(
    'importing duplicates is a choice made on the final marking only',
    () async {
      await database.upsertTransactions([
        _stored(
          'kira',
          date: DateTime(2024, 3, 1),
          amountCents: 1000,
          description: 'kira',
        ),
        _stored(
          'eski',
          date: DateTime(2024, 1, 15),
          amountCents: 3000,
          description: 'eski',
        ),
      ]);
      serverStored = ['kira', 'eski'];
      final container = await wizard();
      final notifier = container.read(importWizardProvider.notifier);

      var gate = existing.rangeGate = Completer<void>();
      loadRows(container, [
        _line('2024-03-01', 'kira', '10.00'),
        _line('2024-03-02', 'kahve', '20.00'),
      ]);
      await pumpEventQueue();
      // A choice while the rows are compared does not count.
      notifier.setSkipDuplicates(false);
      expect(stateOf(container).skipDuplicates, isTrue);
      gate.complete();
      await pumpEventQueue();
      expect(stateOf(container).parsedRows.map((row) => row.isDuplicate), [
        true,
        false,
      ]);

      // Made on the final marking, it counts...
      notifier.setSkipDuplicates(false);
      expect(stateOf(container).skipDuplicates, isFalse);

      // ...until another comparison finds a duplicate the user did not see.
      gate = existing.rangeGate = Completer<void>();
      notifier.updateParsedRow(
        stateOf(container).parsedRows[1].copyWith(
          date: DateTime(2024, 1, 15),
          amountCents: 3000,
          description: 'eski',
        ),
      );
      await pumpEventQueue();
      expect(stateOf(container).isCheckingDuplicates, isTrue);
      gate.complete();
      await pumpEventQueue();
      var state = stateOf(container);
      expect(state.parsedRows.map((row) => row.isDuplicate), [true, true]);
      expect(state.skipDuplicates, isTrue);

      // Skipped again: the server skips both stored rows.
      await notifier.importRows();
      expect(sentBodies.last['skipSemanticDuplicates'], isTrue);
      expect(stateOf(container).importedCount, 0);

      // Chosen again on what is shown, both duplicates are imported.
      notifier.setSkipDuplicates(false);
      sent.clear();
      await notifier.importRows();
      state = stateOf(container);
      expect(sent.map((transaction) => transaction['description']), [
        'kira',
        'eski',
      ]);
      expect(sentBodies.last['skipSemanticDuplicates'], isFalse);
      expect(state.importedCount, 2);
    },
  );

  test('a shared Space is compared against its stored rows for the file\'s '
      'dates, not only the page its transaction list holds', () async {
    const space = 'space-1';
    await database.upsertTransactions([
      // Older than the transaction list's newest page; a split row, as
      // shared Space transactions usually are.
      _stored(
        'ortak',
        date: DateTime(2024, 3, 1),
        amountCents: 1000,
        description: 'ortak',
        householdId: space,
        splitGroupId: 'group-1',
      ),
      // The Personal Space's row is not a duplicate in the shared Space.
      _stored(
        'kira',
        date: DateTime(2024, 3, 2),
        amountCents: 2000,
        description: 'kira',
      ),
    ]);
    serverStored = ['ortak', 'market'];
    final container = await wizard(
      overrides: [
        cachedHouseholdExpensesProvider(
          const HouseholdExpensesParams(householdId: space),
        ).overrideWith(
          (ref) async => [
            _stored(
              'recent',
              date: DateTime(2024, 6, 1),
              amountCents: 3000,
              description: 'market',
              householdId: space,
            ),
          ],
        ),
      ],
    );
    final notifier = container.read(importWizardProvider.notifier);
    notifier.setTargetWallet(householdId: space, isPortfolio: false);

    loadRows(container, [
      _line('2024-03-01', 'ortak', '10.00'),
      _line('2024-03-02', 'kira', '20.00'),
      _line('2024-06-01', 'market', '30.00'),
    ]);
    await pumpEventQueue();

    expect(existing.ranges, [
      (
        householdId: space,
        first: DateTime(2024, 3, 1),
        last: DateTime(2024, 6, 1),
      ),
    ]);
    expect(existing.historyReads, 0);
    expect(stateOf(container).parsedRows.map((row) => row.isDuplicate), [
      true,
      false,
      true,
    ]);

    await notifier.importRows();
    expect(sent.map((transaction) => transaction['description']),
        ['ortak', 'kira', 'market']);
    expect(sentBodies.single['skipSemanticDuplicates'], isTrue);
    expect(stateOf(container).importedCount, 1);
    expect(sentBodies.single['householdId'], space);
  });

  test(
    'recurring series come from the whole history, as in one pass over it',
    () async {
      final history = [
        for (var month = 0; month < 24; month++)
          _stored(
            'streamio-$month',
            date: DateTime(2022, 1 + month, 5),
            amountCents: 1599,
            description: 'Streamio',
          ),
        for (var day = 0; day < 40; day++)
          _stored(
            'market-$day',
            date: DateTime(2022, 1, 1).add(Duration(days: day * 17)),
            amountCents: 700 + day * 37,
            description: 'pazar $day',
          ),
      ];
      await database.upsertTransactions(history);
      final lines = [
        _line('2023-12-05', 'Streamio', '15.99'),
        _line('2024-01-05', 'Streamio', '15.99'),
        _line('2024-02-05', 'Streamio', '15.99'),
        _line('2024-03-05', 'Streamio', '15.99'),
        _line('2024-02-10', 'fırın', '12.00'),
      ];
      // What the wizard computed when it held the whole history up front.
      final expected = parseImportRows(
        ImportTable(headers: _headers, rows: lines),
        _mapping,
        defaultCurrency: 'USD',
        existing: await ImportExistingRows(
          () async => database,
        ).personalHistory(userId: 'user-1', isCurrent: () => true),
      );
      expect(expected.where((row) => row.isRecurring), hasLength(4));
      expect(expected.first.recurrenceRule?['anchor_date'], '2022-01-05');
      expect(expected.first.isDuplicate, isTrue);

      final container = await wizard();
      loadRows(container, lines);
      await pumpEventQueue();

      // The comparison read only the file's dates; the series still span the
      // whole history.
      expect(existing.ranges.single.first, DateTime(2023, 12, 5));
      expect(existing.historyReads, 1);
      final rows = stateOf(container).parsedRows;
      expect(rows, hasLength(expected.length));
      for (var index = 0; index < rows.length; index++) {
        final row = rows[index];
        final want = expected[index];
        expect(row.isRecurring, want.isRecurring, reason: 'row $index');
        expect(row.recurrenceRule, want.recurrenceRule, reason: 'row $index');
        expect(
          row.recurringSeriesKey,
          want.recurringSeriesKey,
          reason: 'row $index',
        );
        expect(
          row.isRecurringSeriesAnchor,
          want.isRecurringSeriesAnchor,
          reason: 'row $index',
        );
        expect(row.isDuplicate, want.isDuplicate, reason: 'row $index');
        expect(row.duplicateReason, want.duplicateReason, reason: 'row $index');
      }
    },
  );

  test(
    'the history is read once, after the comparison, and only for rows',
    () async {
      await database.upsertTransactions([
        for (var month = 0; month < 6; month++)
          _stored(
            'streamio-$month',
            date: DateTime(2023, 1 + month, 5),
            amountCents: 1599,
            description: 'Streamio',
          ),
        _stored(
          'kira',
          date: DateTime(2023, 7, 1),
          amountCents: 1000,
          description: 'kira',
        ),
      ]);
      final container = await wizard();
      final notifier = container.read(importWizardProvider.notifier);

      // Opening the wizard and choosing targets reads nothing.
      notifier.setTargetWallet(householdId: null, isPortfolio: false);
      notifier.setTargetFinancialWallet(null);
      notifier.reset();
      await pumpEventQueue();
      expect(existing.ranges, isEmpty);
      expect(existing.historyReads, 0);

      final rangeGate = existing.rangeGate = Completer<void>();
      final historyGate = existing.historyGate = Completer<void>();
      loadRows(container, [
        _line('2023-07-01', 'kira', '10.00'),
        _line('2023-07-05', 'Streamio', '15.99'),
      ]);
      await pumpEventQueue();
      expect(stateOf(container).isCheckingDuplicates, isTrue);
      expect(existing.historyReads, 0);

      // Duplicates are final and the rows can be imported while the history
      // is still being read.
      rangeGate.complete();
      await pumpEventQueue();
      var state = stateOf(container);
      expect(state.isCheckingDuplicates, isFalse);
      expect(state.parsedRows.map((row) => row.isDuplicate), [true, false]);
      expect(state.parsedRows.any((row) => row.isRecurring), isFalse);
      expect(existing.historyReads, 1);

      // An import confirmed now waits for the series, so they are the same
      // as when the history was read first.
      final importing = notifier.importRows();
      await pumpEventQueue();
      expect(sent, isEmpty);
      historyGate.complete();
      await importing;
      state = stateOf(container);
      expect(state.parsedRows.map((row) => row.isRecurring), [false, true]);
      // The stored 'kira' is sent too; the server skips it.
      expect(sent.map((row) => row['description']), ['kira', 'Streamio']);
      expect(sent.last['isRecurring'], isTrue);
      expect(sent.last['date'], '2023-07-05');

      // Read once per session.
      notifier.updateParsedRow(state.parsedRows.last);
      await pumpEventQueue();
      expect(existing.historyReads, 1);
    },
  );
}
