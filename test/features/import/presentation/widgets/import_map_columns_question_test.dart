import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/import/presentation/widgets/import_map_columns_step.dart';
import 'package:moneko/features/import/presentation/widgets/import_preview_step.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
}

/// The wizard's state after it opened [lines] as a CSV file.
Future<ProviderContainer> _open(WidgetTester tester, List<String> lines) async {
  final database = MonekoDatabase.inMemory();
  addTearDown(database.close);
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(_Auth.new),
      householdScopeProvider.overrideWith(
        (ref) => const HouseholdScope(
          viewMode: ViewMode.personal,
          selected: SelectedHouseholdState(),
          portfolioHouseholdIds: <String>{},
        ),
      ),
      analyticsProvider.overrideWith(_Analytics.new),
      importExistingRowsProvider.overrideWithValue(
        ImportExistingRows(() async => database),
      ),
    ],
  );
  container.listen<ImportWizardState>(importWizardProvider, (_, _) {});
  await tester.runAsync(
    () => container
        .read(importWizardProvider.notifier)
        .openSpreadsheet(
          ImportSpreadsheet(
            name: 'bank.csv',
            extension: 'csv',
            bytes: utf8.encode(lines.join('\n')),
          ),
        ),
  );
  expect(container.read(importWizardProvider).errorMessage, isNull);
  return container;
}

Future<void> _close(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox.shrink());
  container.dispose();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the mapping step asks once which column is the money spent', (
    tester,
  ) async {
    final container = await _open(tester, [
      'Datum;Text;Soll;Haben',
      // The first income comes after many expenses.
      for (var day = 10; day < 30; day++) '2026-12-$day;Laden $day;12,50;',
      '2026-12-30;Gehalt;;2500,00',
    ]);
    ImportWizardState state() => container.read(importWizardProvider);
    expect(state().step, ImportStep.mapColumns);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) =>
                    MapColumnsStep(state: ref.watch(importWizardProvider)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    VoidCallback? next() => tester
        .widget<PrimaryAdaptiveButton>(find.byType(PrimaryAdaptiveButton))
        .onPressed;
    Future<void> answer(String label) async {
      await tester.tap(
        find.descendant(
          of: find.byType(ImportQuestionCard),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
    }

    expect(find.text('Are these expenses or income?'), findsOneWidget);
    expect(find.text('Soll: 12,50 · 12,50 · 12,50'), findsOneWidget);
    expect(next(), isNull);

    await answer('Income');
    expect(state().parsedRows.first.type, 'income');
    // The answer stays visible and can be changed.
    await answer('Expenses');
    expect(next(), isNotNull);
    expect(state().parsedRows.first.type, 'expense');
    expect(state().parsedRows.last.type, 'income');
    expect(state().parsedRows.first.amountCents, 1250);
    expect(state().parsedRows.last.amountCents, 250000);
    expect(
      state().parsedRows.expand((row) => row.errors),
      isNot(contains('invalid_amount')),
    );
    await _close(tester, container);
  });

  testWidgets('the mapping step is skipped only when every column is certain', (
    tester,
  ) async {
    for (final (headers, step) in [
      ('Datum;Beschreibung;Betrag', ImportStep.preview),
      // The payee was found by its values: it is shown first.
      ('Datum;Empfänger;Betrag', ImportStep.mapColumns),
      ('Data;Opis;Kwota', ImportStep.mapColumns),
    ]) {
      final container = await _open(tester, [
        headers,
        '2026-12-31;REWE;-12,50',
        '2026-12-30;Aral;-50,00',
      ]);
      final state = container.read(importWizardProvider);
      expect(state.step, step, reason: headers);
      expect(state.didAutoSkipMapping, step == ImportStep.preview);
      expect(
        state.mapping!.fieldToColumnIndex[ImportField.description],
        1,
        reason: headers,
      );
      await _close(tester, container);
    }
  });

  testWidgets('a file without column names shows their numbers, translated', (
    tester,
  ) async {
    final container = await _open(tester, [
      '2026-12-31;REWE;-12,50',
      '2026-12-30;Aral;-50,00',
    ]);
    final state = container.read(importWizardProvider);
    expect(state.table!.hasHeader, isFalse);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('de'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(child: MapColumnsStep(state: state)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Spalte 1'), findsWidgets);
    expect(find.textContaining('Column'), findsNothing);
    await _close(tester, container);
  });
}
