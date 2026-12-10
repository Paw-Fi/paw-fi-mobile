import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';

enum HomeAiEntryAction {
  textAudio('text_audio'),
  camera('camera'),
  files('files'),
  manual('manual');

  const HomeAiEntryAction(this.iconName);

  final String iconName;
}

class HomeAiEntryMenuController {
  _HomeAiEntryMenuState? _menu;

  void open() {
    final menu = _menu;
    if (menu != null && !menu._overlay.isShowing) menu._openMenu();
  }

  bool closeIfOpen() {
    final menu = _menu;
    if (menu == null || !menu._overlay.isShowing) return false;
    menu._requestClose();
    return true;
  }
}

/// A same-route menu so the shell's native tab bar stays visible and usable.
class HomeAiEntryMenu extends StatefulWidget {
  const HomeAiEntryMenu({
    super.key,
    required this.controller,
    required this.onSelected,
    required this.builder,
  });

  final HomeAiEntryMenuController controller;
  final ValueChanged<HomeAiEntryAction> onSelected;
  final Widget Function(VoidCallback toggleMenu) builder;

  @override
  State<HomeAiEntryMenu> createState() => _HomeAiEntryMenuState();
}

class _HomeAiEntryMenuState extends State<HomeAiEntryMenu>
    with SingleTickerProviderStateMixin {
  final _overlay = OverlayPortalController();
  final _tapRegionGroup = Object();
  final _expanded = ValueNotifier(false);
  late final AnimationController _animation;
  LocalHistoryEntry? _historyEntry;
  HomeAiEntryAction? _selection;
  Size? _viewportSize;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.controller._menu = this;
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 150),
    );
  }

  @override
  void didUpdateWidget(HomeAiEntryMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._menu = null;
      widget.controller._menu = this;
    }
  }

  void _toggleMenu() {
    if (_overlay.isShowing) {
      _requestClose();
      return;
    }
    _openMenu();
  }

  void _openMenu() {
    _overlay.show();
    _expanded.value = true;
    final route = ModalRoute.of(context);
    if (route != null) {
      final entry = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          if (_historyEntry == null) return;
          _historyEntry = null;
          _requestClose();
        },
      );
      _historyEntry = entry;
      route.addLocalHistoryEntry(entry);
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
    } else {
      _animation.forward(from: 0);
    }
  }

  void _requestClose() {
    if (!_overlay.isShowing || _closing) return;
    _closing = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _hideMenu();
    } else {
      _animation.reverse().then((_) {
        if (mounted) _hideMenu();
      });
    }
  }

  void _removeHistoryEntry() {
    final entry = _historyEntry;
    _historyEntry = null;
    entry?.remove();
  }

  void _hideMenu() {
    _overlay.hide();
    _expanded.value = false;
    _removeHistoryEntry();
    final selection = _selection;
    _selection = null;
    _closing = false;
    if (selection != null && ModalRoute.of(context)?.isCurrent != false) {
      widget.onSelected(selection);
    }
  }

  void _select(HomeAiEntryAction action) {
    if (_closing || !_overlay.isShowing) return;
    _selection = action;
    _requestClose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewportSize = MediaQuery.sizeOf(context);
    final resized = _viewportSize != null && viewportSize != _viewportSize;
    _viewportSize = viewportSize;
    if ((ModalRoute.isCurrentOf(context) == false || resized) &&
        _overlay.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _requestClose();
      });
    }
  }

  @override
  void dispose() {
    if (identical(widget.controller._menu, this)) {
      widget.controller._menu = null;
    }
    _removeHistoryEntry();
    _expanded.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        },
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _overlay,
          overlayChildBuilder: _buildOverlay,
          child: TapRegion(
            groupId: _tapRegionGroup,
            child: ValueListenableBuilder<bool>(
              valueListenable: _expanded,
              builder: (_, expanded, child) =>
                  Semantics(expanded: expanded, child: child),
              child: widget.builder(_toggleMenu),
            ),
          ),
        ),
      );

  Widget _buildOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    const gap = 8.0;
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final padding = MediaQuery.viewPaddingOf(context);
    final leftLimit = padding.left + gap;
    final rightLimit =
        math.max(leftLimit, info.overlaySize.width - padding.right - gap);
    final width = math.min(216.0, rightLimit - leftLimit);
    final left = anchor.right.clamp(leftLimit + width, rightLimit) - width;
    final topLimit = padding.top + gap;
    // Keep the last row nearest the trigger; extra height grows upward.
    final bottomEdge = math.min(
        anchor.top - gap, info.overlaySize.height - padding.bottom - gap);
    final animation = _animation.drive(CurveTween(curve: Curves.easeOutCubic));

    return Positioned(
      left: left,
      bottom: info.overlaySize.height - bottomEdge,
      width: width,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: math.max(0, bottomEdge - topLimit)),
        child: TapRegion(
          groupId: _tapRegionGroup,
          onTapOutside: (_) => _requestClose(),
          child: FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              alignment: Alignment.bottomRight,
              scale: animation.drive(Tween(begin: 0.97, end: 1.0)),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape):
                      _requestClose,
                },
                child:
                    FocusScope(child: _HomeAiEntryPanel(onSelected: _select)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeAiEntryPanel extends StatelessWidget {
  const _HomeAiEntryPanel({required this.onSelected});

  final ValueChanged<HomeAiEntryAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final labels = {
      HomeAiEntryAction.textAudio: l10n.textAudio,
      HomeAiEntryAction.camera: l10n.takePhoto,
      HomeAiEntryAction.files: l10n.files,
      HomeAiEntryAction.manual: l10n.manualInputQuickActionLabel,
    };

    return Semantics(
      container: true,
      label: l10n.homeFabTourTitle,
      child: Material(
        color: colors.sheetBackground,
        surfaceTintColor: colors.surface.withValues(alpha: 0),
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.sheetBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final entry in labels.entries) ...[
                if (entry.key == HomeAiEntryAction.manual) const Divider(),
                MenuItemButton(
                  autofocus: entry.key == HomeAiEntryAction.textAudio,
                  closeOnActivate: false,
                  overflowAxis: Axis.vertical,
                  onPressed: () => onSelected(entry.key),
                  style: MenuItemButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    visualDensity: VisualDensity.standard,
                    foregroundColor: colors.onSurface,
                    textStyle: theme.textTheme.bodyMedium,
                  ),
                  leadingIcon: SvgPicture.asset(
                    'lib/assets/images/navigation/entry_${entry.key.iconName}.svg',
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(
                        colors.mutedForeground, BlendMode.srcIn),
                    excludeFromSemantics: true,
                  ),
                  child: Text(entry.value),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
