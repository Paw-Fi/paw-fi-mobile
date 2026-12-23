import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

/// Signs the current account out so another one can use this device. What the
/// device knows without an account, such as a waiting Space link, stays.
Future<void> signOutForAnotherAccount(ProviderContainer container) async {
  final userId = container.read(authProvider).uid;
  if (userId.isEmpty) return;
  try {
    await container.read(selectedHouseholdProvider.notifier).clearSelection();
    await container.read(appInitializationV2Provider.notifier).onLogout();
  } catch (_) {
    // Neither may keep the user signed in.
  }
  if (container.read(authProvider).uid != userId) return;
  await container
      .read(userFinancialCacheCleanupProvider)
      .clearForLogout(
        userId: userId,
        signOut: () async {
          if (container.read(authProvider).uid == userId) {
            await container.read(authProvider.notifier).signOut();
          }
        },
      );
}
