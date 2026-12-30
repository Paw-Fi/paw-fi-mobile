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
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_text_form_field.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

const onboardingFeedbackReasonMaxLength = 2000;

/// The last first-run screen. It needs a rating; only one that could not be
/// sent can be skipped, so nobody is kept out of the app.
class OnboardingFeedbackStep extends HookConsumerWidget {
  const OnboardingFeedbackStep({super.key, required this.onDone});

  final Future<void> Function() onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rating = useState(0);
    final reasons = useState(const <String>{});
    final offered = useMemoized(
      () => onboardingFeedbackReasons(
        ref.read(onboardingPreauthDraftStoreProvider).load(),
      ),
    );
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
      if (stars == 5) {
        reasons.value = const {};
        reasonController.clear();
      }
    }

    void toggle(String id) {
      if (isSending.value) return;
      unawaited(HapticFeedback.selectionClick());
      reasons.value = reasons.value.contains(id)
          ? {...reasons.value.where((other) => other != id)}
          : {...reasons.value, id};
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
            reasons: reasons.value,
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
      image: 'lib/assets/mascots/moneko-love.webp',
      title: l10n.onboardingFeedbackTitle,
      actions: [
        // Next to the button that failed: the reasons can fill the screen.
        OnboardingInlineError(
          message: hasFailed.value ? l10n.onboardingFeedbackFailed : null,
        ),
        if (hasFailed.value) const SizedBox(height: 10),
        PrimaryAdaptiveButton(
          onPressed: rating.value == 0 || isSending.value
              ? null
              : () => unawaited(send()),
          child: Text(
            hasFailed.value ? l10n.retry : l10n.onboardingFeedbackSend,
          ),
        ),
        if (hasFailed.value)
          PlainAdaptiveButton(
            onPressed: () => unawaited(onDone()),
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
                      _Question(
                        rating.value == 4
                            ? l10n.onboardingFeedbackWhyFour
                            : l10n.onboardingFeedbackWhyLow,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.onboardingFeedbackPickAll,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: Theme.of(context).colorScheme.mutedForeground,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final id in offered)
                            _ReasonChip(
                              key: ValueKey('onboarding-reason-$id'),
                              label: _reasonLabel(l10n, id),
                              isSelected: reasons.value.contains(id),
                              onTap: () => toggle(id),
                            ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      _Question(_moreLabel(l10n, reasons.value)),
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
      ],
    );
  }
}

String _reasonLabel(AppLocalizations l10n, String id) => switch (id) {
  OnboardingFeedbackReason.budgetFit => l10n.onboardingFeedbackBudget,
  OnboardingFeedbackReason.addExpense => l10n.onboardingFeedbackExpense,
  OnboardingFeedbackReason.importing => l10n.onboardingFeedbackImport,
  OnboardingFeedbackReason.sharedSpace => l10n.onboardingFeedbackSpace,
  OnboardingFeedbackReason.unclear => l10n.onboardingFeedbackUnclear,
  OnboardingFeedbackReason.tooLong => l10n.onboardingFeedbackLong,
  OnboardingFeedbackReason.notWorking => l10n.onboardingFeedbackBroken,
  OnboardingFeedbackReason.signUp => l10n.onboardingFeedbackSignUp,
  OnboardingFeedbackReason.missingFeature => l10n.onboardingFeedbackMissing,
  _ => l10n.onboardingFeedbackTrust,
};

/// Asks for the detail that makes a broken or missing thing fixable.
String _moreLabel(AppLocalizations l10n, Set<String> reasons) =>
    reasons.contains(OnboardingFeedbackReason.notWorking)
    ? l10n.onboardingFeedbackMoreBroken
    : reasons.contains(OnboardingFeedbackReason.missingFeature)
    ? l10n.onboardingFeedbackMoreMissing
    : l10n.onboardingFeedbackMore;

class _Question extends StatelessWidget {
  const _Question(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    layoutBuilder: (current, previous) => Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [...previous, ?current],
    ),
    child: Text(
      text,
      key: ValueKey(text),
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.foreground,
      ),
    ),
  );
}

/// One reason; several can be selected.
class _ReasonChip extends StatelessWidget {
  const _ReasonChip({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      checked: isSelected,
      child: Material(
        // Opaque, because the corner artwork can lie behind it.
        color: isSelected
            ? Color.alphaBlend(
                colorScheme.primary.withValues(alpha: 0.12),
                colorScheme.cardSurface,
              )
            : colorScheme.cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.border.withValues(alpha: 0.4),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.foreground,
                ),
              ),
            ),
          ),
        ),
      ),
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
