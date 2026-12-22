import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/util/constants.dart';

const Duration networkReachabilityCheckInterval = Duration(seconds: 15);
const Duration networkReachabilityTimeout = Duration(seconds: 3);

/// A failed probe is checked again after this delay before the app reports
/// "offline": one slow answer on a working connection is not an outage.
const Duration networkReachabilityConfirmDelay = Duration(seconds: 2);

/// The single reachability probe; overridden in tests.
final networkReachabilityProbeProvider = Provider<Future<bool> Function()>(
  (ref) => hasNetworkAccess,
);

final networkReachabilityProvider = StreamProvider.autoDispose<bool>((
  ref,
) async* {
  final probe = ref.watch(networkReachabilityProbeProvider);
  while (true) {
    var reachable = await probe();
    if (!reachable) {
      // Support tickets: the app said it was offline on working Wi-Fi, and
      // that also paused sync. Recovery is still reported at once.
      await Future<void>.delayed(networkReachabilityConfirmDelay);
      reachable = await probe();
    }
    yield reachable;
    await Future<void>.delayed(networkReachabilityCheckInterval);
  }
});

Future<bool> hasNetworkAccess() async {
  final supabaseUrl = Constants.supabaseUrl.trim();
  if (supabaseUrl.isEmpty) return true;

  try {
    await http.head(Uri.parse(supabaseUrl)).timeout(networkReachabilityTimeout);
    return true;
  } catch (_) {
    return false;
  }
}
