import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/features/import/data/file_import_jobs.dart';
import 'package:moneko/features/import/data/resumable_import_upload.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The background import upload as the app runs it (file_import_jobs.dart and
// resumable_import_upload.dart) against the disposable stack's Storage and
// job RPCs. The worker that processes accepted jobs runs in the live suite
// moneko-web/supabase/tests/local/qa-file-import.local.mjs, which also writes
// the worker's Vault entries this needs; run them in the same stack.

class _ExitAfterFirstPatch extends http.BaseClient {
  _ExitAfterFirstPatch(this.inner);
  final http.Client inner;
  var patches = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.method == 'PATCH' && patches++ >= 1) {
      throw http.ClientException('The app was closed during the upload');
    }
    return inner.send(request);
  }
}

Uint8List _statement(int size) {
  const head =
      'Date,Description,Amount,Currency\n'
      '2026-12-11,Synthetic mobile bookshop,-12.00,EUR\n'
      '2026-12-12,"Synthetic mobile bakery';
  const tail = '",-3.50,EUR\n';
  final text = head + ' ' * (size - utf8.encode(head).length - tail.length);
  return Uint8List.fromList(utf8.encode('$text$tail'));
}

void main() {
  late SupabaseClient client;
  late String userId;

  setUpAll(() async {
    final env = Platform.environment;
    final api = Uri.parse(env['MONEKO_LOCAL_API'] ?? '');
    if (api.scheme != 'http' ||
        api.host != '127.0.0.1' ||
        !api.hasPort ||
        (api.path.isNotEmpty && api.path != '/') ||
        api.userInfo.isNotEmpty ||
        api.hasQuery ||
        api.hasFragment) {
      throw StateError('Run against the disposable Local Supabase fixture');
    }
    client = SupabaseClient(
      api.origin,
      env['MONEKO_LOCAL_ANON_KEY']!,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final signedIn = await client.auth.signInWithPassword(
      email: env['MONEKO_LOCAL_EMAIL'],
      password: env['MONEKO_LOCAL_PASSWORD']!,
    );
    userId = signedIn.user!.id;
    // The device store that keeps the resumable session between attempts.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
  });

  tearDownAll(() => client.dispose());

  // Without the worker's Vault entries the server answers like an
  // installation that has not deployed the worker, and the app offers only
  // the review import. Report that instead of a contract failure.
  bool unconfigured(Object error) {
    if (error is! PostgrestException ||
        !error.message.startsWith('Background import is unavailable')) {
      return false;
    }
    markTestSkipped(
      'Background import is not configured in this stack: '
      'run together with qa-file-import.local.mjs.',
    );
    return true;
  }

  Future<Map<String, dynamic>> job(Uint8List bytes) async {
    final rows = await client
        .from('file_import_jobs')
        .select('id,status,byte_count,fingerprint,format,file_name')
        .eq('fingerprint', sha256.convert(bytes).toString());
    expect(rows, hasLength(1), reason: 'one job per file and settings');
    return rows.single;
  }

  Future<String> upload(
    Uint8List bytes, {
    Map<String, dynamic>? interrupted,
    void Function(int, int)? progress,
  }) => FileImportJobs(client).upload(
    userId: userId,
    name: 'qa-mobile-statement.csv',
    format: 'csv',
    bytes: bytes,
    householdId: null,
    portfolio: false,
    accountId: null,
    accountCurrency: null,
    currency: 'eur',
    language: 'ko-KR',
    preferredTimezone: 'Asia/Seoul',
    interrupted: interrupted,
    progress: progress,
  );

  test(
    'a small statement is uploaded once and accepted for the worker',
    () async {
      final bytes = _statement(4096);
      final String status;
      try {
        status = await upload(bytes);
      } catch (error) {
        if (unconfigured(error)) return;
        rethrow;
      }
      expect(status, 'queued');
      final accepted = await job(bytes);
      expect(accepted['status'], 'queued');
      expect(accepted['byte_count'], bytes.length);
      // Choosing the same file again neither uploads nor queues it twice.
      expect(await upload(bytes), 'queued');
      expect((await job(bytes))['id'], accepted['id']);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a statement over 6 MiB resumes at the confirmed offset after the app exits',
    () async {
      final bytes = _statement(importChunkBytes + 512 * 1024);
      final Object? started;
      try {
        started = await client.rpc(
          'begin_file_import',
          params: {
            'p_hash': sha256.convert(bytes).toString(),
            'p_name': 'qa-mobile-statement.csv',
            'p_format': 'csv',
            'p_bytes': bytes.length,
            'p_household': null,
            'p_portfolio': false,
            'p_account': null,
            'p_account_currency': null,
            'p_currency': 'EUR',
            'p_language': 'ko-KR',
            'p_date': '2026-12-16',
            'p_timezone': 'Asia/Seoul',
            'p_offset': 540,
            'p_skip': true,
          },
        );
      } catch (error) {
        if (unconfigured(error)) return;
        rethrow;
      }
      final id = (started as List).single['job_id'] as String;
      final preferences = await SharedPreferences.getInstance();
      final exiting = _ExitAfterFirstPatch(http.Client());
      await expectLater(
        uploadImportChunks(
          httpClient: exiting,
          storage: Uri.parse(client.storage.url),
          object: '$userId/$id/source',
          apiKey: client.auth.headers['apikey'],
          bytes: bytes,
          preferences: preferences,
          accessToken: () => client.auth.currentSession!.accessToken,
        ),
        throwsA(isA<http.ClientException>()),
      );
      exiting.close();
      final interrupted = await job(bytes);
      expect(interrupted['status'], 'uploading');
      expect(
        preferences.getKeys().where(
          (key) => key.startsWith('file-import-tus:'),
        ),
        hasLength(1),
        reason: 'the session survives for the next attempt',
      );

      // The history row offers Retry; the user selects the same file.
      final reported = <int>[];
      expect(
        await upload(
          bytes,
          interrupted: interrupted,
          progress: (sent, _) => reported.add(sent),
        ),
        'queued',
      );
      expect(
        reported.first,
        importChunkBytes,
        reason: 'the confirmed first chunk is not sent again',
      );
      expect(reported.last, bytes.length);
      expect((await job(bytes))['status'], 'queued');
      expect(
        preferences.getKeys().where(
          (key) => key.startsWith('file-import-tus:'),
        ),
        isEmpty,
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
