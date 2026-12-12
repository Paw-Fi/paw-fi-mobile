import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'dart:async';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/issue_report.dart';

enum AppToastType { info, success, warning, error }

/// AppToast
///
/// Unified toast/notification utility using Overlay for guaranteed top-level display.
///
/// - Uses Overlay to ensure toasts appear above ALL content including bottom sheets
/// - Appears at the top of the screen with slide-in animation
/// - Automatically dismisses after duration
/// - Prefer `AppToast.info/success/warning/error()` over manual implementations
class AppToast {
  static OverlayEntry? _currentToast;
  static VoidCallback? _onBottomContentRemoved;
  static Timer? _dismissTimer;
  static ScaffoldMessengerState? _currentMessengerBanner;

  static Color _getColorForType(AppToastType type, BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    switch (type) {
      case AppToastType.success:
        return colorScheme.success;
      case AppToastType.warning:
        return colorScheme.warning;
      case AppToastType.error:
        return colorScheme.destructive;
      case AppToastType.info:
        return colorScheme.info;
    }
  }

  static IconData _getIconForType(AppToastType type) {
    switch (type) {
      case AppToastType.success:
        return Icons.check_circle_rounded;
      case AppToastType.warning:
        return Icons.warning_rounded;
      case AppToastType.error:
        return Icons.error_rounded;
      case AppToastType.info:
        return Icons.info_rounded;
    }
  }

  static void show(
    BuildContext context,
    String message, {
    AppToastType type = AppToastType.info,
    Duration duration = const Duration(seconds: 3),
    Object? originalError,
    String? originalActorId,
    StackTrace? stackTrace,
    Map<String, dynamic> diagnostics = const {},
    String? actionLabel,
    VoidCallback? onPressed,
    bool offerReport = true,
  }) {
    final safeMessage = sanitizeUtf16(_normalizeTechnicalToastMessage(message));
    // Dismiss any existing toast
    _dismissCurrentToast();

    final effectiveContext = _findUsableContext(context);
    if (effectiveContext == null) {
      return;
    }
    final report = type == AppToastType.error && offerReport
        ? IssueReport.capture(
            effectiveContext,
            message,
            originalError: originalError,
            originalActorId: originalActorId,
            stackTrace: stackTrace,
            displayedMessage: safeMessage,
            diagnostics: diagnostics,
          )
        : null;
    final actions = _ToastActions(
      report: report,
      actionLabel: actionLabel,
      onPressed: onPressed,
    );

    // Try to resolve an overlay for the provided context. Using maybeOf avoids
    // a crash when the context does not have an Overlay ancestor (e.g. using a
    // navigatorKey context).
    final overlay = _resolveOverlayState(effectiveContext);
    if (overlay == null) {
      // Fallback to a MaterialBanner at the top of the Scaffold when no overlay
      // is available. This keeps user-visible feedback instead of silently
      // dropping the toast (common during cold start/deep links).
      _showMaterialBannerFallback(
        effectiveContext,
        safeMessage,
        type,
        duration,
        actions,
      );
      return;
    }

    // Create overlay entry with animation
    final entry = OverlayEntry(
      builder: (context) =>
          _ToastWidget(message: safeMessage, type: type, actions: actions),
    );

    _currentToast = entry;

    overlay.insert(entry);

    // Auto-dismiss after duration
    if (report == null ||
        !(MediaQuery.maybeOf(effectiveContext)?.accessibleNavigation ??
            false)) {
      _dismissTimer = Timer(duration, _dismissCurrentToast);
    }
  }

  static void _dismissCurrentToast() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _currentToast?.remove();
    _currentToast = null;
    final onRemoved = _onBottomContentRemoved;
    _onBottomContentRemoved = null;
    if (onRemoved != null) scheduleMicrotask(onRemoved);
    _currentMessengerBanner?.hideCurrentMaterialBanner();
    _currentMessengerBanner = null;
  }

  /// Uses the same overlay slot as errors so a failure can replace a receipt.
  static void showBottomContent(
    BuildContext context,
    Widget Function(BuildContext, VoidCallback) builder, {
    VoidCallback? onRemoved,
  }) {
    if (!context.mounted) {
      onRemoved?.call();
      return;
    }
    final overlay = _resolveOverlayState(context);
    if (overlay == null) {
      onRemoved?.call();
      return;
    }
    _dismissCurrentToast();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) {
        return builder(context, () {
          if (identical(_currentToast, entry)) _dismissCurrentToast();
        });
      },
    );
    _currentToast = entry;
    _onBottomContentRemoved = onRemoved;
    overlay.insert(entry);
  }

  /// Show a toast with an action button (e.g., Retry)
  static void action(
    BuildContext context,
    String message, {
    required String actionLabel,
    required VoidCallback onPressed,
    AppToastType type = AppToastType.info,
    Duration duration = const Duration(seconds: 4),
    Object? originalError,
    String? originalActorId,
    StackTrace? stackTrace,
    Map<String, dynamic> diagnostics = const {},
  }) {
    show(
      context,
      message,
      type: type,
      duration: duration,
      actionLabel: actionLabel,
      onPressed: onPressed,
      originalError: originalError,
      originalActorId: originalActorId,
      stackTrace: stackTrace,
      diagnostics: diagnostics,
    );
  }

  static void info(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 7),
  }) => show(context, message, type: AppToastType.info, duration: duration);

  static void success(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 5),
  }) => show(context, message, type: AppToastType.success, duration: duration);

  static void warning(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 7),
  }) => show(context, message, type: AppToastType.warning, duration: duration);

  static void error(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 7),
    Object? originalError,
    String? originalActorId,
    StackTrace? stackTrace,
    Map<String, dynamic> diagnostics = const {},
    bool offerReport = true,
  }) => show(
    context,
    message,
    type: AppToastType.error,
    duration: duration,
    originalError: originalError,
    originalActorId: originalActorId,
    stackTrace: stackTrace,
    diagnostics: diagnostics,
    offerReport: offerReport,
  );

  static String _normalizeTechnicalToastMessage(String message) {
    final lowered = message.toLowerCase();
    final looksTechnical =
        lowered.contains('functionexception') ||
        lowered.contains('postgrestexception') ||
        lowered.contains('exception:') ||
        lowered.contains('pgrst') ||
        lowered.contains('[object object]') ||
        lowered.contains('status:') ||
        lowered.contains('details:') ||
        lowered.contains('http ') ||
        lowered.contains('api key') ||
        lowered.contains('generativelanguage.googleapis.com') ||
        lowered.contains('aiplatform.googleapis.com') ||
        lowered.contains('googlegenerativeai') ||
        lowered.contains('vertex ai') ||
        lowered.contains('schema cache') ||
        lowered.contains('failed to execute') ||
        (message.contains('{') && message.contains('}'));

    if (!looksTechnical) {
      return message;
    }

    return ErrorHandler.getUserFriendlyMessage(message);
  }

  /// Safely resolve an [OverlayState] for the provided [context].
  ///
  /// - Uses [Overlay.maybeOf] to avoid throwing when there is no ancestor
  ///   overlay.
  /// - Falls back to the nearest navigator overlay (covers navigatorKey
  ///   contexts used by deep links and background callbacks).
  static OverlayState? _resolveOverlayState(BuildContext context) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay != null) return overlay;

    return Navigator.maybeOf(context, rootNavigator: true)?.overlay;
  }

  static BuildContext? _findUsableContext(BuildContext context) {
    if (context.mounted) return context;

    final rootContext = WidgetsBinding.instance.rootElement;
    if (rootContext != null && rootContext.mounted) return rootContext;

    return null;
  }

  static bool _hasMaterialLocalizations(BuildContext context) {
    // Use `Localizations.of` for backwards compatibility with Flutter SDKs
    // where `maybeOf` is not available.
    return Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        ) !=
        null;
  }

  /// Fallback to a MaterialBanner at the top of the screen when no overlay is
  /// available (e.g. navigatorKey context during app cold start/deep link).
  static void _showMaterialBannerFallback(
    BuildContext context,
    String message,
    AppToastType type,
    Duration duration,
    Widget actions,
  ) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !_hasMaterialLocalizations(context)) {
      return;
    }

    final scheme = Theme.of(context).colorScheme;
    final color = switch (type) {
      AppToastType.error => scheme.errorSurface,
      AppToastType.warning => scheme.warningSurface,
      AppToastType.success => scheme.successSurface,
      AppToastType.info => scheme.infoSurface,
    };
    final foreground = scheme.foreground;
    final icon = _getIconForType(type);

    _currentMessengerBanner = messenger;
    messenger.hideCurrentMaterialBanner();
    messenger.showMaterialBanner(
      MaterialBanner(
        elevation: 0,
        backgroundColor: color,
        leading: Icon(icon, color: _getColorForType(type, context)),
        content: Text(
          message,
          style: TextStyle(color: foreground, fontWeight: FontWeight.w500),
        ),
        actions: [
          actions,
          if (type != AppToastType.error)
            TextButton(
              onPressed: _dismissCurrentToast,
              child: Text(context.l10n.dismiss),
            ),
        ],
        forceActionsBelow: true,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    );

    if (type != AppToastType.error ||
        !(MediaQuery.maybeOf(context)?.accessibleNavigation ?? false)) {
      _dismissTimer = Timer(duration, _dismissCurrentToast);
    }
  }
}

/// Internal widget for toast display with animation
class _ToastWidget extends StatefulWidget {
  final String message;
  final AppToastType type;
  final Widget actions;

  const _ToastWidget({
    required this.message,
    required this.type,
    required this.actions,
  });

  @override
  State<_ToastWidget> createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeIn));

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleDismiss() {
    AppToast._dismissCurrentToast();
  }

  (Color bg, Color border, Color icon, IconData iconData) _getThemeProps(
    ColorScheme scheme,
  ) {
    switch (widget.type) {
      case AppToastType.success:
        return (
          scheme.successSurface,
          scheme.successBorder,
          scheme.success,
          Icons.check_circle_rounded,
        );
      case AppToastType.warning:
        return (
          scheme.warningSurface,
          scheme.warningBorder,
          scheme.warning,
          Icons.warning_rounded,
        );
      case AppToastType.error:
        return (
          scheme.errorSurface,
          scheme.errorBorder,
          scheme.destructive,
          Icons.error_rounded,
        );
      case AppToastType.info:
        return (
          scheme.infoSurface,
          scheme.infoBorder,
          scheme.info,
          Icons.info_rounded,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bgColor, borderColor, iconColor, iconData) = _getThemeProps(scheme);

    // Determine shadow opacity based on brightness
    final shadowOpacity = scheme.brightness == Brightness.dark ? 0.3 : 0.08;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SlideTransition(
        position: _slideAnimation,
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: Dismissible(
            key: const Key('toast_dismissible'),
            direction: DismissDirection.up,
            onDismissed: (direction) {
              _handleDismiss();
            },
            child: Material(
              color: scheme.surface.withValues(alpha: 0),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: 600,
                        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
                      ),
                      child: SingleChildScrollView(
                        child: Container(
                          decoration: BoxDecoration(
                            color: bgColor,
                            border: Border.all(color: borderColor),
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: scheme.shadow.withValues(
                                  alpha: shadowOpacity,
                                ),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                                spreadRadius: 0,
                              ),
                            ],
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(iconData, color: iconColor, size: 24),
                                    const SizedBox(width: 12),
                                    Flexible(
                                      child: Text(
                                        widget.message,
                                        style: TextStyle(
                                          color: scheme.foreground,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          height: 1.2,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                widget.actions,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToastActions extends StatelessWidget {
  const _ToastActions({this.report, this.actionLabel, this.onPressed});

  final IssueReport? report;
  final String? actionLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    Widget content(IssueReportState? state) {
      final l10n = context.l10n;
      final feedback = switch (state) {
        IssueReportState.sending => l10n.issueReportSending,
        IssueReportState.sent => l10n.issueReportSent,
        IssueReportState.failed => l10n.issueReportFailed,
        _ => null,
      };
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (feedback != null)
            Semantics(
              liveRegion: true,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 180),
                child: Text(feedback),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              if (actionLabel != null && onPressed != null)
                TextButton(
                  onPressed: () {
                    // Remove only this notification before Retry can show a new one.
                    AppToast._dismissCurrentToast();
                    onPressed!();
                  },
                  child: Text(actionLabel!),
                ),
              if (report != null)
                TextButton(
                  onPressed: report!.canSend
                      ? () {
                          AppToast._dismissTimer?.cancel();
                          unawaited(report!.send());
                        }
                      : null,
                  child: Text(l10n.reportIssue),
                ),
              if (report != null || actionLabel != null)
                TextButton(
                  onPressed: AppToast._dismissCurrentToast,
                  child: Text(l10n.dismiss),
                ),
            ],
          ),
        ],
      );
    }

    if (report == null) return content(null);
    return ValueListenableBuilder<IssueReportState>(
      valueListenable: report!,
      builder: (context, state, _) => content(state),
    );
  }
}
