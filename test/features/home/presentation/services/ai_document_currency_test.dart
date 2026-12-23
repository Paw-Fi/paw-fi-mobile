import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/services/ai_document_currency.dart';

AiMissingCurrencyRow _row(int index, [String written = '']) =>
    AiMissingCurrencyRow(
      index: index,
      label: '',
      date: DateTime(2026, 12, 21),
      amount: 5,
      written: written,
    );

Map<int, String> _codes(AiRowCurrencies choices) => {
  for (final MapEntry(:key, :value) in choices.entries) key: value.code,
};

AiInputCapture _capture({
  Object? currency = 'USD',
  Map<String, Object?> body = const {},
  Map<String, Object?> target = const {},
}) {
  final now = DateTime(2026, 12, 20);
  return AiInputCapture(
    LocalMutationOutboxData(
      id: 1,
      clientMutationId: 'mobile:capture',
      entityType: 'ai_input',
      entityId: 'capture',
      operation: 'analyze',
      payloadJson: jsonEncode({
        'body': {'userId': 'owner', 'currency': ?currency, ...body},
        'target': {'accountType': 'personal', 'householdId': null, ...target},
      }),
      status: 'awaiting_ai',
      attemptCount: 0,
      lastError: null,
      retryAfter: null,
      createdAt: now,
      updatedAt: now,
    ),
  );
}

void main() {
  // Rows 1 and 6 of the document name their own currency: they are not asked.
  final rows = [_row(0), _row(2, r'$'), _row(3), _row(4, '¥'), _row(5, r'$')];
  AiRowCurrencies pick(AiRowCurrencies choices, int index, String code) =>
      chooseRowCurrency(rows, choices, index, code);

  group('chooseRowCurrency', () {
    test('a choice fills the rows with the same sign or none', () {
      expect(_codes(pick({}, 0, 'EUR')), {0: 'EUR', 3: 'EUR'});
      expect(_codes(pick({}, 2, 'SGD')), {
        0: 'SGD',
        2: 'SGD',
        3: 'SGD',
        5: 'SGD',
      });
    });

    test('a later choice fills only what is still empty', () {
      final choices = pick(pick({}, 0, 'EUR'), 5, 'CAD');
      expect(_codes(choices), {0: 'EUR', 2: 'CAD', 3: 'EUR', 5: 'CAD'});
    });

    test('a row set by hand is never overwritten and changes no other', () {
      final byHand = pick(pick({}, 2, 'SGD'), 3, 'THB');
      expect(_codes(byHand), {0: 'SGD', 2: 'SGD', 3: 'THB', 5: 'SGD'});
      // Also when the row that had filled it changes afterwards.
      expect(_codes(pick(byHand, 2, 'AUD')), {
        0: 'AUD',
        2: 'AUD',
        3: 'THB',
        5: 'AUD',
      });
    });

    test('correcting a choice takes the rows it filled along', () {
      final corrected = pick(pick({}, 0, 'EUR'), 0, 'GBP');
      expect(_codes(corrected), {0: 'GBP', 3: 'GBP'});
    });
  });

  test('a row needs a currency when its code is not one Moneko records', () {
    Map<String, Object?> item(Object? currency) => {
      'amount': '4.5',
      'currency': currency,
      'date': '2026-12-21',
      'merchant': ' ',
      'description': 'タクシー',
      'needsReview': false,
    };
    final items = [
      for (final currency in ['', r'$', 'KR', '₩', 'XYZ', null]) item(currency),
      for (final currency in ['EUR', 'eur', 'ISK', 'USD'])
        {...item(currency), 'needsReview': true},
      {...item(''), 'amount': null},
      {...item(''), 'date': ''},
    ];
    final missing = missingCurrencyRows(items);
    expect(missing.map((row) => (row.index, row.written)), [
      (0, ''),
      (1, r'$'),
      (2, 'KR'),
      (3, '₩'),
      (4, 'XYZ'),
      (5, ''),
    ]);
    expect(missing.first.label, 'タクシー');
    expect(missing.first.amount, 4.5);
    expect(missing.first.date, DateTime(2026, 12, 21));
    // A guessed USD is asked too, without showing it as the document's.
    final assumed = missingCurrencyRows(items, isUsdAssumed: true);
    expect((assumed.last.index, assumed.last.written), (9, ''));
  });

  group('olderDocumentGuess', () {
    AiAssumedCurrency? guess(AiInputCapture capture, String? chosen) =>
        olderDocumentGuess(capture, chosenCurrency: chosen);

    test('a stored USD counts as a choice only while it is chosen', () {
      expect(guess(_capture(), null), AiAssumedCurrency.none);
      expect(guess(_capture(currency: null), null), AiAssumedCurrency.none);
      expect(guess(_capture(), 'EUR'), AiAssumedCurrency.unsure);
      expect(guess(_capture(), 'USD'), isNull);
    });

    test('another currency, a Space, a picked wallet or this build is no '
        'guess', () {
      expect(guess(_capture(currency: 'JPY'), null), isNull);
      expect(guess(_capture(target: {'householdId': 'space'}), null), isNull);
      expect(
        guess(
          _capture(target: {'accountId': 'w', 'walletExplicit': true}),
          null,
        ),
        isNull,
      );
      // A prefilled wallet was not picked by the user.
      expect(
        guess(_capture(target: {'accountId': 'w'}), null),
        AiAssumedCurrency.none,
      );
      for (final flag in [true, false]) {
        expect(
          guess(_capture(body: {'reviewMissingCurrency': flag}), 'EUR'),
          isNull,
        );
      }
    });
  });
}
