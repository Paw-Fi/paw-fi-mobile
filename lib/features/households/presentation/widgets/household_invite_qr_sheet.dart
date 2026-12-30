import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';

const _fileName = 'Moneko-invite-QR.png';
const _mimeType = 'image/png';

enum _QrExportAction { download, share }

final _qrExportActionProvider = StateProvider.autoDispose
    .family<_QrExportAction?, Object>((ref, sheet) => null);

Future<void> showHouseholdInviteQr(
  BuildContext context, {
  required String url,
  required String userId,
  DateTime? expiresAt,
}) async {
  if (userId.isEmpty || url.isEmpty) return;
  if (expiresAt != null && !expiresAt.isAfter(DateTime.now())) {
    AppToast.error(context, context.l10n.expired);
    return;
  }

  final painter = _InviteQrPainter(
    QrImage(
      QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M),
    ),
  );
  final sheet = Object();
  await MonekoBottomSheet.show<void>(
    context: context,
    title: context.l10n.invitationQrCode,
    isScrollControlled: true,
    onCloseWithContext: (sheetContext) => Navigator.of(sheetContext).pop(),
    builder: (_) => _HouseholdInviteQrSheet(
      painter: painter,
      userId: userId,
      expiresAt: expiresAt,
      sheet: sheet,
    ),
  );
}

class _HouseholdInviteQrSheet extends ConsumerWidget {
  const _HouseholdInviteQrSheet({
    required this.painter,
    required this.userId,
    required this.expiresAt,
    required this.sheet,
  });

  final _InviteQrPainter painter;
  final String userId;
  final DateTime? expiresAt;
  final Object sheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(currentUserIdProvider) != userId) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final activeAction = ref.watch(_qrExportActionProvider(sheet));

    Widget actionIcon(_QrExportAction action, IconData icon) =>
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: activeAction == action
              ? SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: action == _QrExportAction.share
                        ? scheme.primaryForeground
                        : scheme.primary,
                  ),
                )
              : Icon(icon, size: 18),
        );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.sheetElementBackground,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: scheme.sheetBorder),
                  ),
                  child: Column(
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 248),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Semantics(
                              image: true,
                              label: l10n.invitationQrCode,
                              child: CustomPaint(painter: painter),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Image.asset(
                            'lib/assets/mascots/moneko-cheering.webp',
                            width: 52,
                            height: 52,
                            excludeFromSemantics: true,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              l10n.invitationQrScanHint,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                PrimaryAdaptiveButton(
                  compact: true,
                  onPressed: activeAction == null
                      ? () => _export(context, ref, _QrExportAction.share)
                      : null,
                  prefixIcon: actionIcon(
                    _QrExportAction.share,
                    Icons.ios_share,
                  ),
                  child: Text(l10n.shareInvitationQr),
                ),
                const SizedBox(height: 8),
                PrimaryAdaptiveButton.outlined(
                  compact: true,
                  onPressed: activeAction == null
                      ? () => _export(context, ref, _QrExportAction.download)
                      : null,
                  prefixIcon: actionIcon(
                    _QrExportAction.download,
                    Icons.download_rounded,
                  ),
                  child: Text(l10n.downloadInvitationQr),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    _QrExportAction action,
  ) async {
    final route = ModalRoute.of(context);
    bool isActive() =>
        (route?.isCurrent ?? false) &&
        ref.read(currentUserIdProvider) == userId;

    bool canExport() {
      if (!isActive()) return false;
      final expiry = expiresAt;
      if (expiry == null || expiry.isAfter(DateTime.now())) return true;
      AppToast.error(context, context.l10n.expired);
      return false;
    }

    final provider = _qrExportActionProvider(sheet);
    if (!canExport() || ref.read(provider) != null) return;
    ref.read(provider.notifier).state = action;
    try {
      final png = await painter.toPng();
      if (!context.mounted || !canExport()) return;
      if (action == _QrExportAction.download) {
        final saved = await FilePickerPlatform.instance.saveFile(
          fileName: _fileName,
          bytes: png,
          mimeType: _mimeType,
        );
        if (saved != null && context.mounted && isActive()) {
          AppToast.success(context, context.l10n.invitationQrSaved);
        }
      } else {
        final box = context.findRenderObject() as RenderBox;
        await Share.shareXFiles(
          [XFile.fromData(png, mimeType: _mimeType)],
          fileNameOverrides: const [_fileName],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        );
      }
    } catch (_) {
      if (context.mounted && isActive()) {
        AppToast.error(context, context.l10n.invitationQrExportFailed);
      }
    } finally {
      if (context.mounted) ref.read(provider.notifier).state = null;
    }
  }
}

class _InviteQrPainter extends CustomPainter {
  const _InviteQrPainter(this.image);

  final QrImage image;
  static const _quietZone = 4;
  int get _modulesWithBorder => image.moduleCount + 2 * _quietZone;

  @override
  void paint(Canvas canvas, Size size) {
    final moduleSize = size.shortestSide / _modulesWithBorder;
    canvas.drawRect(Offset.zero & size, Paint()..color = AppTheme.lightCardBg);
    final ink = Paint()
      ..color = AppTheme.lightForeground
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (image.isDark(row, column)) {
          canvas.drawRect(
            Rect.fromLTWH(
              (column + _quietZone) * moduleSize,
              (row + _quietZone) * moduleSize,
              moduleSize,
              moduleSize,
            ),
            ink,
          );
        }
      }
    }
  }

  Future<Uint8List> toPng() async {
    // Export whole pixels per module so the saved image has crisp edges.
    final dimension = _modulesWithBorder * (1024 ~/ _modulesWithBorder);
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder), Size.square(dimension.toDouble()));
    final picture = recorder.endRecording();
    try {
      final raster = await picture.toImage(dimension, dimension);
      try {
        final png = await raster.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('Could not encode invitation QR');
        return Uint8List.sublistView(png);
      } finally {
        raster.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  @override
  bool shouldRepaint(_InviteQrPainter oldDelegate) =>
      oldDelegate.image != image;
}
