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
  Completer<void>? rangeGate;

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

/// The keys of the rows of a held import the user still has to decide on.
List<Object?> waitingKeys(LocalMutationOutboxData held) {
  final payload = jsonDecode(held.payloadJson) as Map<String, dynamic>;
  final settled = payload['outcomes'] as Map? ?? const {};
  return [
    for (final (index, row)
        in (payload['requestBody']['transactions'] as List).indexed)
      if (!settled.containsKey('$index')) row['idempotencyKey'],
  ];
}

void main() {
  late Future<http.Response> Function(http.Request) handler;
  late Future<http.Response> Function(Map<String, dynamic>) onPlan;
  var deltaReads = 0;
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
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/rest/')) {
          // The delta sync that brings a saved series.
          deltaReads++;
          return http.Response('{}', 404);
        }
        final body = jsonDecode(request.body);
        return body is Map && body['planRecurringSeries'] == true
            ? onPlan(body.cast<String, dynamic>())
            : handler(request);
      }),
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
    onPlan = (_) async => http.Response(
      jsonEncode({
        'success': true,
        'plan': {'today': '2026-12-22', 'series': <Object?>[]},
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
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
        localDatabaseProvider.overrideWith((ref) async => database),
        aiInputCaptureRepositoryProvider.overrideWith(
          (ref) async => AiInputCaptureRepository(
            database,
            directory: () async => Directory.systemTemp,
          ),
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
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
          .pickFile(
            allowedExtensions: ['csv'],
            mayUseAi: () async => fail('AI does not read a CSV'),
          );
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

    expect(sent.map((transaction) => transaction['description']), [
      'kira',
      'kahve',
    ]);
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

    Future<ProviderContainer> open() => wizard();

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
      await pumpEventQueue();
      container.dispose();

      // The refused row waits for the user, who imports the file once more and
      // then tries that row again.
      final again = await open();
      await importFile(again);
      expectEachRowStoredOnce();
      final held = (await database.getReviewedTransactionCreates(
        'user-1',
      )).single;
      expect(held.lastError, importRowsNotSavedCode);
      await again
          .read(pocketSaveReviewProvider)
          .retry(held, date: DateTime(2026), pocket: null);
      final live = await again.read(mobileOutboxSyncCoordinatorProvider.future);
      await live.drainOutbox();
      expectEachRowStoredOnce();
      expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
    });

    test(
      'the file is imported twice offline before a row is refused',
      () async {
        firstReply = () => json(200, {
          'success': false,
          'results': [
            {'index': 0, 'success': false, 'error': 'failed'},
            {'index': 1, 'success': true},
            {'index': 2, 'success': true},
          ],
        });
        final online = handler;
        handler = (_) async => json(503, {'success': false});
        final container = await open();
        await importFile(container);
        await importFile(container);
        expect(database.readPendingImportBatches('user-1'), hasLength(2));

        handler = online;
        final live = await container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        await SyncCoordinator(
          database: database,
          now: () => DateTime.now().add(const Duration(minutes: 5)),
          dispatchMutation: live.dispatchMutation,
          onMutationCancelledWithStack: live.onMutationCancelledWithStack,
        ).drainOutbox();
        final held = (await database.getReviewedTransactionCreates(
          'user-1',
        )).single;
        await container
            .read(pocketSaveReviewProvider)
            .retry(held, date: DateTime(2026), pocket: null);
        await live.drainOutbox();
        expectEachRowStoredOnce();
        expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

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
      final held = (await review.find(clientMutationId: activity.keys.single))!;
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
      expect(waitingKeys(await held()), hasLength(1));
      expect(
        container.read(appMutationErrorProvider)?.code,
        spaceAccessRevokedCode,
      );

      // Refused once more, now with the saved rows since deleted: only the
      // first row still waits.
      handler = (request) async {
        final rows = jsonDecode(request.body)['transactions'] as List;
        return json(200, {
          'success': false,
          'results': [
            for (var i = 0; i < rows.length; i++)
              {'index': i, 'success': false},
          ],
        });
      };
      await saveToPersonal();
      expect(waitingKeys(await held()), hasLength(1));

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

      handler = (_) async =>
          json(403, {'success': false, 'code': 'UNAUTHORIZED'});
      await importFile(container, to: space);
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
          'error':
              'This was already saved in a Space you can no longer access.',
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
    expect(stateOf(container).parsedRows.map((row) => row.isDuplicate), [
      true,
      false,
      true,
    ]);

    await notifier.importRows();
    expect(sent.map((transaction) => transaction['description']), [
      'ortak',
      'kira',
      'market',
    ]);
    expect(sentBodies.single['skipSemanticDuplicates'], isTrue);
    expect(stateOf(container).importedCount, 1);
    expect(sentBodies.single['householdId'], space);
  });

  group('recurring series', () {
    const seriesId = '11111111-1111-4111-8111-111111111111';
    const existingId = '22222222-2222-4222-8222-222222222222';
    late List<Map<String, dynamic>> plannings;
    // The server's answers for one request, by row; others are saved.
    late Map<int, Map<String, dynamic>> Function(Map<String, dynamic> body)
    answers;

    http.Response json(int status, Object body) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    Map<String, dynamic> refused(String code) => {
      'success': false,
      'error': 'any text',
      'code': code,
    };
    List<Map<String, dynamic>> rowsOf(Map<String, dynamic> body) =>
        (body['transactions'] as List).cast<Map<String, dynamic>>();
    List<int> seriesRows(Map<String, dynamic> body) => [
      for (final (index, row) in rowsOf(body).indexed)
        if (row['recurringImport'] != null) index,
    ];
    List<Object?> keys(Map<String, dynamic> body) => [
      for (final row in rowsOf(body)) row['idempotencyKey'],
    ];

    final file = [
      _line('2026-01-05', 'Şirket', '15.99'),
      _line('2026-01-20', 'fırın', '12.00'),
      _line('2026-02-05', 'Şirket', '15.99'),
      _line('2026-03-05', 'Şirket', '15.99'),
      _line('2026-01-20', 'fırın', '12.00'),
    ];

    setUp(() {
      plannings = [];
      answers = (_) => {};
      // The rows of the merchant 'Şirket' are one series.
      onPlan = (body) async {
        plannings.add(body);
        final rows = [
          for (final (index, row) in (body['rows'] as List).indexed)
            if ((row as Map)['description'] == 'Şirket') index,
        ];
        return json(200, {
          'success': true,
          'plan': {
            'today': '2026-12-22',
            'series': [
              if (rows.length > 1)
                {
                  'seriesId': seriesId,
                  'rowIndexes': rows,
                  'frequency': 'monthly',
                  'interval': 1,
                  'firstDate': '2026-01-05',
                  'lastDate': '2026-03-05',
                  'existingRecurringId': null,
                  'paymentCount': rows.length,
                  'ended': true,
                  'endDate': '2026-03-05',
                  'nextOccurrenceDate': null,
                },
            ],
          },
        });
      };
      handler = (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentBodies.add(body);
        final special = answers(body);
        return json(200, {
          'success': true,
          'results': [
            for (var i = 0; i < rowsOf(body).length; i++)
              {
                'index': i,
                'id': 'saved-$i',
                ...special[i] ?? {'success': true},
              },
          ],
        });
      };
    });

    Future<ProviderContainer> preview(List<List<String>> lines) async {
      final container = await wizard();
      container.read(importWizardProvider.notifier).setStep(ImportStep.preview);
      loadRows(container, lines);
      await _until(
        () =>
            !stateOf(container).isCheckingDuplicates &&
            !stateOf(container).isPlanningRecurring,
      );
      return container;
    }

    /// Sends what waits, as the outbox does while no import screen is open.
    Future<void> drainAt(ProviderContainer container, DateTime time) async {
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await SyncCoordinator(
        database: database,
        now: () => time,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelledWithStack: live.onMutationCancelledWithStack,
      ).drainOutbox();
    }

    test('the preview shows what is saved', () async {
      final container = await preview(file);
      final series = stateOf(container).importedRecurringSeries.single;
      expect(series.rows, [0, 2, 3]);
      expect(series.plan.ended, isTrue);

      await container.read(importWizardProvider.notifier).importRows();
      expect(plannings, hasLength(1));
      final body = sentBodies.single;
      // Identical rows stay together, so positions differ from the file.
      expect(rowsOf(body).map((row) => row['date']), [
        '2026-01-05',
        '2026-01-20',
        '2026-01-20',
        '2026-02-05',
        '2026-03-05',
      ]);
      expect(
        [
          for (final index in seriesRows(body))
            DateTime.parse(rowsOf(body)[index]['date'] as String),
        ],
        [
          for (final index in series.rows)
            stateOf(container).parsedRows[index].date,
        ],
      );
      expect(plannings.single['rows'], [
        for (final row in rowsOf(body))
          {...row}
            ..remove('idempotencyKey')
            ..remove('recurringImport'),
      ]);
      expect(rowsOf(body).every((row) => row['isRecurring'] == false), isTrue);
      expect(rowsOf(body)[0]['recurringImport'], {'seriesId': seriesId});
      expect(body['recurringSeries'], [
        {
          'seriesId': seriesId,
          'frequency': 'monthly',
          'interval': 1,
          'firstDate': '2026-01-05',
          'lastDate': '2026-03-05',
          'existingRecurringId': null,
        },
      ]);
      expect(stateOf(container).importedCount, 5);
      expect(stateOf(container).errorMessage, isNull);
    });

    test(
      'without a plan everything is imported as normal, without asking',
      () async {
        for (final answer in <Future<http.Response> Function()>[
          () async => json(503, {'code': 'RECURRING_PLAN_UNAVAILABLE'}),
          () async => json(400, {'code': 'RECURRING_PLAN_INVALID'}),
          () async => throw http.ClientException('offline'),
          // An older server.
          () async => json(200, {'success': true, 'results': <Object?>[]}),
        ]) {
          sentBodies.clear();
          var asked = 0;
          onPlan = (_) {
            asked++;
            return answer();
          };
          final container = await preview(file);
          expect(stateOf(container).recurringSeries, isEmpty);
          await container.read(importWizardProvider.notifier).importRows();
          expect(asked, 1);
          expect(sentBodies.single.containsKey('recurringSeries'), isFalse);
          expect(seriesRows(sentBodies.single), isEmpty);
          expect(stateOf(container).importedCount, 5);
          expect(stateOf(container).errorMessage, isNull);
        }
      },
    );

    test(
      'changed rows are planned again; a released series is normal',
      () async {
        final container = await preview(file);
        final notifier = container.read(importWizardProvider.notifier);
        Future<void> settle() async {
          await pumpEventQueue();
          await _until(() => !stateOf(container).isPlanningRecurring);
        }

        ImportParsedRow row(int index) => stateOf(
          container,
        ).parsedRows.firstWhere((row) => row.index == index);

        // The server does not read the category.
        notifier.updateParsedRow(row(0).copyWith(category: 'travel'));
        await settle();
        expect(plannings, hasLength(1));

        notifier.updateParsedRow(row(3).copyWith(amountCents: 1700));
        await settle();
        expect(plannings, hasLength(2));
        expect((plannings.last['rows'] as List).last['amount'], 17);

        notifier.deleteParsedRow(2);
        await settle();
        expect(plannings, hasLength(3));
        final series = stateOf(container).importedRecurringSeries.single;
        expect(series.rows, [0, 3]);

        notifier.releaseRecurringSeries(series);
        expect(stateOf(container).importedRecurringSeries, isEmpty);
        await notifier.importRows();
        expect(plannings, hasLength(3));
        expect(sentBodies.single.containsKey('recurringSeries'), isFalse);
        expect(seriesRows(sentBodies.single), isEmpty);
      },
    );

    test(
      'an import confirmed while the plan is awaited waits for it',
      () async {
        final plan = onPlan;
        final gate = Completer<void>();
        onPlan = (body) async {
          await gate.future;
          return plan(body);
        };
        final container = await wizard();
        final notifier = container.read(importWizardProvider.notifier);
        notifier.setStep(ImportStep.preview);
        loadRows(container, file);
        await pumpEventQueue();
        expect(stateOf(container).isPlanningRecurring, isTrue);
        final importing = notifier.importRows();
        await pumpEventQueue();
        expect(sentBodies, isEmpty);
        gate.complete();
        await importing;
        expect(plannings, hasLength(1));
        expect(seriesRows(sentBodies.single), [0, 3, 4]);
      },
    );

    test(
      'a retry after a restart sends the same request, plan and all',
      () async {
        final save = handler;
        handler = (request) async {
          sentBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return json(503, {'success': false});
        };
        final container = await preview(file);
        unawaited(container.read(importWizardProvider.notifier).importRows());
        await _until(() => sentBodies.isNotEmpty);
        await pumpEventQueue();
        container.dispose();

        handler = save;
        onPlan = (_) async => fail('A frozen plan is never made again');
        await drainAt(
          await wizard(),
          DateTime.now().add(const Duration(minutes: 1)),
        );
        expect(sentBodies, hasLength(2));
        expect(sentBodies.last, sentBodies.first);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
      },
    );

    test('every chunk names the whole series', () async {
      final container = await preview([
        for (var day = 0; day < 260; day++)
          _line(
            DateTime(2025, 1, 1 + day).toIso8601String().substring(0, 10),
            'Şirket',
            '3.00',
          ),
      ]);
      await container.read(importWizardProvider.notifier).importRows();
      expect([for (final body in sentBodies) rowsOf(body).length], [250, 10]);
      expect(
        sentBodies.last['recurringSeries'],
        sentBodies.first['recurringSeries'],
      );
      expect(sentBodies.last['recurringSeries'], hasLength(1));
      expect({for (final body in sentBodies) ...keys(body)}, hasLength(260));
      expect(stateOf(container).importedCount, 260);
    });

    test(
      'refused rows are saved as normal at once, each counted once',
      () async {
        answers = (body) => sentBodies.length == 1
            ? {
                0: refused('RECURRING_SERIES_ROW_MISMATCH'),
                3: {
                  'id': '',
                  'success': false,
                  'duplicate': true,
                  'duplicateKind': 'recurring_occurrence',
                },
              }
            : {
                for (final index in [1, 2, 3, 4])
                  index: {
                    'success': false,
                    'duplicate': true,
                    'duplicateKind': 'request',
                  },
              };
        final container = await preview(file);
        await container.read(importWizardProvider.notifier).importRows();
        final [first, second] = sentBodies;
        expect(keys(second), keys(first));
        expect(second['debugTraceId'], first['debugTraceId']);
        expect(seriesRows(second), [3, 4]);
        final state = stateOf(container);
        expect(state.importedCount, 4);
        expect(state.alreadyRecordedCount, 1);
        expect(state.failedCount, 0);
        expect(state.errorMessage, isNull);
      },
    );

    test(
      'a series the server names without its id completes the import',
      () async {
        handler = (request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sentBodies.add(body);
          return json(200, {
            'success': true,
            'results': [
              for (var i = 0; i < rowsOf(body).length; i++)
                {
                  'index': i,
                  'id': '',
                  'success': false,
                  'duplicate': true,
                  'duplicateKind': 'request',
                  if (rowsOf(body)[i]['recurringImport'] != null)
                    'recurring': {
                      'seriesId': seriesId,
                      'recurringId': null,
                      'link': 'replayed',
                      'scheduledOccurrenceDate': null,
                      'transactionId': null,
                    },
                },
            ],
            'recurringSeries': [
              {
                'seriesId': seriesId,
                'status': 'replayed',
                'reason': null,
                'recurringId': null,
                'endDate': null,
                'nextOccurrenceDate': null,
                'counts': {'replayed': 3},
              },
            ],
          });
        };
        final before = deltaReads;
        final container = await preview(file);
        await container.read(importWizardProvider.notifier).importRows();
        expect(sentBodies, hasLength(1));
        await _until(() => deltaReads > before);
        expect(stateOf(container).importedCount, 5);
        expect(stateOf(container).failedCount, 0);
        expect(stateOf(container).errorMessage, isNull);
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusSynced,
        );
      },
    );

    test('a series that cannot be saved is retried, also after a restart, and '
        'on the third answer saved as normal', () async {
      final save = handler;
      handler = (request) async {
        final response = await save(request);
        return json(200, {
          ...jsonDecode(response.body) as Map<String, dynamic>,
          'recurringSeries': [
            {
              'seriesId': seriesId,
              'status': 'failed',
              'reason': 'RECURRING_SERIES_CONCURRENT_SAVE',
              'recurringId': null,
            },
          ],
        });
      };
      answers = (body) => {
        for (final index in seriesRows(body))
          index: refused('RECURRING_SERIES_SAVE_FAILED'),
      };
      final container = await preview(file);
      unawaited(container.read(importWizardProvider.notifier).importRows());
      await _until(() => sentBodies.isNotEmpty);
      await pumpEventQueue();
      container.dispose();

      final restarted = await wizard();
      for (var minute = 1; minute < 3; minute++) {
        await drainAt(restarted, DateTime.now().add(Duration(minutes: minute)));
      }
      expect(sentBodies, hasLength(4));
      expect(sentBodies[1], sentBodies[0]);
      expect(sentBodies[2], sentBodies[0]);
      expect(seriesRows(sentBodies[3]), isEmpty);
      expect(sentBodies[3].containsKey('recurringSeries'), isFalse);
      expect(keys(sentBodies[3]), keys(sentBodies[0]));
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    });

    test('a lost right to the series holds the rows without an answer, '
        'without their series', () async {
      answers = (body) => {
        for (final index in seriesRows(body))
          index: refused('IMPORT_RECURRING_UNAUTHORIZED'),
        2: {
          'id': '',
          'success': false,
          'duplicate': true,
          'duplicateKind': 'semantic',
        },
      };
      final container = await wizard();
      final notifier = container.read(importWizardProvider.notifier);
      notifier.setTargetWallet(householdId: 'space-1', isPortfolio: false);
      notifier.setStep(ImportStep.preview);
      loadRows(container, file);
      await _until(() => stateOf(container).recurringSeries.isNotEmpty);
      expect(plannings.last['householdId'], 'space-1');
      await notifier.importRows();
      expect(
        stateOf(container).errorMessage,
        "Not saved yet: you're no longer a member of this Space.",
      );
      final held = (await database.getReviewedTransactionCreates(
        'user-1',
      )).single;
      expect(held.lastError, spaceAccessRevokedCode);
      final body =
          jsonDecode(held.payloadJson)['requestBody'] as Map<String, dynamic>;
      expect(body.containsKey('recurringSeries'), isFalse);
      expect(seriesRows(body), isEmpty);
      expect(keys(body), [
        for (final index in seriesRows(sentBodies.single))
          keys(sentBodies.single)[index],
      ]);
      // Personal compares them for the first time.
      expect(body['skipSemanticDuplicates'], isTrue);
      expect(stateOf(container).importedCount, 1);
      expect(stateOf(container).failedCount, 3);
      expect(container.read(appMutationErrorProvider), isNull);
    });

    test(
      'a changed column the server does not read keeps the series',
      () async {
        final container = await preview(file);
        final notifier = container.read(importWizardProvider.notifier);
        notifier.goBackToMapColumns();
        notifier.updateMapping(ImportField.category, 1);
        expect(stateOf(container).recurringSeries, isEmpty);
        notifier.setStep(ImportStep.preview);
        await _until(() => !stateOf(container).isCheckingDuplicates);
        expect(plannings, hasLength(1));
        expect(stateOf(container).importedRecurringSeries.single.rows, [
          0,
          2,
          3,
        ]);
        await notifier.importRows();
        expect(seriesRows(sentBodies.single), hasLength(3));
      },
    );

    test(
      'a row saved earlier and then deleted by the user stays deleted',
      () async {
        // Such a row names the deleted transaction, one of a series nothing.
        final save = handler;
        answers = (body) => {
          for (var i = 0; i < rowsOf(body).length; i++)
            i: {
              'id': seriesRows(body).contains(i) ? '' : 'deleted-$i',
              'success': false,
              'duplicate': true,
              'duplicateKind': 'request',
            },
        };
        Future<void> expectNothingLocal(ProviderContainer container) async {
          expect(
            await database.getRecentTransactions(
              userId: 'user-1',
              householdId: null,
              limit: 50,
            ),
            isEmpty,
          );
          expect(
            (await database.getOutboxMutations()).map((it) => it.status),
            everyElement(localMutationStatusSynced),
          );
          expect(container.read(appMutationErrorProvider), isNull);
        }

        final container = await preview(file);
        await container.read(importWizardProvider.notifier).importRows();
        expect(stateOf(container).failedCount, 0);
        expect(stateOf(container).errorMessage, isNull);
        await expectNothingLocal(container);

        // Also when the import waited on this device.
        handler = (_) async => json(503, {'success': false});
        container.read(importWizardProvider.notifier).resetAfterImport();
        container
            .read(importWizardProvider.notifier)
            .setStep(ImportStep.preview);
        loadRows(container, [_line('2026-04-01', 'çay', '4.00')]);
        await pumpEventQueue();
        unawaited(container.read(importWizardProvider.notifier).importRows());
        await _until(
          () => database.readPendingImportBatches('user-1').isNotEmpty,
        );
        await pumpEventQueue();
        container.dispose();
        handler = save;
        final restarted = await wizard();
        await drainAt(
          restarted,
          DateTime.now().add(const Duration(minutes: 1)),
        );
        expect(database.readPendingImportBatches('user-1'), isEmpty);
        await expectNothingLocal(restarted);
      },
    );

    // 260 rows in two batches: the server cannot take the first one. The
    // outbox sends the second meanwhile, which has three refused rows.
    Future<ProviderContainer> refuseBesideTheScreen() async {
      handler = (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentBodies.add(body);
        if (rowsOf(body).length == 250) return json(503, {'success': false});
        return json(200, {
          'success': false,
          'results': [
            for (var i = 0; i < rowsOf(body).length; i++)
              {'index': i, 'success': i > 2, 'error': 'Invalid category'},
          ],
        });
      };
      final container = await preview([
        for (var day = 0; day < 260; day++)
          _line(
            DateTime(2025, 1, 1 + day).toIso8601String().substring(0, 10),
            'fırın',
            '3.00',
          ),
      ]);
      return container;
    }

    test('rows the outbox sent beside the open screen are counted', () async {
      final container = await refuseBesideTheScreen();
      final done = container.read(importWizardProvider.notifier).importRows();
      await _until(() => sentBodies.isNotEmpty);
      await pumpEventQueue();
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(
        await database.getReviewedTransactionCreates('user-1'),
        hasLength(1),
      );
      await done;
      final state = stateOf(container);
      expect(
        (state.importedCount, state.failedCount, state.queuedCount),
        (7, 3, 250),
      );
      expect(state.errorMessage, contains('Try again, or discard them'));
      // The screen cannot correct them: they wait in the activity list.
      final held = (await database.getReviewedTransactionCreates(
        'user-1',
      )).single;
      expect(waitingKeys(held), hasLength(3));
      expect(container.read(appMutationErrorProvider), isNull);
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('refused rows the closed screen never showed are kept', () async {
      final container = await refuseBesideTheScreen();
      unawaited(container.read(importWizardProvider.notifier).importRows());
      await _until(() => sentBodies.isNotEmpty);
      await pumpEventQueue();
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(container.read(appMutationErrorProvider), isNull);
      container.invalidate(importWizardProvider);
      await pumpEventQueue();
      final held = (await database.getReviewedTransactionCreates(
        'user-1',
      )).single;
      expect(waitingKeys(held), hasLength(3));
      expect(
        container.read(appMutationErrorProvider)?.code,
        importRowsNotSavedCode,
      );
    });

    test('rows refused for their own reason after the wizard is gone can be '
        'tried again', () async {
      handler = (request) async {
        sentBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return json(503, {'success': false});
      };
      final container = await preview(file);
      unawaited(container.read(importWizardProvider.notifier).importRows());
      await _until(() => sentBodies.isNotEmpty);
      await pumpEventQueue();
      container.dispose();

      handler = (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentBodies.add(body);
        return json(200, {
          'success': false,
          'results': [
            for (var i = 0; i < rowsOf(body).length; i++)
              {'index': i, 'success': i > 0, 'error': 'Invalid category'},
          ],
        });
      };
      final restarted = await wizard();
      await drainAt(restarted, DateTime.now().add(const Duration(minutes: 1)));
      final held = (await database.getReviewedTransactionCreates(
        'user-1',
      )).single;
      expect(held.lastError, importRowsNotSavedCode);
      expect(
        restarted.read(appMutationErrorProvider)?.code,
        importRowsNotSavedCode,
      );
      final body =
          jsonDecode(held.payloadJson)['requestBody'] as Map<String, dynamic>;
      expect(waitingKeys(held), [keys(sentBodies.first).first]);

      handler = (request) async {
        sentBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return json(200, {
          'success': true,
          'results': [
            for (var i = 0; i < 5; i++)
              {
                'index': i,
                'success': i == 0,
                if (i > 0) ...{'duplicate': true, 'duplicateKind': 'request'},
              },
          ],
        });
      };
      await restarted
          .read(pocketSaveReviewProvider)
          .retry(held, date: DateTime(2026), pocket: null);
      await drainAt(restarted, DateTime.now().add(const Duration(minutes: 2)));
      // The same request, series and all.
      expect(sentBodies.last, sentBodies.first);
      expect(sentBodies.last, body);
      expect(await database.getReviewedTransactionCreates('user-1'), isEmpty);
    });

    test('a batch stored by an older build is sent as it is', () async {
      final body = {
        'userId': 'user-1',
        'debugTraceId': 'import-1:0-1',
        'manualImportMode': true,
        'skipSemanticDuplicates': true,
        'transactions': [
          {
            'amount': 5,
            'currency': 'TRY',
            'isRecurring': true,
            'recurrenceRule': {'frequency': 'monthly'},
            'idempotencyKey': 'import-1:0-1:0',
          },
        ],
      };
      await database.enqueueMutation(
        clientMutationId: 'import:import-1:0-1',
        entityType: importBatchEntityType,
        entityId: 'import-1:0-1',
        operation: importBatchEntityType,
        payload: {'userId': 'user-1', 'requestBody': body},
      );
      await drainAt(await wizard(), DateTime.now());
      expect(sentBodies, [body]);
      expect(plannings, isEmpty);
    });

    test('a series of the user is continued', () async {
      final plan = onPlan;
      onPlan = (body) async {
        final answer = jsonDecode((await plan(body)).body) as Map;
        ((answer['plan'] as Map)['series'] as List)
                .single['existingRecurringId'] =
            existingId;
        return json(200, answer);
      };
      final container = await preview(file);
      await container.read(importWizardProvider.notifier).importRows();
      expect(
        (sentBodies.single['recurringSeries'] as List)
            .single['existingRecurringId'],
        existingId,
      );
    });

    // Last: the refused refresh ends the signed-in session.
    test('a session that must be renewed stores and sends nothing', () async {
      onPlan = (_) async => json(401, {'code': 'UNAUTHORIZED'});
      handler = (request) async {
        expect(request.url.path, '/auth/v1/token');
        return json(400, {
          'error': 'invalid_grant',
          'error_description': 'Invalid Refresh Token',
        });
      };
      final container = await preview(file);
      await container.read(importWizardProvider.notifier).importRows();
      expect(stateOf(container).errorMessage, contains('sign in again'));
      expect(stateOf(container).importedCount, 0);
      expect(stateOf(container).failedCount, 5);
      expect(await database.getOutboxMutations(), isEmpty);
    });
  });
}
