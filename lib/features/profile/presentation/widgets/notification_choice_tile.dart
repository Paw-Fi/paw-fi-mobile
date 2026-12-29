import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/profile/presentation/providers/notification_choice_provider.dart';
import 'package:moneko/shared/widgets/moneko_settings_tile.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Turns the reminders to log spending on or off or, with [householdId], what
/// the account is told about the others in that Shared Space. It applies to
/// every device.
class NotificationChoiceTile extends HookConsumerWidget {
  const NotificationChoiceTile({super.key, this.householdId});

  final String? householdId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = notificationChoiceProvider(householdId);
    final choice = ref.watch(provider);
    final isEnabled = choice.valueOrNull;
    final isUnavailable =
        isEnabled == null && choice.hasError && !choice.isLoading;
    final isSaving = useState(false);

    Future<void> save(bool value) async {
      isSaving.value = true;
      try {
        await ref.read(provider.notifier).setEnabled(value);
      } catch (_) {
        if (context.mounted) {
          AppToast.error(context, context.l10n.failedToUpdateAppSetting);
        }
      } finally {
        if (context.mounted) isSaving.value = false;
      }
    }

    return MergeSemantics(
      child: MonekoSettingsTile(
        icon: householdId == null
            ? Icons.edit_notifications_rounded
            : Icons.group_rounded,
        label: householdId == null
            ? context.l10n.loggingRemindersTitle
            : context.l10n.transactionsByOthersTitle,
        value: isUnavailable ? context.l10n.retry : null,
        onTap: isUnavailable ? () => ref.invalidate(provider) : null,
        showChevron: isUnavailable,
        trailing: isUnavailable
            ? null
            : Padding(
                padding: const EdgeInsetsDirectional.only(end: 16),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: isEnabled == null
                      ? const _SwitchPlaceholder()
                      : AdaptiveSwitch(
                          value: isEnabled,
                          onChanged: isSaving.value ? null : save,
                        ),
                ),
              ),
      ),
    );
  }
}

/// Takes the room of the switch, which differs between the platforms.
class _SwitchPlaceholder extends StatelessWidget {
  const _SwitchPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        const Visibility(
          visible: false,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: AdaptiveSwitch(value: false, onChanged: null),
        ),
        Skeletonizer(
          effect: ShimmerEffect(
            baseColor: colorScheme.skeletonBase,
            highlightColor: colorScheme.skeletonHighlight,
          ),
          child: const Bone(
            width: 48,
            height: 28,
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
        ),
      ],
    );
  }
}
