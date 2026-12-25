import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Unpacked, a flag of 1024 pixels takes 4 MB of memory, also in a place of 15
/// points. One of 192 pixels takes 0.15 MB.
void main() {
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
