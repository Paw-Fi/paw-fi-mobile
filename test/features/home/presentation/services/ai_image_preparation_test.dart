import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/image_compressor.dart';
import 'package:moneko/features/home/presentation/services/ai_image_preparation.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('ai_image_preparation');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Future<File> writeImage(int length) async {
    final file = File('${directory.path}/receipt.heic');
    await file.writeAsBytes(Uint8List(length)..fillRange(0, length, 7));
    return file;
  }

  test(
    'small camera captures are sent unchanged without compression',
    () async {
      final file = await writeImage(200 * 1024);
      var compressed = false;
      final prepared = await prepareAiAnalysisImage(
        file,
        originalContentType: 'image/heic',
        compress: (_) async {
          compressed = true;
          return Uint8List(1);
        },
      );
      expect(compressed, isFalse);
      expect(prepared.bytes.length, 200 * 1024);
      expect(prepared.contentType, 'image/heic');
    },
  );

  test('large photos use the receipt preset result as JPEG', () async {
    final file = await writeImage(3 * 1024 * 1024);
    final prepared = await prepareAiAnalysisImage(
      file,
      originalContentType: 'image/heic',
      compress: (_) async => Uint8List(400 * 1024),
    );
    expect(prepared.bytes.length, 400 * 1024);
    expect(prepared.contentType, 'image/jpeg');
  });

  test(
    'compression failure keeps the original bytes and content type',
    () async {
      final file = await writeImage(3 * 1024 * 1024);
      final prepared = await prepareAiAnalysisImage(
        file,
        originalContentType: 'image/png',
        compress: (_) async => throw Exception('codec unavailable'),
      );
      expect(prepared.bytes.length, 3 * 1024 * 1024);
      expect(prepared.contentType, 'image/png');
    },
  );

  test('a result that is not smaller keeps the original', () async {
    final file = await writeImage(2 * 1024 * 1024);
    for (final result in [Uint8List(0), Uint8List(2 * 1024 * 1024 + 1)]) {
      final prepared = await prepareAiAnalysisImage(
        file,
        originalContentType: 'image/jpeg',
        compress: (_) async => result,
      );
      expect(prepared.bytes.length, 2 * 1024 * 1024);
      expect(prepared.contentType, 'image/jpeg');
    }
  });

  test(
    'analysis preset keeps receipt text resolution above stored receipts',
    () {
      expect(kAiAnalysisImageConfig.preferredFormat, CompressFormat.jpeg);
      expect(kAiAnalysisImageConfig.preserveSourceFormat, isFalse);
      expect(
        kAiAnalysisImageConfig.maxDimension,
        greaterThanOrEqualTo(ImageCompressConfig.receipt.maxDimension),
      );
      expect(
        kAiAnalysisImageConfig.quality,
        greaterThan(ImageCompressConfig.receipt.quality),
      );
    },
  );
}
