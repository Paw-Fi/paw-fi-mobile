import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// Same files as Desktop (import-api.test.ts).
({MappingResult result, List<List<String>> rows}) _read(String text) {
  final [headers, ...rows] = [
    for (final line in text.split('\n')) line.split(';'),
  ];
  return (
    result: autoMapFieldsWithConfidence(headers, sampleRows: rows),
    rows: rows,
  );
}

void main() {
  for (final (headers, out, income) in [
    ('Datum;Text;Soll;Haben;Saldo', '12,50', '2500,00'),
    ('Date;Libellé;Débit;Crédit;Solde', '12,50', '2500,00'),
    ('Fecha;Concepto;Cargo;Abono;Saldo', '12,50', '2500,00'),
    ('日付;摘要;お支払金額;お預り金額;残高', '1,200', '300,000'),
    ('거래일자;적요;출금액;입금액;잔액', '12,000', '3,000,000'),
    ('Дата;Контрагент;Списание;Зачисление;Остаток', '1250,00', '50000,00'),
    ('วันที่;รายการ;ถอน;ฝาก;ยอดคงเหลือ', '120.00', '30000.00'),
    ('Ngày;Nội dung;Ghi nợ;Ghi có;Số dư', '50.000', '15.000.000'),
  ]) {
    test('$headers: which column is the money spent is asked once', () {
      final (:result, :rows) = _read(
        [
          headers,
          '2026-12-31;Shop one;$out;;9.999,00',
          '2026-12-30;Pay two;;$income;9.999,00',
          // Neither of these is a payment.
          ';Total;1,00;2,00;',
        ].join('\n'),
      );
      final mapping = result.mapping;
      expect(mapping.fieldToColumnIndex, {
        ImportField.date: 0,
        ImportField.description: 1,
      });
      expect(mapping.hasSplitDebitCredit, isTrue);
      expect(mapping.unsureSplit, (2, 3));
      expect(result.isReady, isFalse);
      // Nothing is read before the answer.
      expect(parseRow(rows.first, mapping).isValid, isFalse);

      final answered = mapping.copyWithSplitColumns(debit: 2, credit: 3);
      final parsed = [for (final row in rows.take(2)) parseRow(row, answered)];
      expect(parsed.map((row) => row.type), ['expense', 'income']);
      expect(parsed.every((row) => row.isValid), isTrue);
      // The answer can be changed.
      expect(answered.unsureSplit, (2, 3));
    });
  }

  for (final (names, out) in [
    ('Income;Abgang', '12,50'),
    ('Zugang;Debit', '12,50'),
    ('Zugang;Abgang', '-12,50'),
  ]) {
    test('$names: a known name or a minus tells the money spent', () {
      final (:result, :rows) = _read(
        'Datum;$names\n2026-12-31;;$out\n2026-12-30;2500,00;',
      );
      final mapping = result.mapping;
      expect(mapping.fieldToColumnIndex[ImportField.debit], 2);
      expect(mapping.fieldToColumnIndex[ImportField.credit], 1);
      expect(mapping.unsureSplit, isNull);
      expect(result.isReady, isFalse);
      final parsed = [for (final row in rows) parseRow(row, mapping)];
      expect(parsed.map((row) => row.type), ['expense', 'income']);
      expect(parsed.map((row) => row.amountCents?.abs()), [1250, 250000]);
    });
  }

  test('a fee beside the amount or a second full column is no split', () {
    for (final text in [
      'Date;Amount;Fee\n2026-12-31;-10,00;0,00\n2026-12-30;0,00;9,99',
      'Data;Kwota;Saldo\n2026-12-31;10,00;90,00\n2026-12-30;5,00;85,00',
      // Two currencies, not money out and money in.
      'Date;Amount EUR;Amount USD\n2026-12-31;10,00;\n2026-12-30;;5,00',
    ]) {
      final mapping = _read(text).result.mapping;
      expect(mapping.hasSplitDebitCredit, isFalse);
      expect(mapping.fieldToColumnIndex[ImportField.amount], 1);
    }
  });

  test('unused columns with many different texts are suggested', () {
    (int?, int?, bool) suggested(String text) {
      final result = _read(text).result;
      final columns = result.mapping.fieldToColumnIndex;
      return (
        columns[ImportField.merchant],
        columns[ImportField.description],
        result.hasSuggestedColumns,
      );
    }

    expect(
      suggested(
        [
          'Datum;Empfänger;Verwendungszweck;Konto;Status;Betrag',
          '31.12.2026;REWE;Einkauf Woche 52;Giro;ok;-12,50',
          '30.12.2026;Aral;Tanken in Berlin;Giro;ok;-50,00',
          '29.12.2026;Miete;Wohnung Dezember;Giro;ok;-900,00',
        ].join('\n'),
      ),
      (1, 2, true),
    );
    for (final headers in ['日付;お店;金額', '日期;交易对方;金額']) {
      expect(suggested('$headers\n2026-12-31;美团;-12\n2026-12-30;セブン;-9'), (
        null,
        1,
        true,
      ));
    }
    // Names that are known need no suggestion, and IDs are no text.
    expect(
      suggested(
        'Date;Payee;Notes;Code;Amount\n'
        '2026-12-31;REWE;Food;TX12345678901;-1\n'
        '2026-12-30;Aral;Fuel;TX12345678902;-2',
      ),
      (1, 2, false),
    );
  });
}
