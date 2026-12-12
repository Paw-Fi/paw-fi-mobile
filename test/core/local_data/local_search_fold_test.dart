import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// Local search and category matching fold case exactly as Dart does, in any
/// script, whether or not the text is plain ASCII.
void main() {
  const texts = <String>[
    'Plain ASCII Lunch ~ 100% off_today',
    'İstanbul Kebap', // capital I with dot: Dart folds it to a plain i
    'KELVIN 5 K', // Kelvin sign folds to k
    'Straße Café',
    'ΟΔΟΣ ΑΘΗΝΑΣ',
    'Продукты на рынке',
    '東京メトロ 定期券',
    'قهوة الصباح',
    'Line\nbreak\tand tab',
    'Pizza 🍕 Night',
  ];

  late MonekoDatabase database;

  setUp(() async {
    database = MonekoDatabase.inMemory();
    database.bindTransactionSession('user-1');
    await database.upsertTransactions([
      for (var index = 0; index < texts.length; index++)
        ExpenseEntry(
          id: '${index.toString().padLeft(8, '0')}-0000-4000-8000-000000000000',
          userId: 'user-1',
          date: DateTime(2026, 11, 1),
          createdAt: DateTime.utc(2026, 11, 1, 0, index),
          amountCents: 1234,
          currency: 'EUR',
          category: texts[index],
          rawText: texts[index],
          merchant: index.isEven ? texts[index] : null,
        ),
    ]);
  });

  tearDown(() => database.close());

  Future<Set<String>> search(String term) async => {
    for (final entry in (await database.getTransactionsFeedPage(
      LocalTransactionsFeedQuery(
        userId: 'user-1',
        householdId: null,
        searchQuery: term,
        pageSize: 100,
      ),
    )).items)
      entry.rawText!,
  };

  test('every text is found by any piece of its Dart-folded form', () async {
    for (final text in texts) {
      final folded = text.toLowerCase();
      for (var start = 0; start < folded.length; start += 3) {
        final end = start + 3 > folded.length ? folded.length : start + 3;
        final piece = folded.substring(start, end).trim();
        if (piece.isEmpty) continue;
        final expected = {
          for (final other in texts)
            if (other.toLowerCase().contains(piece) || '12.34'.contains(piece))
              other,
        };
        expect(await search(piece), expected, reason: 'piece "$piece"');
      }
    }
  });

  test('upper-case input folds the same way', () async {
    // Dart folds dotted capital I to a plain i, in the text and in the term.
    expect(await search('İSTANBUL'), {'İstanbul Kebap'});
    expect(await search('istanbul'), {'İstanbul Kebap'});
    expect(await search('kelvin 5 k'), {'KELVIN 5 K'});
    expect(await search('ΑΘΗΝΑΣ'), {'ΟΔΟΣ ΑΘΗΝΑΣ'});
    expect(await search('100%'), {'Plain ASCII Lunch ~ 100% off_today'});
    expect(await search('off_t'), {'Plain ASCII Lunch ~ 100% off_today'});
    expect(await search('o_f'), isEmpty);
  });

  test('category filters fold the same way', () async {
    for (final text in texts) {
      final page = await database.getTransactionsFeedPage(
        LocalTransactionsFeedQuery(
          userId: 'user-1',
          householdId: null,
          category: text.toUpperCase(),
          pageSize: 100,
        ),
      );
      final expected = texts
          .where(
            (other) => other.toLowerCase() == text.toUpperCase().toLowerCase(),
          )
          .toSet();
      expect(
        page.items.map((entry) => entry.rawText).toSet(),
        expected,
        reason: text,
      );
    }
  });
}
