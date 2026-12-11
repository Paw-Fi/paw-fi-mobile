import 'package:hooks_riverpod/hooks_riverpod.dart';

/// True once a Pockets read in this session reported that transaction
/// decisions are available. Surfaces outside Pockets (transaction details)
/// use it to avoid loading Pocket months while the feature is inactive.
final pocketAssignmentsAvailableHintProvider = StateProvider<bool>(
  (ref) => false,
);
