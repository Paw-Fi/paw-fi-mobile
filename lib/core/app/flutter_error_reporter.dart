import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

bool shouldReportFlutterErrorToCrashlytics(FlutterErrorDetails details) {
  final error = details.exception;
  if (!details.silent ||
      details.library != 'image resource service' ||
      error is! HttpException ||
      error.message != 'Invalid statusCode: 404') {
    return true;
  }

  final uri = error.uri;
  // The logo widget requests this response when it can render its own fallback.
  return !(uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'img.logo.dev' &&
      uri.query.split('&').contains('fallback=404'));
}

bool shouldReportFatalFlutterError(Object exception) {
  if (exception is HttpException) return false;
  if (exception is SocketException) return false;
  if (exception is HandshakeException) return false;
  if (exception is TimeoutException) return false;
  final message = exception.toString().toLowerCase();
  if (_looksLikeTransientInfrastructureFailure(message)) {
    return false;
  }
  // Known Flutter engine bug on Android - platform channel reply sent twice.
  // Not caused by app code; does not affect functionality.
  if (message.contains('reply already submitted')) {
    return false;
  }
  return true;
}

bool _looksLikeTransientInfrastructureFailure(String message) {
  return message.contains('authretryablefetchexception') ||
      message.contains('socketexception') ||
      message.contains('failed host lookup') ||
      message.contains('connection reset') ||
      message.contains('connection terminated') ||
      message.contains('connection abort') ||
      message.contains('connection closed before full header was received') ||
      message.contains('bad file descriptor') ||
      message.contains('service is temporarily unavailable') ||
      message.contains('supabase_edge_runtime_error') ||
      message.contains('status: 503') ||
      message.contains('statuscode: null');
}
