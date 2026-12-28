import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_heard_about.dart';
import 'package:moneko/features/onboarding/presentation/widgets/moneko_guide.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/shared/widgets/moneko_text_form_field.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// Where a new account found Moneko, asked right after sign-up so that it costs
/// no sign-up. It cannot be skipped, but one tap answers it.
class OnboardingHeardAboutPage extends HookConsumerWidget {
  const OnboardingHeardAboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final selected = useState<String?>(null);
    final isAnswered = useRef(false);
    final controller = useTextEditingController();
    useListenable(controller);
    final otherText = controller.text.trim();

    Future<void> answer(String source, {String? otherText}) async {
      if (isAnswered.value) return;
      isAnswered.value = true;
      selected.value = source;
      final container = ProviderScope.containerOf(context, listen: false);
      final prefs = container.read(sharedPreferencesProvider);
      final uid = container.read(authProvider).uid;
      await OnboardingHeardAbout(
        prefs,
        uid,
      ).answer(source, otherText: otherText);
      unawaited(sendHeardAbout(container));
      if (!context.mounted) return;
      context.go(
        signedInLocation(
          prefs,
          uid,
          spaceLink: container.read(pendingSpaceLinkProvider),
        ),
      );
    }

    return OnboardingPageFrame(
      guide: MonekoGuide(
        mood: MonekoMood.welcome,
        message: l10n.onboardingGuideHeardAbout,
      ),
      title: l10n.whereDidYouHearAboutUs,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final MapEntry(key: source, value: name)
                in HeardAboutSource.all.entries)
              _SourceChip(
                label:
                    name ??
                    switch (source) {
                      HeardAboutSource.friendOrFamily => l10n.friendOrFamily,
                      HeardAboutSource.forgotten =>
                        l10n.onboardingHeardAboutForgot,
                      _ => l10n.other,
                    },
                isSelected: selected.value == source,
                onTap: source == HeardAboutSource.other
                    ? () => selected.value = source
                    : () => unawaited(answer(source)),
              ),
          ],
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: selected.value != HeardAboutSource.other
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MonekoTextFormField(
                        controller: controller,
                        placeholder: l10n.tellUsWhere,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(200),
                        ],
                      ),
                      const SizedBox(height: 12),
                      PrimaryAdaptiveButton(
                        onPressed: otherText.isEmpty
                            ? null
                            : () => unawaited(
                                answer(
                                  HeardAboutSource.other,
                                  otherText: otherText,
                                ),
                              ),
                        child: Text(l10n.continueAction),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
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
      selected: isSelected,
      child: Material(
        color: isSelected
            ? colorScheme.primary.withValues(alpha: 0.12)
            : colorScheme.cardSurface,
        shape: StadiumBorder(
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
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15.5,
                  height: 1.5,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
