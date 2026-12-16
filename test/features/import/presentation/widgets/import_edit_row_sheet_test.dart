import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/widgets/import_edit_row_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

// A row without a currency opens with the import's own choice (the wallet's
// currency, else the import currency) selected, never a guessed USD; without
// any choice nothing is selected.
ImportParsedRow _row(String? currency) => ImportParsedRow(
  index: 0,
  date: DateTime(2026, 12, 16),
  amountCents: 4520,
  category: 'uncategorized',
  description: 'Synthetic groceries',
  currency: currency,
  type: 'expense',
  errors: const [],
);

Future<void> _open(
  WidgetTester tester,
  ImportParsedRow row, {
  String? defaultCurrency,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: [],
            incomeCategories: [],
          ),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: EditRowSheet(row: row, defaultCurrency: defaultCurrency),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a row without a currency opens with the import choice', (
    tester,
  ) async {
    await _open(tester, _row(null), defaultCurrency: 'CAD');
    expect(find.text('CAD'), findsOneWidget);
    expect(find.text('USD'), findsNothing);
  });

  testWidgets('without any choice no currency is selected', (tester) async {
    await _open(tester, _row(''), defaultCurrency: null);
    expect(find.text('USD'), findsNothing);
    expect(find.text('CAD'), findsNothing);
  });

  testWidgets('a row keeps the currency it states', (tester) async {
    await _open(tester, _row('EUR'), defaultCurrency: 'CAD');
    expect(find.text('EUR'), findsOneWidget);
    expect(find.text('CAD'), findsNothing);
  });
}
