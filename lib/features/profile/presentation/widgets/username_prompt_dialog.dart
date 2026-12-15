import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/data/user_display_name_repository.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/profile/presentation/widgets/username_form.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

const _kUsernamePromptShownPrefix = 'username_prompt_shown:';

String usernamePromptShownKey(String userId) =>
    '$_kUsernamePromptShownPrefix$userId';

/// Asks an existing account without a display name for a username, once per
/// user on this device. Accounts that already have a name are marked as done.
Future<void> maybePromptForUsername({
  required BuildContext context,
  required WidgetRef ref,
  required String userId,
}) async {
  if (userId.isEmpty) return;
  final prefs = ref.read(sharedPreferencesProvider);
  final key = usernamePromptShownKey(userId);
  if (prefs.getBool(key) ?? false) return;

  final provider = userProfileProvider(userId);
  final subscription = ref.listenManual(provider, (_, __) {});
  final UserProfile? profile;
  try {
    profile = await ref.read(provider.future);
  } catch (_) {
    return;
  } finally {
    subscription.close();
  }
  if (!context.mounted) return;

  await prefs.setBool(key, true);
  if (!profileNeedsUsername(
    hasProfile: profile != null,
    fullName: profile?.fullName,
  )) {
    return;
  }
  if (!context.mounted) return;
  await UsernamePromptDialog.show(context, userId: userId);
}

class UsernamePromptDialog extends HookConsumerWidget {
  const UsernamePromptDialog({super.key, required this.userId});

  final String userId;

  static Future<void> show(BuildContext context, {required String userId}) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'username_prompt_dialog',
      barrierColor: Theme.of(context).colorScheme.shadow.withValues(alpha: 0.4),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280),
      pageBuilder: (_, __, ___) => const SizedBox.shrink(),
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: UsernamePromptDialog(userId: userId),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    final radius = BorderRadius.circular(isIOS ? 20 : 28);
    final form = useUsernameForm(
      context: context,
      ref: ref,
      userId: userId,
      onSaved: (_) {
        if (context.mounted) Navigator.of(context).pop();
      },
    );

    return AnimatedPadding(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final double dialogWidth = constraints.maxWidth > 480
                ? 420
                : constraints.maxWidth - 32;

            return Material(
              color: colorScheme.surface.withValues(alpha: 0.0),
              child: Container(
                width: dialogWidth,
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight - 32,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.sheetBackground,
                  borderRadius: radius,
                  border: Border.all(
                    color: colorScheme.sheetBorder,
                    width: 0.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.shadow.withValues(alpha: 0.2),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        UsernameFormFields(
                          form: form,
                          fieldColor: colorScheme.sheetElementBackground,
                          mascotSize: 96,
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          height:
                              MediaQuery.textScalerOf(context).scale(16) > 20
                              ? null
                              : 52,
                          child: PrimaryAdaptiveButton(
                            onPressed: form.canSubmit ? form.submit : null,
                            child: AnimatedSwitcher(
                              duration: MediaQuery.disableAnimationsOf(context)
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
                                      context.l10n.save,
                                      key: const ValueKey('save'),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        PlainAdaptiveButton(
                          onPressed: form.isSaving
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: Text(
                            context.l10n.notNow,
                            style: TextStyle(
                              color: colorScheme.mutedForeground,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
