import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/shared/widgets/moneko_settings_tile.dart';
import 'package:moneko/shared/widgets/settings_switch.dart';

/// Lets the account decide whether Moneko may use AI. It counts for every
/// device and chat. The consent dialog explains AI before it is turned on.
class AiProcessingChoiceTile extends HookConsumerWidget {
  const AiProcessingChoiceTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(aiProcessingConsentProvider);
    final notifier = ref.read(aiProcessingConsentProvider.notifier);
    final choice = state.choice;
    final isUndecided = state.isKnown && choice == null;

    // Another device may have decided meanwhile.
    useEffect(() {
      unawaited(notifier.refresh());
      return null;
    }, [notifier]);

    Future<void> change(bool isAllowed) async {
      if (isAllowed) {
        await ensureAiProcessingConsent(context, ref);
      } else if (!await notifier.setAllowed(false) &&
          context.mounted &&
          notifier.isCurrentActor) {
        AppToast.error(context, l10n.failedToUpdateAppSetting);
      }
    }

    final onTap = state.isUnreadable
        ? () => ref.invalidate(aiProcessingConsentProvider)
        : isUndecided
        ? () =>
              unawaited(ensureAiProcessingConsent(context, ref, canDeny: true))
        : null;
    return MergeSemantics(
      child: MonekoSettingsTile(
        icon: Icons.auto_awesome_rounded,
        label: l10n.aiProcessingTitle,
        description: l10n.aiProcessingDescription,
        value: state.isUnreadable
            ? l10n.retry
            : isUndecided
            ? l10n.notSet
            : null,
        onTap: onTap,
        trailing: onTap != null
            ? null
            : SettingsSwitch(
                value: choice,
                onChanged: state.isSaving ? null : change,
              ),
      ),
    );
  }
}
