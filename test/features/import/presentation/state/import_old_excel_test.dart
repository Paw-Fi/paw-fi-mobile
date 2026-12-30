import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@test.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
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

  /// What the import page says after [file] was picked.
  Future<String?> messageFor(PlatformFile file) async {
    final picker = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = picker);
    FilePickerPlatform.instance = _Picker(file);
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        authProvider.overrideWith(_Auth.new),
        analyticsProvider.overrideWith(_Analytics.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(importWizardProvider, (_, __) {});
    await container
        .read(importWizardProvider.notifier)
        .pickFile(mayUseAi: () async => fail('AI does not read Excel'));
    final state = container.read(importWizardProvider);
    expect(state.isParsing, isFalse);
    return state.errorMessage;
  }

  test('an old .xls names the ways to import it', () async {
    final bytes = await File(
      'server/file_import/test/fixtures/legacy_statement.xls',
    ).readAsBytes();
    expect(
      await messageFor(_PickedFile('statement.xls', bytes)),
      "This Excel file can't be opened here. Save it as .xlsx or CSV and try "
      'again, or choose Import in background.',
    );
  });

  test('a CSV in another code page asks for UTF-8', () async {
    // "Дата;Сумма" in Windows-1251.
    final bytes = Uint8List.fromList([
      ...[0xC4, 0xE0, 0xF2, 0xE0, 0x3B, 0xD1, 0xF3, 0xEC, 0xEC, 0xE0, 0x0A],
      ...'05.01.2026;-12,50'.codeUnits,
    ]);
    expect(
      await messageFor(_PickedFile('statement.csv', bytes)),
      'Unable to read file text encoding. Please export your CSV as UTF-8 and '
      'try again.',
    );
  });
}
