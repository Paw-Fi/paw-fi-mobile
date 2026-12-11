import 'dart:async';
import 'dart:math' as math;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/widgets/transaction_selection_sheet.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/ai_receipt_confirmation_provider.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';

typedef AiReceiptItem = ({ExpenseEntry entry, String space});

/// The Pocket selected for the logged expenses. The receipt names it only
/// once the server confirms the expenses were added to it.
typedef AiReceiptPocket = ({String id, String name});

void showAiTransactionReceipt(
  BuildContext context, {
  required String actorId,
  required List<AiReceiptItem> items,
  AiReceiptPocket? pocket,
  Rect? anchor,
  VoidCallback? onRemoved,
}) {
  if (items.isEmpty) return;
  final container = ProviderScope.containerOf(context, listen: false);
  bool canOpen() =>
      context.mounted &&
      container.read(authProvider).uid == actorId &&
      !container.read(appLockControllerProvider).shouldBlockApp;

  Future<void> openDetails() async {
    if (!canOpen()) return;
    final item = items.length == 1
        ? items.single
        : await showTransactionSelectionSheet<AiReceiptItem>(
            context: context,
            items: items,
            initial: items.first,
            getLabel: (item) =>
                '${_amount(context, item.entry)} · ${_category(context, item.entry)} · ${item.space}',
          );
    if (item == null || !canOpen()) return;
    ExpenseEntry? current;
    try {
      final database = container.read(localDatabaseProvider).valueOrNull ??
          await container.read(localDatabaseProvider.future);
      if (!context.mounted || !canOpen()) return;
      if (database == null) {
        AppToast.error(context, context.l10n.errorLoadingData);
        return;
      }
      current = await database.getTransactionByIdOrClientRecordId(
        item.entry.id,
        visibleOnly: true,
      );
    } catch (_) {
      if (context.mounted && canOpen()) {
        AppToast.error(context, context.l10n.errorLoadingData);
      }
      return;
    }
    if (!context.mounted || !canOpen()) return;
    if (current == null || current.userId != actorId || current.isRecurring) {
      AppToast.error(context, context.l10n.expenseNotFoundOrDeleted);
      return;
    }
    await showTransactionDetailsSheet(
      context,
      expense: current,
      recurringTransactionsById: const {},
      contact: container.read(appUserContactProvider),
    );
  }

  var removalCallback = onRemoved;
  void notifyRemoved() {
    final callback = removalCallback;
    removalCallback = null;
    callback?.call();
  }

  AppToast.showBottomContent(
      context,
      (_, dismiss) => _AiTransactionReceipt(
            actorId: actorId,
            items: items,
            pocket: pocket,
            onDismiss: dismiss,
            onDetails: openDetails,
            anchor: anchor,
            onRemoved: notifyRemoved,
          ),
      onRemoved: notifyRemoved);
}

String _amount(BuildContext context, ExpenseEntry entry) =>
    formatCurrency(entry.amount, entry.currency ?? '', context: context);

String _category(BuildContext context, ExpenseEntry entry) =>
    getCategoryTranslation(context, entry.category ?? 'uncategorized');

class _AiTransactionReceipt extends HookConsumerWidget {
  const _AiTransactionReceipt({
    required this.actorId,
    required this.items,
    required this.onDismiss,
    required this.onDetails,
    this.pocket,
    this.anchor,
    this.onRemoved,
  });

  final String actorId;
  final List<AiReceiptItem> items;
  final AiReceiptPocket? pocket;
  final VoidCallback onDismiss;
  final Future<void> Function() onDetails;
  final Rect? anchor;
  final VoidCallback? onRemoved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useEffect(
        () => () {
              final callback = onRemoved;
              if (callback != null) scheduleMicrotask(callback);
            },
        [onRemoved]);
    final ownsReceipt = ref.watch(authProvider.select((user) => user.uid)) ==
            actorId &&
        !ref.watch(
            appLockControllerProvider.select((state) => state.shouldBlockApp));
    final media = MediaQuery.of(context);
    final motion = useAnimationController();
    final closing = useRef(false);

    useEffect(() {
      if (!ownsReceipt) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (!context.mounted ||
            closing.value ||
            (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
            ref.read(authProvider).uid != actorId ||
            ref.read(appLockControllerProvider).shouldBlockApp) {
          return;
        }
        unawaited(HapticFeedback.lightImpact());
      });
      return null;
    }, const []);

    void close() {
      if (closing.value) return;
      closing.value = true;
      unawaited(motion
          .animateBack(0,
              duration: media.disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeInOutCubic)
          .then((_) => onDismiss()));
    }

    useEffect(() {
      if (!ownsReceipt) {
        WidgetsBinding.instance.addPostFrameCallback((_) => onDismiss());
        return null;
      }
      if (closing.value) return null;
      Timer? timer;
      var active = true;
      unawaited(motion
          .animateTo(1,
              duration: media.disableAnimations || motion.isCompleted
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic)
          .then((_) {
        if (active && !closing.value && !media.accessibleNavigation) {
          timer = Timer(const Duration(seconds: 9), close);
        }
      }));
      return () {
        active = false;
        timer?.cancel();
      };
    }, [ownsReceipt, media.accessibleNavigation, media.disableAnimations]);

    if (!ownsReceipt) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final single = items.length == 1 ? items.single : null;
    final spaces = items.map((item) => item.space).toSet().join(', ');
    // Pocket and wallet appear only as the server saved them.
    final confirmations = [
      for (final item in items)
        ref.watch(aiReceiptConfirmationProvider(item.entry.id)).valueOrNull,
    ];
    final pocket = this.pocket;
    final pocketConfirmations = [
      for (var i = 0; i < items.length; i++)
        if (items[i].entry.type != 'income') confirmations[i],
    ];
    final isPocketConfirmed =
        pocket != null &&
        pocketConfirmations.isNotEmpty &&
        pocketConfirmations.every(
          (confirmation) => confirmation?.pocketId == pocket.id,
        );
    final savedWalletId = single == null ? null : confirmations.single?.walletId;
    final walletName = savedWalletId == null
        ? null
        : ref
              .watch(walletsByHouseholdIdProvider(single!.entry.householdId))
              .valueOrNull
              ?.where((wallet) => wallet.id == savedWalletId)
              .map((wallet) => wallet.name.trim())
              .where((name) => name.isNotEmpty)
              .firstOrNull;
    final summary = [
      if (single != null) _category(context, single.entry),
      spaces,
      if (isPocketConfirmed) pocket.name,
      ?walletName,
    ].join(' · ');
    final summaryMotion = media.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final title = single == null
        ? '${l10n.transactions} (${items.length})'
        : _amount(context, single.entry);
    final titleStyle = WidgetTextStyles.roundedNumber(theme,
        baseStyle: theme.textTheme.titleMedium?.copyWith(
          color: scheme.foreground,
          fontWeight: FontWeight.w700,
        ));
    final secondaryStyle =
        theme.textTheme.bodySmall?.copyWith(color: scheme.mutedForeground);

    final anchor = this.anchor;
    final fallbackBottom =
        12.0 + math.max(media.viewInsets.bottom, media.padding.bottom + 72);
    final width = math.min(480.0, math.max(1.0, media.size.width - 32));
    final alignment = anchor == null || anchor.center.dx >= media.size.width / 2
        ? Alignment.bottomRight
        : Alignment.bottomLeft;
    return Positioned(
      left: 16,
      right: 16,
      bottom: anchor == null
          ? fallbackBottom
          : math.max(
              media.viewInsets.bottom + 12,
              (media.size.height - anchor.bottom)
                  .clamp(media.padding.bottom + 8, fallbackBottom)
                  .toDouble()),
      child: Align(
        alignment: anchor == null ? Alignment.center : alignment,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ScaleTransition(
            alignment: alignment,
            scale: motion.drive(Tween(
                begin: anchor == null || media.disableAnimations
                    ? 1.0
                    : (anchor.width / width).clamp(.12, 1).toDouble(),
                end: 1.0)),
            child: FadeTransition(
              opacity: motion,
              child: SlideTransition(
                position: motion.drive(
                    Tween(begin: const Offset(0, .18), end: Offset.zero)),
                child: Material(
                  elevation: 8,
                  color: scheme.sheetBackground,
                  shadowColor: scheme.homeCardShadow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                    side: BorderSide(color: scheme.sheetBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final showActionLabel = constraints.maxWidth >= 330 &&
                            media.textScaler.scale(14) <= 17;
                        return Row(children: [
                          if (single != null) ...[
                            _ReceiptIcon(entry: single.entry),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              label:
                                  '${l10n.loggedSuccessfully}. $title. $summary',
                              excludeSemantics: true,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text.rich(
                                    TextSpan(text: title, children: [
                                      TextSpan(
                                        text: '  ${l10n.saved}',
                                        style: secondaryStyle,
                                      ),
                                    ]),
                                    style: titleStyle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  AnimatedSize(
                                    duration: summaryMotion,
                                    curve: Curves.easeOutCubic,
                                    alignment: AlignmentDirectional.topStart,
                                    child: AnimatedSwitcher(
                                      duration: summaryMotion,
                                      layoutBuilder: (current, previous) =>
                                          Stack(
                                            alignment:
                                                AlignmentDirectional.topStart,
                                            children: [
                                              ...previous,
                                              ?current,
                                            ],
                                          ),
                                      child: Text(summary,
                                          key: ValueKey(summary),
                                          maxLines: showActionLabel ? 1 : 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: secondaryStyle),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Tooltip(
                            message: l10n.viewDetails,
                            excludeFromSemantics: showActionLabel,
                            child: AdaptiveButton.child(
                              useNative: false,
                              style: AdaptiveButtonStyle.plain,
                              minSize: const Size(48, 48),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              onPressed: () {
                                if (closing.value) return;
                                close();
                                unawaited(onDetails());
                              },
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (showActionLabel)
                                      ConstrainedBox(
                                        constraints:
                                            const BoxConstraints(maxWidth: 96),
                                        child: Text(l10n.viewDetails,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                    const Icon(Icons.chevron_right_rounded,
                                        size: 20),
                                  ]),
                            ),
                          ),
                          IconButton(
                              tooltip: l10n.close,
                              onPressed: close,
                              icon: const Icon(Icons.close_rounded, size: 18)),
                        ]);
                      },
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

class _ReceiptIcon extends StatelessWidget {
  const _ReceiptIcon({required this.entry});

  final ExpenseEntry entry;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: 38,
          child: MerchantLogo(
            merchantId: entry.merchantId,
            domain: entry.merchantDomain,
            logoUrl: entry.merchantLogoUrl,
            merchantStructuredName: entry.merchantStructuredName,
            merchantName: entry.merchant,
            fallback: Center(
              child: buildCategoryIcon(
                entry.category ?? 'uncategorized',
                savedIconKey: entry.categoryIconKey,
                size: 32,
              ),
            ),
          ),
        ),
      );
}
