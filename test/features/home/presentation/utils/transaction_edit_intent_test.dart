import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/utils/transaction_edit_intent.dart';

void main() {
  test('no updates and no extra instruction is a no-op', () {
    expect(isNoOpTransactionEdit(updates: {}, extraBody: null), isTrue);
  });

  test('the portfolio scope marker alone is a no-op', () {
    expect(
      isNoOpTransactionEdit(updates: {}, extraBody: {'isPortfolio': true}),
      isTrue,
    );
  });

  test('a field update is a change, with or without the marker', () {
    expect(
      isNoOpTransactionEdit(
        updates: {'category': 'groceries'},
        extraBody: {'isPortfolio': true},
      ),
      isFalse,
    );
    expect(
      isNoOpTransactionEdit(
        updates: {'category': 'groceries'},
        extraBody: null,
      ),
      isFalse,
    );
  });

  test('a split or merchant instruction without field updates is a change', () {
    expect(
      isNoOpTransactionEdit(
        updates: {},
        extraBody: {'isPortfolio': false, 'splitUpdate': <String, dynamic>{}},
      ),
      isFalse,
    );
    expect(
      isNoOpTransactionEdit(
        updates: {},
        extraBody: {'merchantEvidenceDescriptor': 'x'},
      ),
      isFalse,
    );
  });
}
