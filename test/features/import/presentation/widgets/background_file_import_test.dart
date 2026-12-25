import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/file_import_jobs.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/import/presentation/widgets/background_file_import.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

FileImportJob _job(String status) => {
      'id': 'job',
      'file_name': 'bank.csv',
      'status': status,
      'total': 2,
      'processed': status == 'completed' ? 2 : 1,
      'imported': 2,
      'skipped': 0,
      'error_message': null,
      'retryable': false,
      'files_removed': false,
      'fingerprint': 'hash',
      'format': 'csv',
    };

void main() {
  // The server saved the rows, not this device: without fetching them the lists
  // showed nothing new until the next sync.
  testWidgets('the rows of a finished background import are fetched once',
      (tester) async {
    final history = StreamController<List<FileImportJob>>();
    addTearDown(history.close);
    var pulls = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        householdScopeProvider.overrideWith(
          (ref) => const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        fileImportHistoryProvider('u1').overrideWith((ref) => history.stream),
        serverSavedRowsPullProvider.overrideWithValue(() async => pulls++),
      ],
      child: const MaterialApp(
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: BackgroundFileImport(
              state: ImportWizardState(),
              personalOnly: true,
            ),
          ),
        ),
      ),
    ));

    for (final (status, expected) in [
      ('processing', 0),
      ('completed', 1),
      ('completed', 1),
    ]) {
      history.add([_job(status)]);
      await tester.pumpAndSettle();
      expect(find.text('bank.csv'), findsOneWidget);
      expect(pulls, expected, reason: status);
    }
  });
}
