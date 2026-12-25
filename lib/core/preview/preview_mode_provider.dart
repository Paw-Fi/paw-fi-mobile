import 'package:hooks_riverpod/hooks_riverpod.dart';

const kPreviewModeActiveKey = 'preview_mode_active';
const kPreviewReturnToPreauthKey = 'preview_return_to_preauth';
const kPreviewExitRouteKey = 'preview_exit_route';

class PreviewModeState {
  const PreviewModeState({
    required this.isActive,
  });

  final bool isActive;

  static const inactive = PreviewModeState(isActive: false);
}

class PreviewModeNotifier extends StateNotifier<PreviewModeState> {
  PreviewModeNotifier({bool initiallyActive = false})
      : super(
          initiallyActive
              ? const PreviewModeState(isActive: true)
              : PreviewModeState.inactive,
        );

  void enable() {
    if (state.isActive) return;
    state = const PreviewModeState(isActive: true);
  }

  void disable() {
    if (!state.isActive) return;
    state = PreviewModeState.inactive;
  }
}

final previewModeProvider =
    StateNotifierProvider<PreviewModeNotifier, PreviewModeState>(
  (ref) => PreviewModeNotifier(),
);
