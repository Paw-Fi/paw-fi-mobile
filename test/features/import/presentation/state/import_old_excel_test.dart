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

class _OldExcelPicker extends FilePickerPlatform {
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
  }) async {
    return _OldExcelFile(
      await File(
        'server/file_import/test/fixtures/legacy_statement.xls',
      ).readAsBytes(),
    );
  }
}

final class _OldExcelFile extends PlatformFile {
  _OldExcelFile(this._bytes);

  final Uint8List _bytes;

  @override
  String get name => 'statement.xls';

  @override
  Uri get uri => Uri.file('/fixtures/statement.xls');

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
  test('an old .xls names the ways to import it', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picker = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = picker);
    FilePickerPlatform.instance = _OldExcelPicker();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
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
    await container.read(importWizardProvider.notifier).pickFile();
    final state = container.read(importWizardProvider);
    expect(state.isParsing, isFalse);
    expect(
      state.errorMessage,
      "This Excel file can't be opened here. Save it as .xlsx or CSV and try "
      'again, or choose Import in background.',
    );
  });
}
