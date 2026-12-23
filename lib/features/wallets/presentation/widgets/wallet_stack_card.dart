import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/shared/widgets/mesh_gradient_painter.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_account_stack.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_icon_resolver.dart';

const _headerShadowInset = 10.0;

/// Shown instead of an amount that is not known, so it can't look like 0.
const noBalanceLabel = '—';

class WalletStackCard extends StatelessWidget {
  const WalletStackCard({
    super.key,
    required this.wallet,
    required this.currencyCode,
    required this.displayBalanceCents,
    required this.isExpanded,
    this.subtitle,
    this.headerAction,
    this.metadataChips = const <Widget>[],
    this.showBalanceChevron = true,
    this.showGoalProgress = true,
    this.showAnalyticsExclusionStatus = true,
    this.footer,
  });

  final WalletEntity wallet;
  final String currencyCode;

  /// Null when the balance is not known.
  final int? displayBalanceCents;
  final bool isExpanded;
  final String? subtitle;
  final Widget? headerAction;
  final List<Widget> metadataChips;
  final bool showBalanceChevron;
  final bool showGoalProgress;
  final bool showAnalyticsExclusionStatus;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final nativeCurrencyCode = wallet.currency.trim().toUpperCase();
    final symbol = resolveCurrencySymbol(
      nativeCurrencyCode.isEmpty ? currencyCode : nativeCurrencyCode,
    );
    final hasBalance = this.displayBalanceCents != null;
    final displayBalanceCents = this.displayBalanceCents ?? 0;
    final amount = displayBalanceCents / 100.0;
    final isNegative = amount < 0;
    final balanceText = hasBalance
        ? '${isNegative ? '-' : ''}$symbol${formatLocalizedNumber(context, double.parse(formatAmount(amount.abs())))}'
        : noBalanceLabel;
    final balanceSemantics = hasBalance ? null : context.l10n.noData;

    final isDebtWallet = wallet.openingBalanceCents < 0;
    final targetBalanceCents = wallet.goalAmountCents ?? 0;
    final hasPositiveDebtGoal = isDebtWallet && targetBalanceCents > 0;
    final initialDebtCents = wallet.openingBalanceCents.abs();
    final remainingDebtCents =
        displayBalanceCents < 0 ? -displayBalanceCents : 0;
    final repaidCents =
        (initialDebtCents - remainingDebtCents).clamp(0, initialDebtCents);
    final goal =
        isDebtWallet ? initialDebtCents / 100.0 : targetBalanceCents / 100.0;
    final currentProgressAmount =
        isDebtWallet ? repaidCents / 100.0 : (amount < 0 ? 0.0 : amount);
    final balanceLabel = isDebtWallet && isNegative
        ? context.l10n.walletRemainingDebt
        : isDebtWallet && hasBalance && displayBalanceCents == 0
            ? context.l10n.walletDebtPaidOff
            : context.l10n.balance;

    double progress = 0.0;
    if (isDebtWallet) {
      progress = ((displayBalanceCents - wallet.openingBalanceCents) /
              (targetBalanceCents - wallet.openingBalanceCents))
          .clamp(0.0, 1.0);
    } else if (goal > 0) {
      progress = (currentProgressAmount / goal).clamp(0.0, 1.0);
    } else if (goal == 0) {
      progress = 1.0;
    }

    final palette = colorScheme.walletPalette(
      parseWalletColor(wallet.color, colorScheme.primary),
    );

    final collapsedHeader = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        WalletLogoAvatar(
          logoUrl: wallet.logoUrl,
          icon: resolveWalletIcon(wallet.icon),
          baseColor: palette.iconForeground,
          backgroundColor: palette.iconBackground,
          backgroundGradient: palette.iconSurfaceGradient,
          rimColor: palette.iconRim,
          shadows: palette.iconShadows,
          size: 36,
          iconSize: 18,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  wallet.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.headlineText,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (wallet.isDefault) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.star_rounded,
                  size: 16,
                  color: palette.primaryText,
                ),
              ],
              if (showAnalyticsExclusionStatus) ...[
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: wallet.excludeFromAnalytics
                      ? Tooltip(
                          key: const ValueKey('analytics-excluded-icon'),
                          message: context.l10n.excludedFromAnalytics,
                          child: Icon(
                            Icons.visibility_off_rounded,
                            size: 16,
                            color: palette.secondaryText,
                            semanticLabel: context.l10n.excludedFromAnalytics,
                          ),
                        )
                      : const SizedBox.shrink(
                          key: ValueKey('analytics-included-icon'),
                        ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              balanceText,
              semanticsLabel: balanceSemantics,
              style: TextStyle(
                color: palette.headlineText,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: 0,
              ),
            ),
          ),
        ),
      ],
    );

    final expandedHeader = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          wallet.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.headlineText,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (showAnalyticsExclusionStatus &&
                          wallet.excludeFromAnalytics) ...[
                        const SizedBox(width: 12),
                        _AnalyticsExclusionBadge(palette: palette),
                      ],
                    ],
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.secondaryText,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  if (metadataChips.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: metadataChips,
                    ),
                  ],
                ],
              ),
            ),
            if (headerAction != null) ...[
              const SizedBox(width: 12),
              headerAction!,
            ],
          ],
        ),
        const SizedBox(height: 24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (wallet.isDefault)
              Container(
                height: 36,
                padding: const EdgeInsets.only(left: 4, right: 12),
                decoration: BoxDecoration(
                  color: palette.badgeBackground,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: palette.border,
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    WalletLogoAvatar(
                      logoUrl: wallet.logoUrl,
                      icon: resolveWalletIcon(wallet.icon),
                      baseColor: palette.iconForeground,
                      backgroundColor: palette.iconBackground,
                      backgroundGradient: palette.iconSurfaceGradient,
                      rimColor: palette.iconRim,
                      shadows: palette.iconShadows,
                      size: 28,
                      iconSize: 14,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.primary,
                      style: TextStyle(
                        color: palette.badgeForeground,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              )
            else
              WalletLogoAvatar(
                logoUrl: wallet.logoUrl,
                icon: resolveWalletIcon(wallet.icon),
                baseColor: palette.iconForeground,
                backgroundColor: palette.iconBackground,
                backgroundGradient: palette.iconSurfaceGradient,
                rimColor: palette.iconRim,
                shadows: palette.iconShadows,
                size: 36,
                iconSize: 18,
              ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          balanceLabel,
                          style: TextStyle(
                            color: palette.headlineText,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                        if (showBalanceChevron) ...[
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right,
                            size: 12,
                            color: palette.headlineText,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      balanceText,
                      semanticsLabel: balanceSemantics,
                      style: TextStyle(
                        color: palette.headlineText,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );

    return MonekoTextScale(
      mode: MonekoTextScaling.constrained,
      child: PhysicalShape(
        clipper: const _OrganicWalletCardClipper(),
        clipBehavior: Clip.antiAlias,
        color: palette.surface.base,
        elevation: isExpanded ? 8.0 : 4.0,
        shadowColor: palette.shadow,
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: MeshGradientPainter(
                    surface: palette.surface,
                    shape: const _OrganicWalletCardClipper(),
                    referenceHeight: WalletAccountStack.expandedHeight,
                  ),
                ),
              ),
            ),
            // AnimatedCrossFade clips to its bounds; the inset gives the
            // icon's circular shadow room so it is not cut into a square.
            Positioned(
              top: 28 - _headerShadowInset,
              left: 20 - _headerShadowInset,
              right: 20 - _headerShadowInset,
              child: AnimatedCrossFade(
                duration: const Duration(milliseconds: 300),
                crossFadeState: isExpanded
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                firstChild: Padding(
                  padding: const EdgeInsets.all(_headerShadowInset),
                  child: collapsedHeader,
                ),
                secondChild: Padding(
                  padding: const EdgeInsets.all(_headerShadowInset),
                  child: expandedHeader,
                ),
                alignment: Alignment.topCenter,
              ),
            ),
            Positioned(
              bottom: 24,
              left: 20,
              right: 20,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: isExpanded ? 1.0 : 0.0,
                child: IgnorePointer(
                  ignoring: !isExpanded,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (footer != null)
                        footer!
                      else if (showGoalProgress && hasBalance) ...[
                        if (isDebtWallet) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    hasPositiveDebtGoal
                                        ? context.l10n.walletStartingBalance
                                        : context.l10n.walletRepaid,
                                    style: TextStyle(
                                      color: palette.secondaryText,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    hasPositiveDebtGoal
                                        ? context.l10n.walletTargetBalance
                                        : context.l10n.walletInitialDebt,
                                    style: TextStyle(
                                      color: palette.secondaryText,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                        ],
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              hasPositiveDebtGoal
                                  ? '-$symbol${formatLocalizedNumber(context, double.parse(formatAmount(initialDebtCents / 100.0)))}'
                                  : '$symbol${formatLocalizedNumber(context, double.parse(formatAmount(currentProgressAmount)))}',
                              style: TextStyle(
                                color: palette.secondaryText,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '$symbol${formatLocalizedNumber(context, double.parse(formatAmount(hasPositiveDebtGoal ? targetBalanceCents / 100.0 : goal)))}',
                              style: TextStyle(
                                color: palette.secondaryText,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: TweenAnimationBuilder<double>(
                            tween:
                                Tween<double>(begin: progress, end: progress),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            curve: Curves.easeInOut,
                            builder: (context, animatedProgress, _) =>
                                ColoredBox(
                              color: palette.progressTrack,
                              child: ShaderMask(
                                shaderCallback:
                                    palette.progressGradient.createShader,
                                blendMode: BlendMode.srcIn,
                                child: LinearProgressIndicator(
                                  minHeight: 12,
                                  value: animatedProgress,
                                  semanticsLabel: isDebtWallet
                                      ? hasPositiveDebtGoal
                                          ? context.l10n.walletTargetBalance
                                          : context.l10n.walletRepaid
                                      : null,
                                  backgroundColor: palette.progressTrack
                                      .withValues(alpha: 0),
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    palette.progressFillStart,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (footer == null) const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyWalletStackCard extends StatelessWidget {
  const EmptyWalletStackCard({
    super.key,
    required this.onAddWallet,
  });

  final VoidCallback onAddWallet;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: ClipPath(
        clipper: const _OrganicWalletCardClipper(),
        child: CustomPaint(
          foregroundPainter: _OrganicWalletCardBorderPainter(
            color: colors.mutedForeground.withValues(alpha: 0.5),
            strokeWidth: 1.5,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 240),
            child: ColoredBox(
              color: colors.pocketAddSurface,
              child: AdaptiveButton.child(
                onPressed: onAddWallet,
                useNative: false,
                style: AdaptiveButtonStyle.plain,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_rounded, size: 32, color: colors.primary),
                    const SizedBox(height: 12),
                    Text(
                      context.l10n.newWallet,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      context.l10n.noWalletsYet,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.mutedForeground,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnalyticsExclusionBadge extends StatelessWidget {
  const _AnalyticsExclusionBadge({required this.palette});

  final WalletColorPalette palette;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: palette.badgeBackground,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.visibility_off_rounded,
              size: 14,
              color: palette.badgeForeground,
            ),
            const SizedBox(width: 6),
            Text(
              context.l10n.excludedFromAnalytics,
              style: TextStyle(
                color: palette.badgeForeground,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrganicWalletCardClipper extends CustomClipper<Path> {
  const _OrganicWalletCardClipper();

  @override
  Path getClip(Size size) {
    const radius = 24.0;
    const dipDepth = 16.0;
    final path = Path();

    final holeCenter = size.width * 0.50;
    final holeHalfWidth = size.width * 0.13;
    final flatBottomHalfWidth = size.width * 0.02;

    final startX = holeCenter - holeHalfWidth;
    final flatStartX = holeCenter - flatBottomHalfWidth;
    final flatEndX = holeCenter + flatBottomHalfWidth;
    final endX = holeCenter + holeHalfWidth;

    final curveWidth = flatStartX - startX;
    final cpOffset = curveWidth * 0.45;

    path.moveTo(radius, 0);
    path.lineTo(startX, 0);

    path.cubicTo(
      startX + cpOffset,
      0,
      flatStartX - cpOffset,
      dipDepth,
      flatStartX,
      dipDepth,
    );

    path.lineTo(flatEndX, dipDepth);

    path.cubicTo(
      flatEndX + cpOffset,
      dipDepth,
      endX - cpOffset,
      0,
      endX,
      0,
    );

    path.lineTo(size.width - radius, 0);
    path.quadraticBezierTo(size.width, 0, size.width, radius);
    path.lineTo(size.width, size.height - radius);
    path.quadraticBezierTo(
      size.width,
      size.height,
      size.width - radius,
      size.height,
    );
    path.lineTo(radius, size.height);
    path.quadraticBezierTo(0, size.height, 0, size.height - radius);
    path.lineTo(0, radius);
    path.quadraticBezierTo(0, 0, radius, 0);
    path.close();

    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _OrganicWalletCardBorderPainter extends CustomPainter {
  const _OrganicWalletCardBorderPainter({
    required this.color,
    required this.strokeWidth,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final path = const _OrganicWalletCardClipper().getClip(size);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _OrganicWalletCardBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}
