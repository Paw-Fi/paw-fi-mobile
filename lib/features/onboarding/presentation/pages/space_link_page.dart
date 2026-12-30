import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/app/sign_out.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/utils/household_invite_refusal.dart';
import 'package:moneko/features/households/presentation/utils/open_space.dart';
import 'package:moneko/features/households/presentation/widgets/household_invitation_sheet.dart';
import 'package:moneko/features/households/presentation/widgets/household_invite_preview.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/data/onboarding_trial.dart';
import 'package:moneko/features/onboarding/presentation/widgets/moneko_guide.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

const _inviteImage = 'lib/assets/mascots/moneko-invite.webp';
const _problemImage = 'lib/assets/mascots/moneko-confused.webp';

/// Continues a Space link: through sign-in for a guest, then straight into the
/// Space. Nothing here belongs to personal setup.
class SpaceLinkPage extends HookConsumerWidget {
  const SpaceLinkPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(pendingSpaceLinkProvider);
    final uid = ref.watch(authProvider.select((user) => user.uid));
    final isLocked = ref.watch(
      appLockControllerProvider.select((state) => state.shouldBlockApp),
    );
    // The last link stays on screen while the router leaves this page.
    final shown = useRef<PendingSpaceLink?>(null);
    if (link != null) shown.value = link;
    final current = shown.value;

    if (current == null || (uid.isNotEmpty && isLocked)) {
      return OnboardingPageFrame(
        image: _inviteImage,
        title: context.l10n.spaceLinkOpening,
      );
    }

    Future<void> leave() async {
      await ref.read(pendingSpaceLinkProvider.notifier).finish(current);
      if (context.mounted) context.go('/splash');
    }

    if (uid.isEmpty) {
      return current.kind == PendingSpaceLinkKind.invite
          ? _GuestInvitation(
              key: ValueKey(current.value),
              token: current.value,
              onLeave: leave,
            )
          : _GuestSignIn(
              title: context.l10n.spaceLinkGuestSpaceTitle,
              body: context.l10n.spaceLinkGuestSpaceBody,
              isReturning: true,
              onLeave: leave,
            );
    }

    // The container outlives this page, which the router replaces.
    final container = ProviderScope.containerOf(context, listen: false);
    Future<void> enter() => _enterApp(container, uid, current);
    void switchAccount() => unawaited(signOutForAnotherAccount(container));

    if (current.kind == PendingSpaceLinkKind.invite) {
      return OnboardingPageFrame(
        image: _inviteImage,
        title: context.l10n.spaceLinkGuestInviteTitle,
        children: [
          HouseholdInvitationSheet(
            key: ValueKey((uid, current.value)),
            token: current.value,
            onDismissed: () => unawaited(leave()),
            onOpened: () async {
              await enter();
              if (context.mounted) context.go(dashboardLocation);
            },
            onUseAnotherAccount: switchAccount,
          ),
        ],
      );
    }
    return _MemberSpace(
      key: ValueKey((uid, current)),
      link: current,
      uid: uid,
      onOpened: enter,
      onLeave: leave,
      onUseAnotherAccount: switchAccount,
    );
  }
}

/// Lets the account into the app with the Space open. Personal setup stays
/// available, and answers a guest gave before the link are kept for them.
Future<void> _enterApp(
  ProviderContainer container,
  String uid,
  PendingSpaceLink link,
) async {
  final prefs = container.read(sharedPreferencesProvider);
  final account = OnboardingAccountState(prefs, uid);
  final isFirstEntry = !account.hasEntered;
  if (isFirstEntry) {
    await container.read(onboardingPreauthDraftStoreProvider).adopt();
    await account.markOpenedSpace();
  }
  await container.read(pendingSpaceLinkProvider.notifier).finish(link);
  if (!isFirstEntry) return;
  unawaited(ensurePostAuthTrial(container, shouldRestorePurchases: true));
  // An account that also has its own data needs no setup offer later.
  unawaited(
    container
        .read(accountContentsReaderProvider)(uid)
        .then((contents) async {
          if (contents == AccountContents.personalData) {
            await account.markCompleted();
          }
        })
        .catchError((_) {}),
  );
}

class _GuestSignIn extends StatelessWidget {
  const _GuestSignIn({
    required this.title,
    required this.body,
    required this.onLeave,
    this.guide,
    this.isReturning = false,
    this.children = const [],
  });

  final String title;
  final String body;
  final MonekoGuide? guide;
  final Future<void> Function() onLeave;

  /// The user already has an account, so signing in comes first.
  final bool isReturning;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    void signIn() => context.go('/login');
    void register() => context.go('/register');
    return OnboardingPageFrame(
      image: guide == null ? _inviteImage : null,
      guide: guide,
      title: title,
      body: body,
      actions: [
        PrimaryAdaptiveButton(
          onPressed: isReturning ? signIn : register,
          child: Text(isReturning ? l10n.signIn : l10n.createAccount),
        ),
        const SizedBox(height: 10),
        PrimaryAdaptiveButton.outlined(
          onPressed: isReturning ? register : signIn,
          child: Text(isReturning ? l10n.createAccount : l10n.signIn),
        ),
        const SizedBox(height: 4),
        PlainAdaptiveButton(
          onPressed: () => unawaited(onLeave()),
          child: Text(l10n.notNow),
        ),
      ],
      children: children,
    );
  }
}

class _GuestInvitation extends HookConsumerWidget {
  const _GuestInvitation({
    super.key,
    required this.token,
    required this.onLeave,
  });

  final String token;
  final Future<void> Function() onLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final attempt = useState(0);
    final request = useMemoized(
      () => ref.read(householdRepositoryProvider).validateInvite(token),
      [token, attempt.value],
    );
    final result = useFuture(request, preserveState: false);
    final response = result.data;
    final errorCode = householdInviteErrorCode(response);
    final isRefused =
        response != null &&
        response['valid'] != true &&
        errorCode != null &&
        errorCode != 'ALREADY_MEMBER';

    if (isRefused) {
      return OnboardingPageFrame(
        image: _problemImage,
        title: l10n.invitationError,
        body: householdInviteRefusalMessage(l10n, errorCode),
        actions: [
          PrimaryAdaptiveButton(
            onPressed: () => unawaited(onLeave()),
            child: Text(l10n.spaceLinkContinueWithout),
          ),
          const SizedBox(height: 4),
          // The invitation may have been used by an account they already have.
          PlainAdaptiveButton(
            onPressed: () => context.go('/login'),
            child: Text(l10n.signIn),
          ),
        ],
      );
    }

    // Signing in works without the preview, so a slow or failed one never
    // stands in the way.
    final preview = response?['valid'] == true
        ? HouseholdInvitePreviewData.fromValidation(
            response!,
            fallbackHouseholdName: l10n.household,
            fallbackInviterLabel: l10n.unknown,
          )
        : null;
    final hasFailed = result.hasError || (response != null && preview == null);
    return _GuestSignIn(
      guide: MonekoGuide(
        mood: MonekoMood.invite,
        message: l10n.onboardingGuideInvite,
      ),
      title: l10n.spaceLinkGuestInviteTitle,
      body: l10n.spaceLinkGuestInviteBody,
      onLeave: onLeave,
      children: [
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: preview != null
              ? HouseholdInvitePreviewCard(preview: preview)
              : hasFailed
              ? PlainAdaptiveButton(
                  onPressed: () => attempt.value++,
                  child: Text(l10n.tryAgain),
                )
              : const Padding(
                  padding: EdgeInsets.symmetric(vertical: 72),
                  child: Center(child: CircularProgressIndicator()),
                ),
        ),
      ],
    );
  }
}

enum _MemberSpacePhase { opening, choosing, notMember, noSpace, failed }

/// Opens a Space the account already belongs to, as the backend sees it now.
class _MemberSpace extends HookConsumerWidget {
  const _MemberSpace({
    super.key,
    required this.link,
    required this.uid,
    required this.onOpened,
    required this.onLeave,
    required this.onUseAnotherAccount,
  });

  final PendingSpaceLink link;
  final String uid;
  final Future<void> Function() onOpened;
  final Future<void> Function() onLeave;
  final VoidCallback onUseAnotherAccount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final phase = useState(_MemberSpacePhase.opening);
    final spaces = useState(const <Household>[]);

    Future<void> open(String householdId) async {
      phase.value = _MemberSpacePhase.opening;
      final container = ProviderScope.containerOf(context, listen: false);
      try {
        await showSpace(container, householdId);
        if (container.read(authProvider).uid != uid) return;
        await onOpened();
        if (context.mounted) context.go(dashboardLocation);
      } catch (_) {
        if (context.mounted) phase.value = _MemberSpacePhase.failed;
      }
    }

    Future<void> resolve() async {
      phase.value = _MemberSpacePhase.opening;
      final container = ProviderScope.containerOf(context, listen: false);
      final List<Household> current;
      try {
        current = await loadCurrentSpaces(
          container,
          uid,
        ).timeout(const Duration(seconds: 20));
      } catch (_) {
        if (context.mounted) phase.value = _MemberSpacePhase.failed;
        return;
      }
      if (!context.mounted || container.read(authProvider).uid != uid) return;
      if (link.kind == PendingSpaceLinkKind.space) {
        if (current.any((space) => space.id == link.value)) {
          await open(link.value);
        } else {
          phase.value = _MemberSpacePhase.notMember;
        }
        return;
      }
      final shared = [
        for (final space in current)
          if (!space.isPortfolio) space,
      ];
      spaces.value = shared;
      switch (shared) {
        case []:
          phase.value = _MemberSpacePhase.noSpace;
        case [final only]:
          await open(only.id);
        default:
          phase.value = _MemberSpacePhase.choosing;
      }
    }

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(resolve()));
      return null;
    }, const []);

    final isProblem =
        phase.value == _MemberSpacePhase.notMember ||
        phase.value == _MemberSpacePhase.noSpace ||
        phase.value == _MemberSpacePhase.failed;
    return OnboardingPageFrame(
      image: isProblem ? _problemImage : _inviteImage,
      title: switch (phase.value) {
        _MemberSpacePhase.opening => l10n.spaceLinkOpening,
        _MemberSpacePhase.choosing => l10n.spaceLinkPickTitle,
        _MemberSpacePhase.notMember => l10n.spaceLinkNotMemberTitle,
        _MemberSpacePhase.noSpace => l10n.spaceLinkNoneTitle,
        _MemberSpacePhase.failed => l10n.spaceLinkFailedTitle,
      },
      body: switch (phase.value) {
        _MemberSpacePhase.notMember => l10n.spaceLinkNotMemberBody,
        _MemberSpacePhase.noSpace => l10n.spaceLinkNoneBody,
        _MemberSpacePhase.failed => l10n.spaceLinkFailedBody,
        _ => null,
      },
      actions: [
        if (phase.value == _MemberSpacePhase.failed)
          PrimaryAdaptiveButton(
            onPressed: () => unawaited(resolve()),
            child: Text(l10n.tryAgain),
          )
        else if (isProblem)
          PrimaryAdaptiveButton(
            onPressed: onUseAnotherAccount,
            child: Text(l10n.spaceLinkUseAnotherAccount),
          ),
        if (phase.value != _MemberSpacePhase.opening) ...[
          const SizedBox(height: 4),
          PlainAdaptiveButton(
            onPressed: () => unawaited(
              // Members who open none of their Spaces still enter the app.
              phase.value == _MemberSpacePhase.choosing
                  ? onOpened()
                  : onLeave(),
            ),
            child: Text(l10n.spaceLinkContinueWithout),
          ),
        ],
      ],
      children: [
        if (phase.value == _MemberSpacePhase.opening)
          const Center(child: CircularProgressIndicator()),
        if (phase.value == _MemberSpacePhase.choosing)
          for (final space in spaces.value)
            OnboardingChoiceTile(
              icon: Icons.people_alt_outlined,
              label: space.name,
              onTap: () => unawaited(open(space.id)),
            ),
      ],
    );
  }
}
