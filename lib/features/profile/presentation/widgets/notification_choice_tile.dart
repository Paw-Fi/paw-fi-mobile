import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/profile/presentation/providers/notification_choice_provider.dart';
import 'package:moneko/shared/widgets/moneko_settings_tile.dart';
import 'package:moneko/shared/widgets/settings_switch.dart';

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
            : SettingsSwitch(
                value: isEnabled,
                onChanged: isSaving.value ? null : save,
              ),
      ),
    );
  }
}
