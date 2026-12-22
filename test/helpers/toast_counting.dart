import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';

/// Counts toasts. A toast replaces the one before it, possibly before it was
/// ever built, so tests count the toasts inserted rather than those on
/// screen. Install with [ToastCounter.builder] as `MaterialApp.builder`.
class ToastCounter {
  int count = 0;

  /// Puts a counting overlay at the root, where every toast is inserted.
  Widget builder(BuildContext context, Widget? child) => _ToastCountingOverlay(
    initialEntries: [OverlayEntry(builder: (_) => child!)],
    onInsert: () => count++,
  );
}

class _ToastCountingOverlay extends Overlay {
  const _ToastCountingOverlay({
    required super.initialEntries,
    required this.onInsert,
  });

  final VoidCallback onInsert;

  @override
  OverlayState createState() => _ToastCountingOverlayState();
}

class _ToastCountingOverlayState extends OverlayState {
  @override
  void insert(OverlayEntry entry, {OverlayEntry? below, OverlayEntry? above}) {
    (widget as _ToastCountingOverlay).onInsert();
    super.insert(entry, below: below, above: above);
  }
}

/// Shows app-level mutation errors, as the main shell does.
class MutationErrorHost extends ConsumerWidget {
  const MutationErrorHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    listenForAppMutationErrors(context, ref);
    return child;
  }
}
