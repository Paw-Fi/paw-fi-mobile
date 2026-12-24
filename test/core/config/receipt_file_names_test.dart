import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/config/storage_config.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class _Jpeg extends FlutterImageCompressPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Uint8List?> compressWithFile(
    String path, {
    int minWidth = 1920,
    int minHeight = 1080,
    int inSampleSize = 1,
    int quality = 95,
    int rotate = 0,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
    int numberOfRetries = 5,
  }) async => Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
}

/// A receipt is opened through its public link, so the link must not be
/// guessable (release audit L-2).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final uploaded = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        uploaded.add(request.url.path);
        return http.Response(
          jsonEncode({'Key': 'expense-receipts/receipts/owner/receipt.jpg'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test('a receipt added to a transaction is stored under a random name, '
      'not under the time of the upload', () async {
    final previous = FlutterImageCompressPlatform.instance;
    FlutterImageCompressPlatform.instance = _Jpeg();
    final directory = await Directory.systemTemp.createTemp('receipt-name-');
    final container = ProviderContainer();
    addTearDown(() async {
      FlutterImageCompressPlatform.instance = previous;
      container.dispose();
      await directory.delete(recursive: true);
    });
    final photo = File('${directory.path}/photo.jpg');
    await photo.writeAsBytes([1, 2, 3]);
    final notifier = container.read(expenseSaveNotifierProvider.notifier);

    final links = [
      await notifier.uploadReceiptImage(photo, 'owner'),
      await notifier.uploadReceiptImage(photo, 'owner'),
    ];

    const folder = '/storage/v1/object/expense-receipts/receipts/owner/';
    expect(uploaded, hasLength(2));
    expect(uploaded, everyElement(startsWith(folder)));
    final names = [for (final path in uploaded) path.substring(folder.length)];
    expect(names.toSet(), hasLength(2), reason: 'each upload has its own name');
    for (final name in names) {
      expect(name, endsWith('.jpg'));
      final id = name.substring(0, name.length - '.jpg'.length);
      expect(
        Uuid.isValidUUID(fromString: id),
        isTrue,
        reason: '"$name" can be guessed from the time of the upload',
      );
    }
    expect(links, [
      for (final name in names)
        'http://localhost/storage/v1/object/public/expense-receipts/receipts/owner/$name',
    ]);
  });

  test('a receipt that waits in the outbox keeps one name for its retries, '
      'which cannot be worked out without the photo', () {
    const key = 'mobile:optimistic_1766500000000000_0';
    final name = StorageConfig.queuedReceiptFileName(key, [1, 2, 3]);

    expect(name, StorageConfig.queuedReceiptFileName(key, [1, 2, 3]));
    expect(name, hasLength(64 + '.jpg'.length));
    expect(name, isNot(contains('1766500000000000')));
    expect(name, isNot(StorageConfig.queuedReceiptFileName(key, [1, 2, 4])));
    expect(
      name,
      isNot(StorageConfig.queuedReceiptFileName('$key-other', [1, 2, 3])),
    );
    // A row queued without a mutation id still gets a stable, private name.
    expect(
      StorageConfig.queuedReceiptFileName(null, [1, 2, 3]),
      StorageConfig.queuedReceiptFileName(null, [1, 2, 3]),
    );
    expect(StorageConfig.queuedReceiptFileName(null, [1, 2, 3]), isNot(name));
  });
}
