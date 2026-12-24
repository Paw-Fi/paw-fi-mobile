import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../../../server/file_import/backend.dart';

// The import worker's requests to Supabase. Supabase's new secret key is not a
// JWT: the Data API and Storage accept it, the Edge gateway's JWT check does
// not. The functions the worker calls check its internal key instead.
void main() {
  const secretKey = 'sb_secret_synthetic-worker-key';
  const internalKey = 'synthetic-internal-key';
  late HttpServer server;
  late Backend backend;
  final seen = <String, HttpHeaders>{};

  setUp(() async {
    seen.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await request.drain<void>();
      seen[request.uri.path] = request.headers;
      request.response.headers.contentType = ContentType.json;
      request.response.write('{}');
      await request.response.close();
    });
    backend = Backend(
      'http://127.0.0.1:${server.port}',
      secretKey,
      internalKey,
    );
  });

  tearDown(() async {
    backend.close();
    await server.close(force: true);
  });

  test(
    'a function gets the internal key and never the secret key as a bearer',
    () async {
      await backend.invoke('save-transactions-batch', {'transactions': []});
      await backend.request(
        'POST',
        'functions/v1/file-import-maintenance',
        body: {},
      );

      for (final path in [
        '/functions/v1/save-transactions-batch',
        '/functions/v1/file-import-maintenance',
      ]) {
        final headers = seen[path]!;
        expect(headers.value('apikey'), secretKey, reason: path);
        expect(
          headers.value('X-Moneko-Internal-Key'),
          internalKey,
          reason: path,
        );
        expect(headers.value('Authorization'), isNull, reason: path);
      }
    },
  );

  test(
    'the Data API and Storage get the secret key, not the internal key',
    () async {
      await backend.rpc('claim_file_import');
      await backend.read('user/job/source');
      await backend.write('user/job/plan', Uint8List.fromList([1, 2, 3]));

      for (final path in [
        '/rest/v1/rpc/claim_file_import',
        '/storage/v1/object/authenticated/file-imports/user/job/source',
        '/storage/v1/object/file-imports/user/job/plan',
      ]) {
        final headers = seen[path]!;
        expect(headers.value('apikey'), secretKey, reason: path);
        expect(
          headers.value('Authorization'),
          'Bearer $secretKey',
          reason: path,
        );
        expect(headers.value('X-Moneko-Internal-Key'), isNull, reason: path);
      }
    },
  );

  test('the worker takes the new key from its settings and the old one only '
      'when the new one is missing', () {
    expect(
      supabaseSecretKey({
        'SUPABASE_SECRET_KEY': ' sb_secret_new ',
        'SUPABASE_SERVICE_ROLE_KEY': 'legacy',
      }),
      'sb_secret_new',
    );
    expect(
      supabaseSecretKey({'SUPABASE_SERVICE_ROLE_KEY': 'legacy'}),
      'legacy',
    );
    expect(
      supabaseSecretKey({
        'SUPABASE_SECRET_KEY': ' ',
        'SUPABASE_SERVICE_ROLE_KEY': 'legacy',
      }),
      'legacy',
    );
    expect(
      supabaseSecretKey({'SUPABASE_URL': 'https://example.invalid'}),
      isNull,
    );
  });
}
