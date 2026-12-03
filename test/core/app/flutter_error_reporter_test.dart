import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/app/flutter_error_reporter.dart';

void main() {
  test('an expected missing merchant logo stays out of Crashlytics', () {
    final details = FlutterErrorDetails(
      exception: HttpException(
        'Invalid statusCode: 404',
        uri: Uri.https('img.logo.dev', '/name/Local Café', {'fallback': '404'}),
      ),
      library: 'image resource service',
      silent: true,
    );

    expect(shouldReportFlutterErrorToCrashlytics(details), isFalse);
  });

  test('other image failures still reach Crashlytics', () {
    final expectedUrl = Uri.https('img.logo.dev', '/example.com', {
      'fallback': '404',
    });
    for (final (error, library, silent) in [
      (
        HttpException('Invalid statusCode: 403', uri: expectedUrl),
        'image resource service',
        true,
      ),
      (
        HttpException('Invalid statusCode: 404', uri: expectedUrl),
        'image resource service',
        false,
      ),
      (
        HttpException('Invalid statusCode: 404', uri: expectedUrl),
        'other library',
        true,
      ),
      (
        HttpException(
          'Invalid statusCode: 404',
          uri: Uri.https('storage.example.test', '/receipt', {
            'fallback': '404',
          }),
        ),
        'image resource service',
        true,
      ),
      (
        HttpException(
          'Invalid statusCode: 404',
          uri: Uri.https('img.logo.dev', '/example.com'),
        ),
        'image resource service',
        true,
      ),
      (
        const SocketException('Failed host lookup'),
        'image resource service',
        true,
      ),
    ]) {
      final details = FlutterErrorDetails(
        exception: error,
        library: library,
        silent: silent,
      );
      expect(shouldReportFlutterErrorToCrashlytics(details), isTrue);
    }
  });

  test('shouldReportFatalFlutterError returns false for HttpException', () {
    final result = shouldReportFatalFlutterError(
      const HttpException('Connection closed before full header was received'),
    );

    expect(result, isFalse);
  });

  test('shouldReportFatalFlutterError returns false for TimeoutException', () {
    final result = shouldReportFatalFlutterError(
      TimeoutException('Future not completed'),
    );

    expect(result, isFalse);
  });

  test('shouldReportFatalFlutterError returns false for SocketException', () {
    final result = shouldReportFatalFlutterError(
      const SocketException('Connection reset by peer'),
    );

    expect(result, isFalse);
  });

  test(
      'shouldReportFatalFlutterError returns false for transient Supabase failures',
      () {
    final result = shouldReportFatalFlutterError(
      Exception(
        'FunctionException(status: 503, details: {code: SUPABASE_EDGE_RUNTIME_ERROR, message: Service is temporarily unavailable})',
      ),
    );

    expect(result, isFalse);
  });

  test(
      'shouldReportFatalFlutterError returns false for reply already submitted',
      () {
    final result = shouldReportFatalFlutterError(
      StateError('java.lang.IllegalStateException: Reply already submitted'),
    );

    expect(result, isFalse);
  });

  test('shouldReportFatalFlutterError returns true for non-network errors', () {
    final result = shouldReportFatalFlutterError(StateError('bad state'));

    expect(result, isTrue);
  });
}
