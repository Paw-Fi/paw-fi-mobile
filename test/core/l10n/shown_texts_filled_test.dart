import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// A text that is empty in a language shows nothing there: Flutter does not
// fall back to English. Every text the app shows is filled in every language.
//
// Left empty on purpose: words of a sentence that some languages do not have
// (English itself leaves beforeSuffix empty).
const _grammarWords = {'at', 'beforePrefix', 'beforeSuffix', 'dollarPrefix'};

Map<String, dynamic> _arb(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;

bool _isNamePart(String character) =>
    character.isNotEmpty &&
    ('abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_'
        .contains(character));

/// Whether any file of the app reads the text `key` (as `.key`).
bool _isShown(String key, List<String> sources) {
  final needle = '.$key';
  for (final source in sources) {
    var from = 0;
    while (true) {
      final at = source.indexOf(needle, from);
      if (at < 0) break;
      final end = at + needle.length;
      if (end >= source.length || !_isNamePart(source[end])) return true;
      from = end;
    }
  }
  return false;
}

void main() {
  final languages = [
    for (final file in Directory('lib/l10n').listSync())
      if (file.path.endsWith('.arb'))
        file.uri.pathSegments.last
            .substring('app_'.length)
            .split('.arb')
            .first,
  ]..sort();
  final sources = [
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File &&
          file.path.endsWith('.dart') &&
          !file.path.startsWith('lib/l10n/'))
        file.readAsStringSync(),
  ];

  test('every text the app shows is filled in all 15 languages', () {
    expect(languages, hasLength(15));
    final english = _arb('en');
    final missing = <String>[];
    for (final language in languages) {
      final texts = _arb(language);
      for (final key in english.keys) {
        if (key.startsWith('@') || _grammarWords.contains(key)) continue;
        if ('${english[key]}'.trim().isEmpty) continue;
        if ('${texts[key] ?? ''}'.trim().isEmpty && _isShown(key, sources)) {
          missing.add('$language: $key');
        }
      }
    }
    expect(missing, isEmpty);
  });

  test('the example address of the sender field is an address everywhere',
      () {
    for (final language in languages) {
      final example = '${_arb(language)['emailFileImportAddSenderPlaceholder']}';
      expect(example.split('@'), hasLength(2), reason: language);
      expect(example.split('@').last.contains('.'), isTrue, reason: language);
    }
  });
}
