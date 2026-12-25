import 'package:flutter/material.dart';

/// Scrolls a sideways [row] so that [chip] stands in its middle, as far as
/// the ends of the row allow.
void centerChipInRow(
  ScrollController controller, {
  required GlobalKey row,
  required GlobalKey? chip,
}) {
  if (!controller.hasClients) return;
  final chipBox = chip?.currentContext?.findRenderObject() as RenderBox?;
  final rowBox = row.currentContext?.findRenderObject() as RenderBox?;
  if (chipBox == null || rowBox == null) return;

  final chipLeft = chipBox.localToGlobal(Offset.zero).dx;
  final rowLeft = rowBox.localToGlobal(Offset.zero).dx;
  final targetOffset =
      (controller.offset +
              chipLeft -
              rowLeft -
              (rowBox.size.width - chipBox.size.width) / 2)
          .clamp(0.0, controller.position.maxScrollExtent)
          .toDouble();

  controller.animateTo(
    targetOffset,
    duration: const Duration(milliseconds: 320),
    curve: Curves.easeOutCubic,
  );
}
