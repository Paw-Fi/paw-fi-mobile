import 'package:flutter/material.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:go_router/go_router.dart';
import 'package:moneko/features/auth/auth.dart';
import '../../domain/entities/household.dart';
import '../household_membership_l10n.dart';
import '../providers/household_providers.dart';
import '../utils/household_ui_utils.dart';
import '../utils/household_member_permissions.dart';
import '../utils/space_failure_text.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';

/// Household Members Management Page
/// View members, update roles, remove members
class HouseholdMembersPage extends ConsumerWidget {
  final String householdId;

  const HouseholdMembersPage({
    super.key,
    required this.householdId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final membersAsync = ref.watch(householdMembersProvider(householdId));
    final currentUserId = ref.watch(currentUserIdProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.appBackground,
      appBar: AppBar(
        backgroundColor: colorScheme.appBackground,
        elevation: 0,
        title: Text(
          context.l10n.members,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: colorScheme.foreground,
          ),
        ),
        actions: membersAsync.valueOrNull == null
            ? const <Widget>[]
            : [
                if (canManageHouseholdMembers(
                  currentUserId: currentUserId,
                  currentUserMember: _currentUserMember(
                    membersAsync.value!,
                    currentUserId,
                  ),
                ))
                  IconButton(
                    icon: Icon(Icons.person_add, color: colorScheme.primary),
                    onPressed: () {
                      context.push('/households/$householdId/invites');
                    },
                    tooltip: context.l10n.inviteMember,
                  ),
              ],
      ),
      body: membersAsync.when(
        data: (members) {
          final currentUserMember = _currentUserMember(members, currentUserId);
          final canManage = canManageHouseholdMembers(
            currentUserId: currentUserId,
            currentUserMember: currentUserMember,
          );
          final currentUserRole = currentUserMember?.role;

          return RefreshIndicator(
            onRefresh: () =>
                ref.read(householdMembersProvider(householdId).notifier).load(),
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: members.length,
              itemBuilder: (context, index) {
                final member = members[index];
                final canManageThisMember = canManage &&
                    currentUserRole != null &&
                    canManageHouseholdMember(
                      currentUserRole: currentUserRole,
                      member: member,
                      currentUserId: currentUserId,
                    );
                return _MemberCard(
                  member: member,
                  householdId: householdId,
                  canManage: canManageThisMember,
                  canRemove: currentUserRole != null &&
                      canRemoveHouseholdMember(
                        currentUserRole: currentUserRole,
                        member: member,
                        currentUserId: currentUserId,
                      ),
                  onRemove: () => _confirmRemoveMember(context, ref, member),
                  onUpdateRole: (role) =>
                      _updateMemberRole(context, ref, member, role),
                );
              },
            ),
          );
        },
        loading: () => const AsyncDataSkeleton(),
        error: (error, stack) => Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline,
                  size: 48, color: colorScheme.destructive),
              const SizedBox(height: 16),
              Text(
                context.l10n.errorLoadingMembers,
                style: TextStyle(color: colorScheme.destructive),
              ),
              const SizedBox(height: 8),
              AdaptiveButton(
                onPressed: () => ref
                    .read(householdMembersProvider(householdId).notifier)
                    .load(),
                style: AdaptiveButtonStyle.bordered,
                label: context.l10n.retry,
              ),
            ],
          ),
        ),
      ),
    );
  }

  HouseholdMember? _currentUserMember(
    List<HouseholdMember> members,
    String? currentUserId,
  ) {
    if (currentUserId == null) return null;
    for (final member in members) {
      if (member.userId == currentUserId) return member;
    }
    return null;
  }

  Future<void> _confirmRemoveMember(
      BuildContext context, WidgetRef ref, HouseholdMember member) async {
    final confirmed = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.removeMember,
      description: context.l10n
          .removeMemberConfirm(member.userName ?? member.userEmail ?? ''),
      confirmLabel: context.l10n.remove,
      cancelLabel: context.l10n.cancel,
      isDestructive: true,
    );
    if (confirmed?.confirmed == true) {
      try {
        await ref
            .read(householdMembersProvider(householdId).notifier)
            .removeMember(member.id);
      } catch (error, stackTrace) {
        if (context.mounted) {
          final l10n = context.l10n;
          AppToast.error(
            context,
            spaceFailureText(l10n, error, l10n.failedToRemoveMember),
            originalError: error,
            stackTrace: stackTrace,
          );
        }
      }
    }
  }

  Future<void> _updateMemberRole(BuildContext context, WidgetRef ref,
      HouseholdMember member, HouseholdRole role) async {
    try {
      await ref
          .read(householdMembersProvider(householdId).notifier)
          .updateRole(member.id, role);
    } catch (_) {
      // Translated copy only, whatever refused the change.
      if (context.mounted) {
        AppToast.error(context, context.l10n.failedToUpdateRole);
      }
      return;
    }
    if (context.mounted) {
      AppToast.success(context,
          '${context.l10n.updatedMemberRole} ${member.userName ?? member.userEmail} to ${role.toJson()}');
    }
  }
}

/// Member Card Widget
class _MemberCard extends StatelessWidget {
  final HouseholdMember member;
  final String householdId;
  final bool canManage;
  final bool canRemove;
  final VoidCallback onRemove;
  final Function(HouseholdRole) onUpdateRole;

  const _MemberCard({
    required this.member,
    required this.householdId,
    required this.canManage,
    required this.canRemove,
    required this.onRemove,
    required this.onUpdateRole,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isOwner = member.role == HouseholdRole.owner;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            // Avatar
            MemberAvatar(
              role: member.role,
              userId: member.userId,
              avatarUrl: member.avatarUrl,
              name: member.userName,
              email: member.userEmail,
              radius: 24,
            ),
            const SizedBox(width: 16),

            // Member Info
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    member.userName ?? member.userEmail ?? context.l10n.unknown,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      RoleBadge(role: member.role),
                      if (member.userEmail != null &&
                          member.userName != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          member.userEmail!,
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            // Actions
            if (!isOwner && canManage)
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'remove') {
                    onRemove();
                  } else if (value == 'make_admin') {
                    onUpdateRole(HouseholdRole.admin);
                  } else if (value == 'make_member') {
                    onUpdateRole(HouseholdRole.member);
                  }
                },
                itemBuilder: (context) => [
                  if (member.role != HouseholdRole.admin)
                    PopupMenuItem(
                      value: 'make_admin',
                      child: Row(
                        children: [
                          const Icon(Icons.admin_panel_settings),
                          const SizedBox(width: 8),
                          Text(context.l10n.makeAdmin),
                        ],
                      ),
                    ),
                  if (member.role != HouseholdRole.member)
                    PopupMenuItem(
                      value: 'make_member',
                      child: Row(
                        children: [
                          const Icon(Icons.person),
                          const SizedBox(width: 8),
                          Text(context.l10n.makeMember),
                        ],
                      ),
                    ),
                  if (canRemove)
                    PopupMenuItem(
                      value: 'remove',
                      child: Row(
                        children: [
                          Icon(
                            Icons.remove_circle_outline,
                            color: colorScheme.destructive,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            context.l10n.remove,
                            style: TextStyle(color: colorScheme.destructive),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
