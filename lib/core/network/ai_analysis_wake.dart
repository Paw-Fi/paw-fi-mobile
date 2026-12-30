import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/util/constants.dart';

final aiAnalysisWakeProvider = Provider<AiAnalysisWake>(
  (ref) => AiAnalysisWake.instance,
);

/// Wakes the function that reads AI entries while their user still types,
/// speaks or picks a photo: a sleeping one needs about a second to start.
///
/// OPTIONS says nothing about the user, makes the function do nothing but
/// start, and Supabase doesn't charge for it.
class AiAnalysisWake {
  AiAnalysisWake({DateTime Function() now = DateTime.now}) : _now = now;

  static final instance = AiAnalysisWake();

  /// Asked again within this time, the function is still awake.
  static const pause = Duration(minutes: 1);

  /// The client of the app's other requests, so an entry sent soon after finds
  /// the connection open. Null until the app has set it up.
  http.Client? client;

  final DateTime Function() _now;
  DateTime? _askedAt;

  Future<void> wake() async {
    final client = this.client;
    final askedAt = _askedAt;
    if (client == null ||
        (askedAt != null && _now().difference(askedAt) < pause)) {
      return;
    }
    _askedAt = _now();
    try {
      final answer = await client.send(
        http.Request(
          'OPTIONS',
          Uri.parse('${Constants.supabaseUrl}/functions/v1/analyze-expense'),
        ),
      );
      await answer.stream.drain<void>();
    } catch (_) {
      // Nobody waits for it, and the entry itself says what went wrong.
    }
  }
}
