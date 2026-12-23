import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/subscription/plan_access.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/utils/sub_page_top_padding.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/widgets/auto_split_toggle_tile.dart';
import 'package:moneko/features/households/presentation/widgets/create_household_form_content.dart';
import 'package:moneko/features/households/presentation/pages/invite_members_page.dart';
import 'package:moneko/features/households/presentation/utils/household_creation_utils.dart';
import 'package:moneko/features/households/presentation/widgets/space_visibility_selector_card.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/shared_subscription_seats_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

Future<void> activateCreatedSpaceBeforeClosing({
  required String householdId,
  required Future<void> Function(String householdId) selectHousehold,
  required VoidCallback setHouseholdMode,
  required VoidCallback closeCreationPage,
}) async {
  await selectHousehold(householdId);
  setHouseholdMode();
  closeCreationPage();
}

/// Single unified page to create either a Private Space or a Group Space (Household).
class CreateSpacePage extends ConsumerStatefulWidget {
  const CreateSpacePage({
    super.key,
    this.initialName,
    this.fromOnboarding = false,
    this.initialIsSharedSpace,
  });

  final String? initialName;
  final bool fromOnboarding;

  /// When null, defaults to shared space (true).
  final bool? initialIsSharedSpace;

  @override
  ConsumerState<CreateSpacePage> createState() => _CreateSpacePageState();
}

class _CreateSpacePageState extends ConsumerState<CreateSpacePage> {
  // Mode Selection: true = Shared Space, false = Private Space
  bool _isSharedSpace = true;
  bool _autoSplitEnabled = true;

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;

  // State Variables
  String? _selectedCurrency;
  String? _selectedImageUrl;
  File? _selectedImageFile;
  bool _isCreating = false;
  bool _isUploadingImage = false;
  bool _isCheckingSpaceLimit = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);

    _isSharedSpace = widget.initialIsSharedSpace ?? true;

    if (widget.fromOnboarding &&
        widget.initialName != null &&
        widget.initialName!.isNotEmpty) {
      _isSharedSpace = true;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadInitialData();
    });
  }

  void _loadInitialData() {
    // 1. Load cover images
    final coverImagesAsync = ref.read(coverImagesProvider);
    coverImagesAsync.whenData((images) {
      if (images.isNotEmpty && mounted) {
        setState(() {
          _selectedImageUrl = images[0];
        });
      }
    });

    // 2. Set currency silently
    final homeFilter = ref.read(homeFilterProvider);
    final selectedFromHome = homeFilter.selectedCurrency?.toUpperCase();
    if (selectedFromHome != null && isSupportedCurrencyCode(selectedFromHome)) {
      setState(() => _selectedCurrency = selectedFromHome);
    } else {
      final analytics = ref.read(analyticsProvider);
      final preferred = analytics.preferredCurrency?.toUpperCase();
      if (preferred != null && isSupportedCurrencyCode(preferred)) {
        setState(() => _selectedCurrency = preferred);
      } else {
        setState(() => _selectedCurrency = 'USD');
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _selectedImageFile?.delete().catchError((e) {
      return _selectedImageFile!;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLoading = _isCreating || _isUploadingImage || _isCheckingSpaceLimit;
    final currentUserId = ref.watch(currentUserIdProvider);
    if (currentUserId != null) {
      ref.watch(userHouseholdsProvider(currentUserId));
    }

    // Use the theme background for an airy, unified surface.
    final backgroundColor = colorScheme.appBackground;

    return StatusBarOverlayRegion(
        child: AdaptiveScaffold(
      appBar: AdaptiveAppBar(
        title: context.l10n.createSpace,
      ),
      body: Container(
        color: backgroundColor,
        child: SafeArea(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusScope.of(context).unfocus(),
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.only(
                      top: getSubPageTopPadding(context),
                      left: 24,
                      right: 24,
                      bottom: 120, // Space for bottom bar
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          CreateHouseholdFormContent(
                            nameController: _nameController,
                            selectedImageUrl: _selectedImageUrl,
                            selectedImageFile: _selectedImageFile,
                            isLoading: isLoading,
                            onImageSelected: (imageUrl, imageFile) {
                              if (!mounted) return;
                              setState(() {
                                _selectedImageUrl = imageUrl;
                                _selectedImageFile = imageFile;
                              });
                            },
                          ),

                          const SizedBox(height: 36),

                          SpaceVisibilitySelectorCard(
                            isSharedSpace: _isSharedSpace,
                            enabled: !isLoading,
                            forCreation: true,
                            onChanged: _handleSpaceVisibilityChanged,
                            sharedSettings: _SharedSpaceDisclosure(
                              visible: _isSharedSpace,
                              child: AutoSplitToggleTile(
                                compact: true,
                                value: _autoSplitEnabled,
                                enabled: !isLoading,
                                onChanged: _handleAutoSplitToggle,
                              ),
                            ),
                          ),
                          _SharedSpaceDisclosure(
                            visible: _isSharedSpace,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
                              child: _SharedSubscriptionDetails(
                                userId: currentUserId,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _buildBottomBar(colorScheme, isLoading),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  Widget _buildBottomBar(ColorScheme colorScheme, bool isLoading) {
    final scaffoldBackgroundColor = Theme.of(context).scaffoldBackgroundColor;

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      decoration: BoxDecoration(
        // Floating effect via gradient fade or just subtle background
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            scaffoldBackgroundColor.withValues(alpha: 0.0),
            scaffoldBackgroundColor.withValues(alpha: 0.8),
            scaffoldBackgroundColor,
          ],
          stops: const [0.0, 0.4, 1.0],
        ),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: 56,
            maxHeight: MediaQuery.textScalerOf(context).scale(16) > 20
                ? double.infinity
                : 56,
          ),
          child: PrimaryAdaptiveButton(
            onPressed: isLoading ? null : _handleCreation,
            child: isLoading
                ? const CircularProgressIndicator.adaptive()
                : Text(
                    _isSharedSpace
                        ? context.l10n.continueButton
                        : context.l10n.createPrivateSpace,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                      letterSpacing: -0.3,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleCreation() async {
    if (_isCheckingSpaceLimit) return;
    setState(() => _isCheckingSpaceLimit = true);
    final limitReached = await _isFreeSpaceLimitReached(_isSharedSpace);
    if (!mounted) return;
    setState(() => _isCheckingSpaceLimit = false);

    if (limitReached) {
      await PlusLockedSheet.show(
        context,
        highlightedFeature: PlusFeature.spaceCreation,
      );
      return;
    }
    if (!_formKey.currentState!.validate()) {
      AppToast.error(context, context.l10n.pleaseEnterValidSpaceName);
      return;
    }
    if (_selectedCurrency == null ||
        !isSupportedCurrencyCode(_selectedCurrency)) {
      AppToast.error(context, context.l10n.pleaseSelectValidCurrency);
      return;
    }

    if (!mounted) return;
    setState(() => _isCreating = true);

    try {
      final container = ProviderScope.containerOf(context, listen: false);
      final userId = container.read(currentUserIdProvider);
      if (userId == null) throw Exception('User not authenticated');

      final name = _nameController.text.trim();
      String? imageUrl = _selectedImageUrl;

      if (_selectedImageFile != null) {
        if (!mounted) return;
        setState(() => _isUploadingImage = true);

        imageUrl = await HouseholdCreationUtils.uploadImageWithRetry(
            _selectedImageFile!, userId);

        if (!mounted) return;
        setState(() => _isUploadingImage = false);
      }

      late final Household createdHousehold;
      try {
        if (container.read(currentUserIdProvider) != userId) return;
        createdHousehold =
            await ref.read(householdRepositoryProvider).createHousehold(
                  name: name,
                  currency: _selectedCurrency!,
                  coverImageUrl: imageUrl,
                  isPortfolio: !_isSharedSpace,
                  autoSplitEnabled: _isSharedSpace ? _autoSplitEnabled : null,
                );
        if (container.read(currentUserIdProvider) != userId) return;
        container
            .read(userHouseholdsProvider(userId).notifier)
            .addOrReplaceHousehold(createdHousehold);
      } catch (_) {
        rethrow;
      }

      // Activate the confirmed space independently of the invitation route.
      // The app container remains usable if this page was closed during save.
      await activateCreatedSpaceBeforeClosing(
        householdId: createdHousehold.id,
        selectHousehold:
            container.read(selectedHouseholdProvider.notifier).selectHousehold,
        setHouseholdMode: () {
          if (container.read(currentUserIdProvider) != userId) return;
          container.read(viewModeProvider.notifier).setMode(ViewMode.household);
        },
        closeCreationPage: () {
          if (!mounted ||
              _isSharedSpace ||
              container.read(currentUserIdProvider) != userId) {
            return;
          }
          setState(() => _isCreating = false);
          if (widget.fromOnboarding) {
            Navigator.of(context).pop(true); // Return to onboarding finish step
          } else {
            Navigator.of(context).pop(); // Close create page
          }
        },
      );
      if (mounted &&
          _isSharedSpace &&
          container.read(currentUserIdProvider) == userId) {
        // Generate Invite & Go to Next Page
        await _generateInvitationAndNavigate(
            createdHousehold.id, createdHousehold.name);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCreating = false;
        _isUploadingImage = false;
      });
      if (ErrorHandler.isPlusFeatureLimitError(e)) {
        await PlusLockedSheet.show(
          context,
          highlightedFeature: PlusFeature.spaceCreation,
        );
        return;
      }
      AppToast.error(context, ErrorHandler.getUserFriendlyMessage(e));
    }
  }

  Future<void> _handleSpaceVisibilityChanged(bool value) async {
    if (_isCheckingSpaceLimit || value == _isSharedSpace) return;
    setState(() => _isCheckingSpaceLimit = true);
    final limitReached = await _isFreeSpaceLimitReached(value);
    if (!mounted) return;
    setState(() => _isCheckingSpaceLimit = false);

    if (limitReached) {
      await PlusLockedSheet.show(
        context,
        highlightedFeature: PlusFeature.spaceCreation,
      );
      return;
    }

    if (!mounted) return;
    setState(() => _isSharedSpace = value);
  }

  void _handleAutoSplitToggle(bool value) {
    if (!mounted) return;
    setState(() => _autoSplitEnabled = value);
  }

  Future<bool> _isFreeSpaceLimitReached(bool sharedSpace) async {
    final subscriptionAsync = ref.read(subscriptionNotifierProvider);
    var subscription = subscriptionAsync.valueOrNull;
    if (!subscriptionAsync.hasValue) {
      try {
        subscription = await ref.read(subscriptionNotifierProvider.future);
      } catch (_) {
        // Unknown entitlement state must not be treated as a confirmed free
        // plan. The backend remains the final authority and its limit error is
        // mapped to the same Plus sheet in _handleCreation.
        return false;
      }
    }
    if (hasPremiumFeatureAccess(subscription)) return false;

    final userId = ref.read(currentUserIdProvider);
    if (userId == null) return false;

    var householdsAsync = ref.read(userHouseholdsProvider(userId));
    if (!householdsAsync.hasValue) {
      await ref.read(userHouseholdsProvider(userId).notifier).load();
      if (!mounted) return false;
      householdsAsync = ref.read(userHouseholdsProvider(userId));
    }
    final households = householdsAsync.valueOrNull ?? const <Household>[];
    final ownedHouseholds =
        households.where((household) => household.ownerId == userId);
    final ownedPrivateSpaces =
        ownedHouseholds.where((household) => household.isPortfolio).length;
    final ownedSharedSpaces =
        ownedHouseholds.where((household) => !household.isPortfolio).length;

    return sharedSpace ? ownedSharedSpaces >= 1 : ownedPrivateSpaces >= 1;
  }

  Future<void> _generateInvitationAndNavigate(
      String householdId, String householdName) async {
    if (!mounted) return;
    setState(() => _isCreating = false);

    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => InviteMembersPage(
          householdId: householdId,
          householdName: householdName,
          onDone: () => Navigator.of(context).pop(true),
        ),
      ),
    );

    if (!mounted) return;
    if (widget.fromOnboarding) {
      // The Space exists, invited or not. Staying here would offer the same
      // form again and create a second one.
      Navigator.of(context).pop(true);
    } else if (done == true) {
      Navigator.of(context).pop();
    }
  }
}

class _SharedSpaceDisclosure extends StatelessWidget {
  const _SharedSpaceDisclosure({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = visible ? child : const SizedBox.shrink();
    if (MediaQuery.disableAnimationsOf(context)) return content;

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: content,
    );
  }
}

class _SharedSubscriptionDetails extends ConsumerStatefulWidget {
  const _SharedSubscriptionDetails({required this.userId});

  final String? userId;

  @override
  ConsumerState<_SharedSubscriptionDetails> createState() =>
      _SharedSubscriptionDetailsState();
}

class _SharedSubscriptionDetailsState
    extends ConsumerState<_SharedSubscriptionDetails> {
  late final AppLifecycleListener _lifecycle;
  final _sharingHelp = GlobalKey<TooltipState>();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final userId = widget.userId;
        if (userId != null) {
          ref.invalidate(sharedSubscriptionSeatsProvider(userId));
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final formatCount = MaterialLocalizations.of(context).formatDecimal;
    final userId = widget.userId;
    final seatRead = userId == null
        ? null
        : ref.watch(sharedSubscriptionSeatsProvider(userId));
    final seats = seatRead?.valueOrNull;
    final isLoading = seats == null && seatRead?.isLoading == true;
    final remaining = seats?.remaining;
    final seatCount = seats != null && remaining != null
        ? '${formatCount(remaining)}/${formatCount(seats.limit)}'
        : null;
    final availability = switch (remaining) {
      null => seats == null
          ? l10n.createSpaceSeatCountUnavailable
          : l10n.createSpaceSeatSharingRequiresPlus,
      0 => l10n.createSpaceSeatsFull,
      _ => l10n.createSpaceSeatsAvailable,
    };
    final availabilityLabel = seatCount != null && seatRead?.hasError == true
        ? l10n.createSpaceSeatCountLastKnown(availability)
        : availability;
    final captionStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.mutedForeground,
      height: 1.35,
    );

    final sharing = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                l10n.createSpaceSharePlusTitle,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colors.foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: Tooltip(
                key: _sharingHelp,
                message: l10n.createSpacePlusSharingHelp,
                triggerMode: TooltipTriggerMode.manual,
                constraints: const BoxConstraints(maxWidth: 280),
                preferBelow: false,
                child: IconButton(
                  onPressed: () => _sharingHelp.currentState?.ensureTooltipVisible(),
                  alignment: AlignmentDirectional.centerStart,
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: const Icon(Icons.info_outline_rounded, size: 17),
                  color: colors.mutedForeground,
                ),
              ),
            ),
          ],
        ),
        Text(
          seats == null
              ? l10n.createSpaceSharePlusSummary
              : l10n.createSpaceSharePlusLimit(seats.limit),
          style: captionStyle,
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final stack = constraints.maxWidth < 224 ||
                MediaQuery.textScalerOf(context).scale(14) > 21;
            final counter = Semantics(
              liveRegion: true,
              child: isLoading
                  ? _SeatCountSkeleton(
                      label: l10n.loading,
                      alignment: stack
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.end,
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: stack
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.end,
                      children: [
                        if (seatCount != null)
                          Text(
                            seatCount,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: colors.foreground,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                            ),
                          ),
                        Text(
                          availabilityLabel,
                          textAlign: stack ? TextAlign.start : TextAlign.end,
                          style: captionStyle,
                        ),
                      ],
                    ),
            );

            if (stack) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [sharing, const SizedBox(height: 12), counter],
              );
            }

            return Row(
              children: [
                Expanded(child: sharing),
                const SizedBox(width: 16),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.38,
                  ),
                  child: counter,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        AsyncRefreshStrip(
          isRefreshing: seats != null && seatRead?.isRefreshing == true,
        ),
      ],
    );
  }
}

class _SeatCountSkeleton extends StatelessWidget {
  const _SeatCountSkeleton({required this.label, required this.alignment});

  final String label;
  final CrossAxisAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final decoration = BoxDecoration(
      color: colors.skeletonBase,
      borderRadius: BorderRadius.circular(4),
    );

    return Semantics(
      label: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: alignment,
        children: [
          Container(width: 44, height: textScaler.scale(26), decoration: decoration),
          const SizedBox(height: 5),
          Container(width: 78, height: textScaler.scale(12), decoration: decoration),
        ],
      ),
    );
  }
}
