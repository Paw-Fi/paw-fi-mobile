import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart' hide Border;
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';
import 'package:moneko/features/import/data/import_local_parser.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/pages/import_wizard_page.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
}

class _Wake extends AiAnalysisWake {
  @override
  Future<void> wake() async {}
}

class _Picker extends FilePickerPlatform {
  _Picker(this._file);

  final PlatformFile _file;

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
  }) async => _file;
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this.name, this._bytes);

  @override
  final String name;

  final Uint8List _bytes;

  @override
  Uri get uri => Uri.file('/fixtures/$name');

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int lengthSync() => _bytes.length;

  @override
  Future<int> length() async => lengthSync();

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  Stream<Uint8List> readAsByteStream() async* {
    yield _bytes;
  }
}

const _rows = [
  ['Date', 'Title', 'Amount', 'Type', 'Category', 'Currency'],
  ['2026-12-29', 'Tim Hortons #1234', '45.00', 'Expense', 'My coffee', 'CAD'],
  ['2026-12-17', "L'Occitane R17", '17.00', 'Expense', '美容', 'CAD'],
];

Uint8List _csv(List<List<String>> rows) =>
    utf8.encode(rows.map((row) => row.join(',')).join('\n'));

Uint8List _xlsx(List<List<String>> rows, [List<List<String>>? second]) {
  final excel = Excel.createExcel();
  for (final (name, rows) in [
    (excel.getDefaultSheet()!, rows),
    if (second != null) ('Second', second),
  ]) {
    for (final row in rows) {
      excel[name].appendRow([for (final cell in row) TextCellValue(cell)]);
    }
  }
  return Uint8List.fromList(excel.encode()!);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
  });

  for (final (name, bytes) in [
    ('export.csv', _csv(_rows)),
    ('export.xlsx', _xlsx(_rows)),
  ]) {
    testWidgets('$name picked in Files opens in the import wizard as written', (
      tester,
    ) async {
      final original = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _Picker(_PickedFile(name, bytes));
      addTearDown(() => FilePickerPlatform.instance = original);
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          aiProcessingConsentRepositoryProvider.overrideWithValue(
            FakeAiConsent(true),
          ),
          aiAnalysisWakeProvider.overrideWithValue(_Wake()),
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
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => handleAiFileUpload(context, ref),
                  child: const Text('Files'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Files'));
      for (var i = 0; i < 40; i++) {
        // The file is read on another isolate.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(ImportWizardPage), findsOneWidget);
      final state = container.read(importWizardProvider);
      expect(state.step, ImportStep.preview);
      expect(state.fileName, name);
      expect(state.parsedRows.expand((row) => row.errors), isEmpty);
      expect(
        [
          for (final row in state.parsedRows)
            (
              row.merchant ?? row.description,
              row.category,
              row.amountCents,
              row.currency,
            ),
        ],
        [
          ('Tim Hortons #1234', 'My coffee', 4500, 'CAD'),
          ("L'Occitane R17", '美容', 1700, 'CAD'),
        ],
      );
    });
  }

  test('AI keeps the files the wizard cannot read by itself', () async {
    Future<bool> isReadable(String extension, List<int> bytes) =>
        isReadableImportSpreadsheet(
          ImportSpreadsheet(
            name: 'a.$extension',
            extension: extension,
            bytes: Uint8List.fromList(bytes),
          ),
        );
    expect(await isReadable('csv', _csv(_rows)), isTrue);
    expect(
      await isReadable('csv', utf8.encode('Lunch with Ana, 12 or so\nTaxi')),
      isFalse,
    );
    expect(await isReadable('csv', const []), isFalse);
    expect(await isReadable('xls', const [0xd0, 0xcf, 0x11, 0xe0]), isFalse);
    // The wizard opens one sheet: a second month would be left out unsaid.
    expect(await isReadable('xlsx', _xlsx(_rows, _rows)), isFalse);
    // Also one the user has to look at: money out and in only they can tell
    // apart, or a month with few readable rows.
    final longer = [..._rows, ..._rows.skip(1)];
    for (final month in const [
      [
        ['Datum', 'Laden', 'Spalte 1', 'Spalte 2'],
        ['2026-11-03', 'Bäckerei', '12.00', ''],
        ['2026-11-04', 'Lohn', '', '900.00'],
        ['2026-11-05', 'Bahn', '7.50', ''],
      ],
      [
        ['日付', '内容', '金額'],
        ['2026-11-03', 'パン屋', '-1200'],
        ['', '未定', ''],
        ['', '未定', ''],
      ],
    ]) {
      expect(await isReadable('xlsx', _xlsx(longer, month)), isFalse);
    }
    expect(
      await isReadable(
        'xlsx',
        _xlsx(_rows, const [
          ['Total', '62.00'],
        ]),
      ),
      isTrue,
    );
  });
}
