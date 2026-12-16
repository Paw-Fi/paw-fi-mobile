import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';

void main() {
  const token =
      'v1:0000000000000000000000000000000000000000000000000000000000000000';
  Map<String, Object?> row({Object? net = 1250, Object? name = 'Ana'}) => {
    'household_id': 'space_1',
    'household_name': ' Flat ',
    'other_user_id': 'user_2',
    'other_display_name': name,
    'currency': 'eur',
    'net_cents': net,
    'snapshot_token': token,
  };

  test('parses a balance the user owes and one owed to them', () {
    final balances = parseFormerSpaceBalances([
      row(),
      row(net: '-300', name: null),
    ]);
    expect(balances, hasLength(2));
    expect(balances.first.userOwes, isTrue);
    expect(balances.first.amountCents, 1250);
    expect(balances.first.currency, 'EUR');
    expect(balances.first.householdName, 'Flat');
    expect(balances.first.otherDisplayName, 'Ana');
    expect(balances.last.userOwes, isFalse);
    expect(balances.last.amountCents, 300);
    expect(balances.last.otherDisplayName, isNull);
  });

  test('drops settled or malformed rows', () {
    expect(
      parseFormerSpaceBalances([
        row(net: 0),
        row(net: null),
        {...row(), 'snapshot_token': ''},
        {...row(), 'currency': 'EURO'},
        'not a row',
      ]),
      isEmpty,
    );
  });

  test('refuses a reply that is not a list', () {
    expect(() => parseFormerSpaceBalances({'rows': []}), throwsFormatException);
  });
}
