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
import 'package:moneko/features/import/presentation/widgets/import_preview_step.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
}

/// Opens the preview of [table] and returns the wizard state's container.
Future<ProviderContainer> _openPreview(
  WidgetTester tester,
  ImportTable table, {
  Locale locale = const Locale('en'),
}) async {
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
      walletsByHouseholdIdProvider(
        null,
      ).overrideWith((ref) async => const <WalletEntity>[]),
      for (final currency in ['USD', 'EUR'])
        walletsByCurrencyProvider(
          WalletsCurrencyQuery(householdId: null, currency: currency),
        ).overrideWith((ref) async => const <WalletEntity>[]),
    ],
  );
  container.listen<ImportWizardState>(importWizardProvider, (_, _) {});
  final notifier = container.read(importWizardProvider.notifier);
  notifier.state = notifier.state.copyWith(
    availableSheets: [ImportSheetResult(sheetName: 'One', table: table)],
  );
  notifier.selectSheet(0);
  notifier.setStep(ImportStep.preview);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => PreviewStep(
              state: ref.watch(importWizardProvider),
              lockPersonalTarget: true,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _close(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox.shrink());
  container.dispose();
  await tester.pump(const Duration(seconds: 1));
}

VoidCallback? _import(WidgetTester tester) => tester
    .widget<PrimaryAdaptiveButton>(find.byType(PrimaryAdaptiveButton))
    .onPressed;

void main() {
  testWidgets('the preview asks which date it is and then imports', (
    tester,
  ) async {
    final container = await _openPreview(
      tester,
      const ImportTable(
        headers: ['Date', 'Description', 'Amount', 'Currency'],
        rows: [
          ['05/01/2026 14:05', 'Synthetic shop', '-12.00', 'EUR'],
          ['07/01/2026 09:15', 'Synthetic cafe', '-3.00', 'EUR'],
        ],
      ),
    );

    expect(find.text('Which date is 05/01/2026?'), findsOneWidget);
    expect(find.text('January 5, 2026'), findsOneWidget);
    expect(find.text('May 1, 2026'), findsOneWidget);
    expect(_import(tester), isNull);

    await tester.tap(find.text('January 5, 2026'));
    await tester.pumpAndSettle();
    expect(find.text('Import (2)'), findsOneWidget);
    expect(_import(tester), isNotNull);
    expect(
      container.read(importWizardProvider).parsedRows.last.date,
      DateTime(2026, 1, 7),
    );

    // The answer stays visible and can be changed.
    await tester.tap(find.text('May 1, 2026'));
    await tester.pumpAndSettle();
    expect(
      container.read(importWizardProvider).parsedRows.last.date,
      DateTime(2026, 7, 1),
    );
    await _close(tester, container);
  });

  testWidgets('the preview asks if rows without a known type are expenses', (
    tester,
  ) async {
    final container = await _openPreview(
      tester,
      const ImportTable(
        headers: ['Date', 'Type', 'Description', 'Amount', 'Currency'],
        rows: [
          ['2026-01-05', 'Direct Debit', 'Synthetic shop', '12.00', 'EUR'],
          ['2026-01-06', 'POS', 'Synthetic cafe', '3.00', 'EUR'],
        ],
      ),
    );

    expect(find.text('Are these expenses or income?'), findsOneWidget);
    expect(find.textContaining('what "Direct Debit" is'), findsOneWidget);
    expect(_import(tester), isNull);

    await tester.tap(
      find.descendant(
        of: find.byType(ImportQuestionCard),
        matching: find.text('Expenses'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Import (2)'), findsOneWidget);
    expect(_import(tester), isNotNull);
    expect([
      for (final row in container.read(importWizardProvider).parsedRows)
        row.type,
    ], everyElement('expense'));
    await _close(tester, container);
  });

  testWidgets('a file without a type column asks once and then imports', (
    tester,
  ) async {
    final container = await _openPreview(
      tester,
      const ImportTable(
        headers: ['Date', 'Description', 'Amount', 'Currency'],
        rows: [
          ['2026-01-05', 'Synthetic shop', '12.00', 'EUR'],
          ['2026-01-06', 'Synthetic cafe', '3.00', 'EUR'],
        ],
      ),
    );

    expect(find.text('Are these expenses or income?'), findsOneWidget);
    expect(
      find.textContaining("if its amounts are expenses or income"),
      findsOneWidget,
    );
    expect(_import(tester), isNull);

    // The answer is for every row, stays visible and can be changed.
    for (final (label, type) in [
      ('Income', 'income'),
      ('Expenses', 'expense'),
    ]) {
      await tester.tap(
        find.descendant(
          of: find.byType(ImportQuestionCard),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Import (2)'), findsOneWidget);
      expect(_import(tester), isNotNull);
      expect(
        [
          for (final row in container.read(importWizardProvider).parsedRows)
            row.type,
        ],
        [type, type],
      );
    }

    // Another file is asked about again.
    final notifier = container.read(importWizardProvider.notifier);
    notifier.selectSheet(0);
    notifier.setStep(ImportStep.preview);
    await tester.pumpAndSettle();
    expect(container.read(importWizardProvider).needsAnswer, isTrue);
    expect(_import(tester), isNull);
    await _close(tester, container);
  });

  testWidgets('the preview asks nothing when the file shows the order', (
    tester,
  ) async {
    final container = await _openPreview(
      tester,
      const ImportTable(
        headers: ['Date', 'Description', 'Amount', 'Currency'],
        rows: [
          ['05/01/2026', 'Synthetic shop', '-12.00', 'EUR'],
          ['13/01/2026', 'Synthetic cafe', '-3.00', 'EUR'],
        ],
      ),
    );
    expect(find.byType(ImportQuestionCard), findsNothing);
    expect(_import(tester), isNotNull);
    await _close(tester, container);
  });
}
