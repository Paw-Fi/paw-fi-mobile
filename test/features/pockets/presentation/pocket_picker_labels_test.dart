import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/pocket_picker_labels.dart';

PocketEnvelope _pocket(String id, String name, String currency) =>
    PocketEnvelope(
      id: id,
      name: name,
      budgetAmountCents: 10000,
      spent: 0,
      currency: currency,
      rolloverGroupId: 'lineage-$id',
      lastUpdated: DateTime(2026, 12),
    );

void main() {
  test('one currency and distinct names keep the plain names', () {
    expect(
      pocketPickerLabels([
        _pocket('a', 'Lebensmittel', 'EUR'),
        _pocket('b', 'طعام', 'EUR'),
      ]),
      {'a': 'Lebensmittel', 'b': 'طعام'},
    );
  });

  test('several currencies label every Pocket with its currency', () {
    expect(
      pocketPickerLabels([
        _pocket('a', 'Food', 'EUR'),
        _pocket('b', 'Travel', 'usd'),
      ]),
      {'a': 'Food (EUR)', 'b': 'Travel (USD)'},
    );
  });

  test('the same name is told apart by currency', () {
    expect(
      pocketPickerLabels([
        _pocket('a', '食費', 'JPY'),
        _pocket('b', ' 食費', 'JPY'),
        _pocket('c', 'Other', 'JPY'),
      ]),
      {'a': '食費 (JPY)', 'b': ' 食費 (JPY)', 'c': 'Other'},
    );
  });
}
