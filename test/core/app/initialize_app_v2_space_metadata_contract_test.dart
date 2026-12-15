import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('latest initialize_app_v2 definition returns is_portfolio', () {
    final migrations =
        Directory('../moneko-web/supabase/migrations')
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith('.sql'))
            .toList()
          ..sort((left, right) => right.path.compareTo(left.path));

    for (final migration in migrations) {
      final sql = migration.readAsStringSync().toLowerCase();
      const signature = 'function public.initialize_app_v2(';
      final definitions = [
        sql.lastIndexOf('create $signature'),
        sql.lastIndexOf('create or replace $signature'),
      ].where((offset) => offset >= 0);
      if (definitions.isEmpty) continue;

      final start = sql.indexOf(
        r'$',
        definitions.reduce((a, b) => a > b ? a : b),
      );
      expect(
        start,
        isNonNegative,
        reason: 'Expected a dollar-quoted function body.',
      );
      final tagEnd = sql.indexOf(r'$', start + 1);
      expect(tagEnd, greaterThan(start));
      final tag = sql.substring(start, tagEnd + 1);
      final end = sql.indexOf(tag, tagEnd + 1);
      expect(
        end,
        greaterThan(tagEnd),
        reason: 'Expected the closing body delimiter.',
      );
      final body = sql.substring(tagEnd + 1, end);
      expect(
        body,
        contains('h.is_portfolio'),
        reason: 'Startup hydration must preserve private-space metadata.',
      );
      return;
    }

    fail('The active migration chain must define initialize_app_v2.');
  });
}
