/// Restores what the store has and waits until the server confirms it.
/// [restorePurchases] answers false when the store has nothing: the server is
/// then asked once, and not again for a purchase that cannot come.
Future<bool> restoreAndWaitForIapSubscription({
  required Future<bool> Function() restorePurchases,
  required Future<void> Function() refreshSubscription,
  required bool Function() hasActiveSubscription,
  String Function()? restoreError,
  int maxRefreshAttempts = 5,
  Duration retryDelay = const Duration(seconds: 1),
}) async {
  final attempts = await restorePurchases() ? maxRefreshAttempts : 1;

  for (var attempt = 0; attempt < attempts; attempt += 1) {
    if (attempt > 0 && retryDelay > Duration.zero) {
      await Future<void>.delayed(retryDelay);
    }

    await refreshSubscription();

    if (hasActiveSubscription()) {
      return true;
    }

    final error = restoreError?.call().trim() ?? '';
    if (error.isNotEmpty) {
      return false;
    }
  }

  return false;
}
