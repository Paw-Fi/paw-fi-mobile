import 'dart:math';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target_selector.dart';

class AiCameraCaptureResult {
  const AiCameraCaptureResult({required this.imagePath, required this.target});

  final String imagePath;
  final AiInputTarget target;
}

class AiCameraCaptureView extends ConsumerStatefulWidget {
  const AiCameraCaptureView({
    super.key,
    this.initialTarget,
    this.pocketContext,
  });

  final AiInputTarget? initialTarget;

  /// Logging from a Pocket: its Space and the Pocket are fixed.
  final AiInputPocketContext? pocketContext;

  @override
  ConsumerState<AiCameraCaptureView> createState() =>
      _AiCameraCaptureViewState();
}

class _AiCameraCaptureViewState extends ConsumerState<AiCameraCaptureView>
    with WidgetsBindingObserver {
  CameraController? _controller;
  Future<void> _cameraOperation = Future.value();
  int _cameraGeneration = 0;
  bool _cameraWanted = false;
  bool _isInitializing = true;
  bool _isCapturing = false;
  Object? _cameraError;
  late final AiInputSelectionController _selection;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selection = AiInputSelectionController(
      ref,
      pocketContext: widget.pocketContext,
      initialTarget: widget.initialTarget,
    );
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _scheduleCamera(
      lifecycle == null || lifecycle == AppLifecycleState.resumed,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scheduleCamera(false);
    _selection.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wantsCamera = state == AppLifecycleState.resumed;
    if (wantsCamera == _cameraWanted) return;
    setState(() {
      _isInitializing = true;
      _cameraError = null;
      _scheduleCamera(wantsCamera);
    });
  }

  void _scheduleCamera(bool wantsCamera) {
    _cameraWanted = wantsCamera;
    final generation = ++_cameraGeneration;
    final previous = _controller;
    _controller = null;
    _cameraOperation = _cameraOperation.then((_) async {
      if (previous != null) await _releaseCamera(previous);
      if (wantsCamera && mounted && generation == _cameraGeneration) {
        await _initializeCamera(generation);
      }
    });
  }

  Future<void> _releaseCamera(CameraController controller) async {
    try {
      await controller.dispose();
    } catch (error) {
      debugPrint('Could not release Home camera: $error');
    }
  }

  Future<void> _initializeCamera(int generation) async {
    bool isCurrent() => mounted && generation == _cameraGeneration;
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      if (!isCurrent()) return;
      if (cameras.isEmpty) throw StateError('No camera available');
      final backCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      controller = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      if (isCurrent()) {
        _controller = controller;
        controller = null;
      }
    } catch (error) {
      if (isCurrent()) _cameraError = error;
    } finally {
      if (controller != null) await _releaseCamera(controller);
      if (isCurrent()) {
        setState(() {
          _isInitializing = false;
        });
      }
    }
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _isCapturing) {
      return;
    }
    final target = _selection.resolveTarget(context, ref);
    setState(() => _isCapturing = true);
    try {
      final image = await controller.takePicture();
      if (!mounted ||
          !identical(_controller, controller) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      Navigator.of(
        context,
      ).pop(AiCameraCaptureResult(imagePath: image.path, target: target));
    } catch (error) {
      if (mounted && identical(_controller, controller)) {
        AppToast.error(
          context,
          ErrorHandler.getUserFriendlyMessage(
            error,
            context: BackendErrorContext.analyzeExpense,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isCapturing = false);
    }
  }

  Widget _buildCameraStage(
    BuildContext context,
    CameraController? controller,
    bool isReady,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    if (_isInitializing) {
      return Center(
        child: CircularProgressIndicator(color: colorScheme.primary),
      );
    }
    if (_cameraError != null || !isReady || controller == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            context.l10n.failedToCapturePhoto,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colorScheme.onSurface,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final previewAspectRatio = 1 / controller.value.aspectRatio;
        final previewHeight = constraints.maxWidth / previewAspectRatio;
        return ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: constraints.maxWidth,
              height: previewHeight,
              child: CameraPreview(controller),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final controller = _controller;
    final isReady = controller != null && controller.value.isInitialized;
    const shutterOuterColor = Color(0xB82F2F33);
    const shutterBorderColor = Color(0xFF5A5B60);
    const shutterInnerColor = Color(0xFFF5F5F5);
    const shutterProgressColor = Color(0xFF101114);

    return Scaffold(
      backgroundColor: colorScheme.scrim,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final viewPadding = MediaQuery.paddingOf(context);
          final topHeight = max(
            constraints.maxHeight * 0.14,
            viewPadding.top + 64,
          );
          final bottomHeight = max(
            constraints.maxHeight * 0.22,
            viewPadding.bottom + 12 + 54 + 8 + 82 + 14,
          );

          return Column(
            children: [
              SizedBox(
                height: topHeight,
                child: Container(
                  width: double.infinity,
                  color: colorScheme.scrim.withValues(alpha: 0.98),
                  padding: EdgeInsets.only(
                    top: viewPadding.top + 8,
                    left: 16,
                    right: 16,
                    bottom: 8,
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Row(
                      textDirection: TextDirection.ltr,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: AiInputSpacePicker(
                              controller: _selection,
                              enabled: !_isCapturing,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _CameraGlassButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icons.close_rounded,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SizedBox(
                  width: double.infinity,
                  child: _buildCameraStage(context, controller, isReady),
                ),
              ),
              SizedBox(
                height: bottomHeight,
                child: Container(
                  width: double.infinity,
                  color: colorScheme.scrim.withValues(alpha: 0.98),
                  padding: EdgeInsets.fromLTRB(
                    18,
                    12,
                    18,
                    viewPadding.bottom + 14,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IgnorePointer(
                        ignoring: _isCapturing,
                        child: AiInputTargetSelector(
                          controller: _selection,
                          spacing: 10,
                          chipBuilder: (context, data) => CameraTargetChip(
                            icon: data.icon,
                            iconColor: data.iconColor,
                            value: data.value,
                            isPlaceholder: data.isPlaceholder,
                            isEnabled: data.isEnabled,
                            showsChevron: data.showsChevron,
                          ),
                        ),
                      ),
                      GestureDetector(
                        key: const ValueKey('ai-camera-shutter'),
                        onTap: isReady && !_isCapturing ? _capture : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOut,
                          width: _isCapturing ? 72 : 82,
                          height: _isCapturing ? 72 : 82,
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: shutterOuterColor,
                            border: Border.all(
                              color: shutterBorderColor,
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: colorScheme.shadow.withValues(
                                  alpha: 0.26,
                                ),
                                blurRadius: 26,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: shutterInnerColor,
                            ),
                            child: _isCapturing
                                ? const Padding(
                                    padding: EdgeInsets.all(20),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                      color: shutterProgressColor,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CameraGlassButton extends StatelessWidget {
  const _CameraGlassButton({required this.onPressed, required this.icon});

  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: colorScheme.surface.withValues(alpha: 0.24),
          shape: const CircleBorder(),
          child: IconButton(
            tooltip: context.l10n.close,
            onPressed: onPressed,
            icon: Icon(icon),
            color: Colors.white,
            iconSize: 24,
            constraints: const BoxConstraints(minWidth: 46, minHeight: 46),
          ),
        ),
      ),
    );
  }
}

class CameraTargetChip extends StatelessWidget {
  const CameraTargetChip({
    super.key,
    required this.value,
    this.onTap,
    required this.icon,
    this.isEnabled = true,
    this.iconColor,
    this.isPlaceholder = false,
    this.showsChevron = true,
  });

  final String value;
  final VoidCallback? onTap;
  final IconData icon;
  final bool isEnabled;
  final Color? iconColor;
  final bool isPlaceholder;
  final bool showsChevron;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Material(
          color: colorScheme.surface.withValues(alpha: 0.0),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(26),
            child: Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.32),
                  width: 0.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: colorScheme.shadow.withValues(alpha: 0.14),
                    blurRadius: 22,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 21,
                    color: isEnabled && iconColor != null
                        ? iconColor
                        : colorScheme.onSurfaceVariant.withValues(
                            alpha: isEnabled ? 0.84 : 0.4,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: isEnabled && !isPlaceholder
                            ? colorScheme.onSurface
                            : colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.5,
                              ),
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  if (isEnabled && showsChevron) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.64,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
