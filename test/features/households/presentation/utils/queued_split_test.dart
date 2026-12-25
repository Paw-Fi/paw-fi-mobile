import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/utils/queued_split.dart';

final _date = DateTime(2026, 10, 3);

Map<String, dynamic> _byAmount(Map<String, double> amounts) => {
  'splitType': 'amount',
  'memberSplits': [
    for (final MapEntry(:key, :value) in amounts.entries)
      {'userId': key, 'amount': value},
  ],
};

/// An edit as the transaction form queues it: the Space only when it changes.
Map<String, dynamic> _edit({
  Map<String, dynamic> updates = const {},
  Map<String, dynamic>? extraBody,
  String? from,
  bool wasReminder = false,
}) => {
  'originalEntry': {
    'household_id': from,
    'recurrence_rule': {if (wasReminder) 'is_reminder': true},
  },
  'updates': updates,
  'extraBody': ?extraBody,
};

/// The recurring form always names the Space.
Map<String, dynamic> _seriesEdit({
  Map<String, double>? customSplits,
  bool? isReminder,
  bool wasReminder = false,
}) => _edit(
  updates: {
    'household_id': 'trip',
    'amount_cents': 1000,
    'recurrence_rule': {'is_reminder': ?isReminder},
  },
  extraBody: {
    'householdId': 'trip',
    if (customSplits != null) 'customSplits': _byAmount(customSplits),
  },
  from: 'trip',
  wasReminder: wasReminder,
);

Map<String, dynamic> _create({
  Map<String, dynamic>? customSplits,
  String? payer,
  bool isReminder = false,
}) => {
  'functionName': 'save-expense',
  'requestBody': {
    'userId': 'ann',
    'householdId': 'trip',
    'customSplits': ?customSplits,
    'payerUserId': ?payer,
    if (isReminder) 'recurrence_rule': {'is_reminder': true},
  },
};

void main() {
  /// What each member owes of [amountCents] in the Space "trip".
  Map<String, int>? parts(
    List<Map<String, dynamic>> requests, {
    int amountCents = 1000,
    bool splitsByDefault = true,
  }) {
    final group = QueuedSplit.read(requests)!.groupFor(
      ExpenseEntry(
        id: 'entry',
        userId: 'ann',
        householdId: 'trip',
        amountCents: amountCents,
        currency: 'USD',
        category: 'food',
        date: _date,
        createdAt: _date,
        type: 'expense',
      ),
      payerUserId: 'ann',
      space: Household(
        id: 'trip',
        name: 'Trip',
        ownerId: 'ann',
        currency: 'USD',
        autoSplitEnabled: splitsByDefault,
        autoSplitConfig: const {
          'splitType': 'percentage',
          'memberSplits': [
            {'userId': 'ann', 'percentage': 70},
            {'userId': 'ben', 'percentage': 30},
          ],
        },
        createdAt: _date,
        updatedAt: _date,
      ),
      members: [
        for (final id in ['ann', 'ben'])
          HouseholdMember(
            id: id,
            householdId: 'trip',
            userId: id,
            role: HouseholdRole.member,
            joinedAt: _date,
            createdAt: _date,
            updatedAt: _date,
          ),
      ],
    );
    if (group == null) return null;
    final lines = {
      for (final line in group.splitLines!) line.userId: line.amountCents!,
    };
    expect(lines.values.fold(0, (sum, cents) => sum + cents), amountCents);
    return lines;
  }

  test('a change that says nothing about the split leaves the stored one', () {
    expect(QueuedSplit.read([]), isNull);
    expect(
      QueuedSplit.read([
        _edit(updates: {'category': 'food'}, from: 'trip'),
        {
          'requestBody': {'recurringId': 'entry', 'paidDate': '2026-10-03'},
        },
      ]),
      isNull,
    );
  });

  test('a new entry gets the split chosen for it, else the default', () {
    expect(parts([_create()]), {'ann': 700, 'ben': 300});
    expect(parts([_create()], splitsByDefault: false), isNull);
    expect(
      parts([
        _create(customSplits: _byAmount({'ann': 4, 'ben': 6})),
      ]),
      {'ann': 400, 'ben': 600},
    );
    // Equal amounts mean that nobody chose: the server takes the default.
    final untouched = _create(customSplits: _byAmount({'ann': 5, 'ben': 5}));
    expect(parts([untouched]), {'ann': 700, 'ben': 300});
    expect(parts([untouched], splitsByDefault: false), isNull);
    expect(
      parts([
        _create(
          customSplits: {
            'splitType': 'equal',
            'memberSplits': [
              {'userId': 'ann'},
              {'userId': 'ben'},
            ],
          },
        ),
      ]),
      {'ann': 500, 'ben': 500},
    );
  });

  test('who pays: named last, else who made the entry', () {
    expect(QueuedSplit.read([_create()])!.payerUserId, 'ann');
    expect(QueuedSplit.read([_create(payer: 'ben')])!.payerUserId, 'ben');
    final move = _edit(updates: {'household_id': 'trip'});
    expect(QueuedSplit.read([move])!.payerUserId, isNull);
    expect(
      QueuedSplit.read([
        move,
        _edit(updates: {'payer_user_id': 'ben'}, from: 'trip'),
      ])!.payerUserId,
      'ben',
    );
  });

  test('a move drops what came before, a later change replaces its split', () {
    final before = _edit(
      extraBody: {
        'reSplitRequested': true,
        'splitUpdate': _byAmount({'ann': 1, 'ben': 9}),
      },
      from: 'home',
    );
    final move = _edit(updates: {'household_id': 'trip'}, from: 'home');
    expect(parts([before, move]), {'ann': 700, 'ben': 300});
    expect(parts([before, move], splitsByDefault: false), isNull);
    expect(
      parts([
        before,
        move,
        _edit(
          extraBody: {
            'reSplitRequested': true,
            'splitUpdate': _byAmount({'ann': 5, 'ben': 5}),
          },
          from: 'trip',
        ),
        _edit(updates: {'category': 'food'}, from: 'trip'),
      ]),
      {'ann': 500, 'ben': 500},
    );
  });

  test('a first split counts only if the entry has none by then', () {
    final first = _edit(
      extraBody: {
        'householdId': 'trip',
        'customSplits': _byAmount({'ann': 2, 'ben': 8}),
      },
      from: 'trip',
    );
    expect(parts([first]), {'ann': 200, 'ben': 800});
    final move = _edit(updates: {'household_id': 'trip'}, from: 'home');
    expect(parts([move, first]), {'ann': 700, 'ben': 300});
    expect(parts([move, first], splitsByDefault: false), {
      'ann': 200,
      'ben': 800,
    });
  });

  test('an entry without a split gets one with an edit naming its Space', () {
    final edit = _seriesEdit();
    expect(parts([edit]), {'ann': 700, 'ben': 300});
    expect(parts([edit], splitsByDefault: false), isNull);
    // What the first of them says counts, a later first split is too late.
    final first = _seriesEdit(customSplits: {'ann': 2, 'ben': 8});
    expect(parts([first, edit]), {'ann': 200, 'ben': 800});
    expect(parts([edit, first]), {'ann': 700, 'ben': 300});
    expect(parts([edit, first], splitsByDefault: false), {
      'ann': 200,
      'ben': 800,
    });
  });

  test('a reminder gets no split before it is made an expense', () {
    final reminder = _create(isReminder: true);
    final edit = _seriesEdit(wasReminder: true);
    final expense = _seriesEdit(isReminder: false, wasReminder: true);
    expect(parts([reminder, edit, expense]), {'ann': 700, 'ben': 300});
    expect(
      parts([
        reminder,
        edit,
        _seriesEdit(
          customSplits: {'ann': 2, 'ben': 8},
          isReminder: false,
          wasReminder: true,
        ),
      ]),
      {'ann': 200, 'ben': 800},
    );
  });

  test('a confirmed payment of a series carries its own split', () {
    Map<String, dynamic> payment(double ann, double ben) => {
      'requestBody': {
        'recurringId': 'series',
        'customSplits': _byAmount({'ann': ann, 'ben': ben}),
        'payerUserId': 'ben',
      },
    };
    expect(parts([payment(3, 7)]), {'ann': 300, 'ben': 700});
    // Equal ones as well: a payment never gets the default.
    expect(parts([payment(5, 5)]), {'ann': 500, 'ben': 500});
  });

  test('a changed amount does not bring back a split changed before', () {
    final split = _edit(
      extraBody: {
        'reSplitRequested': true,
        'splitUpdate': _byAmount({'ann': 1, 'ben': 9}),
      },
      from: 'trip',
    );
    // What the form of 6.0.3 sent after a restart: the parts stored before.
    // The server takes only the amount.
    final amount = _edit(
      updates: {'amount_cents': 2000},
      extraBody: {
        'reSplitRequested': false,
        'splitUpdate': _byAmount({'ann': 10, 'ben': 10}),
      },
      from: 'trip',
    );
    expect(parts([split, amount], amountCents: 2000), {
      'ann': 200,
      'ben': 1800,
    });
    expect(parts([amount], amountCents: 2000), {'ann': 1000, 'ben': 1000});
    final move = _edit(updates: {'household_id': 'trip'}, from: 'home');
    expect(parts([move, amount], amountCents: 2000), {'ann': 1400, 'ben': 600});
  });

  test('parts by amount follow an amount changed since, to the cent', () {
    final split = _edit(
      extraBody: {
        'splitUpdate': _byAmount({'ann': 3.33, 'ben': 6.67}),
      },
      from: 'trip',
    );
    expect(parts([split], amountCents: 10001), {'ann': 3330, 'ben': 6671});
    expect(parts([split], amountCents: 1), {'ben': 1});
  });
}
