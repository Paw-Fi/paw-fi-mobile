import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';

String aiLogPhaseLabel(BuildContext context, AiLogPhase phase) =>
    switch (phase) {
      AiLogPhase.working => context.l10n.aiProgressWorkingOnIt,
      AiLogPhase.retry => context.l10n.retry,
      AiLogPhase.review => context.l10n.viewDetails,
      AiLogPhase.waiting => context.l10n.waiting,
      _ => context.l10n.homeFabTourTitle,
    };

class AiLogProgressRing extends StatelessWidget {
  const AiLogProgressRing({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Icon(Icons.hourglass_top_rounded,
          color: color,
          semanticLabel: aiLogPhaseLabel(context, AiLogPhase.working))
      : SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(
            color: color,
            backgroundColor: color.withValues(alpha: .18),
            strokeWidth: 2,
            strokeCap: StrokeCap.round,
            semanticsLabel: aiLogPhaseLabel(context, AiLogPhase.working),
          ),
        );
}
