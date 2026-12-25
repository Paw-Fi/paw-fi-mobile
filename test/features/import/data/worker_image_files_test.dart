import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the worker image gets every file the worker imports', () {
    const worker = 'server/file_import/worker.dart';
    final needed = <String>{};
    final waiting = [worker];
    while (waiting.isNotEmpty) {
      final path = waiting.removeLast();
      if (!needed.add(path)) continue;
      for (final line in File(path).readAsLinesSync()) {
        if (!const ['import ', 'export ', 'part '].any(line.startsWith)) {
          continue;
        }
        final uri = Uri.parse(line.split("'")[1]);
        if (uri.scheme == 'package' && uri.pathSegments.first == 'moneko') {
          waiting.add('lib/${uri.pathSegments.skip(1).join('/')}');
        } else if (!uri.hasScheme) {
          waiting.add(Uri.parse(path).resolveUri(uri).path);
        }
      }
    }
    final included = {
      for (final line in File(
        'server/file_import/build.ignore',
      ).readAsLinesSync())
        if (line.startsWith('!')) line.substring(1).trim(),
    };
    expect(needed.difference(included), isEmpty);
  });

  // The names of the months and weekdays in a file come from this library.
  test('the worker reads dates with the same date library as the app', () {
    String lockedIntl(String lockFile) => File(lockFile)
        .readAsLinesSync()
        .skipWhile((line) => line != '  intl:')
        .firstWhere((line) => line.startsWith('    version: '));
    expect(
      lockedIntl('server/file_import/worker.pubspec.lock'),
      lockedIntl('pubspec.lock'),
    );
  });
}
