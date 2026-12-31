// Shared UI utilities for household features
// Prevents code duplication across household widgets

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../domain/entities/household.dart';
import '../../../../core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/profile/presentation/providers/avatar_urls_provider.dart';

/// Gets the color associated with a household role
Color getRoleColor(HouseholdRole role, ColorScheme scheme) {
  switch (role) {
    case HouseholdRole.owner:
      return scheme.householdOwner;
    case HouseholdRole.admin:
      return scheme.householdAdmin;
    case HouseholdRole.member:
      return scheme.householdMember;
  }
}

String householdRoleLabel(BuildContext context, HouseholdRole role) {
  switch (role) {
    case HouseholdRole.owner:
      return context.l10n.owner;
    case HouseholdRole.admin:
      return context.l10n.admin;
    case HouseholdRole.member:
      return context.l10n.member;
  }
}

/// Extracts initials from a name or email
String getInitials(String? name, {String fallback = 'U'}) {
  if (name == null || name.isEmpty) {
    return fallback;
  }

  // If it's an email, use the part before @
  if (name.contains('@')) {
    name = name.split('@').first;
  }

  // Split by whitespace or special characters
  final parts = name.split(RegExp(r'[\s._-]+'));

  if (parts.length >= 2) {
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  return name[0].toUpperCase();
}

/// Role Badge Widget - Modern pill design
class RoleBadge extends StatelessWidget {
  final HouseholdRole role;

  const RoleBadge({
    super.key,
    required this.role,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.mutedForeground;

    return Text(
      householdRoleLabel(context, role),
      style: TextStyle(
        fontSize: 15,
        color: color,
        fontWeight: FontWeight.w400,
      ),
    );
  }
}

/// Member Avatar Widget - Clean, simple avatar
class MemberAvatar extends ConsumerWidget {
  final HouseholdRole role;
  final String? userId;
  final String? avatarUrl;
  final String? name;
  final String? email;
  final double radius;

  const MemberAvatar({
    super.key,
    required this.role,
    this.userId,
    this.avatarUrl,
    this.name,
    this.email,
    this.radius = 20,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = getRoleColor(role, Theme.of(context).colorScheme);
    final initials = getInitials(name ?? email);
    final url = watchAvatarUrl(ref, userId, given: avatarUrl);

    if (url != null) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: color,
        backgroundImage: CachedNetworkImageProvider(url),
        onBackgroundImageError: (_, __) {},
      );
    }

    return CircleAvatar(
      radius: radius,
      backgroundColor: color,
      child: Text(
        initials,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primaryForeground,
          fontWeight: FontWeight.w600,
          fontSize: radius * 0.7,
        ),
      ),
    );
  }
}

/// How long an invitation can still be used, or how long ago it ended.
String householdInviteExpiryLabel(BuildContext context, DateTime expiresAt) {
  final left = expiresAt.difference(DateTime.now());
  // Rounded, so a new 7-day invitation does not already say 6 days.
  if (left.inHours >= 23) {
    return context.l10n.expiresInDays((left.inHours / 24).round());
  }
  if (left.inHours > 0) return context.l10n.expiresInHours(left.inHours);
  if (left.inDays < 0) return context.l10n.expiredDaysAgo(left.inDays.abs());
  return left.isNegative ? context.l10n.expired : context.l10n.expiresSoon;
}
