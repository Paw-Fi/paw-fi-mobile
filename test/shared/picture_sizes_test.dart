import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // Nothing else notices a wrong name: the picture just stays empty.
  test('every picture the code names is there', () {
    final named = <String>{};
    for (final source in Directory('lib').listSync(recursive: true)) {
      if (source is! File || !source.path.endsWith('.dart')) continue;
      for (final text in source.readAsStringSync().split("'")) {
        if (text.startsWith('lib/assets/') &&
            !text.contains(r'$') &&
            text.split('/').last.contains('.')) {
          named.add(text);
        }
        // The Plus pages put the folder in front.
        if (text.startsWith('paywall-') && !text.contains(' ')) {
          final name = text.split('.').first;
          named.add('lib/assets/images/paywall/intro/$name.webp');
        }
      }
    }
    expect(named.length, greaterThan(60));
    expect(named.where((path) => !File(path).existsSync()), isEmpty);
  });

  // Unpacked, a flag of 1024 pixels takes 4 MB of memory, also in a place of
  // 15 points. One of 192 pixels takes 0.15 MB.
  const limits = {
    // 44 points at most (choosing a currency).
    'lib/assets/images/flags': 192,
    // 64 points at most (the sheet of an entry).
    'lib/assets/images/category': 256,
  };
  for (final MapEntry(key: folder, value: limit) in limits.entries) {
    test('pictures in $folder are not larger than their place needs', () {
      final pictures = Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.png'));
      expect(pictures, isNotEmpty);
      final tooLarge = [
        for (final file in pictures)
          if (_width(file) > limit) file.path,
      ];
      expect(
        tooLarge,
        isEmpty,
        reason: 'sips -Z $limit <file> makes them small enough',
      );
    });
  }

  // Everybody downloads them with every update. As PNG they took 12.5 MB.
  test('large still pictures are WebP', () {
    final large = Directory('lib/assets')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.png'))
        .where((file) => file.lengthSync() > 60000);
    expect(large.map((file) => file.path), isEmpty);
  });
}

/// A PNG starts with its signature and the IHDR chunk: the width is bytes 16-19.
int _width(File file) {
  final header = file.openSync();
  try {
    final bytes = header.readSync(20);
    return bytes[16] << 24 | bytes[17] << 16 | bytes[18] << 8 | bytes[19];
  } finally {
    header.closeSync();
  }
}
