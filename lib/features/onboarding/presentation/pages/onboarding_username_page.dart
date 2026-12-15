import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/profile/data/user_display_name_repository.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/profile/presentation/widgets/username_form.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

/// Shows the required username step before [child] when the signed-in
/// account has no display name (e.g. Apple sign-in with a hidden name).
/// If the profile cannot be read, onboarding continues and the one-time
/// main-screen prompt asks later instead.
class OnboardingUsernameGate extends HookConsumerWidget {
  const OnboardingUsernameGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    final isCompleted = useState(false);
    final needsUsername = useRef<bool?>(null);
    final profile = userId.isEmpty
        ? const AsyncValue<UserProfile?>.data(null)
        : ref.watch(userProfileProvider(userId));

    needsUsername.value ??= profile.whenOrNull(
      data: (value) => profileNeedsUsername(
        hasProfile: value != null,
        fullName: value?.fullName,
      ),
      error: (_, __) => false,
    );

    final Widget content;
    if (isCompleted.value || needsUsername.value == false) {
      content = KeyedSubtree(key: const ValueKey('post-auth'), child: child);
    } else if (needsUsername.value == true) {
      content = OnboardingUsernamePage(
        key: const ValueKey('username'),
        userId: userId,
        onSaved: (_) => isCompleted.value = true,
      );
    } else {
      content = ColoredBox(
        key: const ValueKey('loading'),
        color: Theme.of(context).colorScheme.appBackground,
        child: const SizedBox.expand(),
      );
    }

    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: content,
    );
  }
}

class OnboardingUsernamePage extends HookConsumerWidget {
  const OnboardingUsernamePage({
    super.key,
    required this.userId,
    required this.onSaved,
  });

  final String userId;
  final ValueChanged<String> onSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final form = useUsernameForm(
      context: context,
      ref: ref,
      userId: userId,
      onSaved: onSaved,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return StatusBarOverlayRegion(
      child: AdaptiveScaffold(
        appBar: null,
        body: SafeArea(
          child: Material(
            color: colorScheme.appBackground,
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
                      child: UsernameFormFields(
                        form: form,
                        fieldColor: colorScheme.card,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    height: MediaQuery.textScalerOf(context).scale(16) > 20
                        ? null
                        : 52,
                    child: PrimaryAdaptiveButton(
                      onPressed: form.canSubmit ? form.submit : null,
                      child: AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        child: form.isSaving
                            ? SizedBox(
                                key: const ValueKey('saving'),
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colorScheme.primaryForeground,
                                ),
                              )
                            : Text(
                                context.l10n.continueAction,
                                key: const ValueKey('continue'),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
