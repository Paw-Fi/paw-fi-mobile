import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:url_launcher/url_launcher.dart';

const aiProcessingPrivacyPolicyUrl = 'https://moneko.io/privacy-policy';

/// Whether AI may be used, asking first when the account has not said yes. With
/// [canDeny] a no can be given as well, instead of only asking again next time.
Future<bool> ensureAiProcessingConsent(
  BuildContext context,
  WidgetRef ref, {
  bool canDeny = false,
}) {
  if (!context.mounted) return Future.value(false);
  final notifier = ref.read(aiProcessingConsentProvider.notifier);
  if (notifier.disclosureRequest != null) return Future.value(false);
  return notifier.disclosureRequest = _ensure(
    context,
    ref,
    notifier,
    canDeny: canDeny,
  ).whenComplete(() => notifier.disclosureRequest = null);
}

/// Asks an account that has not decided about AI yet. What comes next works
/// with either answer.
Future<void> askAboutAiProcessing(BuildContext context, WidgetRef ref) async {
  await ref.read(aiProcessingConsentProvider.notifier).refresh();
  if (!context.mounted) return;
  final consent = ref.read(aiProcessingConsentProvider);
  if (consent.isKnown && consent.choice == null) {
    await ensureAiProcessingConsent(context, ref, canDeny: true);
  }
}

Future<bool> _ensure(
  BuildContext context,
  WidgetRef ref,
  AiProcessingConsentNotifier notifier, {
  required bool canDeny,
}) async {
  if (!notifier.isCurrentActor) return false;
  var accountChanged = false;
  DialogRoute<bool>? route;
  final navigator = Navigator.of(context, rootNavigator: true);
  // Keep the account-owned state alive while the choice is read.
  final consentSubscription = ref.listenManual(
    aiProcessingConsentProvider,
    (_, __) {},
  );
  final subscription = ref.listenManual(
    authProvider.select((user) => user.uid),
    (_, next) {
      accountChanged = true;
      final activeRoute = route;
      if (activeRoute != null && activeRoute.isActive && navigator.mounted) {
        navigator.removeRoute(activeRoute, false);
      }
    },
  );
  try {
    final isAllowed = await notifier.refresh();
    if (!context.mounted || accountChanged || !notifier.isCurrentActor) {
      return false;
    }
    if (isAllowed) return true;
    if (!ref.read(aiProcessingConsentProvider).isKnown) {
      AppToast.error(context, context.l10n.aiConsentError);
      return false;
    }
    route = DialogRoute<bool>(
      context: context,
      builder: (_) =>
          AiProcessingConsentDialog(notifier: notifier, canDeny: canDeny),
    );
    final accepted = await navigator.push(route);
    return context.mounted &&
        !accountChanged &&
        notifier.isCurrentActor &&
        accepted == true &&
        ref.read(aiProcessingConsentProvider).mayProcess;
  } catch (_) {
    if (context.mounted && !accountChanged && notifier.isCurrentActor) {
      AppToast.error(context, context.l10n.aiConsentError);
    }
    return false;
  } finally {
    subscription.close();
    consentSubscription.close();
  }
}

class AiProcessingConsentDialog extends HookConsumerWidget {
  const AiProcessingConsentDialog({
    super.key,
    required this.notifier,
    this.canDeny = false,
  });

  final AiProcessingConsentNotifier notifier;
  final bool canDeny;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSaving = ref.watch(aiProcessingConsentProvider).isSaving;
    final hasFailed = useState(false);
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final canDecide = !isSaving && notifier.isCurrentActor;

    void close(bool accepted) {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(accepted);
      }
    }

    Future<void> decide(bool isAllowed) async {
      hasFailed.value = false;
      final isSaved = await notifier.setAllowed(isAllowed);
      if (!context.mounted || !notifier.isCurrentActor) return;
      if (isSaved) {
        close(isAllowed);
      } else {
        hasFailed.value = true;
      }
    }

    Future<void> openPrivacyPolicy() async {
      try {
        if (!await launchUrl(
          Uri.parse(aiProcessingPrivacyPolicyUrl),
          mode: LaunchMode.externalApplication,
        )) {
          throw StateError('Privacy policy unavailable');
        }
      } catch (_) {
        if (context.mounted) {
          AppToast.error(context, l10n.aiConsentPrivacyLinkError);
        }
      }
    }

    final disclosure = [
      Text(l10n.aiConsentTitle, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 16),
      Text(l10n.aiConsentProviderDisclosure),
      const SizedBox(height: 12),
      Text(l10n.aiConsentDataDisclosure),
      const SizedBox(height: 12),
      Text(l10n.aiConsentChoiceDisclosure),
      const SizedBox(height: 12),
    ];
    final choices = [
      AnimatedSize(
        duration: const Duration(milliseconds: 180),
        child: !hasFailed.value
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.aiConsentError,
                  style: TextStyle(color: scheme.error),
                ),
              ),
      ),
      const SizedBox(height: 20),
      PrimaryAdaptiveButton(
        onPressed: canDecide ? () => decide(true) : null,
        child: Text(isSaving ? l10n.aiConsentSaving : l10n.aiConsentAllow),
      ),
      const SizedBox(height: 12),
      PrimaryAdaptiveButton.outlined(
        onPressed: isSaving
            ? null
            : canDeny
            ? () => decide(false)
            : () => close(false),
        child: Text(canDeny ? l10n.aiConsentDeny : l10n.aiConsentNotNow),
      ),
      Center(
        child: TextButton(
          onPressed: openPrivacyPolicy,
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          child: Text(
            l10n.aiConsentPrivacyPolicy,
            style: TextStyle(color: scheme.primary),
          ),
        ),
      ),
    ];
    Widget column(List<Widget> children) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    final dialog = Dialog(
      backgroundColor: scheme.sheetBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: scheme.sheetBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        // A no is as easy to see as a yes: only the text scrolls. Large text
        // leaves no room for that, so there everything does.
        child: MonekoTextScale.isAtLeast(context, 1.5)
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: column([...disclosure, ...choices]),
              )
            : column([
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                    child: column(disclosure),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: column(choices),
                ),
              ]),
      ),
    );
    // The choice is on its way to the server.
    return PopScope<bool>(canPop: !isSaving, child: dialog);
  }
}
