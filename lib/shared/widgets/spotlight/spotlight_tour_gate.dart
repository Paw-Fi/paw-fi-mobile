import 'package:flutter/widgets.dart';

import 'spotlight_controller.dart';

/// Holds every spotlight tour back while something covers the page this is on:
/// a pop-up, a sheet or another page. A tour is drawn above all of them.
class SpotlightTourGate extends StatelessWidget {
  const SpotlightTourGate({super.key, required this.isReady});

  /// False while a pop-up may still open by itself.
  final bool isReady;

  @override
  Widget build(BuildContext context) {
    final isClear = isReady && (ModalRoute.isCurrentOf(context) ?? true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) SpotlightTourController.isClear.value = isClear;
    });
    return const SizedBox.shrink();
  }
}
