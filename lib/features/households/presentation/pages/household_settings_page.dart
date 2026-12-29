import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:flutter/cupertino.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/utils/sub_page_top_padding.dart';
import 'package:moneko/shared/widgets/moneko_settings_tile.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import '../../../../core/config/storage_config.dart';
import 'package:moneko/core/utils/image_compressor.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_config_codec.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/core/sync/derived_cache_purge.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/profile/presentation/widgets/notification_choice_tile.dart';

import '../../domain/entities/household.dart';
import '../household_membership_l10n.dart';
import '../providers/household_providers.dart';
import '../providers/selected_household_provider.dart';
import '../utils/space_failure_text.dart';
import '../widgets/auto_split_toggle_tile.dart';
import '../widgets/create_household_form_content.dart';
import '../widgets/household_members_panel.dart';
import '../widgets/space_visibility_selector_card.dart';

import 'package:moneko/shared/widgets/outlined_adaptive_button.dart';
import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

bool canEditHouseholdSettings({
  required Household household,
  required String? currentUserId,
  required HouseholdMember? currentUserMember,
}) {
  if (currentUserId == null) return false;
  return household.ownerId == currentUserId ||
      currentUserMember?.role == HouseholdRole.owner ||
      currentUserMember?.role == HouseholdRole.admin;
}

/// Household Settings Page
/// Single page layout for managing household settings, members, and invitations.
class HouseholdSettingsPage extends ConsumerStatefulWidget {
  final String householdId;

  const HouseholdSettingsPage({
    super.key,
    required this.householdId,
  });

  @override
  ConsumerState<HouseholdSettingsPage> createState() =>
      _HouseholdSettingsPageState();
}

class _HouseholdSettingsPageState extends ConsumerState<HouseholdSettingsPage> {
  static const bool _debugAutoSplitLogs =
      bool.fromEnvironment('MONEKO_DEBUG_LOGS', defaultValue: false);

  // General Settings State
  final _nameController = TextEditingController();
  String? _initialName;
  String? _initialImageUrl;
  String? _selectedImageUrl;
  File? _selectedImageFile;
  bool? _initialAutoSplitEnabled;
  bool? _autoSplitEnabled;
  Map<String, dynamic>? _initialAutoSplitConfig;
  Map<String, dynamic>? _autoSplitConfig;
  bool _autoSplitAddsUp = true;
  bool? _initialIsSharedSpace;
  bool? _isSharedSpace;
  bool _isSavingSettings = false;
  bool _isDeletingHousehold = false;
  bool _isLeavingHousehold = false;
  bool _isNameInitialized = false;
  bool _isAutoSplitDraftInitialized = false;

  @override
  void initState() {
    super.initState();
    // Initial fetch of invites since they might not be loaded yet
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(householdInvitesProvider(widget.householdId).notifier).load();
    });
    _nameController.addListener(() {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final householdAsync = ref.watch(householdProvider(widget.householdId));
    final membersAsync =
        ref.watch(householdMembersProvider(widget.householdId));
    final loadedHousehold = householdAsync.valueOrNull;
    final hasUnsavedChanges =
        loadedHousehold != null ? _hasUnsavedChanges(loadedHousehold) : false;

    final colorScheme = Theme.of(context).colorScheme;
    final currentUserId = ref.watch(currentUserIdProvider);

    return PopScope(
      canPop: !hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !hasUnsavedChanges) return;
        unawaited(_handleUnsavedBackNavigation());
      },
      child: StatusBarOverlayRegion(
        child: AdaptiveScaffold(
          appBar: AdaptiveAppBar(
            title: context.l10n.householdSettings,
            leading: IconButton(
              tooltip: context.l10n.back,
              onPressed: () {
                if (hasUnsavedChanges) {
                  unawaited(_handleUnsavedBackNavigation());
                  return;
                }
                Navigator.of(context).pop();
              },
              icon: const Icon(Icons.arrow_back_ios_new_rounded),
            ),
          ),
          body: householdAsync.when(
            data: (household) {
              if (household == null) {
                return Center(
                  child: Text(
                    context.l10n.householdNotFound,
                    style: TextStyle(color: colorScheme.destructive),
                  ),
                );
              }

              // Permissions
              final currentUserMember = membersAsync.asData?.value.firstWhere(
                (m) => m.userId == currentUserId,
                orElse: () => HouseholdMember(
                  id: '',
                  householdId: '',
                  userId: currentUserId ?? '',
                  role: HouseholdRole.member,
                  joinedAt: DateTime.now(),
                  createdAt: DateTime.now(),
                  updatedAt: DateTime.now(),
                ),
              );

              final isOwner = household.ownerId == currentUserId;
              // Only a confirmed member or admin may leave; the owner's own
              // row is never deleted by the server (they delete the Space).
              final confirmedMembership = membersAsync.valueOrNull
                  ?.where((member) => member.userId == currentUserId)
                  .firstOrNull;
              final canLeave = currentUserId != null &&
                  !isOwner &&
                  confirmedMembership != null &&
                  confirmedMembership.role != HouseholdRole.owner;
              final canEditSettings = canEditHouseholdSettings(
                household: household,
                currentUserId: currentUserId,
                currentUserMember: currentUserMember,
              );

              // Initialize controller if this is the first load
              if (!_isNameInitialized && !_isSavingSettings) {
                _nameController.text = household.name;
                _isNameInitialized = true;
              }
              if (_initialName == null && !_isSavingSettings) {
                _initialName = household.name;
              }
              if (_selectedImageUrl == null &&
                  _selectedImageFile == null &&
                  !_isSavingSettings) {
                _selectedImageUrl = household.coverImageUrl;
              }
              if (_initialImageUrl == null && !_isSavingSettings) {
                _initialImageUrl = household.coverImageUrl;
              }
              // A null config is a valid user draft: it explicitly clears a
              // previously custom template back to equal splitting. Track
              // initialization separately so a rebuild or pull-to-refresh
              // cannot repopulate that unsaved null from the remote household.
              if (!_isAutoSplitDraftInitialized && !_isSavingSettings) {
                _autoSplitEnabled = household.autoSplitEnabled;
                _initialAutoSplitEnabled = household.autoSplitEnabled;
                _autoSplitConfig = household.autoSplitConfig == null
                    ? null
                    : Map<String, dynamic>.from(household.autoSplitConfig!);
                _initialAutoSplitConfig = household.autoSplitConfig == null
                    ? null
                    : Map<String, dynamic>.from(household.autoSplitConfig!);
                _isAutoSplitDraftInitialized = true;
              }
              if (_isSharedSpace == null && !_isSavingSettings) {
                _isSharedSpace = !household.isPortfolio;
              }
              if (_initialIsSharedSpace == null && !_isSavingSettings) {
                _initialIsSharedSpace = !household.isPortfolio;
              }

              final hasUnsavedChanges = _hasUnsavedChanges(household);

              return RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(householdProvider(widget.householdId));
                  ref.invalidate(householdMembersProvider(widget.householdId));
                  ref.invalidate(householdInvitesProvider(widget.householdId));
                  // Small delay to ensure refresh indicator shows up smoothly
                  await Future.delayed(const Duration(milliseconds: 500));
                },
                child: Padding(
                  padding: EdgeInsets.only(top: getSubPageTopPadding(context)),
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.only(
                          top: getSubPageTopPadding(context),
                          bottom: 40,
                        ),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate([
                            // 1. General Settings Section
                            _buildGeneralSettingsSection(
                              context,
                              canEditSettings,
                              hasUnsavedChanges,
                              household,
                            ),

                            if (household.isPortfolio)
                              _buildSpaceVisibilitySection(
                                context,
                                canEditSettings,
                              ),

                            if (!household.isPortfolio)
                              _buildAutoSplitSection(
                                context,
                                canEditSettings,
                                membersAsync.valueOrNull ??
                                    const <HouseholdMember>[],
                              ),

                            if (!household.isPortfolio && currentUserId != null)
                              _buildSettingsSection(
                                context,
                                title: context.l10n.notifications,
                                children: [
                                  NotificationChoiceTile(
                                    householdId: widget.householdId,
                                  ),
                                ],
                              ),

                            // 2. Members & Invites Section
                            if (!household.isPortfolio)
                              HouseholdMembersPanel(
                                householdId: widget.householdId,
                                householdName: household.name,
                              ),

                            // 3. Danger Zone (Delete)
                            if (isOwner) _buildDangerZone(context, household),

                            // Members and admins leave instead.
                            AnimatedSize(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOut,
                              alignment: Alignment.topCenter,
                              child: canLeave
                                  ? _buildLeaveSection(context, household)
                                  : const SizedBox(width: double.infinity),
                            ),
                          ]),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
            loading: () => const _HouseholdSettingsSkeleton(),
            error: (error, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      spaceFailureText(
                        context.l10n,
                        error,
                        context.l10n.errorLoadingHousehold,
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.mutedForeground),
                    ),
                    const SizedBox(height: 12),
                    OutlinedAdaptiveButton(
                      onPressed: householdAsync.isLoading
                          ? null
                          : () => ref.invalidate(
                              householdProvider(widget.householdId)),
                      child: Text(context.l10n.tryAgain),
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

  // --- Sections ---

  Widget _buildSpaceVisibilitySection(
    BuildContext context,
    bool canEdit,
  ) {
    return _buildSettingsSection(
      context,
      title: context.l10n.privateSpace,
      children: [
        SpaceVisibilitySelectorCard(
          isSharedSpace: _isSharedSpace ?? false,
          enabled: canEdit,
          onChanged: canEdit
              ? (value) {
                  if (!mounted) return;
                  setState(() => _isSharedSpace = value);
                }
              : null,
        ),
      ],
    );
  }

  Widget _buildGeneralSettingsSection(
    BuildContext context,
    bool canEdit,
    bool hasUnsavedChanges,
    Household household,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!canEdit)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              context.l10n.onlyAdminsAndOwnersCanEditHouseholdSettings,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.mutedForeground,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AbsorbPointer(
            absorbing: !canEdit,
            child: Opacity(
              opacity: canEdit ? 1.0 : 0.7,
              child: CreateHouseholdFormContent(
                nameController: _nameController,
                selectedImageUrl: _selectedImageUrl,
                selectedImageFile: _selectedImageFile,
                isLoading: _isSavingSettings,
                onImageSelected: (imageUrl, imageFile) {
                  setState(() {
                    _selectedImageUrl = imageUrl;
                    _selectedImageFile = imageFile;
                  });
                },
              ),
            ),
          ),
        ),
        if (canEdit && hasUnsavedChanges) ...[
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PrimaryAdaptiveButton(
              onPressed:
                  _isSavingSettings ? null : () => _saveSettings(household),
              child: _isSavingSettings
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(context.l10n.saveChanges),
            ),
          ),
        ],
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _buildDangerZone(BuildContext context, Household household) {
    final colorScheme = Theme.of(context).colorScheme;

    return _buildSettingsSection(
      context,
      title: context.l10n.dangerZone,
      children: [
        _buildSettingsTile(
          context: context,
          title: Text(
            context.l10n.deleteHousehold,
            style: TextStyle(
              color: colorScheme.destructive,
            ),
          ),
          trailing: _isDeletingHousehold
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(
                  CupertinoIcons.trash,
                  size: 20,
                  color: colorScheme.destructive,
                ),
          onTap: _isDeletingHousehold
              ? null
              : () => _confirmDeleteHousehold(household),
        ),
      ],
    );
  }

  Widget _buildLeaveSection(BuildContext context, Household household) {
    final colorScheme = Theme.of(context).colorScheme;

    return _buildSettingsSection(
      context,
      title: context.l10n.dangerZone,
      children: [
        _buildSettingsTile(
          context: context,
          title: Text(
            context.l10n.spaceLeave,
            style: TextStyle(color: colorScheme.destructive),
          ),
          trailing: _isLeavingHousehold
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(
                  Icons.logout_rounded,
                  size: 20,
                  color: colorScheme.destructive,
                ),
          onTap: _isLeavingHousehold
              ? null
              : () => _confirmLeaveHousehold(household),
        ),
      ],
    );
  }

  Widget _buildAutoSplitSection(
    BuildContext context,
    bool canEdit,
    List<HouseholdMember> members,
  ) {
    final isEnabled = _autoSplitEnabled ?? true;
    final initialConfig = _autoSplitConfig;
    final templateTotal = members.isEmpty ? 1.0 : members.length.toDouble();

    return _buildSettingsSection(
      context,
      title: context.l10n.autoSplit,
      children: [
        AutoSplitToggleTile(
          value: isEnabled,
          enabled: canEdit,
          onChanged: _handleAutoSplitToggle,
        ),
        if (isEnabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: AbsorbPointer(
              absorbing: !canEdit || members.isEmpty,
              child: Opacity(
                opacity: canEdit && members.isNotEmpty ? 1.0 : 0.7,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CustomSplitEditor(
                      members: members,
                      totalAmount: templateTotal,
                      currencySymbol: '',
                      initialSplitType: resolveStoredSplitType(
                        initialConfig,
                        fallback: SplitType.equal,
                      ),
                      initialSplits: deserializeStoredSplitConfig(
                        members: members,
                        totalAmount: templateTotal,
                        config: initialConfig,
                      ),
                      showEqualOption: true,
                      availableSplitTypes: const <SplitType>[
                        SplitType.equal,
                        SplitType.percentage,
                        SplitType.shares,
                      ],
                      onChanged: (splitType, splits) {
                        if (!mounted) return;
                        if (members.isEmpty || splits.isEmpty) {
                          return;
                        }
                        final serializedConfig = serializeStoredSplitConfig(
                          splitType: splitType,
                          splits: splits,
                        );
                        final nextConfig = isStoredSplitConfigEffectivelyEqual(
                                serializedConfig)
                            ? null
                            : serializedConfig;
                        final currentEncoded =
                            _encodeSplitConfigForComparison(_autoSplitConfig);
                        final nextEncoded =
                            _encodeSplitConfigForComparison(nextConfig);
                        if (currentEncoded == nextEncoded) {
                          return;
                        }

                        setState(() {
                          _autoSplitEnabled = true;
                          _autoSplitConfig = nextConfig;
                          _autoSplitAddsUp = splitValuesAddUp(
                            type: splitType,
                            splits: splits,
                            totalAmount: templateTotal,
                          );
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSettingsSection(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: 1.0,
              color: colorScheme.mutedForeground,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: colorScheme.cardSurface,
              borderRadius: BorderRadius.circular(28),
            ),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: _withSectionDividers(context, children),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTile({
    required BuildContext context,
    required Widget title,
    Widget? subtitle,
    Widget? leading,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasSubtitle = subtitle != null;

    return Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: hasSubtitle ? 58 : 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              crossAxisAlignment: hasSubtitle
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                if (leading != null) ...[
                  leading,
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: hasSubtitle
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DefaultTextStyle.merge(
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.foreground,
                        ),
                        child: title,
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        DefaultTextStyle.merge(
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                            color: colorScheme.mutedForeground,
                          ),
                          child: subtitle,
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 12),
                  trailing,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _withSectionDividers(
    BuildContext context,
    List<Widget> children,
  ) {
    if (children.isEmpty) return [];
    final colorScheme = Theme.of(context).colorScheme;

    return List<Widget>.generate(children.length * 2 - 1, (index) {
      if (index.isEven) {
        return children[index ~/ 2];
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Divider(
          height: 1,
          thickness: 0.5,
          color: colorScheme.border.withValues(alpha: 0.22),
        ),
      );
    });
  }

  // --- Logic & Actions ---

  bool _hasUnsavedChanges(Household household) {
    // Don't report unsaved changes until initial values are loaded
    if (_initialName == null) {
      return false;
    }

    final normalizedInitialName = _initialName!.trim();
    final normalizedCurrentName = _nameController.text.trim();
    final hasNameChanged = normalizedCurrentName != normalizedInitialName;
    final normalizedInitialImage = _initialImageUrl ?? '';
    final normalizedCurrentImage = _selectedImageUrl ?? '';
    final hasImageChanged = _selectedImageFile != null ||
        normalizedCurrentImage != normalizedInitialImage;
    final encodedCurrentSplitConfig =
        _encodeSplitConfigForComparison(_autoSplitConfig);
    final encodedInitialSplitConfig =
        _encodeSplitConfigForComparison(_initialAutoSplitConfig);
    final hasAutoSplitChanged =
        (_autoSplitEnabled ?? household.autoSplitEnabled) !=
                (_initialAutoSplitEnabled ?? household.autoSplitEnabled) ||
            encodedCurrentSplitConfig != encodedInitialSplitConfig;
    final hasSpaceVisibilityChanged =
        (_isSharedSpace ?? !household.isPortfolio) !=
            (_initialIsSharedSpace ?? !household.isPortfolio);

    if (_debugAutoSplitLogs &&
        (hasNameChanged ||
            hasImageChanged ||
            hasAutoSplitChanged ||
            hasSpaceVisibilityChanged)) {}

    return hasNameChanged ||
        hasImageChanged ||
        hasAutoSplitChanged ||
        hasSpaceVisibilityChanged;
  }

  Future<void> _saveSettings(Household household) async {
    if (_nameController.text.trim().isEmpty) {
      AppToast.error(context, context.l10n.pleaseEnterHouseholdName);
      return;
    }

    if (_autoSplitEnabled == true && !_autoSplitAddsUp) {
      AppToast.error(context, context.l10n.percentagesMustTotal100);
      return;
    }

    setState(() => _isSavingSettings = true);

    try {
      String? imageUrl = _selectedImageUrl;
      if (_selectedImageFile != null) {
        imageUrl = await _uploadImage(_selectedImageFile!);
      }

      final convertPortfolioToShared =
          household.isPortfolio && (_isSharedSpace ?? false);

      final updatedHousehold = await ref
          .read(householdRepositoryProvider)
          .updateHousehold(
            householdId: widget.householdId,
            name: _nameController.text.trim(),
            coverImageUrl: imageUrl,
            isPortfolio: convertPortfolioToShared ? false : null,
            autoSplitEnabled: household.isPortfolio ? null : _autoSplitEnabled,
            autoSplitConfig: household.isPortfolio ? null : _autoSplitConfig,
            updateAutoSplitConfig: !household.isPortfolio,
          );

      final userId = ref.read(authProvider).uid;
      ref.invalidate(householdProvider(widget.householdId));
      ref
          .read(userHouseholdsProvider(userId).notifier)
          .addOrReplaceHousehold(updatedHousehold);
      // Refresh selected household config
      await ref.read(selectedHouseholdProvider.notifier).refresh();
      unawaited(ref.read(userHouseholdsProvider(userId).notifier).load());

      if (mounted) {
        setState(() {
          _initialName = _nameController.text.trim();
          _initialImageUrl = imageUrl;
          _selectedImageUrl = imageUrl;
          _selectedImageFile = null;
          _initialAutoSplitEnabled = _autoSplitEnabled;
          _initialAutoSplitConfig = _autoSplitConfig == null
              ? null
              : Map<String, dynamic>.from(_autoSplitConfig!);
          _initialIsSharedSpace = _isSharedSpace;
        });
        // ignore: use_build_context_synchronously
        AppToast.success(context, context.l10n.householdUpdatedSuccessfully);
      }
    } catch (error, stackTrace) {
      if (mounted) {
        final l10n = context.l10n;
        AppToast.error(
          context,
          spaceFailureText(l10n, error, l10n.failedToUpdateHousehold),
          originalError: error,
          stackTrace: stackTrace,
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingSettings = false);
    }
  }

  void _handleAutoSplitToggle(bool value) {
    if (!mounted) return;

    setState(() {
      _autoSplitEnabled = value;
    });
  }

  Future<void> _handleUnsavedBackNavigation() async {
    final result = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.unsavedChanges,
      description: context.l10n.leaveWithoutSavingChanges,
      confirmLabel: context.l10n.leave,
      cancelLabel: context.l10n.cancel,
      isDestructive: true,
    );

    if (result?.confirmed == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  String? _encodeSplitConfigForComparison(Map<String, dynamic>? config) {
    if (config == null) return null;

    final splitTypeRaw = config['splitType']?.toString().trim().toLowerCase();
    if (splitTypeRaw == null ||
        splitTypeRaw.isEmpty ||
        splitTypeRaw == SplitType.equal.name) {
      return null;
    }

    final rawMemberSplits = config['memberSplits'];
    final normalizedSplits = <Map<String, dynamic>>[];
    if (rawMemberSplits is List) {
      for (final item in rawMemberSplits) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final userId = map['userId']?.toString().trim();
        if (userId == null || userId.isEmpty) continue;

        num? normalizeNum(dynamic value) {
          if (value is! num) return null;
          final asDouble = value.toDouble();
          if (asDouble.isNaN || asDouble.isInfinite) return null;
          return asDouble == asDouble.truncateToDouble()
              ? asDouble.toInt()
              : asDouble;
        }

        bool normalizeBool(dynamic value, {required bool fallback}) {
          if (value is bool) return value;
          return fallback;
        }

        final amount = normalizeNum(map['amount']);
        final percentage = normalizeNum(map['percentage']);
        final sharesRaw = normalizeNum(map['shares']);
        final shares = sharesRaw is int
            ? (sharesRaw > 0 ? sharesRaw : null)
            : (sharesRaw is num && sharesRaw > 0 ? sharesRaw.round() : null);

        normalizedSplits.add({
          'userId': userId,
          'amount': amount,
          'percentage': percentage,
          'shares': shares,
          'includedInAmount': normalizeBool(
            map['includedInAmount'],
            fallback: (amount ?? 0) != 0,
          ),
          'includedInPercentage': normalizeBool(
            map['includedInPercentage'],
            fallback: (percentage ?? 0) != 0,
          ),
        });
      }
    }

    if (normalizedSplits.isEmpty) {
      return null;
    }

    normalizedSplits.sort(
      (a, b) => (a['userId'] as String).compareTo(b['userId'] as String),
    );

    num? normalizeRootNum(dynamic value) {
      if (value is! num) return null;
      final asDouble = value.toDouble();
      if (asDouble.isNaN || asDouble.isInfinite) return null;
      return asDouble == asDouble.truncateToDouble()
          ? asDouble.toInt()
          : asDouble;
    }

    final normalized = <String, dynamic>{
      'splitType': splitTypeRaw,
      'templateTotalAmount': normalizeRootNum(config['templateTotalAmount']),
      'memberSplits': normalizedSplits,
    };

    return jsonEncode(normalized);
  }

  Future<String?> _uploadImage(File imageFile) async {
    final supabase = Supabase.instance.client;
    final user = ref.read(authProvider);
    final fileName =
        '${StorageConfig.householdCoversPath}/${user.uid}/${DateTime.now().millisecondsSinceEpoch}.jpg';

    // Compress before upload to reduce egress
    final compressedBytes = await ImageCompressor.compressFile(
      imageFile,
      config: ImageCompressConfig.householdCover,
    );
    if (!StorageConfig.isValidFileSize(compressedBytes.length)) {
      // The storage's own answer to such a file.
      throw StorageException(
        'File too large (${StorageConfig.getFileSizeString(compressedBytes.length)}). Max is ${StorageConfig.getFileSizeString(StorageConfig.maxFileSizeBytes)}.',
        statusCode: '413',
      );
    }

    await supabase.storage
        .from(StorageConfig.publicBucket)
        .uploadBinary(fileName, compressedBytes,
            fileOptions: const FileOptions(
              cacheControl: '31536000',
              contentType: 'image/jpeg',
            ));

    return supabase.storage
        .from(StorageConfig.publicBucket)
        .getPublicUrl(fileName);
  }

  Future<void> _confirmDeleteHousehold(Household household) async {
    final confirmed = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.delete,
      description: context.l10n.deleteSpaceDescription(household.name),
      confirmLabel: context.l10n.delete,
      cancelLabel: context.l10n.cancel,
      isDestructive: true,
    );

    if (confirmed?.confirmed == true) {
      setState(() => _isDeletingHousehold = true);
      try {
        await ref
            .read(householdRepositoryProvider)
            .deleteHousehold(widget.householdId);

        // Refresh global state
        final userId = ref.read(authProvider).uid;
        await ref.read(userHouseholdsProvider(userId).notifier).load();
        await ref.read(selectedHouseholdProvider.notifier).initialize();

        if (mounted) {
          // ignore: use_build_context_synchronously
          AppToast.success(context, context.l10n.spaceDeletedSuccessfully);
          Navigator.of(context).pop();
        }
      } catch (error, stackTrace) {
        if (mounted) {
          final l10n = context.l10n;
          AppToast.error(
            context,
            spaceFailureText(l10n, error, l10n.failedToDelete),
            originalError: error,
            stackTrace: stackTrace,
          );
          setState(() => _isDeletingHousehold = false);
        }
      }
    }
  }

  Future<void> _confirmLeaveHousehold(Household household) async {
    if (_isLeavingHousehold) return;
    final householdId = widget.householdId;
    final hasUnsyncedWork = await _readHasUnsyncedWork(householdId);
    if (!mounted) return;
    final l10n = context.l10n;
    final confirmed = await MonekoAlertDialog.show(
      context: context,
      title: l10n.spaceLeaveConfirmTitle(household.name),
      description: hasUnsyncedWork
          ? '${l10n.spaceLeaveConfirmBody}\n\n${l10n.spaceLeaveUnsyncedWarning}'
          : l10n.spaceLeaveConfirmBody,
      confirmLabel: l10n.leave,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    if (confirmed?.confirmed != true || !mounted) return;

    // The user may close this page while the request is in flight; what
    // follows a confirmed leave must not depend on it staying open.
    final container = ProviderScope.containerOf(context, listen: false);
    final userId = container.read(currentUserIdProvider);
    setState(() => _isLeavingHousehold = true);
    var hasLeft = true;
    try {
      // Throws when the server deleted nothing (a refused or stale leave).
      await container
          .read(householdRepositoryProvider)
          .leaveHousehold(householdId);
    } on HouseholdMemberNotRemovedException {
      // Nothing was deleted. If the Space is gone once the list is reloaded,
      // the membership already ended elsewhere; otherwise it was refused.
      await _reloadSpaces(container, userId);
      hasLeft = userId != null &&
          container
                  .read(userHouseholdsProvider(userId))
                  .valueOrNull
                  ?.any((space) => space.id == householdId) ==
              false;
      if (!hasLeft) {
        try {
          await container
              .read(householdMembersProvider(householdId).notifier)
              .load();
        } catch (_) {}
      }
    } catch (_) {
      hasLeft = false;
    }

    if (!hasLeft) {
      if (!mounted) return;
      setState(() => _isLeavingHousehold = false);
      AppToast.error(context, l10n.spaceLeaveFailed);
      return;
    }

    // The membership is gone; nothing below may report the leave as failed.
    await _forgetLeftSpace(container, householdId);
    await _reloadSpaces(container, userId);
    try {
      await container.read(selectedHouseholdProvider.notifier).initialize();
      if (!container.read(selectedHouseholdProvider).hasSelection) {
        container.read(viewModeProvider.notifier).setPersonalMode();
      }
    } catch (_) {}
    if (!mounted) return;
    AppToast.success(context, l10n.spaceLeft(household.name));
    Navigator.of(context).pop();
  }

  /// A local database that cannot be read counts as unsent work.
  Future<bool> _readHasUnsyncedWork(String householdId) async {
    final provider = householdHasUnsyncedWorkProvider(householdId);
    // Listen until read: an auto-disposed provider read once could be
    // disposed while the local database is still opening.
    final subscription = ref.listenManual(provider, (_, __) {});
    try {
      return await ref.read(provider.future);
    } catch (_) {
      return true;
    } finally {
      subscription.close();
    }
  }

  Future<void> _reloadSpaces(ProviderContainer container, String? userId) async {
    if (userId == null || userId.isEmpty) return;
    try {
      await container.read(userHouseholdsProvider(userId).notifier).load();
    } catch (_) {}
  }

  /// Stored views of the Space the user left; the next sync also drops its
  /// local rows.
  Future<void> _forgetLeftSpace(
    ProviderContainer container,
    String householdId,
  ) async {
    try {
      await purgeTransactionDerivedCachesForHousehold(
        container.read(sharedPreferencesProvider),
        householdId,
      );
    } catch (_) {}
    try {
      await clearHouseholdPersistentCacheForHousehold(householdId);
      await clearHouseholdSettlementPaymentsPersistentCache(householdId);
    } catch (_) {}
  }
}

class _HouseholdSettingsSkeleton extends StatelessWidget {
  const _HouseholdSettingsSkeleton();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Skeletonizer(
      key: const ValueKey('household-settings-skeleton'),
      effect: ShimmerEffect(
        baseColor: colorScheme.skeletonBase,
        highlightColor: colorScheme.skeletonHighlight,
      ),
      child: Padding(
        padding: EdgeInsets.only(top: getSubPageTopPadding(context)),
        child: CustomScrollView(
          physics: const NeverScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.only(
                top: getSubPageTopPadding(context),
                bottom: 40,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  _buildGeneralSettingsSkeleton(context, colorScheme),
                  _buildAutoSplitSkeleton(context, colorScheme),
                  _buildNotificationsSkeleton(context, colorScheme),
                  _buildMembersSkeleton(context, colorScheme),
                  _buildDangerZoneSkeleton(context, colorScheme),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGeneralSettingsSkeleton(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  color: colorScheme.cardSurface,
                  borderRadius: BorderRadius.circular(40),
                ),
                child: Center(
                  child: Icon(
                    Icons.credit_card_rounded,
                    size: 40,
                    color: colorScheme.mutedForeground.withValues(alpha: 0.3),
                  ),
                ),
              ),
              Transform.translate(
                offset: const Offset(4, 4),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colorScheme.cardSurface,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.edit_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 48),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 26.0),
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.appleInputBackground,
              borderRadius: BorderRadius.circular(24),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            child: const Center(
              child: Bone.text(
                words: 2,
                fontSize: 20,
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _buildAutoSplitSkeleton(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return _buildSkeletonSection(
      context,
      colorScheme,
      title: context.l10n.autoSplit,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.autoSplit,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.foreground,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.l10n.autoSplitDescriptionOn,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        fontWeight: FontWeight.w400,
                        color: colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Bone(
                  width: 51,
                  height: 31,
                  borderRadius: BorderRadius.all(Radius.circular(16)),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Bone(
                width: double.infinity,
                height: 36,
                borderRadius: BorderRadius.all(Radius.circular(10)),
              ),
              const SizedBox(height: 16),
              _buildMemberSplitSkeletonRow(colorScheme),
              const SizedBox(height: 12),
              _buildMemberSplitSkeletonRow(colorScheme),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMemberSplitSkeletonRow(ColorScheme colorScheme) {
    return const Row(
      children: [
        Bone.circle(size: 32),
        SizedBox(width: 12),
        Expanded(
          child: Bone.text(
            words: 2,
            fontSize: 14,
          ),
        ),
        SizedBox(width: 12),
        Bone(
          width: 48,
          height: 24,
          borderRadius: BorderRadius.all(Radius.circular(6)),
        ),
      ],
    );
  }

  Widget _buildNotificationsSkeleton(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return _buildSkeletonSection(
      context,
      colorScheme,
      title: context.l10n.notifications,
      children: [
        MonekoSettingsTile(
          icon: Icons.group_rounded,
          label: context.l10n.transactionsByOthersTitle,
          trailing: const Padding(
            padding: EdgeInsetsDirectional.only(end: 16),
            child: Bone(
              width: 48,
              height: 28,
              borderRadius: BorderRadius.all(Radius.circular(14)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMembersSkeleton(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return Column(children: [
      _buildSkeletonSection(
        context,
        colorScheme,
        title: context.l10n.members,
        headerTrailing: const Bone(width: 32, height: 24),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                const Bone.circle(size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Bone.text(words: 2, fontSize: 15),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  colorScheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              context.l10n.you,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Bone.text(words: 3, fontSize: 13),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  context.l10n.owner,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                const Bone.circle(size: 40),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Bone.text(words: 2, fontSize: 15),
                      SizedBox(height: 4),
                      Bone.text(words: 3, fontSize: 13),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  context.l10n.member,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      _buildSkeletonSection(
        context,
        colorScheme,
        title: context.l10n.inviteMembers,
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Bone.text(words: 7, fontSize: 14),
                SizedBox(height: 16),
                Row(children: [
                  Expanded(
                      child: Bone(
                          height: 64,
                          borderRadius: BorderRadius.all(Radius.circular(16)))),
                  SizedBox(width: 12),
                  Expanded(
                      child: Bone(
                          height: 64,
                          borderRadius: BorderRadius.all(Radius.circular(16)))),
                ]),
              ],
            ),
          ),
        ],
      ),
    ]);
  }

  Widget _buildDangerZoneSkeleton(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return _buildSkeletonSection(
      context,
      colorScheme,
      title: context.l10n.dangerZone,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.deleteHousehold,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.destructive,
                  ),
                ),
              ),
              Icon(
                CupertinoIcons.trash,
                size: 20,
                color: colorScheme.destructive,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSkeletonSection(
    BuildContext context,
    ColorScheme colorScheme, {
    required String title,
    required List<Widget> children,
    Widget? headerTrailing,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
                child: Text(
              title.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                letterSpacing: 1.0,
                color: colorScheme.mutedForeground,
              ),
            )),
            if (headerTrailing != null) ...[
              const SizedBox(width: 12),
              headerTrailing,
            ],
          ]),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: colorScheme.cardSurface,
              borderRadius: BorderRadius.circular(28),
            ),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: _withSectionDividers(context, colorScheme, children),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _withSectionDividers(
    BuildContext context,
    ColorScheme colorScheme,
    List<Widget> children,
  ) {
    if (children.isEmpty) return [];

    return List<Widget>.generate(children.length * 2 - 1, (index) {
      if (index.isEven) {
        return children[index ~/ 2];
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Divider(
          height: 1,
          thickness: 0.5,
          color: colorScheme.border.withValues(alpha: 0.22),
        ),
      );
    });
  }
}
