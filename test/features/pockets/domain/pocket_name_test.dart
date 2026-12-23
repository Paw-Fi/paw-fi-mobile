import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/pocket_name.dart';

void main() {
  test('capitals and outer spaces do not make another name', () {
    // The same pairs as the server's test (pocket_save_rules_postgres_test).
    for (final (name, other) in [
      ('Food', 'Food'),
      (' food\u3000', 'Food'),
      ('ΟΔΟΣ', 'Οδος'),
      ('internet', 'İnternet'),
      ('STRASSE', 'Straße'),
      ('ЕДА', 'Еда'),
    ]) {
      expect(
        isPocketNameTaken(name, otherNames: ['Rent', other]),
        isTrue,
        reason: '$name / $other',
      );
    }
    expect(isPocketNameTaken('Food 2', otherNames: ['Food']), isFalse);
    expect(isPocketNameTaken('食費', otherNames: ['外食']), isFalse);
  });

  test('a Pocket that keeps its name saves beside a similar one', () {
    expect(
      isPocketNameTaken('food', currentName: 'food ', otherNames: ['Food']),
      isFalse,
    );
    expect(
      isPocketNameTaken('FOOD', currentName: 'food', otherNames: ['Food']),
      isTrue,
    );
    expect(
      isPocketNameTaken('FOOD', currentName: 'food', otherNames: ['Rent']),
      isFalse,
    );
  });
}
