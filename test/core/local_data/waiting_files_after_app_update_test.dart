import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// The app's folders as iOS lays them out, in a container iOS may rename.
class _Container extends PathProviderPlatform {
  _Container(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async =>
      '$root/Library/Application Support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/Documents';
}

void main() {
  late Directory device;
  late _Container container;
  late MonekoDatabase database;

  Future<void> start(String name) async {
    PathProviderPlatform.instance = container = _Container(
      '${device.path}/$name',
    );
    database = await MonekoDatabase.openDefault();
  }

  /// Closes the app and starts it where iOS put its files with the update.
  Future<void> update(String name) async {
    database.close();
    await Directory(container.root).rename('${device.path}/$name');
    await start(name);
  }

  setUp(() async {
    final previous = PathProviderPlatform.instance;
    device = await Directory.systemTemp.createTemp('moneko-app-update-');
    await start('5F0C-old');
    addTearDown(() async {
      database.close();
      PathProviderPlatform.instance = previous;
      await device.delete(recursive: true);
    });
  });

  AiInputCaptureRepository inputs() => AiInputCaptureRepository(
    database,
    directory: () async => Directory(
      '${await container.getApplicationSupportPath()}/pending_ai_inputs',
    ),
  );

  Future<File> file(String path, List<int> bytes) async =>
      (await File(path).create(recursive: true)).writeAsBytes(bytes);

  /// A payment waiting to be sent with its receipt, as the app queues it.
  Future<void> queue(String id, String receipt) async {
    final entry = ExpenseEntry(
      id: id,
      userId: 'owner',
      amountCents: 14600,
      currency: 'EUR',
      date: DateTime(2026, 12, 23),
      createdAt: DateTime.utc(2026, 12, 23),
      type: 'expense',
      localReceiptImagePath: receipt,
    );
    await database.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: 'mutation-$id',
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'transaction': entry.toJson(),
        'localReceiptImagePath': receipt,
        'requestBody': {'userId': 'owner', 'description': '旅行 "Lisboa"'},
      },
    );
  }

  /// Every place the stored receipt of [id] is read from.
  Future<Set<String?>> receipts(String id) async {
    final payload =
        jsonDecode(
              (await database.getOutboxMutations())
                  .singleWhere((item) => item.entityId == id)
                  .payloadJson,
            )
            as Map;
    final rows = await database.getRecentTransactions(
      userId: 'owner',
      householdId: null,
    );
    return {
      payload['localReceiptImagePath'] as String?,
      (payload['transaction'] as Map)['localReceiptImagePath'] as String?,
      rows.singleWhere((row) => row.id == id).localReceiptImagePath,
    };
  }

  test(
    'a photo, recording and document taken offline are still sent',
    () async {
      String data(String text) => base64Encode(utf8.encode(text));
      final body = {
        'userId': 'owner',
        'text': 'see /Documents/pending_ai_inputs/ 午餐',
        'image': {'data': data('photo'), 'contentType': 'image/jpeg'},
        'audio': {'data': data('recording'), 'contentType': 'audio/aac'},
        'attachments': [
          {'filename': 'extrait.pdf', 'data': data('document')},
        ],
      };
      await inputs().capture(
        userId: 'owner',
        body: body,
        target: {'accountType': 'personal'},
      );

      for (final name in ['91AB-new', 'C3D4-newer']) {
        await update(name);
        final waiting = (await inputs().pending('owner')).single;
        expect(await inputs().requestBody(waiting), body);
      }
    },
  );

  test('receipts of waiting payments are found again', () async {
    final documents = await container.getApplicationDocumentsPath();
    final support = await container.getApplicationSupportPath();
    await queue(
      'from-ai',
      (await file('$documents/pending_ai_inputs/receipt_1.jpg', [1])).path,
    );
    await queue(
      'manual',
      (await file('$support/queued_receipts/owner/manual.image', [2])).path,
    );
    final elsewhere = (await file('${device.path}/picker/photo.jpg', [3])).path;
    await queue('elsewhere', elsewhere);

    await update('91AB-new');

    expect(await receipts('elsewhere'), {elsewhere});
    for (final (id, bytes) in [
      ('from-ai', [1]),
      ('manual', [2]),
    ]) {
      final path = (await receipts(id)).single!;
      expect(path, startsWith(container.root));
      expect(await File(path).readAsBytes(), bytes);
    }
  });

  test('so are those of a user who was signed out during the update', () async {
    final support = await container.getApplicationSupportPath();
    database.bindTransactionSession('owner');
    await queue(
      'manual',
      (await file('$support/queued_receipts/owner/manual.image', [2])).path,
    );
    database.bindTransactionSession('');
    database.bindTransactionSession('someone-else');
    expect(await database.getOutboxMutations(), isEmpty);

    await update('91AB-new');
    database.bindTransactionSession('owner');

    final path = (await receipts('manual')).single!;
    expect(await File(path).readAsBytes(), [2]);
  });
}
