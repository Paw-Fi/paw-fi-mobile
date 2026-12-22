import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/network/network_request_evidence.dart';
import 'package:moneko/core/util/constants.dart';

const Duration networkReachabilityCheckInterval = Duration(seconds: 15);

/// Generous on purpose: the probe only confirms an outage that a real request
/// already reported, and a slow working connection must still pass it.
const Duration networkReachabilityTimeout = Duration(seconds: 10);

/// A failed probe is checked again after this delay before the app reports
/// "offline": one slow answer on a working connection is not an outage.
const Duration networkReachabilityConfirmDelay = Duration(seconds: 2);

/// The single reachability probe; overridden in tests.
final networkReachabilityProbeProvider = Provider<Future<bool> Function()>(
  (ref) => hasNetworkAccess,
);

/// Outcomes of real backend requests; overridden in tests.
final networkRequestEvidenceProvider = Provider<NetworkRequestEvidence>(
  (ref) => NetworkRequestEvidence.instance,
);

/// False only on real evidence: a backend request failed to connect and the
/// probe agrees twice. A slow or failed probe alone never reports offline
/// (support ticket: "the app keeps saying offline though Wi-Fi works", which
/// also paused sync and held AI input). While offline the probe runs every
/// [networkReachabilityCheckInterval]; a successful probe or real request
/// reports recovery at once.
final networkReachabilityProvider = StreamProvider.autoDispose<bool>((ref) {
  final probe = ref.watch(networkReachabilityProbeProvider);
  final evidence = ref.watch(networkRequestEvidenceProvider);
  final controller = StreamController<bool>();
  var disposed = false;
  bool? online;
  var probing = false;
  Timer? recheck;

  void report(bool value) {
    if (disposed || online == value) return;
    online = value;
    controller.add(value);
    recheck?.cancel();
    recheck = null;
    if (!value) {
      recheck = Timer.periodic(networkReachabilityCheckInterval, (_) async {
        if (probing || disposed) return;
        probing = true;
        try {
          if (await probe()) evidence.recordReached();
        } finally {
          probing = false;
        }
      });
    }
  }

  Future<void> confirmOutage() async {
    if (probing || disposed) return;
    probing = true;
    try {
      // A probe that gets an answer reached the server, like any request:
      // recorded, so a held input sees the server answer even when idle.
      var reachable = await probe();
      if (reachable && !disposed) evidence.recordReached();
      if (!reachable &&
          !disposed &&
          evidence.latest == NetworkRequestOutcome.unreachable) {
        await Future<void>.delayed(networkReachabilityConfirmDelay);
        reachable = await probe();
        if (reachable && !disposed) evidence.recordReached();
      }
      if (disposed) return;
      // A request that succeeded meanwhile outranks the probe.
      report(reachable || evidence.latest != NetworkRequestOutcome.unreachable);
    } finally {
      probing = false;
    }
  }

  final subscription = evidence.outcomes.listen((outcome) {
    if (outcome == NetworkRequestOutcome.reached) {
      report(true);
    } else if (online != false) {
      unawaited(confirmOutage());
    }
  });
  ref.onDispose(() {
    disposed = true;
    recheck?.cancel();
    unawaited(subscription.cancel());
    unawaited(controller.close());
  });

  if (evidence.latest == NetworkRequestOutcome.unreachable) {
    unawaited(confirmOutage());
  } else {
    report(true);
  }
  return controller.stream;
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
