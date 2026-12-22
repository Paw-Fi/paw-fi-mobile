import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:path_provider/path_provider.dart';

final aiInputCaptureRepositoryProvider =
    FutureProvider<AiInputCaptureRepository>((ref) async {
  final database = await ref.watch(localDatabaseProvider.future);
  return AiInputCaptureRepository(database, directory: () async {
    final root = await getApplicationSupportDirectory();
    return Directory('${root.path}/pending_ai_inputs');
  });
});

final pendingAiInputsProvider =
    StreamProvider.autoDispose.family<List<AiInputCapture>, String>(
  (ref, userId) async* {
    final repository = await ref.watch(aiInputCaptureRepositoryProvider.future);
    yield* repository.watchPending(userId);
  },
);

final aiInputResumeSignalProvider = StateProvider<int>((ref) => 0);

enum AiLogPhase { idle, working, receipt, retry, review, waiting }

typedef AiLogScope = ({String userId, bool onboarding});

// Transient visuals only. Pending captures remain owned by the durable queue.
final aiLogMotionProvider =
    StateProvider.family<({Object owner, AiLogPhase phase})?, AiLogScope>(
        (ref, scope) => null);

final aiLogStatusProvider = Provider.autoDispose
    .family<({AiLogPhase phase, String? captureId}), AiLogScope>((ref, scope) {
  final motion = ref.watch(aiLogMotionProvider(scope));
  if (motion != null) return (phase: motion.phase, captureId: null);
  if (scope.userId.isEmpty) return (phase: AiLogPhase.idle, captureId: null);
  final pending = ref.watch(pendingAiInputsProvider(scope.userId)).valueOrNull;
  final offline = ref.watch(networkReachabilityProvider).valueOrNull == false;
  for (final capture in pending ?? const <AiInputCapture>[]) {
    final payload = capture.payload;
    if ((payload['isOnboarding'] == true) != scope.onboarding) continue;
    if (offline && !capture.canResumeOffline) {
      return (phase: AiLogPhase.waiting, captureId: capture.id);
    }
    if (payload['requiresAnalysisRetry'] == true ||
        payload['analysisError'] != null) {
      return (phase: AiLogPhase.retry, captureId: capture.id);
    }
    if (payload['question'] != null || payload['clockIssue'] != null) {
      return (phase: AiLogPhase.review, captureId: capture.id);
    }
  }
  return (phase: AiLogPhase.idle, captureId: null);
});

/// A native attention tap is an opaque local identity, never save authority.
class AiInputOpenRequest {
  const AiInputOpenRequest(
      {required this.userId,
      required this.captureId,
      required this.executionId});
  final String userId;
  final String captureId;
  final String executionId;

  static AiInputOpenRequest? fromUri(Uri uri) {
    if (uri.scheme != 'moneko' ||
        uri.host != 'ai-analysis' ||
        uri.path.isNotEmpty ||
        uri.hasFragment ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.queryParametersAll.length != 3 ||
        !['userId', 'captureId', 'executionId']
            .every((key) => uri.queryParametersAll[key]?.length == 1)) {
      return null;
    }
    final capture = uri.queryParameters['captureId']!;
    final user = uri.queryParameters['userId']!;
    final execution = uri.queryParameters['executionId']!;
    if (!RegExp(r'^ai_input_[a-f0-9]{32}$').hasMatch(capture) ||
        user.isEmpty ||
        user.length > 128 ||
        execution.length > 256 ||
        !execution.startsWith('$capture:')) {
      return null;
    }
    return AiInputOpenRequest(
        userId: user, captureId: capture, executionId: execution);
  }

  bool matches(AiInputCapture capture) =>
      capture.userId == userId &&
      capture.id == captureId &&
      capture.payload['executionId'] == executionId;
}

final aiInputOpenRequestProvider =
    StateProvider<AiInputOpenRequest?>((ref) => null);

final aiInputResumeControllerProvider =
    Provider<AiInputResumeController>((ref) {
  ref.watch(authProvider.select((user) => user.uid));
  final controller = AiInputResumeController(
    // A capture held for its connection is retried once its delay passes.
    onRetryDue: () => ref.read(aiInputResumeSignalProvider.notifier).state++,
  );
  ref.onDispose(controller.dispose);
  return controller;
});
