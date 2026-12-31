import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/money_parser.dart';
import 'package:moneko/features/wallets/presentation/state/wallet_transfer_draft.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_transfer_conversion_fields.dart';

// The editor's arithmetic must match the server's check exactly:
// round(amount_cents * exchange_rate) = to_amount_cents, half up, in
// hundredths of every currency.
void main() {
  group('rate arithmetic', () {
    test('converts once, half up, to the cent', () {
      expect(convertTransferCents(1234, '161.237'), 198966); // 198966.458
      expect(convertTransferCents(1, '2.5'), 3); // exact half rounds up
      expect(convertTransferCents(1, '2.4999'), 2);
      expect(convertTransferCents(10000, '1.0825'), 10825);
      expect(convertTransferCents(100000, '3.3e-1'), 33000);
      expect(convertTransferCents(10825, '1.0825', inverse: true), 10000);
    });

    test('a derived rate reproduces both amounts', () {
      for (final (source, target) in [
        (1234, 199000),
        (10000, 10825),
        (1, 3),
        (999999999, 1),
        (7, 123456789012),
      ]) {
        final rate = deriveTransferRate(source, target);
        expect(convertTransferCents(source, rate), target, reason: rate);
      }
      expect(deriveTransferRate(1234, 199000), '161.264181523500810372771475');
      expect(deriveTransferRate(500, 500), '1');
      expect(() => deriveTransferRate(0, 1), throwsArgumentError);
    });

    test('rates are read as plain decimals, without guessing', () {
      expect(normalizeTransferRate('1.08250'), '1.0825');
      expect(normalizeTransferRate('+3.3E-1'), '0.33');
      expect(normalizeTransferRate('160'), '160');
      expect(normalizeTransferRate('1e2'), '100');
      for (final invalid in [
        '',
        '0',
        '0.000',
        '-1',
        '1,5',
        'abc',
        '1.2.3',
        '1e',
        '1e123',
      ]) {
        expect(normalizeTransferRate(invalid), isNull, reason: invalid);
        expect(convertTransferCents(100, invalid), isNull, reason: invalid);
      }
    });

    test('a rate typed in the user locale', () {
      expect(parseTransferRateInput('1.0825', 'en'), '1.0825');
      expect(parseTransferRateInput('1,0825', 'de'), '1.0825');
      expect(parseTransferRateInput('1.234,5', 'de'), '1234.5');
      expect(parseTransferRateInput('1,234.5', 'en'), '1234.5');
      // The other notation is a rate too, never a thousandfold one.
      expect(parseTransferRateInput('1,0825', 'en'), '1.0825');
      expect(parseTransferRateInput('12,50', 'en'), '12.5');
      expect(parseTransferRateInput('1.234,56', 'en'), '1234.56');
      expect(parseTransferRateInput('1 234,56', 'ja'), '1234.56');
      expect(parseTransferRateInput('1.0825', 'de'), '1.0825');
      // Arabic-Indic digits and the Arabic decimal separator.
      expect(parseTransferRateInput('١٫٥', 'ar'), '1.5');
      for (final invalid in [
        '',
        '0',
        '1,2,3',
        '12,34.5',
        '1.',
        'x1',
        '1.0.0',
      ]) {
        expect(parseTransferRateInput(invalid, 'en'), isNull, reason: invalid);
      }
    });
  });

  group('editing a draft', () {
    WalletTransferDraftController draft({
      String source = 'EUR',
      String target = 'USD',
      int? sourceCents,
      int? targetCents,
      String? rate,
      int fee = 0,
    }) => WalletTransferDraftController(
      WalletTransferDraft(
        sourceCurrency: source,
        targetCurrency: target,
        sourceCents: sourceCents,
        targetCents: targetCents,
        rate: rate,
        feeCents: fee,
      ),
    );

    test(
      'between equal currencies the received amount is the amount, at rate 1',
      () {
        final controller = draft(target: 'EUR');
        controller.setSource(2500);
        expect(
          [
            controller.state.sourceCents,
            controller.state.targetCents,
            controller.state.rate,
          ],
          [2500, 2500, '1'],
        );
        expect(controller.state.isValid, isTrue);
        controller.setFee(150);
        expect(controller.state.totalDebitCents, 2650);
        expect(
          const WalletTransferDraft(
            sourceCurrency: 'EUR',
            targetCurrency: 'EUR',
            sourceCents: 100,
            targetCents: 100,
            rate: '1.01',
          ).isValid,
          isFalse,
        );
      },
    );

    test('a rate edit keeps the amount and recalculates what is received', () {
      final controller = draft(
        sourceCents: 10000,
        targetCents: 10825,
        rate: '1.0825',
      );
      controller.setRate('1.1');
      expect(
        [controller.state.targetCents, controller.state.rate],
        [11000, '1.1'],
      );
      expect(controller.state.rateOrigin, TransferRateOrigin.custom);
      expect(controller.state.isValid, isTrue);
    });

    test('either amount holds the other and recalculates the rate', () {
      final controller = draft(
        sourceCents: 10000,
        targetCents: 10825,
        rate: '1.0825',
      );
      controller.setTarget(11050);
      expect(controller.state.sourceCents, 10000);
      expect(convertTransferCents(10000, controller.state.rate!), 11050);
      controller.setSource(20000);
      expect(controller.state.targetCents, 11050);
      expect(controller.state.rateOrigin, TransferRateOrigin.calculated);
      expect(controller.state.isValid, isTrue);
    });

    test(
      'a suggested rate fills an empty amount but never replaces a rate',
      () {
        final controller = draft(sourceCents: 10000);
        controller.suggestRate('1.0825');
        expect(
          [controller.state.targetCents, controller.state.rate],
          [10825, '1.0825'],
        );
        expect(controller.state.rateOrigin, TransferRateOrigin.suggested);
        final saved = draft(
          sourceCents: 10000,
          targetCents: 10900,
          rate: '1.09',
        );
        saved.suggestRate('1.5');
        expect(saved.state.rate, '1.09');
        final custom = draft(sourceCents: 100)..setRate('2');
        custom.suggestRate('3');
        expect(custom.state.rate, '2');
      },
    );

    test('converted yen are whole, and the rate matches them (B-52)', () {
      // 12.34 x 155.32 = 1916.6488
      final suggested = draft(target: 'JPY', sourceCents: 1234)
        ..suggestRate('155.32');
      final custom = draft(target: 'JPY', sourceCents: 1234)..setRate('155.32');
      final typed = draft(target: 'JPY', rate: '155.32')..setSource(1234);
      for (final controller in [suggested, custom, typed]) {
        expect(controller.state.targetCents, 191700);
        expect(controller.state.isValid, isTrue);
      }

      // 10.01 / 0.0061 = 1640.98
      for (final controller in [
        draft(source: 'JPY', targetCents: 1001)..suggestRate('0.0061'),
        draft(source: 'JPY', rate: '0.0061')..setTarget(1001),
      ]) {
        expect(controller.state.sourceCents, 164100);
        expect(controller.state.isValid, isTrue);
      }

      final exact = draft(target: 'JPY', sourceCents: 10000)..setRate('155.32');
      expect([exact.state.targetCents, exact.state.rate], [1553200, '155.32']);
      final euros = draft(source: 'USD', target: 'EUR', sourceCents: 1234)
        ..setRate('0.9');
      expect(euros.state.targetCents, 1111);
      // Under half a yen there is nothing to receive.
      expect(convertTransferCents(1, '30', currency: 'JPY'), isNull);
    });

    test(
      'a wallet change clears what no longer applies; swapping clears the fee',
      () {
        final controller = draft(
          sourceCents: 10000,
          targetCents: 10825,
          rate: '1.0825',
          fee: 250,
        );
        controller.changeCurrencies('EUR', 'GBP');
        expect(
          [
            controller.state.sourceCents,
            controller.state.targetCents,
            controller.state.rate,
            controller.state.feeCents,
          ],
          [10000, null, null, 250],
        );
        controller.changeCurrencies('USD', 'GBP');
        expect(
          [controller.state.sourceCents, controller.state.feeCents],
          [null, 0],
        );
        controller.changeCurrencies('GBP', 'GBP');
        expect(controller.state.rate, '1');

        final swapped = draft(
          sourceCents: 10000,
          targetCents: 10825,
          rate: '1.0825',
          fee: 250,
        )..swap();
        expect(
          [
            swapped.state.sourceCurrency,
            swapped.state.sourceCents,
            swapped.state.targetCents,
            swapped.state.feeCents,
          ],
          ['USD', 10825, 10000, 0],
        );
        expect(convertTransferCents(10825, swapped.state.rate!), 10000);
      },
    );

    // Desktop's wallet-transfer-draft.test.ts runs its copy of this table.
    final sequences =
        (jsonDecode(
                  File(
                    'test/fixtures/wallet_transfer_draft_steps.json',
                  ).readAsStringSync(),
                )
                as Map)['cases']
            as List;
    for (final sequence in sequences.cast<Map<String, dynamic>>()) {
      test('as on Desktop: ${sequence['name']}', () {
        final [source, target] =
            (sequence['currencies'] as List? ?? ['USD', 'EUR']).cast<String>();
        final saved = sequence['saved'] as Map<String, dynamic>?;
        final controller = draft(
          source: source,
          target: target,
          sourceCents: saved?['sent'] as int?,
          targetCents: saved?['received'] as int?,
          rate: saved?['rate'] as String?,
          fee: saved?['fee'] as int? ?? 0,
        );
        for (final step
            in (sequence['steps'] as List).cast<Map<String, dynamic>>()) {
          final value = step['value'] as String?;
          final cents = value == null ? null : tryParseMoneyToCents(value);
          switch (step) {
            case {'suggest': final String rate}:
              controller.suggestRate(rate);
            case {'wallets': [final String source, final String target]}:
              controller.changeCurrencies(source, target);
            case {'swap': true}:
              controller.swap();
            case {'type': 'sent'}:
              controller.setSource(cents);
            case {'type': 'received'}:
              controller.setTarget(cents);
            case {'type': 'rate'}:
              controller.setRate(value!);
            case {'type': 'fee'}:
              controller.setFee(cents!);
            default:
              fail('Unknown step $step');
          }
          final state = controller.state;
          expect(
            {
              'sent': state.sourceCents,
              'received': state.targetCents,
              'rate': state.rate,
              'fee': state.feeCents,
            },
            {
              for (final field in ['sent', 'received', 'rate', 'fee'])
                field: step[field],
            },
            reason: '$step',
          );
          expect(
            state.isValid,
            step['sent'] != null && step['received'] != null,
            reason: '$step',
          );
        }
      });
    }

    test('confirming an amount without changing it changes nothing', () {
      final controller = draft(
        sourceCents: 1234,
        targetCents: 1128,
        rate: '0.9137',
      );
      final saved = controller.state;
      controller
        ..setSource(1234)
        ..setTarget(1128);
      expect(controller.state, saved);
    });

    test('an incomplete or inconsistent draft cannot be saved', () {
      expect(draft(sourceCents: 10000).state.isValid, isFalse);
      expect(
        draft(
          sourceCents: 10000,
          targetCents: 10826,
          rate: '1.0825',
        ).state.isValid,
        isFalse,
      );
      expect(
        draft(
          sourceCents: maxTransferCents,
          targetCents: 1,
          rate: deriveTransferRate(maxTransferCents, 1),
          fee: 1,
        ).state.isValid,
        isFalse,
        reason: 'amount plus fee exceeds the exact integer range',
      );
    });
  });
}
