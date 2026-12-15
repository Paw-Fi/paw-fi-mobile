import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moneko/core/utils/date_formatter.dart';

Future<String> _format(
  WidgetTester tester,
  Locale locale,
  String Function(BuildContext context) format,
) async {
  late String result;
  await tester.pumpWidget(
    Localizations(
      locale: locale,
      delegates: const [DefaultWidgetsLocalizations.delegate],
      child: Builder(
        builder: (context) {
          result = format(context);
          return const SizedBox();
        },
      ),
    ),
  );
  return result;
}

void main() {
  final date = DateTime(2024, 12, 11);
  final may = DateTime(2024, 5, 3);

  // These run before any locale data is loaded, so intl can only format
  // English and every other locale exercises the manual fallback.
  group('without loaded locale data', () {
    testWidgets('English still formats through intl', (tester) async {
      expect(
        await _format(
          tester,
          const Locale('en'),
          (context) => formatLocalizedDate(context, date),
        ),
        'Dec 11',
      );
      expect(
        await _format(
          tester,
          const Locale('en', 'US'),
          (context) => formatLocalizedDate(context, date, includeYear: true),
        ),
        'Dec 11, 2024',
      );
    });

    testWidgets('Chinese and Japanese fall back to numeric month markers', (
      tester,
    ) async {
      for (final language in ['zh', 'ja']) {
        expect(
          await _format(
            tester,
            Locale(language),
            (context) => formatLocalizedDate(context, date),
          ),
          '12月11日',
          reason: language,
        );
        expect(
          await _format(
            tester,
            Locale(language),
            (context) => formatLocalizedDate(context, date, includeYear: true),
          ),
          '2024年12月11日',
          reason: language,
        );
      }
    });

    testWidgets('day-month locales fall back to day before month', (
      tester,
    ) async {
      for (final language in ['de', 'fr', 'ar', 'he', 'uk', 'vi']) {
        expect(
          await _format(
            tester,
            Locale(language),
            (context) => formatLocalizedDate(context, may),
          ),
          '3 May',
          reason: language,
        );
        expect(
          await _format(
            tester,
            Locale(language, 'XX'),
            (context) => formatLocalizedDate(context, may, includeYear: true),
          ),
          '3 May 2024',
          reason: language,
        );
      }
    });

    testWidgets('the custom pks code is formatted as Urdu day-month', (
      tester,
    ) async {
      expect(
        await _format(
          tester,
          const Locale('pks'),
          (context) => formatLocalizedDate(context, date, includeYear: true),
        ),
        '11 Dec 2024',
      );
    });

    testWidgets('an unsupported language falls back to month-day', (
      tester,
    ) async {
      expect(
        await _format(
          tester,
          const Locale('xx'),
          (context) => formatLocalizedDate(context, may),
        ),
        'May 3',
      );
      expect(
        await _format(
          tester,
          const Locale('xx'),
          (context) => formatLocalizedDate(context, may, includeYear: true),
        ),
        'May 3, 2024',
      );
    });

    testWidgets('month names fall back per script and length', (tester) async {
      expect(
        await _format(
          tester,
          const Locale('fr'),
          (context) => formatLocalizedMonth(context, date),
        ),
        'Dec',
      );
      expect(
        await _format(
          tester,
          const Locale('fr'),
          (context) => formatLocalizedMonth(context, date, abbreviated: false),
        ),
        'December',
      );
      expect(
        await _format(
          tester,
          const Locale('ja'),
          (context) => formatLocalizedMonth(context, may),
        ),
        '5月',
      );
      expect(
        await _format(
          tester,
          const Locale('kr'),
          (context) => formatLocalizedMonth(context, may),
        ),
        '5월',
      );
    });
  });

  group('with loaded locale data', () {
    setUpAll(() async {
      await initializeDateFormatting();
    });

    testWidgets('CJK locales use their year-month-day markers', (tester) async {
      expect(
        await _format(
          tester,
          const Locale('zh', 'CN'),
          (context) => formatLocalizedDate(context, date, includeYear: true),
        ),
        '2024年12月11日',
      );
      expect(
        await _format(
          tester,
          const Locale('ja'),
          (context) => formatLocalizedDate(context, date),
        ),
        '12月11日',
      );
      expect(
        await _format(
          tester,
          const Locale('ko'),
          (context) => formatLocalizedDate(context, date, includeYear: true),
        ),
        '2024년 12월 11일',
      );
    });

    testWidgets('the app kr code formats as Korean', (tester) async {
      expect(
        await _format(
          tester,
          const Locale('kr'),
          (context) => formatLocalizedDate(context, date),
        ),
        '12월 11일',
      );
    });

    testWidgets('European locales use localized month names', (tester) async {
      final german = await _format(
        tester,
        const Locale('de', 'DE'),
        (context) => formatLocalizedDate(context, date, includeYear: true),
      );
      expect(german, startsWith('11 Dez'));
      expect(german, endsWith('2024'));

      final spanish = await _format(
        tester,
        const Locale('es'),
        (context) => formatLocalizedDate(context, date),
      );
      expect(spanish, startsWith('11 dic'));

      final russian = await _format(
        tester,
        const Locale('ru'),
        (context) => formatLocalizedMonth(context, date, abbreviated: false),
      );
      expect(russian, isNot('December'));
      expect(russian.toLowerCase(), contains('декабр'));
    });

    testWidgets('an unknown region falls back to the language data', (
      tester,
    ) async {
      final french = await _format(
        tester,
        const Locale('fr', 'ZZ'),
        (context) => formatLocalizedDate(context, date),
      );
      expect(french, startsWith('11 déc'));

      final month = await _format(
        tester,
        const Locale('fr', 'ZZ'),
        (context) => formatLocalizedMonth(context, date, abbreviated: false),
      );
      expect(month, 'décembre');
    });

    testWidgets('an unknown language still uses the manual fallback', (
      tester,
    ) async {
      expect(
        await _format(
          tester,
          const Locale('xx'),
          (context) => formatLocalizedMonth(context, may, abbreviated: false),
        ),
        'May',
      );
      expect(
        await _format(
          tester,
          const Locale('xx'),
          (context) => formatLocalizedDate(context, date),
        ),
        'Dec 11',
      );
    });

    testWidgets('English full month names are not abbreviated', (tester) async {
      expect(
        await _format(
          tester,
          const Locale('en'),
          (context) => formatLocalizedMonth(context, may, abbreviated: false),
        ),
        'May',
      );
      expect(
        await _format(
          tester,
          const Locale('en'),
          (context) => formatLocalizedMonth(context, date, abbreviated: false),
        ),
        'December',
      );
    });
  });
}
