import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _enabled = kDebugMode || bool.fromEnvironment('MONEKO_AI_DIAGNOSTICS');
final _captureIdPattern = RegExp(r'^ai_input_([0-9a-f]{12})[0-9a-f]{20}$');
final _sourceLocationPattern = RegExp(r'package:moneko/[\w/]+\.dart:\d+:\d+');

/// Logs stages and code locations only. Never stringify error messages or
/// response bodies: JSON, SDK and SQLite exceptions can embed financial data.
void logAiCaptureStage(
  String stage, {
  String? captureId,
  int? status,
  bool? accepted,
  int? itemCount,
  Object? error,
  StackTrace? stackTrace,
}) {
  if (!_enabled) return;
  final capture = _captureIdPattern.firstMatch(captureId ?? '')?.group(1);
  final httpStatus = status ??
      switch (error) {
        FunctionException(:final status) => status,
        {'status': int status} => status,
        _ => null,
      };
  final locations = stackTrace == null
      ? ''
      : _sourceLocationPattern
          .allMatches(stackTrace.toString())
          .take(3)
          .map((match) => match[0])
          .join(',');
  debugPrint([
    '[ai-capture] stage=$stage',
    if (capture != null) 'capture=$capture',
    if (httpStatus != null) 'http=$httpStatus',
    if (accepted != null) 'accepted=$accepted',
    if (itemCount != null) 'items=$itemCount',
    if (error != null) 'errorType=${error.runtimeType}',
    if (locations.isNotEmpty) 'at=$locations',
  ].join(' '));
}
