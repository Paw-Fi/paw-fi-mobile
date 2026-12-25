import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/app/sign_out.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/sync/server_changes_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/data/onboarding_trial.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// Asks the backend, once per account and device, whether the account already
/// has something to return to. Only an account confirmed empty is set up.
class AccountCheckPage extends HookConsumerWidget {
  const AccountCheckPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hasFailed = useState(false);
    final uid = ref.watch(authProvider.select((user) => user.uid));

    Future<void> check() async {
      if (uid.isEmpty) return;
      hasFailed.value = false;
      final container = ProviderScope.containerOf(context, listen: false);
      final account = OnboardingAccountState(
        ref.read(sharedPreferencesProvider),
        uid,
      );
      // The entries can come while the account is looked up.
      container.read(serverChangesProvider).pull().ignore();
      final AccountContents contents;
      try {
        contents = await ref
            .read(accountContentsReaderProvider)(uid)
            .timeout(const Duration(seconds: 20));
      } catch (_) {
        if (context.mounted) hasFailed.value = true;
        return;
      }
      if (!context.mounted || container.read(authProvider).uid != uid) return;
      await container.read(onboardingPreauthDraftStoreProvider).adopt();
      switch (contents) {
        case AccountContents.personalData:
          await account.markCompleted();
          unawaited(
            ensurePostAuthTrial(container, shouldRestorePurchases: true),
          );
        case AccountContents.sharedSpacesOnly:
          // The same page that opens a link picks the Space: a single one
          // opens, several are listed.
          if (container.read(pendingSpaceLinkProvider) == null) {
            await container
                .read(pendingSpaceLinkProvider.notifier)
                .open(const PendingSpaceLink.joined());
          }
        case AccountContents.empty:
          await container
              .read(notificationDispatcherProvider)
              .settleImportForNewAccount();
          await account.markConfirmedNew();
      }
      // The router decides again from what was just stored.
      if (context.mounted) context.go('/splash');
    }

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(check()));
      return null;
    }, [uid]);

    return OnboardingPageFrame(
      image: hasFailed.value
          ? 'lib/assets/mascots/moneko-confused.webp'
          : 'lib/assets/mascots/moneko-box.webp',
      title: hasFailed.value
          ? l10n.accountCheckFailedTitle
          : l10n.accountCheckLoading,
      body: hasFailed.value ? l10n.accountCheckFailedBody : null,
      actions: [
        if (hasFailed.value) ...[
          PrimaryAdaptiveButton(
            onPressed: () => unawaited(check()),
            child: Text(l10n.tryAgain),
          ),
          const SizedBox(height: 4),
          PlainAdaptiveButton(
            onPressed: () => unawaited(
              signOutForAnotherAccount(
                ProviderScope.containerOf(context, listen: false),
              ),
            ),
            child: Text(l10n.spaceLinkUseAnotherAccount),
          ),
        ],
      ],
      children: [
        if (!hasFailed.value) const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}
