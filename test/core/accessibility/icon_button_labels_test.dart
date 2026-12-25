import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The end of the argument list that starts with the bracket at [open].
int _argumentsEnd(String source, int open) {
  var depth = 0;
  String? quote;
  for (var i = open; i < source.length; i++) {
    final char = source[i];
    if (quote != null) {
      if (char == r'\') {
        i++;
      } else if (char == quote) {
        quote = null;
      }
    } else if (char == "'" || char == '"') {
      quote = char;
    } else if (source.startsWith('//', i)) {
      i = source.indexOf('\n', i);
    } else if (char == '(') {
      depth++;
    } else if (char == ')' && --depth == 0) {
      return i;
    }
  }
  return source.length;
}

void main() {
  // An icon alone says nothing to a screen reader.
  test('every icon button says what it does', () {
    const constructors = [
      'IconButton(',
      'IconButton.filled(',
      'IconButton.filledTonal(',
      'IconButton.outlined(',
    ];
    final silent = <String>[];
    var checked = 0;
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File ||
          !file.path.endsWith('.dart') ||
          // Goals is an abandoned feature.
          file.path.startsWith('lib/features/goals/')) {
        continue;
      }
      final source = file.readAsStringSync();
      for (final constructor in constructors) {
        var at = source.indexOf(constructor);
        for (; at >= 0; at = source.indexOf(constructor, at + 1)) {
          // Part of a longer name, such as PopupIconButton.
          if (at > 0 && !' (\n[>'.contains(source[at - 1])) continue;
          final open = at + constructor.length - 1;
          final arguments = source.substring(open, _argumentsEnd(source, open));
          final before = source.substring(at < 400 ? 0 : at - 400, at);
          final wrapper = before.lastIndexOf('child:');
          final outer = wrapper < 0 ? '' : before.substring(0, wrapper);
          final wrapped =
              before.substring(wrapper < 0 ? 0 : wrapper).trim() == 'child:' &&
              (outer.lastIndexOf('Semantics(') >= 0 &&
                      outer
                          .substring(outer.lastIndexOf('Semantics('))
                          .contains('label:') ||
                  outer.lastIndexOf('Tooltip(') >= 0 &&
                      outer
                          .substring(outer.lastIndexOf('Tooltip('))
                          .contains('message:'));
          checked++;
          if (!wrapped &&
              !arguments.contains('tooltip:') &&
              !arguments.contains('semanticLabel:')) {
            silent.add(
              '${file.path}:${'\n'.allMatches(source.substring(0, at)).length + 1}',
            );
          }
        }
      }
    }
    expect(checked, greaterThan(80));
    expect(silent, isEmpty);
  });
}
