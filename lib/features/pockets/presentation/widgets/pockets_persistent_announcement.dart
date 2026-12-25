import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

class PocketsPersistentAnnouncement extends StatelessWidget {
  const PocketsPersistentAnnouncement({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Dialog(
      backgroundColor: colors.sheetBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'lib/assets/mascots/moneko-saving.webp',
                height: 120,
                excludeFromSemantics: true,
              ),
              const SizedBox(height: 16),
              Text(
                context.l10n.pocketsPersistentAnnouncementTitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              Text(
                context.l10n.pocketsPersistentAnnouncementBody,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              PrimaryAdaptiveButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.l10n.pocketsPersistentAnnouncementCta),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
