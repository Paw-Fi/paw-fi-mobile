import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/services/notification_capture_service.dart';
import 'package:moneko/core/services/siri_shortcut_auth_service.dart';
import 'package:moneko/core/services/wallet_capture_debug_service.dart';
import 'package:moneko/core/services/widget_service.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';

/// Caches whose keys name no account. All of them load again when needed.
const _sharedCachePrefixes = [
  'app_init_cache',
  'households:members:',
  'households:budgets:',
];

/// Signs out and removes everything this device stores for [userId].
///
/// Call it only once the server confirmed the deletion. Each step stands
/// alone, so one that fails or hangs never keeps the others from running, and
/// apart from [_sharedCachePrefixes] and the capture log each touches only
/// data that names this account.
Future<void> clearDeletedAccount(
  ProviderContainer container,
  String userId, {
  @visibleForTesting Duration stepTimeout = const Duration(seconds: 30),
}) async {
  if (userId.isEmpty) return;
  Future<void> step(String name, FutureOr<void> Function() run) async {
    try {
      await Future<void>.sync(run).timeout(stepTimeout);
    } catch (error) {
      debugPrint('Deleted account cleanup ($name): ${error.runtimeType}');
    }
  }

  final preferences = container.read(sharedPreferencesProvider);

  await step(
    'Space',
    () => container.read(selectedHouseholdProvider.notifier).clearSelection(),
  );
  await step(
    'startup cache',
    () => container.read(appInitializationV2Provider.notifier).onLogout(),
  );
  await step(
    'financial data',
    () => container
        .read(userFinancialCacheCleanupProvider)
        .clearForLogout(userId: userId, accountDeleted: true),
  );
  final signedOut = Future<void>.sync(
    () => container.read(authProvider.notifier).signOut(),
  );
  await step('sign out', () => signedOut);

  // Signed out, so nothing writes for this account any more.
  await step('database', () async {
    final database = await container.read(localDatabaseProvider.future);
    // An unfinished reset would lock every later account out.
    database.removeResetJob(userId);
    // Again, for work saved meanwhile or skipped by a failure above.
    await database.clearAllLocalData(eraseParkedForUser: userId);
  });
  await step(
    'PIN',
    () => container.read(appLockRepositoryProvider).deleteConfig(userId),
  );
  await step(
    'onboarding',
    () => container
        .read(onboardingPreauthDraftStoreProvider)
        .clearForUser(userId),
  );
  await step('preferences', () async {
    final hashed = sha256.convert(utf8.encode(userId)).toString();
    await Future.wait([
      for (final key in preferences.getKeys())
        if (key.contains(userId) ||
            key.contains(hashed) ||
            _sharedCachePrefixes.any(key.startsWith))
          preferences.remove(key),
    ]);
  });
  await step('native', () => WidgetService().eraseAccount(userId));
  await step('AI stops', () async {
    final bridge = container.read(aiExecutionBridgeProvider);
    for (final record in await bridge.pendingStops()) {
      if (record['userId'] != userId) continue;
      await bridge.acknowledgeStop(record['id'] as String);
    }
    for (final record in await bridge.pendingFailures()) {
      if (record['userId'] != userId) continue;
      await bridge.acknowledgeFailure(record['id'] as String);
    }
  });
  // Sign-out skips these when its own request fails. They hold whichever
  // account is signed in, so never touch them for somebody else.
  final signedIn = container.read(authProvider).uid;
  if (signedIn.isEmpty || signedIn == userId) {
    await step('Siri', SiriShortcutAuthService.instance.clearAuthContext);
    await step(
      'notification capture',
      NotificationCaptureService.instance.clearAuthContext,
    );
    await step('capture log', WalletCaptureDebugService.instance.clearReport);
  }
  // A sign-out finishing later could end the next account's session.
  await signedOut.catchError((_) {});
}
