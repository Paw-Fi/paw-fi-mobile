import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_text_form_field.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

const _kHeardAboutOtherValue = 'other';

const _heardAboutSourceOptions = [
  (value: 'tiktok', label: 'TikTok'),
  (value: 'instagram', label: 'Instagram'),
  (value: 'threads', label: 'Threads'),
  (value: 'youtube', label: 'YouTube'),
  (value: 'chatgpt', label: 'ChatGPT'),
  (value: 'reddit', label: 'Reddit'),
  (value: 'google_search', label: 'Google Search'),
  (value: 'app_store', label: 'App Store'),
  (value: 'friend_or_family', label: 'friend_or_family'),
  (value: _kHeardAboutOtherValue, label: 'other'),
];

String _heardAboutSourceLabel(String value) => _heardAboutSourceOptions
    .firstWhere(
      (option) => option.value == value,
      orElse: () => (value: value, label: value),
    )
    .label;

typedef OnboardingHeardAboutSaveAction =
    Future<void> Function({
      required String source,
      required String sourceLabel,
      required String? otherText,
      required String platform,
    });

final onboardingHeardAboutSaveActionProvider =
    Provider<OnboardingHeardAboutSaveAction>((ref) {
      final client = ref.watch(supabaseClientProvider);
      return ({
        required String source,
        required String sourceLabel,
        required String? otherText,
        required String platform,
      }) async {
        final timezone = await resolveDeviceTimezoneIdentifier();
        await client.from('onboarding_heard_about_responses').insert({
          'source': source,
          'source_label': sourceLabel,
          'other_text': otherText,
          'platform': platform,
          'timezone': timezone,
        });
      };
    });

/// Asks where the user found Moneko. Optional: it closes on the tap, and a
/// save that fails is dropped rather than shown.
Future<void> showHeardAboutSheet(BuildContext context) =>
    MonekoBottomSheet.show<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _HeardAboutSheet(),
    );

class _HeardAboutSheet extends HookConsumerWidget {
  const _HeardAboutSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = useState<String?>(null);
    final otherController = useTextEditingController();
    useListenable(otherController);
    final isOther = selected.value == _kHeardAboutOtherValue;
    final canSave =
        selected.value != null &&
        (!isOther || otherController.text.trim().isNotEmpty);

    void save() {
      final source = selected.value!;
      unawaited(
        ref
            .read(onboardingHeardAboutSaveActionProvider)(
              source: source,
              sourceLabel: _heardAboutSourceLabel(source),
              otherText: isOther ? otherController.text.trim() : null,
              platform: defaultTargetPlatform.name,
            )
            .catchError((_) {}),
      );
      Navigator.of(context).pop();
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.whereDidYouHearAboutUs,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: colorScheme.foreground,
              ),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final option in _heardAboutSourceOptions) ...[
                      _HeardAboutSourceCard(
                        label: switch (option.label) {
                          'friend_or_family' => context.l10n.friendOrFamily,
                          'other' => context.l10n.other,
                          final label => label,
                        },
                        selected: selected.value == option.value,
                        onTap: () => selected.value = option.value,
                        trailing:
                            option.value == _kHeardAboutOtherValue && isOther
                            ? MonekoTextFormField(
                                controller: otherController,
                                placeholder: context.l10n.tellUsWhere,
                              )
                            : null,
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            PrimaryAdaptiveButton(
              onPressed: canSave ? save : null,
              child: Text(context.l10n.save),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeardAboutSourceCard extends StatelessWidget {
  const _HeardAboutSourceCard({
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.08)
                : colorScheme.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? colorScheme.primary
                  : colorScheme.border.withValues(alpha: 0.2),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? colorScheme.primary
                      : colorScheme.cardSurface.withValues(alpha: 0.9),
                ),
                child: Icon(
                  selected ? Icons.check_rounded : Icons.circle_outlined,
                  size: 16,
                  color: selected
                      ? colorScheme.onPrimary
                      : colorScheme.mutedForeground,
                ),
              ),
              const SizedBox(width: 12),
              if (trailing == null)
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.foreground,
                    ),
                  ),
                )
              else
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.foreground,
                  ),
                ),
              if (trailing != null) ...[
                const SizedBox(width: 10),
                Expanded(flex: 2, child: trailing!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
