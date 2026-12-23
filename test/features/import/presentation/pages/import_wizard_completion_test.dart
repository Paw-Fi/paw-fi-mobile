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
import 'package:moneko/features/import/presentation/pages/import_wizard_page.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
}

/// Ends an import with these counts on the open page.
Future<void> _finishImport(
  WidgetTester tester, {
  required int imported,
  required int failed,
  int queued = 0,
  int recorded = 0,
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
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ImportWizardPage(),
      ),
    ),
  );
  await tester.pump();
  final notifier = container.read(importWizardProvider.notifier);
  notifier.state = notifier.state.copyWith(isImporting: true);
  await tester.pump();
  notifier.state = notifier.state.copyWith(
    isImporting: false,
    importedCount: imported,
    failedCount: failed,
    queuedCount: queued,
    alreadyRecordedCount: recorded,
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('an import that saved nothing is not called completed', (
    tester,
  ) async {
    await _finishImport(tester, imported: 0, failed: 3);
    expect(find.text('Import failed: 3 errors'), findsOneWidget);
    expect(find.text('Import completed'), findsNothing);
  });

  for (final (name, imported, queued, recorded) in [
    ('saved', 2, 0, 0),
    ('still to be sent', 0, 2, 0),
    ('already recorded', 0, 0, 2),
  ]) {
    testWidgets('an import with rows $name is completed', (tester) async {
      await _finishImport(
        tester,
        imported: imported,
        failed: 1,
        queued: queued,
        recorded: recorded,
      );
      expect(find.text('Import completed'), findsOneWidget);
    });
  }
}
