import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Locale;

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
}

class _CountingWake extends AiAnalysisWake {
  int calls = 0;

  @override
  Future<void> wake() async => calls++;
}

class _PdfPicker extends FilePickerPlatform {
  void Function()? onOpen;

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
    expect(type, FileType.custom);
    expect(allowedExtensions, ['pdf']);
    onOpen?.call();
    return _PdfFile();
  }
}

final class _PdfFile extends PlatformFile {
  @override
  String get name => 'statement.pdf';

  @override
  Uri get uri => Uri.file('/fixtures/statement.pdf');

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int lengthSync() => 4;

  @override
  Future<int> length() async => lengthSync();

  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList([37, 80, 68, 70]);

  @override
  Stream<Uint8List> readAsByteStream() async* {
    yield await readAsBytes();
  }
}

class _PdfExecutionBridge extends AiExecutionBridge {
  final outcomes = <String>[];
  @override
  Stream<String> get expired => const Stream.empty();
  @override
  Future<bool> start(Map<String, dynamic> payload) async => false;
  @override
  Future<void> update(Map<String, dynamic> payload) async {}
  @override
  Future<void> finish(Map<String, dynamic> payload) async {
    outcomes.add(payload['outcome'] as String);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  late Future<http.Response> Function(http.Request) handler;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(fileInput: '');
    FilePickerPlatform.instance = _PdfPicker();
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(), detectSessionInUri: false),
      httpClient: MockClient((request) => handler(request)),
    );
    handler = (request) async => http.Response(
        jsonEncode({
          'access_token': 'e30.${base64Url.encode(utf8.encode(jsonEncode({
                'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600
              })))}.signature',
          'refresh_token': 'refresh',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': 'owner',
            'aud': 'authenticated',
            'app_metadata': {},
            'user_metadata': {},
            'created_at': '2026-01-01T00:00:00Z'
          }
        }),
        200,
        headers: {'content-type': 'application/json'});
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'owner@example.com', password: 'fixture-password');
  });

  for (final marker in [true, false, null, 'true']) {
    for (final type in ['expense', 'income']) {
      test(
          'PDF $type blocker=$marker survives mapping and serialized batch retry',
          () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final executionBridge = _PdfExecutionBridge();
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final container = ProviderContainer(overrides: [
          localDatabaseProvider.overrideWith((ref) async => database),
          aiInputCaptureRepositoryProvider.overrideWith(
              (ref) async => AiInputCaptureRepository(database,
                  directory: () async => Directory.systemTemp)),
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          analyticsProvider.overrideWith(_Analytics.new),
          aiBackgroundExecutionProvider.overrideWith((ref) {
            final owner = AiBackgroundExecution(executionBridge);
            ref.onDispose(() => unawaited(owner.dispose()));
            return owner;
          }),
        ]);
        addTearDown(container.dispose);
        final keepAlive = container.listen(importWizardProvider, (_, __) {});
        addTearDown(keepAlive.close);
        final savedBodies = <Map<String, dynamic>>[];
        handler = (request) async {
          if (request.url.path.endsWith('analyze-expense')) {
            return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {
                    'items': [
                      {
                        'amount': 99,
                        'description': 'total',
                        'merchant_auto_resolution_blocked': true
                      },
                      {
                        'type': type,
                        'amount': 12.34,
                        'date': '2026-10-03',
                        'category': 'groceries',
                        'currency': 'EUR',
                        'description': '記録',
                        'merchant': '原文の相手',
                        if (marker != null)
                          'merchant_auto_resolution_blocked': marker
                      },
                      {
                        'type': 'income',
                        'amount': 23.45,
                        'date': '2026-10-04',
                        'category': 'salary',
                        'currency': 'USD',
                        'description': 'الدخل',
                        'merchant': 'اسم خام'
                      }
                    ]
                  }
                }),
                200,
                headers: {'content-type': 'application/json'});
          }
          expect(request.url.path, '/functions/v1/save-transactions-batch');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['planRecurringSeries'] == true) {
            return http.Response('{}', 503);
          }
          savedBodies.add(body);
          if (savedBodies.length == 1) {
            throw http.ClientException('network disconnected');
          }
          return http.Response(
              jsonEncode({
                'success': true,
                'results': [
                  for (var i = 0; i < 2; i++) {'index': i, 'success': true}
                ]
              }),
              200,
              headers: {'content-type': 'application/json'});
        };
        final notifier = container.read(importWizardProvider.notifier);
        await notifier.pickFile(
            allowedExtensions: ['pdf'], mayUseAi: () async => true);
        expect(executionBridge.outcomes, ['review']);
        expect(savedBodies, isEmpty,
            reason: 'PDF analysis still requires explicit import review');
        expect(notifier.state.errorMessage, isNull);
        expect(notifier.state.table!.headers, [
          'date',
          'amount',
          'category',
          'description',
          'merchant',
          'currency',
          'type'
        ]);
        expect(notifier.state.parsedRows, hasLength(3));
        expect(notifier.state.parsedRows.first.merchantAutoResolutionBlocked,
            isTrue);
        expect(notifier.state.parsedRows[1].merchantAutoResolutionBlocked,
            marker == true);
        expect(notifier.state.parsedRows.last.merchantAutoResolutionBlocked,
            isFalse);
        // The user removes the undated total the analysis returned.
        notifier.deleteParsedRow(0);
        notifier.updateMapping(ImportField.category, 2);
        final row = notifier.state.parsedRows.first;
        notifier.updateParsedRow(row.copyWith(description: '記録の編集'));
        expect(notifier.state.parsedRows.first.merchantAutoResolutionBlocked,
            marker == true);
        await notifier.importRows();
        expect(savedBodies, hasLength(2));
        expect(savedBodies[1], savedBodies[0]);
        final transactions = savedBodies.last['transactions'] as List;
        expect(transactions, hasLength(2));
        final request = transactions.first as Map;
        expect(request.containsKey('merchantAutoResolutionBlocked'),
            marker == true);
        if (marker == true) {
          expect(request['merchantAutoResolutionBlocked'], true);
        }
        expect(
            (transactions.last as Map)
                .containsKey('merchantAutoResolutionBlocked'),
            isFalse);
        expect(request['merchant'], '原文の相手');
        expect(request['description'], '記録の編集');
        expect(request['amount'], 12.34);
        expect(request['currency'], 'EUR');
        expect(request['date'], '2026-10-03');
        expect(request['type'], type);
        expect(notifier.state.importedCount, 2);
        expect(notifier.state.failedCount, 0);
      });
    }
  }

  // The app reads the answer as a stream and, when the stream breaks, asks
  // once more without one.
  for (final streamed in [true, false]) {
    test(
        'an AI outage is explained in the language of the app (stream: $streamed)',
        () async {
      SharedPreferences.setMockInitialValues({localePreferenceStorageKey: 'de'});
      final preferences = await SharedPreferences.getInstance();
      dotenv.testLoad(
          fileInput: streamed ? 'SUPABASE_URL=http://localhost' : '');
      addTearDown(() => dotenv.testLoad(fileInput: ''));
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        analyticsProvider.overrideWith(_Analytics.new),
        aiBackgroundExecutionProvider.overrideWith((ref) {
          final owner = AiBackgroundExecution(_PdfExecutionBridge());
          ref.onDispose(() => unawaited(owner.dispose()));
          return owner;
        }),
      ]);
      addTearDown(container.dispose);
      final keepAlive = container.listen(importWizardProvider, (_, __) {});
      addTearDown(keepAlive.close);
      container.read(localeProvider);
      await pumpEventQueue();
      final requests = <String>[];
      handler = (request) async {
        requests.add('${request.url}');
        return http.Response(
            jsonEncode({
              'success': false,
              'error': 'AI service is temporarily experiencing high demand. '
                  'Please try again shortly.',
              'code': 'AI_TEMPORARILY_UNAVAILABLE',
              'status': 503,
            }),
            503,
            headers: {'content-type': 'application/json'});
      };
      final notifier = container.read(importWizardProvider.notifier);
      await http.runWithClient(
          () => notifier.pickFile(
              allowedExtensions: ['pdf'], mayUseAi: () async => true),
          () => MockClient((request) => handler(request)));
      expect(requests, [
        'http://localhost/functions/v1/analyze-expense'
            '${streamed ? '?stream=true' : ''}'
      ]);
      expect(notifier.state.errorMessage,
          lookupAppLocalizations(const Locale('de')).importServiceUnavailable);
    });
  }

  for (final isAllowed in [false, true]) {
    test(
        isAllowed
            ? 'AI turned off on another device meanwhile is explained'
            : 'without a yes to AI a PDF is not sent, and the file can be '
                'chosen again', () async {
      SharedPreferences.setMockInitialValues({localePreferenceStorageKey: 'ja'});
      final preferences = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        analyticsProvider.overrideWith(_Analytics.new),
        aiBackgroundExecutionProvider.overrideWith((ref) {
          final owner = AiBackgroundExecution(_PdfExecutionBridge());
          ref.onDispose(() => unawaited(owner.dispose()));
          return owner;
        }),
      ]);
      addTearDown(container.dispose);
      final keepAlive = container.listen(importWizardProvider, (_, __) {});
      addTearDown(keepAlive.close);
      container.read(localeProvider);
      await pumpEventQueue();
      var requests = 0;
      handler = (request) async {
        requests++;
        return http.Response(
            jsonEncode({
              'success': false,
              'error': 'AI is turned off for this account.',
              'code': 'AI_PROCESSING_OFF',
            }),
            403,
            headers: {'content-type': 'application/json'});
      };
      final notifier = container.read(importWizardProvider.notifier);
      await notifier.pickFile(
          allowedExtensions: ['pdf'], mayUseAi: () async => isAllowed);
      expect(requests, isAllowed ? 1 : 0);
      expect(notifier.state.isParsing, isFalse);
      expect(notifier.state.parsingStatusMessage, isNull);
      expect(notifier.state.table, isNull);
      expect(
          notifier.state.errorMessage,
          isAllowed
              ? lookupAppLocalizations(const Locale('ja')).aiProcessingOff
              : isNull);
    });
  }

  test('the PDF analysis wakes up while the file is still being chosen',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final wake = _CountingWake();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_Auth.new),
      sharedPreferencesProvider.overrideWithValue(preferences),
      analyticsProvider.overrideWith(_Analytics.new),
      aiAnalysisWakeProvider.overrideWithValue(wake),
      aiBackgroundExecutionProvider.overrideWith((ref) {
        final owner = AiBackgroundExecution(_PdfExecutionBridge());
        ref.onDispose(() => unawaited(owner.dispose()));
        return owner;
      }),
    ]);
    addTearDown(container.dispose);
    final keepAlive = container.listen(importWizardProvider, (_, __) {});
    addTearDown(keepAlive.close);
    handler = (request) async => http.Response('{}', 503);
    final picker = FilePickerPlatform.instance as _PdfPicker;
    int? wakesWhenOpened;
    picker.onOpen = () => wakesWhenOpened = wake.calls;
    addTearDown(() => picker.onOpen = null);

    await container
        .read(importWizardProvider.notifier)
        .pickFile(allowedExtensions: ['pdf'], mayUseAi: () async => true);

    expect(wakesWhenOpened, 1);
    expect(wake.calls, 1);
  });

  test(
      'manual PDF merchant correction clears only its inherited marker across reparse',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      analyticsProvider.overrideWith(_Analytics.new),
    ]);
    addTearDown(container.dispose);
    final keepAlive = container.listen(importWizardProvider, (_, __) {});
    addTearDown(keepAlive.close);
    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(
      table: const ImportTable(headers: [
        'date',
        'amount',
        'merchant',
        'currency',
        'type'
      ], rows: [
        ['2026-10-03', '12.34', '原文の相手', 'EUR', 'expense'],
        ['2026-10-04', '23.45', 'اسم خام', 'USD', 'income'],
      ], merchantAutoResolutionBlockedRowIndices: {
        0,
        1
      }),
      mapping: const ImportMapping(fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.merchant: 2,
        ImportField.currency: 3,
        ImportField.type: 4
      }),
    );
    notifier.updateMapping(ImportField.merchant, 2);
    notifier.updateParsedRow(
        notifier.state.parsedRows.first.copyWith(merchant: '訂正'));
    expect(
        notifier.state.parsedRows.first.merchantAutoResolutionBlocked, isFalse);
    expect(
        notifier.state.parsedRows.last.merchantAutoResolutionBlocked, isTrue);
    notifier.updateMapping(ImportField.amount, 1);
    expect(
        notifier.state.parsedRows.first.merchantAutoResolutionBlocked, isFalse);
    expect(
        notifier.state.parsedRows.last.merchantAutoResolutionBlocked, isTrue);
    notifier.updateMapping(ImportField.merchant, 1);
    expect(
        notifier.state.parsedRows
            .every((row) => !row.merchantAutoResolutionBlocked),
        isTrue);
    notifier.updateMapping(ImportField.merchant, 2);
    expect(
        notifier.state.parsedRows
            .every((row) => !row.merchantAutoResolutionBlocked),
        isTrue);
  });

  test('import marker defaults false and copyWith preserves unrelated edits',
      () {
    const legacy = ImportParsedRow(
        index: 0,
        date: null,
        amountCents: null,
        category: null,
        description: null,
        currency: null,
        type: null,
        errors: []);
    expect(legacy.merchantAutoResolutionBlocked, isFalse);
    final blocked = legacy.copyWith(merchantAutoResolutionBlocked: true);
    expect(
        blocked
            .copyWith(
                amountCents: 1234,
                date: DateTime(2026, 10, 3),
                description: '記録',
                isDuplicate: true)
            .merchantAutoResolutionBlocked,
        isTrue);
    expect(
        blocked
            .copyWith(merchantAutoResolutionBlocked: false)
            .merchantAutoResolutionBlocked,
        isFalse);
    expect(blocked.merchantAutoResolutionBlocked, isTrue);
    expect(
        const ImportTable(headers: [], rows: [])
            .merchantAutoResolutionBlockedRowIndices,
        isEmpty);
  });
}
