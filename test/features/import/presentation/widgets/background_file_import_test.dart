import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/file_import_jobs.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/import/presentation/widgets/background_file_import.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/fake_ai_consent.dart';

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

class _Jobs implements FileImportJobs {
  final uploads = <String>[];
  final retries = <String>[];

  @override
  Future<void> retry(String id) async => retries.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #upload) return super.noSuchMethod(invocation);
    uploads.add(invocation.namedArguments[#name] as String);
    return Future.value('queued');
  }
}

class _Picker extends FilePickerPlatform {
  _Picker(this.name);
  String name;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async =>
      _File(name);
}

final class _File extends PlatformFile {
  _File(this.name);
  @override
  final String name;
  @override
  Uri get uri => Uri.file('/fixtures/$name');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int lengthSync() => 4;
  @override
  Future<int> length() async => lengthSync();
  @override
  Future<Uint8List> readAsBytes() async => Uint8List(4);
  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(readAsBytes());
}

void main() {
  // AI reads a PDF, so it is not sent before the account has said yes. Every
  // other file is read without AI.
  testWidgets('only a PDF asks about AI, also when it is started again',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final consent = FakeAiConsent();
    final jobs = _Jobs();
    final picker = _Picker('konto.pdf');
    FilePickerPlatform.instance = picker;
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
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
        ),
        aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
        fileImportJobsProvider.overrideWithValue(jobs),
        fileImportHistoryProvider('u1').overrideWith((ref) => Stream.value([
              _job('failed')
                ..['format'] = 'pdf'
                ..['retryable'] = true,
            ])),
        serverSavedRowsPullProvider.overrideWithValue(() async {}),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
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
    await tester.pumpAndSettle();
    final dialog = find.byType(AiProcessingConsentDialog);
    final choose = find.byIcon(Icons.cloud_upload_outlined);
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> letToastEnd() async {
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    }

    for (final start in [choose, find.text('Retry')]) {
      await tap(start);
      expect(dialog, findsOneWidget);
      await tap(find.text('Not now'));
      expect(jobs.uploads, isEmpty);
      expect(jobs.retries, isEmpty);
    }

    picker.name = 'konto.csv';
    await tap(choose);
    expect(dialog, findsNothing);
    expect(jobs.uploads, ['konto.csv']);
    await letToastEnd();

    picker.name = 'konto.pdf';
    await tap(choose);
    await tap(find.text('Allow AI processing'));
    expect(jobs.uploads, ['konto.csv', 'konto.pdf']);
    await letToastEnd();
    await tap(find.text('Retry'));
    expect(dialog, findsNothing);
    expect(jobs.retries, ['job']);
  });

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
