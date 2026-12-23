import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_feedback.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/onboarding_l10n.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/shared/widgets/moneko_text_form_field.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

const onboardingFeedbackReasonMaxLength = 2000;

/// The last first-run screen. Skipping it records nothing.
class OnboardingFeedbackStep extends HookConsumerWidget {
  const OnboardingFeedbackStep({super.key, required this.onDone});

  final Future<void> Function() onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rating = useState(0);
    final reasonController = useTextEditingController();
    final isSending = useState(false);
    final hasFailed = useState(false);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    void rate(int stars) {
      if (isSending.value) return;
      unawaited(HapticFeedback.selectionClick());
      rating.value = stars;
      if (stars == 5) reasonController.clear();
    }

    Future<void> send() async {
      if (rating.value == 0 || isSending.value) return;
      isSending.value = true;
      hasFailed.value = false;
      FocusScope.of(context).unfocus();
      try {
        await ref.read(onboardingFeedbackSubmitProvider)(
          submissionId: onboardingFeedbackSubmissionId(
            ref.read(sharedPreferencesProvider),
            ref.read(authProvider).uid,
          ),
          feedback: buildOnboardingFeedback(
            rating: rating.value,
            reason: reasonController.text,
            draft: ref.read(onboardingPreauthDraftStoreProvider).load(),
          ),
        );
      } catch (_) {
        if (!context.mounted) return;
        isSending.value = false;
        hasFailed.value = true;
        return;
      }
      await onDone();
      if (context.mounted) isSending.value = false;
    }

    return OnboardingPageFrame(
      image: 'lib/assets/mascots/moneko-love.png',
      title: l10n.onboardingFeedbackTitle,
      actions: [
        PrimaryAdaptiveButton(
          onPressed: rating.value == 0 || isSending.value
              ? null
              : () => unawaited(send()),
          child: Text(
            hasFailed.value ? l10n.retry : l10n.onboardingFeedbackSend,
          ),
        ),
        PlainAdaptiveButton(
          onPressed: isSending.value ? null : () => unawaited(onDone()),
          child: Text(l10n.skip),
        ),
      ],
      children: [
        OnboardingStarRating(rating: rating.value, onRated: rate),
        AnimatedSize(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: rating.value == 0 || rating.value == 5
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l10n.onboardingFeedbackReason,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.foreground,
                        ),
                      ),
                      const SizedBox(height: 8),
                      MonekoTextFormField(
                        controller: reasonController,
                        placeholder: l10n.optional,
                        enabled: !isSending.value,
                        maxLines: 4,
                        minLines: 3,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(
                            onboardingFeedbackReasonMaxLength,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
        OnboardingInlineError(
          message: hasFailed.value ? l10n.onboardingFeedbackFailed : null,
        ),
      ],
    );
  }
}

/// Five stars. Each one is a button that names its own rating, so a screen
/// reader hears "3 stars, selected" instead of five unlabelled icons.
class OnboardingStarRating extends StatelessWidget {
  const OnboardingStarRating({
    super.key,
    required this.rating,
    required this.onRated,
  });

  final int rating;
  final ValueChanged<int> onRated;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var star = 1; star <= 5; star++)
          Flexible(
            child: Semantics(
              button: true,
              inMutuallyExclusiveGroup: true,
              selected: rating == star,
              label: context.l10n.onboardingFeedbackStar(star),
              onTap: () => onRated(star),
              child: ExcludeSemantics(
                child: InkResponse(
                  key: ValueKey('onboarding-star-$star'),
                  onTap: () => onRated(star),
                  radius: 28,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      star <= rating
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 40,
                      color: star <= rating
                          ? colorScheme.primary
                          : colorScheme.mutedForeground,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
